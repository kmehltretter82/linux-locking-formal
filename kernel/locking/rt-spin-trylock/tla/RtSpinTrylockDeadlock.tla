------------------------- MODULE RtSpinTrylockDeadlock -------------------------
(*
 * Kernel-faithful TLA+ model (P1) of PREEMPT_RT rt_spin_trylock(),
 * rt_spin_unlock(), and rtlock_slowlock() interacting with the scheduler
 * raw_spinlock_t hierarchy in Linux v7.4-rc5 (fe6ff8d5d67).
 *
 * See docs/SOURCE-CORRESPONDENCE.md for exact file:line mappings.
 *
 * P1 upgrades over prototype 1f5b978:
 *   - P1.1: Explicit task->pi_lock / owner->pi_lock / current->pi_lock
 *           acquisitions in try_to_take_rt_mutex (rtmutex.c:1184-1193),
 *           task_blocks_on_rt_mutex (rtmutex.c:1242, 1276), and
 *           mark_wakeup_next_waiter (rtmutex.c:1331).
 *   - P1.2: Scheduling classes (NORMAL, FIFO, RR, DL), effective priorities,
 *           PI boosting/deboosting, and exact RT_MUTEX_BUILD_SPINLOCKS
 *           rt_mutex_steal() (rtmutex.c:436-451) prohibiting equal-priority
 *           lateral steals for RT/DL tasks.
 *   - P1.3: Decoupled hasWaitersBit (RT_MUTEX_HAS_WAITERS) vs rtWaiters queue
 *           emptiness, including mark_rt_mutex_waiters() (:1118) and
 *           fixup_rt_mutex_waiters() (:133-214, :1379, :1903).
 *   - P1.4: Explicit prior-owner thread T0 deriving wakeup handoff from Init
 *           (removing synthetic T2_PriorHolderReleased), plus CPU IDs,
 *           taskState (RUNNING / RTLOCK_WAIT), irqDisabled, and preemptDisabled.
 *   - P1.5: MutualExclusion, HasWaitersConsistency, TaskStateConsistency,
 *           NoAbandonedWaiter, and weak-fairness Progress properties.
 *   - P3.2.1: rt_mutex_setprio() (core.c:7804-7821) takes the task's rq lock
 *           when the PI boost in task_blocks_on_rt_mutex() (rtmutex.c:1281)
 *           or the deboost in mark_wakeup_next_waiter() (:1343) changes
 *           pi_top_task, or the task is SCHED_DEADLINE. One rq lock per CPU,
 *           and T1 may hold its own CPU's rq lock outside OuterLock
 *           (OuterHoldsRq), as hrtick_start() and start_dl_timer() do when
 *           they call hrtimer_start().
 *)
EXTENDS Naturals, FiniteSets

\* The @type comments are for Apalache (P4.2); TLC ignores them.
CONSTANTS
    \* @type: Str;
    OuterLock,           \* Raw lock held by BPF caller T1: "pi_T2" | "rq1" | "hrtimer_lock" | "arena_lock"
    \* @type: Bool;
    OuterHoldsRq,        \* TRUE if T1 also holds its own CPU's rq lock outside OuterLock (P3.2.1)
    \* @type: Str;
    GuardMode,           \* "v74rc5_hardirq_nmi" | "option_c_pi_rq" | "no_rtmutex_under_raw"
    \* @type: Bool;
    EnableHrtimerWake,   \* TRUE if try_to_wake_up() may call hrtimer_start() (core.c:601)
    \* @type: Bool;
    EnableT3,            \* TRUE to enable CPU3 scheduler path (pi_T2 -> T2's rq lock -> hrtimer_lock)
    \* @type: Bool;
    EnableSlowTrylock,   \* TRUE to model rt_mutex_slowtrylock() when rtOwner=NONE /\ hasWaitersBit
    \* @type: Str;
    T1Class,             \* "NORMAL" | "FIFO" | "RR" | "DL"
    \* @type: Str;
    T2Class,             \* "NORMAL" | "FIFO" | "RR" | "DL"
    \* @type: Int;
    T1BasePrio,          \* Linux numeric priority (lower = higher prio; 120=NORMAL, 1..99=RT, 0=DL)
    \* @type: Int;
    T2BasePrio,          \* Linux numeric priority for T2
    \* @type: Int;
    T1Deadline,          \* DL deadline for T1 (smaller = earlier)
    \* @type: Int;
    T2Deadline,          \* DL deadline for T2
    \* @type: Bool;
    RequireContendedT1   \* FALSE for general Cfg1-Cfg5; TRUE in Cfg6-Cfg7 to isolate rt_mutex_steal()

Threads  == {"T0", "T1", "T2", "T3"}
PiLocks  == {"pi_T0", "pi_T1", "pi_T2", "pi_T3"}
RqLocks  == {"rq0", "rq1", "rq2", "rq3"}   \* rq->__lock of CPU0..CPU3
RawLocks == {"wait_lock", "hrtimer_lock", "arena_lock"} \cup PiLocks \cup RqLocks
NONE     == "NONE"

PiLockOf(t) ==
    CASE t = "T0" -> "pi_T0"
      [] t = "T1" -> "pi_T1"
      [] t = "T2" -> "pi_T2"
      [] t = "T3" -> "pi_T3"

CpuOf(t) ==
    CASE t = "T0" -> 0
      [] t = "T1" -> 1
      [] t = "T2" -> 2
      [] t = "T3" -> 3

\* rq->__lock of the CPU a thread runs on. T2 is woken on its own CPU.
RqOf(t) ==
    CASE t = "T0" -> "rq0"
      [] t = "T1" -> "rq1"
      [] t = "T2" -> "rq2"
      [] t = "T3" -> "rq3"

SchedClass(t) ==
    CASE t = "T1" -> T1Class
      [] t = "T2" -> T2Class
      [] OTHER    -> "NORMAL"

BasePrio(t) ==
    CASE t = "T1" -> T1BasePrio
      [] t = "T2" -> T2BasePrio
      [] OTHER    -> 120

Deadline(t) ==
    CASE t = "T1" -> T1Deadline
      [] t = "T2" -> T2Deadline
      [] OTHER    -> 0

IsRtOrDl(c) == c \in {"FIFO", "RR", "DL"}
Min(a, b) == IF a <= b THEN a ELSE b

VARIABLES
    \* @type: Str -> Str;
    rawOwner,        \* [RawLocks -> Threads \cup {NONE}]
    \* @type: Str -> Str;
    waitRaw,         \* [Threads -> RawLocks \cup {NONE}]
    \* @type: Str;
    rtOwner,         \* Threads \cup {NONE}
    \* @type: Bool;
    hasWaitersBit,   \* BOOLEAN (RT_MUTEX_HAS_WAITERS bit in lock->owner)
    \* @type: Set(Str);
    rtWaiters,       \* SUBSET Threads (tasks queued in lock->waiters rbtree)
    \* @type: Str;
    wokenWaiter,     \* Threads \cup {NONE} (waiter marked for wakeup, still in rtWaiters)
    \* @type: Str -> Str;
    wakeTarget,      \* [Threads -> Threads \cup {NONE}] (pending rt_mutex_wake_up_q target)
    \* @type: Str -> Int;
    effPrio,         \* [Threads -> Nat] (effective priority under PI boosting)
    \* @type: Str -> Str;
    taskState,       \* [Threads -> {"RUNNING", "RTLOCK_WAIT"}]
    \* @type: Str -> Bool;
    irqDisabled,     \* [Threads -> BOOLEAN]
    \* @type: Str -> Bool;
    preemptDisabled, \* [Threads -> BOOLEAN]
    \* @type: Str;
    t2BoostOwner,    \* Threads \cup {NONE} (owner captured by T2 in task_blocks_on_rt_mutex)
    \* @type: Str -> Str;
    piTop,           \* [Threads -> Threads \cup {NONE}] (p->pi_top_task, set by rt_mutex_setprio())
    \* @type: Str -> Str;
    pc               \* [Threads -> program counter string]

vars == <<rawOwner, waitRaw, rtOwner, hasWaitersBit, rtWaiters, wokenWaiter,
          wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled,
          t2BoostOwner, piTop, pc>>

--------------------------------------------------------------------------------
\* rt_mutex_steal() (kernel/locking/rtmutex.c:436-451, RT_MUTEX_BUILD_SPINLOCKS)
WaiterPrio(t) ==
    IF IsRtOrDl(SchedClass(t)) THEN effPrio[t] ELSE 120

WaiterLess(a, b) ==
    \/ WaiterPrio(a) < WaiterPrio(b)
    \/ /\ WaiterPrio(a) = WaiterPrio(b)
       /\ SchedClass(a) = "DL" /\ SchedClass(b) = "DL"
       /\ Deadline(a) < Deadline(b)

WaiterEqual(a, b) ==
    /\ WaiterPrio(a) = WaiterPrio(b)
    /\ (SchedClass(a) = "DL" /\ SchedClass(b) = "DL") => (Deadline(a) = Deadline(b))

CanSteal(task, topW) ==
    \/ WaiterLess(task, topW)
    \/ /\ ~IsRtOrDl(SchedClass(task))
       /\ WaiterEqual(task, topW)

\* rt_mutex_setprio() (core.c:7804-7821) returns early when pi_top_task and the
\* priority stay the same and the task is not SCHED_DEADLINE. Otherwise it takes
\* __task_rq_lock(p). effPrio only changes together with piTop in this model.
SetprioTakesRq(p, newTop) ==
    \/ piTop[p] # newTop
    \/ SchedClass(p) = "DL"

TryAcquireRaw(t, L, nextPc) ==
    IF rawOwner[L] = NONE THEN
        /\ rawOwner' = [rawOwner EXCEPT ![L] = t]
        /\ waitRaw'  = [waitRaw EXCEPT ![t] = NONE]
        /\ pc'       = [pc EXCEPT ![t] = nextPc]
    ELSE
        /\ rawOwner' = rawOwner
        /\ waitRaw'  = [waitRaw EXCEPT ![t] = L]
        /\ pc'       = pc

ReleaseRaw(t, L, nextPc) ==
    /\ rawOwner[L] = t
    /\ rawOwner' = [rawOwner EXCEPT ![L] = NONE]
    /\ waitRaw'  = waitRaw
    /\ pc'       = [pc EXCEPT ![t] = nextPc]

GuardAllows ==
    CASE GuardMode = "v74rc5_hardirq_nmi"  -> TRUE
      [] GuardMode = "option_c_pi_rq"      -> /\ ~OuterHoldsRq
                                              /\ OuterLock \notin (PiLocks \cup RqLocks)
      [] GuardMode = "no_rtmutex_under_raw" -> FALSE

--------------------------------------------------------------------------------
Init ==
    /\ rawOwner        = [L \in RawLocks |-> NONE]
    /\ waitRaw         = [t \in Threads  |-> NONE]
    /\ rtOwner         = NONE
    /\ hasWaitersBit   = FALSE
    /\ rtWaiters       = {}
    /\ wokenWaiter     = NONE
    /\ wakeTarget      = [t \in Threads |-> NONE]
    /\ effPrio         = [t \in Threads |-> BasePrio(t)]
    /\ taskState       = [t \in Threads |-> "RUNNING"]
    /\ irqDisabled     = [t \in Threads |-> FALSE]
    /\ preemptDisabled = [t \in Threads |-> FALSE]
    /\ t2BoostOwner    = NONE
    /\ piTop           = [t \in Threads |-> NONE]
    /\ pc              = [t \in Threads |-> "idle"]

--------------------------------------------------------------------------------
\* T0 (CPU0): Explicit prior owner of the rt_mutex (P1.4).
\* Runs one full acquire -> hold -> (fast or slow) unlock -> wake_up_q lifecycle
\* from Init, deriving the contended handoff window without synthetic jumps.

T0_LockFast ==
    /\ pc["T0"] = "idle"
    /\ rtOwner = NONE
    /\ ~hasWaitersBit
    /\ rtOwner' = "T0"
    /\ pc' = [pc EXCEPT !["T0"] = "t0_hold_rt"]
    /\ UNCHANGED <<rawOwner, waitRaw, hasWaitersBit, rtWaiters, wokenWaiter,
                   wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_UnlockFast ==
    /\ pc["T0"] = "t0_hold_rt"
    /\ rtOwner = "T0"
    /\ ~hasWaitersBit
    /\ rtOwner' = NONE
    /\ pc' = [pc EXCEPT !["T0"] = "t0_done"]
    /\ UNCHANGED <<rawOwner, waitRaw, hasWaitersBit, rtWaiters, wokenWaiter,
                   wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_UnlockSlowLockWait ==
    /\ pc["T0"] = "t0_hold_rt"
    /\ rtOwner = "T0"
    /\ hasWaitersBit
    /\ TryAcquireRaw("T0", "wait_lock", "t0_unlock_check")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T0"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T0"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

\* rt_mutex_slowunlock(): if no waiters queued, unlock_rt_mutex_safe() clears owner & bit
T0_UnlockSafeNoWaiters ==
    /\ pc["T0"] = "t0_unlock_check"
    /\ rtWaiters = {}
    /\ rtOwner' = NONE
    /\ hasWaitersBit' = FALSE
    /\ irqDisabled' = [irqDisabled EXCEPT !["T0"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T0"] = FALSE]
    /\ ReleaseRaw("T0", "wait_lock", "t0_done")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, wakeTarget, effPrio, taskState, t2BoostOwner, piTop>>

\* mark_wakeup_next_waiter() (rtmutex.c:1331): acquires current->pi_lock
T0_UnlockMarkAcquirePi ==
    /\ pc["T0"] = "t0_unlock_check"
    /\ rtWaiters # {}
    /\ TryAcquireRaw("T0", "pi_T0", "t0_unlock_mark_rel_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* Deboost T0, set lock->owner = RT_MUTEX_HAS_WAITERS (rtOwner=NONE, hasWaitersBit=TRUE),
\* preempt_disable(), queue waiter to wqh, release current->pi_lock.
\* rt_mutex_adjust_prio(lock, current) (rtmutex.c:1343) -> rt_mutex_setprio(T0, NULL)
\* takes T0's rq lock if a boost had set pi_top_task (P3.2.1).
T0_UnlockDeboostAcquireRq ==
    /\ pc["T0"] = "t0_unlock_mark_rel_pi"
    /\ SetprioTakesRq("T0", NONE)
    /\ TryAcquireRaw("T0", RqOf("T0"), "t0_unlock_deboost_rel_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_UnlockDeboostRelRq ==
    /\ pc["T0"] = "t0_unlock_deboost_rel_rq"
    /\ effPrio' = [effPrio EXCEPT !["T0"] = BasePrio("T0")]
    /\ piTop' = [piTop EXCEPT !["T0"] = NONE]
    /\ ReleaseRaw("T0", RqOf("T0"), "t0_unlock_deboosted")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner>>

T0_UnlockMarkRelPi ==
    /\ \/ /\ pc["T0"] = "t0_unlock_mark_rel_pi"
          /\ ~SetprioTakesRq("T0", NONE)
       \/ pc["T0"] = "t0_unlock_deboosted"
    /\ \E w \in rtWaiters :
        /\ rtOwner' = NONE
        /\ hasWaitersBit' = TRUE
        /\ wokenWaiter' = w
        /\ wakeTarget' = [wakeTarget EXCEPT !["T0"] = w]
        /\ effPrio' = [effPrio EXCEPT !["T0"] = BasePrio("T0")]
        /\ ReleaseRaw("T0", "pi_T0", "t0_unlock_drop_wait")
    /\ UNCHANGED <<rtWaiters, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_UnlockDropWait ==
    /\ pc["T0"] = "t0_unlock_drop_wait"
    /\ irqDisabled' = [irqDisabled EXCEPT !["T0"] = FALSE]
    \* preemptDisabled remains TRUE until rt_mutex_wake_up_q() finishes (rtmutex.c:582)
    /\ ReleaseRaw("T0", "wait_lock", "t0_wake_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, preemptDisabled, t2BoostOwner, piTop>>

T0_WakeAcquirePi ==
    /\ pc["T0"] = "t0_wake_pi"
    /\ wakeTarget["T0"] # NONE
    /\ TryAcquireRaw("T0", PiLockOf(wakeTarget["T0"]), "t0_wake_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_WakeAcquireRq ==
    /\ pc["T0"] = "t0_wake_rq"
    /\ TryAcquireRaw("T0", RqOf(wakeTarget["T0"]), "t0_wake_rel_rq")
    /\ taskState' = [taskState EXCEPT ![wakeTarget["T0"]] = "RUNNING"]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_WakeRelRq ==
    /\ pc["T0"] = "t0_wake_rel_rq"
    /\ ReleaseRaw("T0", RqOf(wakeTarget["T0"]), "t0_wake_rel_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T0_WakeRelPi ==
    /\ pc["T0"] = "t0_wake_rel_pi"
    /\ ReleaseRaw("T0", PiLockOf(wakeTarget["T0"]), "t0_done")
    /\ wakeTarget' = [wakeTarget EXCEPT !["T0"] = NONE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T0"] = FALSE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, effPrio,
                   taskState, irqDisabled, t2BoostOwner, piTop>>

--------------------------------------------------------------------------------
\* T1 (CPU1): BPF caller running inside OuterLock
\*     (e.g., sched_waking holding pi_T2, hrtimer_start holding hrtimer_lock,
\*      or bpf_arena holding arena_lock).

\* With OuterHoldsRq, T1 first takes its own CPU's rq lock: hrtick_start() and
\* start_dl_timer() call hrtimer_start() under it (P3.2.1).
T1_EnterRq ==
    /\ OuterHoldsRq
    /\ pc["T1"] = "idle"
    /\ (RequireContendedT1 => (rtWaiters # {} /\ rtOwner = NONE))
    /\ TryAcquireRaw("T1", RqOf("T1"), "t1_enter_outer")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T1"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T1"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

T1_EnterOuterUnderRq ==
    /\ pc["T1"] = "t1_enter_outer"
    /\ TryAcquireRaw("T1", OuterLock, "t1_check_guard")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_EnterOuter ==
    /\ ~OuterHoldsRq
    /\ pc["T1"] = "idle"
    /\ (RequireContendedT1 => (rtWaiters # {} /\ rtOwner = NONE))
    /\ TryAcquireRaw("T1", OuterLock, "t1_check_guard")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T1"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T1"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

T1_CheckGuard ==
    /\ pc["T1"] = "t1_check_guard"
    /\ IF GuardAllows THEN
           pc' = [pc EXCEPT !["T1"] = "t1_trylock"]
       ELSE
           pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, hasWaitersBit, rtWaiters,
                   wokenWaiter, wakeTarget, effPrio, taskState, irqDisabled,
                   preemptDisabled, t2BoostOwner, piTop>>

\* Fast path of rt_spin_trylock(): cmpxchg(NULL -> T1) succeeds iff rtOwner=NONE /\ ~hasWaitersBit
T1_TrylockFast ==
    /\ ~RequireContendedT1
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner = NONE
    /\ ~hasWaitersBit
    /\ rtOwner' = "T1"
    /\ pc' = [pc EXCEPT !["T1"] = "t1_in_alloc"]
    /\ UNCHANGED <<rawOwner, waitRaw, hasWaitersBit, rtWaiters, wokenWaiter,
                   wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* In steal-isolation configs (RequireContendedT1), if contention cleared before trylock, bail cleanly
T1_TrylockBailUncontended ==
    /\ RequireContendedT1
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner = NONE
    /\ ~hasWaitersBit
    /\ pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, hasWaitersBit, rtWaiters,
                   wokenWaiter, wakeTarget, effPrio, taskState, irqDisabled,
                   preemptDisabled, t2BoostOwner, piTop>>

\* Slow path of rt_spin_trylock() (rtmutex.c:1397): if rtOwner # NONE, fail WITHOUT wait_lock
T1_TrylockFailOwned ==
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner # NONE
    /\ pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, hasWaitersBit, rtWaiters,
                   wokenWaiter, wakeTarget, effPrio, taskState, irqDisabled,
                   preemptDisabled, t2BoostOwner, piTop>>

\* Slow path of rt_spin_trylock() (rtmutex.c:1404): rtOwner = NONE /\ hasWaitersBit!
\* Takes wait_lock and calls __rt_mutex_slowtrylock() -> try_to_take_rt_mutex() + fixup.
T1_TrylockSlowEnter ==
    /\ EnableSlowTrylock
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner = NONE
    /\ hasWaitersBit
    /\ TryAcquireRaw("T1", "wait_lock", "t1_trylock_slow_check")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* try_to_take_rt_mutex(lock, T1, NULL) (rtmutex.c:1118-1184):
\*   1. mark_rt_mutex_waiters() sets hasWaitersBit = TRUE.
\*   2. If rtOwner # NONE -> fail, fixup_rt_mutex_waiters(), drop wait_lock.
\*   3. If rtWaiters = {} -> goto takeit (no pi_lock needed, rtmutex.c:1174),
\*      set rtOwner = T1, fixup clears hasWaitersBit, drop wait_lock.
\*   4. If rtWaiters # {} and CanSteal(T1, topW) -> acquire T1->pi_lock (:1184).
\*   5. If rtWaiters # {} and ~CanSteal(T1, topW) -> fail, fixup, drop wait_lock.
T1_TrylockSlowTakeNoWaiters ==
    /\ pc["T1"] = "t1_trylock_slow_check"
    /\ rtOwner = NONE
    /\ rtWaiters = {}
    /\ rtOwner' = "T1"
    /\ hasWaitersBit' = FALSE  \* fixup_rt_mutex_waiters(lock, true) clears bit
    /\ ReleaseRaw("T1", "wait_lock", "t1_in_alloc")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, wakeTarget, effPrio, taskState,
                   irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_TrylockSlowStealAcquirePi ==
    /\ pc["T1"] = "t1_trylock_slow_check"
    /\ rtOwner = NONE
    /\ rtWaiters # {}
    /\ \E topW \in rtWaiters : CanSteal("T1", topW)
    /\ hasWaitersBit' = TRUE
    /\ TryAcquireRaw("T1", "pi_T1", "t1_trylock_slow_steal_rel_pi")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, wakeTarget, effPrio,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_TrylockSlowStealRelPi ==
    /\ pc["T1"] = "t1_trylock_slow_steal_rel_pi"
    /\ rtOwner' = "T1"
    /\ hasWaitersBit' = (rtWaiters # {})
    /\ ReleaseRaw("T1", "pi_T1", "t1_trylock_slow_steal_drop_wait")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, wakeTarget, effPrio, taskState,
                   irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_TrylockSlowStealDropWait ==
    /\ pc["T1"] = "t1_trylock_slow_steal_drop_wait"
    /\ hasWaitersBit' = (rtWaiters # {}) \* fixup_rt_mutex_waiters
    /\ ReleaseRaw("T1", "wait_lock", "t1_in_alloc")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, wakeTarget, effPrio,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_TrylockSlowFail ==
    /\ pc["T1"] = "t1_trylock_slow_check"
    /\ \/ rtOwner # NONE
       \/ (rtWaiters # {} /\ \A topW \in rtWaiters : ~CanSteal("T1", topW))
    /\ hasWaitersBit' = (rtWaiters # {}) \* fixup_rt_mutex_waiters(lock, true)
    /\ ReleaseRaw("T1", "wait_lock", "t1_release_outer")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, wakeTarget, effPrio,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* Fast path of rt_spin_unlock(): ~hasWaitersBit
T1_UnlockFast ==
    /\ pc["T1"] = "t1_in_alloc"
    /\ rtOwner = "T1"
    /\ ~hasWaitersBit
    /\ rtOwner' = NONE
    /\ pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, hasWaitersBit, rtWaiters, wokenWaiter,
                   wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* Slow path of rt_spin_unlock(): hasWaitersBit -> rt_mutex_slowunlock() takes wait_lock
T1_UnlockSlowLockWait ==
    /\ pc["T1"] = "t1_in_alloc"
    /\ rtOwner = "T1"
    /\ hasWaitersBit
    /\ TryAcquireRaw("T1", "wait_lock", "t1_unlock_check")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* unlock_rt_mutex_safe() when hasWaitersBit was transiently set with rtWaiters = {}
T1_UnlockSafeNoWaiters ==
    /\ pc["T1"] = "t1_unlock_check"
    /\ rtWaiters = {}
    /\ rtOwner' = NONE
    /\ hasWaitersBit' = FALSE
    /\ ReleaseRaw("T1", "wait_lock", "t1_release_outer")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, wakeTarget, effPrio, taskState,
                   irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* mark_wakeup_next_waiter() (rtmutex.c:1331): acquires current->pi_lock (pi_T1)
T1_UnlockMarkAcquirePi ==
    /\ pc["T1"] = "t1_unlock_check"
    /\ rtWaiters # {}
    /\ TryAcquireRaw("T1", "pi_T1", "t1_unlock_mark_rel_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* rt_mutex_adjust_prio(lock, current) (rtmutex.c:1343) -> rt_mutex_setprio(T1, NULL)
\* takes T1's rq lock if a boost had set pi_top_task (P3.2.1).
T1_UnlockDeboostAcquireRq ==
    /\ pc["T1"] = "t1_unlock_mark_rel_pi"
    /\ SetprioTakesRq("T1", NONE)
    /\ TryAcquireRaw("T1", RqOf("T1"), "t1_unlock_deboost_rel_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_UnlockDeboostRelRq ==
    /\ pc["T1"] = "t1_unlock_deboost_rel_rq"
    /\ effPrio' = [effPrio EXCEPT !["T1"] = BasePrio("T1")]
    /\ piTop' = [piTop EXCEPT !["T1"] = NONE]
    /\ ReleaseRaw("T1", RqOf("T1"), "t1_unlock_deboosted")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner>>

T1_UnlockMarkRelPi ==
    /\ \/ /\ pc["T1"] = "t1_unlock_mark_rel_pi"
          /\ ~SetprioTakesRq("T1", NONE)
       \/ pc["T1"] = "t1_unlock_deboosted"
    /\ \E w \in rtWaiters :
        /\ rtOwner' = NONE
        /\ hasWaitersBit' = TRUE
        /\ wokenWaiter' = w
        /\ wakeTarget' = [wakeTarget EXCEPT !["T1"] = w]
        /\ effPrio' = [effPrio EXCEPT !["T1"] = BasePrio("T1")]
        /\ ReleaseRaw("T1", "pi_T1", "t1_unlock_drop_wait")
    /\ UNCHANGED <<rtWaiters, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_UnlockDropWait ==
    /\ pc["T1"] = "t1_unlock_drop_wait"
    /\ ReleaseRaw("T1", "wait_lock", "t1_wake_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* rt_mutex_wake_up_q() -> try_to_wake_up(wakeTarget["T1"]) -> raw_spin_lock(&w->pi_lock)
T1_WakeAcquirePi ==
    /\ pc["T1"] = "t1_wake_pi"
    /\ wakeTarget["T1"] # NONE
    /\ TryAcquireRaw("T1", PiLockOf(wakeTarget["T1"]), "t1_wake_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_WakeAcquireRq ==
    /\ pc["T1"] = "t1_wake_rq"
    /\ TryAcquireRaw("T1", RqOf(wakeTarget["T1"]), "t1_wake_post_rq")
    /\ taskState' = [taskState EXCEPT ![wakeTarget["T1"]] = "RUNNING"]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* Under rq_lock, CFS/RT/DL bandwidth activation may call hrtimer_start() (core.c:601)
T1_WakeAcquireHrtimer ==
    /\ EnableHrtimerWake
    /\ pc["T1"] = "t1_wake_post_rq"
    /\ TryAcquireRaw("T1", "hrtimer_lock", "t1_wake_rel_hrtimer")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_WakeSkipHrtimer ==
    /\ pc["T1"] = "t1_wake_post_rq"
    /\ pc' = [pc EXCEPT !["T1"] = "t1_wake_rel_rq"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, hasWaitersBit, rtWaiters,
                   wokenWaiter, wakeTarget, effPrio, taskState, irqDisabled,
                   preemptDisabled, t2BoostOwner, piTop>>

T1_WakeRelHrtimer ==
    /\ pc["T1"] = "t1_wake_rel_hrtimer"
    /\ ReleaseRaw("T1", "hrtimer_lock", "t1_wake_rel_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_WakeRelRq ==
    /\ pc["T1"] = "t1_wake_rel_rq"
    /\ ReleaseRaw("T1", RqOf(wakeTarget["T1"]), "t1_wake_rel_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_WakeRelPi ==
    /\ pc["T1"] = "t1_wake_rel_pi"
    /\ ReleaseRaw("T1", PiLockOf(wakeTarget["T1"]), "t1_release_outer")
    /\ wakeTarget' = [wakeTarget EXCEPT !["T1"] = NONE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, effPrio,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T1_ReleaseOuter ==
    /\ pc["T1"] = "t1_release_outer"
    /\ irqDisabled' = [irqDisabled EXCEPT !["T1"] = OuterHoldsRq]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T1"] = OuterHoldsRq]
    /\ ReleaseRaw("T1", OuterLock, IF OuterHoldsRq THEN "t1_release_rq" ELSE "idle")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

T1_ReleaseRq ==
    /\ pc["T1"] = "t1_release_rq"
    /\ irqDisabled' = [irqDisabled EXCEPT !["T1"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T1"] = FALSE]
    /\ ReleaseRaw("T1", RqOf("T1"), "idle")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

--------------------------------------------------------------------------------
\* T2 (CPU2): Normal/RT task using spin_lock(&n->list_lock) -> rtlock_slowlock().

T2_LockFast ==
    /\ pc["T2"] = "idle"
    /\ rtOwner = NONE
    /\ ~hasWaitersBit
    /\ rtOwner' = "T2"
    /\ pc' = [pc EXCEPT !["T2"] = "t2_hold_rt"]
    /\ UNCHANGED <<rawOwner, waitRaw, hasWaitersBit, rtWaiters, wokenWaiter,
                   wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* Contended acquire: rtlock_slowlock() acquires wait_lock, calls try_to_take_rt_mutex()
\* which sets hasWaitersBit = TRUE (mark_rt_mutex_waiters, rtmutex.c:1118) before checking owner.
T2_SlowLockAcquireWait ==
    /\ pc["T2"] = "idle"
    /\ (rtOwner # NONE \/ hasWaitersBit)
    /\ TryAcquireRaw("T2", "wait_lock", "t2_slow_try_first")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

\* First try_to_take_rt_mutex(lock, T2, NULL) in rtlock_slowlock_locked (:1866):
\* marks hasWaitersBit = TRUE; if rtOwner = NONE, T2 takes it directly!
T2_SlowLockFirstTake ==
    /\ pc["T2"] = "t2_slow_try_first"
    /\ rtOwner = NONE
    /\ rtOwner' = "T2"
    /\ hasWaitersBit' = (rtWaiters # {})
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = FALSE]
    /\ ReleaseRaw("T2", "wait_lock", "t2_hold_rt")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, wakeTarget, effPrio, taskState, t2BoostOwner, piTop>>

\* Otherwise, hasWaitersBit is set and T2 enters task_blocks_on_rt_mutex() (:1242):
\* acquires task->pi_lock (pi_T2), sets TASK_RTLOCK_WAIT.
T2_SlowLockAcquireTaskPi ==
    /\ pc["T2"] = "t2_slow_try_first"
    /\ rtOwner # NONE
    /\ hasWaitersBit' = TRUE
    /\ taskState' = [taskState EXCEPT !["T2"] = "RTLOCK_WAIT"]
    /\ TryAcquireRaw("T2", "pi_T2", "t2_slow_enqueue")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, wakeTarget, effPrio,
                   irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T2_SlowLockRelTaskPi ==
    /\ pc["T2"] = "t2_slow_enqueue"
    /\ rtWaiters' = rtWaiters \cup {"T2"}
    /\ t2BoostOwner' = rtOwner
    /\ ReleaseRaw("T2", "pi_T2", IF rtOwner # NONE THEN "t2_slow_acquire_owner_pi" ELSE "t2_slow_rel_wait")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, wokenWaiter, wakeTarget, effPrio,
                   taskState, irqDisabled, preemptDisabled, piTop>>

\* task_blocks_on_rt_mutex() (rtmutex.c:1276): acquires owner->pi_lock to boost owner
T2_SlowLockAcquireOwnerPi ==
    /\ pc["T2"] = "t2_slow_acquire_owner_pi"
    /\ t2BoostOwner # NONE
    /\ TryAcquireRaw("T2", PiLockOf(t2BoostOwner), "t2_slow_boost_rel_owner_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

\* rt_mutex_adjust_prio(lock, owner) (rtmutex.c:1281) -> rt_mutex_setprio(owner, T2)
\* takes the owner's rq lock (core.c:7821) with wait_lock and owner->pi_lock held (P3.2.1).
T2_SlowLockBoostAcquireRq ==
    /\ pc["T2"] = "t2_slow_boost_rel_owner_pi"
    /\ SetprioTakesRq(t2BoostOwner, "T2")
    /\ TryAcquireRaw("T2", RqOf(t2BoostOwner), "t2_slow_boost_rel_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T2_SlowLockBoostRelRq ==
    /\ pc["T2"] = "t2_slow_boost_rel_rq"
    /\ effPrio' = [effPrio EXCEPT ![t2BoostOwner] = Min(@, effPrio["T2"])]
    /\ piTop' = [piTop EXCEPT ![t2BoostOwner] = "T2"]
    /\ ReleaseRaw("T2", RqOf(t2BoostOwner), "t2_slow_boost_done")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   taskState, irqDisabled, preemptDisabled, t2BoostOwner>>

T2_SlowLockBoostRelOwnerPi ==
    /\ \/ /\ pc["T2"] = "t2_slow_boost_rel_owner_pi"
          /\ ~SetprioTakesRq(t2BoostOwner, "T2")
       \/ pc["T2"] = "t2_slow_boost_done"
    /\ ReleaseRaw("T2", PiLockOf(t2BoostOwner), "t2_slow_rel_wait")
    /\ t2BoostOwner' = NONE
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, piTop>>

T2_SlowLockRelWait ==
    /\ pc["T2"] = "t2_slow_rel_wait"
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = FALSE]
    /\ ReleaseRaw("T2", "wait_lock", "t2_blocked")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

\* Once woken (taskState["T2"] = "RUNNING"), schedule_rtlock() returns and T2 re-acquires wait_lock
T2_WokenAcquireWait ==
    /\ pc["T2"] = "t2_blocked"
    /\ taskState["T2"] = "RUNNING"
    /\ TryAcquireRaw("T2", "wait_lock", "t2_woken_try")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

\* try_to_take_rt_mutex(lock, T2, &waiter) (:1184): if rtOwner = NONE, acquire pi_T2
T2_WokenAcquirePi ==
    /\ pc["T2"] = "t2_woken_try"
    /\ rtOwner = NONE
    /\ TryAcquireRaw("T2", "pi_T2", "t2_woken_rel_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T2_WokenRelPi ==
    /\ pc["T2"] = "t2_woken_rel_pi"
    /\ rtOwner' = "T2"
    /\ rtWaiters' = rtWaiters \ {"T2"}
    /\ wokenWaiter' = NONE
    /\ ReleaseRaw("T2", "pi_T2", "t2_woken_fixup_drop_wait")
    /\ UNCHANGED <<hasWaitersBit, wakeTarget, effPrio, taskState, irqDisabled,
                   preemptDisabled, t2BoostOwner, piTop>>

\* fixup_rt_mutex_waiters(lock, true) (:1903) clears hasWaitersBit when rtWaiters = {}
T2_WokenFixupDropWait ==
    /\ pc["T2"] = "t2_woken_fixup_drop_wait"
    /\ hasWaitersBit' = (rtWaiters # {})
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = FALSE]
    /\ ReleaseRaw("T2", "wait_lock", "t2_hold_rt")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, wakeTarget, effPrio,
                   taskState, t2BoostOwner, piTop>>

\* T1 stole the lock while T2 was waking up: T2 stays queued in rtWaiters and sleeps again
T2_WokenStolen ==
    /\ pc["T2"] = "t2_woken_try"
    /\ rtOwner # NONE
    /\ wokenWaiter' = NONE
    /\ taskState' = [taskState EXCEPT !["T2"] = "RTLOCK_WAIT"]
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = FALSE]
    /\ ReleaseRaw("T2", "wait_lock", "t2_blocked")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wakeTarget, effPrio, t2BoostOwner, piTop>>

T2_UnlockFast ==
    /\ pc["T2"] = "t2_hold_rt"
    /\ rtOwner = "T2"
    /\ ~hasWaitersBit
    /\ rtOwner' = NONE
    /\ pc' = [pc EXCEPT !["T2"] = "idle"]
    /\ UNCHANGED <<rawOwner, waitRaw, hasWaitersBit, rtWaiters, wokenWaiter,
                   wakeTarget, effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T2_UnlockSlowLockWait ==
    /\ pc["T2"] = "t2_hold_rt"
    /\ rtOwner = "T2"
    /\ hasWaitersBit
    /\ TryAcquireRaw("T2", "wait_lock", "t2_unlock_safe")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

\* T2 is the only potential waiter in this model, so rtWaiters = {} when T2 unlocks
T2_UnlockSafe ==
    /\ pc["T2"] = "t2_unlock_safe"
    /\ rtWaiters = {}
    /\ rtOwner' = NONE
    /\ hasWaitersBit' = FALSE
    /\ irqDisabled' = [irqDisabled EXCEPT !["T2"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T2"] = FALSE]
    /\ ReleaseRaw("T2", "wait_lock", "idle")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, wakeTarget, effPrio, taskState, t2BoostOwner, piTop>>

--------------------------------------------------------------------------------
\* T3 (CPU3): Ordinary scheduler wakeup/bandwidth path (kernel/sched/core.c:599-601)
\*     Acquires: pi_T2 -> T2's rq lock -> hrtimer_lock, releases in reverse order.

T3_AcquirePi ==
    /\ EnableT3
    /\ pc["T3"] = "idle"
    /\ TryAcquireRaw("T3", "pi_T2", "t3_rq")
    /\ irqDisabled' = [irqDisabled EXCEPT !["T3"] = TRUE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T3"] = TRUE]
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

T3_AcquireRq ==
    /\ pc["T3"] = "t3_rq"
    /\ TryAcquireRaw("T3", RqOf("T2"), "t3_hrtimer")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T3_AcquireHrtimer ==
    /\ pc["T3"] = "t3_hrtimer"
    /\ TryAcquireRaw("T3", "hrtimer_lock", "t3_rel_hrtimer")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T3_RelHrtimer ==
    /\ pc["T3"] = "t3_rel_hrtimer"
    /\ ReleaseRaw("T3", "hrtimer_lock", "t3_rel_rq")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T3_RelRq ==
    /\ pc["T3"] = "t3_rel_rq"
    /\ ReleaseRaw("T3", RqOf("T2"), "t3_rel_pi")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, irqDisabled, preemptDisabled, t2BoostOwner, piTop>>

T3_RelPi ==
    /\ pc["T3"] = "t3_rel_pi"
    /\ irqDisabled' = [irqDisabled EXCEPT !["T3"] = FALSE]
    /\ preemptDisabled' = [preemptDisabled EXCEPT !["T3"] = FALSE]
    /\ ReleaseRaw("T3", "pi_T2", "idle")
    /\ UNCHANGED <<rtOwner, hasWaitersBit, rtWaiters, wokenWaiter, wakeTarget,
                   effPrio, taskState, t2BoostOwner, piTop>>

--------------------------------------------------------------------------------
Next ==
    \/ T0_LockFast
    \/ T0_UnlockFast
    \/ T0_UnlockSlowLockWait
    \/ T0_UnlockSafeNoWaiters
    \/ T0_UnlockMarkAcquirePi
    \/ T0_UnlockDeboostAcquireRq
    \/ T0_UnlockDeboostRelRq
    \/ T0_UnlockMarkRelPi
    \/ T0_UnlockDropWait
    \/ T0_WakeAcquirePi
    \/ T0_WakeAcquireRq
    \/ T0_WakeRelRq
    \/ T0_WakeRelPi
    \/ T1_EnterRq
    \/ T1_EnterOuterUnderRq
    \/ T1_EnterOuter
    \/ T1_CheckGuard
    \/ T1_TrylockFast
    \/ T1_TrylockBailUncontended
    \/ T1_TrylockFailOwned
    \/ T1_TrylockSlowEnter
    \/ T1_TrylockSlowTakeNoWaiters
    \/ T1_TrylockSlowStealAcquirePi
    \/ T1_TrylockSlowStealRelPi
    \/ T1_TrylockSlowStealDropWait
    \/ T1_TrylockSlowFail
    \/ T1_UnlockFast
    \/ T1_UnlockSlowLockWait
    \/ T1_UnlockSafeNoWaiters
    \/ T1_UnlockMarkAcquirePi
    \/ T1_UnlockDeboostAcquireRq
    \/ T1_UnlockDeboostRelRq
    \/ T1_UnlockMarkRelPi
    \/ T1_UnlockDropWait
    \/ T1_WakeAcquirePi
    \/ T1_WakeAcquireRq
    \/ T1_WakeAcquireHrtimer
    \/ T1_WakeSkipHrtimer
    \/ T1_WakeRelHrtimer
    \/ T1_WakeRelRq
    \/ T1_WakeRelPi
    \/ T1_ReleaseOuter
    \/ T1_ReleaseRq
    \/ T2_LockFast
    \/ T2_SlowLockAcquireWait
    \/ T2_SlowLockFirstTake
    \/ T2_SlowLockAcquireTaskPi
    \/ T2_SlowLockRelTaskPi
    \/ T2_SlowLockAcquireOwnerPi
    \/ T2_SlowLockBoostAcquireRq
    \/ T2_SlowLockBoostRelRq
    \/ T2_SlowLockBoostRelOwnerPi
    \/ T2_SlowLockRelWait
    \/ T2_WokenAcquireWait
    \/ T2_WokenAcquirePi
    \/ T2_WokenRelPi
    \/ T2_WokenFixupDropWait
    \/ T2_WokenStolen
    \/ T2_UnlockFast
    \/ T2_UnlockSlowLockWait
    \/ T2_UnlockSafe
    \/ T3_AcquirePi
    \/ T3_AcquireRq
    \/ T3_AcquireHrtimer
    \/ T3_RelHrtimer
    \/ T3_RelRq
    \/ T3_RelPi

Spec == Init /\ [][Next]_vars

\* Fairness spec for progress verification (P1.5):
\* One per-thread SF_vars/WF_vars constraint (models FIFO qspinlock fairness
\* while keeping TLC's temporal tableau compact).
T0_ActiveStep ==
    \/ T0_UnlockFast \/ T0_UnlockSlowLockWait \/ T0_UnlockSafeNoWaiters
    \/ T0_UnlockMarkAcquirePi \/ T0_UnlockDeboostAcquireRq \/ T0_UnlockDeboostRelRq
    \/ T0_UnlockMarkRelPi \/ T0_UnlockDropWait
    \/ T0_WakeAcquirePi \/ T0_WakeAcquireRq \/ T0_WakeRelRq \/ T0_WakeRelPi

T1_ActiveStep ==
    \/ T1_EnterOuterUnderRq \/ T1_CheckGuard \/ T1_TrylockFast \/ T1_TrylockBailUncontended \/ T1_TrylockFailOwned
    \/ T1_TrylockSlowEnter \/ T1_TrylockSlowTakeNoWaiters
    \/ T1_TrylockSlowStealAcquirePi \/ T1_TrylockSlowStealRelPi
    \/ T1_TrylockSlowStealDropWait \/ T1_TrylockSlowFail
    \/ T1_UnlockFast \/ T1_UnlockSlowLockWait \/ T1_UnlockSafeNoWaiters
    \/ T1_UnlockMarkAcquirePi \/ T1_UnlockDeboostAcquireRq \/ T1_UnlockDeboostRelRq
    \/ T1_UnlockMarkRelPi \/ T1_UnlockDropWait
    \/ T1_WakeAcquirePi \/ T1_WakeAcquireRq \/ T1_WakeSkipHrtimer
    \/ T1_WakeRelHrtimer \/ T1_WakeRelRq \/ T1_WakeRelPi \/ T1_ReleaseOuter
    \/ T1_ReleaseRq

T2_ActiveStep ==
    \/ T2_SlowLockFirstTake \/ T2_SlowLockAcquireTaskPi \/ T2_SlowLockRelTaskPi
    \/ T2_SlowLockAcquireOwnerPi \/ T2_SlowLockBoostAcquireRq \/ T2_SlowLockBoostRelRq
    \/ T2_SlowLockBoostRelOwnerPi \/ T2_SlowLockRelWait
    \/ T2_WokenAcquireWait \/ T2_WokenAcquirePi \/ T2_WokenRelPi
    \/ T2_WokenFixupDropWait \/ T2_WokenStolen
    \/ T2_UnlockFast \/ T2_UnlockSlowLockWait \/ T2_UnlockSafe

T3_ActiveStep ==
    \/ T3_AcquireRq \/ T3_AcquireHrtimer \/ T3_RelHrtimer \/ T3_RelRq \/ T3_RelPi

SpecFair ==
    /\ Spec
    /\ SF_vars(T0_ActiveStep)
    /\ SF_vars(T1_ActiveStep)
    /\ SF_vars(T2_ActiveStep)
    /\ SF_vars(T3_ActiveStep)

--------------------------------------------------------------------------------
\* Safety Invariants (P1.5)

WaitsOn(a, b) ==
    /\ waitRaw[a] # NONE
    /\ rawOwner[waitRaw[a]] = b

NoSelfDeadlock ==
    \A t \in Threads : ~WaitsOn(t, t)

NoTwoCycleDeadlock ==
    \A a, b \in Threads : ~(WaitsOn(a, b) /\ WaitsOn(b, a))

NoThreeCycleDeadlock ==
    \A a, b, c \in Threads : ~(WaitsOn(a, b) /\ WaitsOn(b, c) /\ WaitsOn(c, a))

NoFourCycleDeadlock ==
    \A a, b, c, d \in Threads :
        ~(WaitsOn(a, b) /\ WaitsOn(b, c) /\ WaitsOn(c, d) /\ WaitsOn(d, a))

NoRawLockDeadlock ==
    /\ NoSelfDeadlock
    /\ NoTwoCycleDeadlock
    /\ NoThreeCycleDeadlock
    /\ NoFourCycleDeadlock

InRtCriticalSection(t) ==
    \/ (t = "T0" /\ pc["T0"] = "t0_hold_rt")
    \/ (t = "T1" /\ pc["T1"] = "t1_in_alloc")
    \/ (t = "T2" /\ pc["T2"] = "t2_hold_rt")

MutualExclusion ==
    /\ \A a, b \in Threads :
        (InRtCriticalSection(a) /\ InRtCriticalSection(b)) => (a = b)
    /\ \A t \in Threads :
        InRtCriticalSection(t) => rtOwner = t

HasWaitersConsistency ==
    (rtWaiters # {}) => hasWaitersBit

TaskStateConsistency ==
    (taskState["T2"] = "RTLOCK_WAIT") =>
        pc["T2"] \in {"t2_slow_try_first", "t2_slow_enqueue",
                      "t2_slow_acquire_owner_pi", "t2_slow_boost_rel_owner_pi",
                      "t2_slow_boost_rel_rq", "t2_slow_boost_done",
                      "t2_slow_rel_wait", "t2_blocked"}

NoAbandonedWaiter ==
    (rtWaiters # {} /\ rtOwner = NONE /\ rawOwner["wait_lock"] = NONE) =>
        (wokenWaiter \in rtWaiters)

Safety ==
    /\ NoRawLockDeadlock
    /\ MutualExclusion
    /\ HasWaitersConsistency
    /\ TaskStateConsistency
    /\ NoAbandonedWaiter

\* Probe: expected to fail where T1 does allocate, so that a pass of the same
\* switches is not one where the guard or the bounds keep T1 out.
ProbeT1NeverAllocates == pc["T1"] # "t1_in_alloc"

\* Liveness / Progress Properties (checked under SpecFair on passing configs)
T1Progress == (pc["T1"] # "idle") ~> (pc["T1"] = "idle")
T2Unblocks == (pc["T2"] = "t2_blocked") ~> (pc["T2"] # "t2_blocked")

================================================================================
