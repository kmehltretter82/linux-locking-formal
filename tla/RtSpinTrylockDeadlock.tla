------------------------- MODULE RtSpinTrylockDeadlock -------------------------
(*
 * Kernel-faithful TLA+ model of PREEMPT_RT rt_spin_trylock() / rt_spin_unlock()
 * interacting with the scheduler raw_spinlock_t hierarchy in Linux v7.4-rc5.
 *
 * Kernel references (Linux v7.4-rc5):
 *   - kernel/sched/core.c:597-602
 *       Lock order: p->pi_lock -> rq->lock -> hrtimer_cpu_base->lock
 *   - kernel/locking/spinlock_rt.c:78-130
 *       rt_spin_trylock() -> rt_mutex_cmpxchg_acquire() / rt_mutex_slowtrylock()
 *       rt_spin_unlock()  -> rt_mutex_cmpxchg_release() / rt_mutex_slowunlock()
 *   - kernel/locking/rtmutex.c:1370-1411
 *       rt_mutex_slowtrylock():
 *         - If rt_mutex_owner(lock) != NULL, fails immediately WITHOUT wait_lock.
 *         - If rt_mutex_owner(lock) == NULL (unowned with HAS_WAITERS set, e.g.
 *           after mark_wakeup_next_waiter() cleared owner before top waiter ran),
 *           spins on raw_spin_lock_irqsave(&lock->wait_lock) and can STEAL the
 *           lock via try_to_take_rt_mutex() while waiters remain queued!
 *   - kernel/locking/rtmutex.c:1430-1483
 *       rt_mutex_slowunlock():
 *         - Takes wait_lock, calls mark_wakeup_next_waiter() (sets owner=NULL,
 *           keeps waiter queued until it runs and takes the lock), drops
 *           wait_lock, then calls rt_mutex_wake_up_q() -> try_to_wake_up(w).
 *   - mm/internal.h:1669-1694
 *       can_spin_trylock()
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    OuterLock,          \* Raw lock held by BPF caller T1: "pi_T2" | "hrtimer_lock" | "arena_lock"
    GuardMode,          \* "v74rc5_hardirq_nmi" | "option_c_pi_rq" | "no_rtmutex_under_raw"
    EnableHrtimerWake,  \* TRUE if try_to_wake_up() during rt_spin_unlock may call hrtimer_start()
    EnableT3,           \* TRUE to enable CPU3 scheduler path (pi_T2 -> rq_lock -> hrtimer_lock)
    EnableSlowTrylock   \* TRUE to model rt_mutex_slowtrylock() stealing when rtOwner=NONE /\ rtWaiters#{}

Threads  == {"T1", "T2", "T3"}
PiLocks  == {"pi_T1", "pi_T2", "pi_T3"}
RawLocks == {"wait_lock", "pi_T1", "pi_T2", "pi_T3", "rq_lock", "hrtimer_lock", "arena_lock"}
NONE     == "NONE"

PiLockOf(t) ==
    CASE t = "T1" -> "pi_T1"
      [] t = "T2" -> "pi_T2"
      [] t = "T3" -> "pi_T3"

VARIABLES
    rawOwner,     \* [RawLocks -> Threads \cup {NONE}]
    waitRaw,      \* [Threads -> RawLocks \cup {NONE}] (raw spinlock thread is spinning on)
    rtOwner,      \* Threads \cup {NONE}  (rt_mutex owner, e.g. SLUB n->list_lock)
    rtWaiters,    \* SUBSET Threads       (tasks queued in lock->waiters; HAS_WAITERS iff # {})
    wokenWaiter,  \* Threads \cup {NONE}  (waiter marked for wakeup, still in rtWaiters until it runs)
    t1WakeTarget, \* Threads \cup {NONE}  (waiter T1 must wake in rt_mutex_wake_up_q)
    pc            \* [Threads -> program counter string]

vars == <<rawOwner, waitRaw, rtOwner, rtWaiters, wokenWaiter, t1WakeTarget, pc>>

--------------------------------------------------------------------------------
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

GuardAllows(L) ==
    CASE GuardMode = "v74rc5_hardirq_nmi"  -> TRUE
      [] GuardMode = "option_c_pi_rq"      -> L \notin (PiLocks \cup {"rq_lock"})
      [] GuardMode = "no_rtmutex_under_raw" -> FALSE

--------------------------------------------------------------------------------
Init ==
    /\ rawOwner     = [L \in RawLocks |-> NONE]
    /\ waitRaw      = [t \in Threads  |-> NONE]
    /\ rtOwner      = NONE
    /\ rtWaiters    = {}
    /\ wokenWaiter  = NONE
    /\ t1WakeTarget = NONE
    /\ pc           = [t \in Threads  |-> "idle"]

--------------------------------------------------------------------------------
\* T1: BPF caller running inside OuterLock
\*     (e.g., try_to_wake_up(T2) holding pi_T2 -> sched_waking,
\*      or hrtimer_start() holding hrtimer_lock, or arena holding arena_lock).

T1_EnterOuter ==
    /\ pc["T1"] = "idle"
    /\ TryAcquireRaw("T1", OuterLock, "t1_check_guard")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T1_CheckGuard ==
    /\ pc["T1"] = "t1_check_guard"
    /\ IF GuardAllows(OuterLock) THEN
           pc' = [pc EXCEPT !["T1"] = "t1_trylock"]
       ELSE
           pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Fast path of rt_spin_trylock(): cmpxchg(NULL -> T1) succeeds iff no owner and no waiters
T1_TrylockFast ==
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner = NONE
    /\ rtWaiters = {}
    /\ rtOwner' = "T1"
    /\ pc' = [pc EXCEPT !["T1"] = "t1_in_alloc"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Slow path of rt_spin_trylock() (rtmutex.c:1397): if rtOwner # NONE, fail WITHOUT wait_lock
T1_TrylockFailOwned ==
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner # NONE
    /\ pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Slow path of rt_spin_trylock() (rtmutex.c:1404): rtOwner = NONE but HAS_WAITERS set!
\* Must spin on raw_spin_lock(&lock->wait_lock) and can steal the lock via try_to_take_rt_mutex().
T1_TrylockSlowEnter ==
    /\ EnableSlowTrylock
    /\ pc["T1"] = "t1_trylock"
    /\ rtOwner = NONE
    /\ rtWaiters # {}
    /\ TryAcquireRaw("T1", "wait_lock", "t1_trylock_slow_steal")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

\* __rt_mutex_slowtrylock() -> try_to_take_rt_mutex(lock, current, NULL):
\* steals lock even while rtWaiters # {} (leaving HAS_WAITERS set!).
T1_TrylockSlowSteal ==
    /\ pc["T1"] = "t1_trylock_slow_steal"
    /\ IF rtOwner = NONE THEN
           /\ rtOwner' = "T1"
           /\ ReleaseRaw("T1", "wait_lock", "t1_in_alloc")
       ELSE
           /\ rtOwner' = rtOwner
           /\ ReleaseRaw("T1", "wait_lock", "t1_release_outer")
    /\ UNCHANGED <<rtWaiters, wokenWaiter, t1WakeTarget>>

\* Fast path of rt_spin_unlock(): no waiters queued
T1_UnlockFast ==
    /\ pc["T1"] = "t1_in_alloc"
    /\ rtOwner = "T1"
    /\ rtWaiters = {}
    /\ rtOwner' = NONE
    /\ pc' = [pc EXCEPT !["T1"] = "t1_release_outer"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Slow path of rt_spin_unlock(): waiters exist -> rt_mutex_slowunlock() takes wait_lock
T1_UnlockSlowLockWait ==
    /\ pc["T1"] = "t1_in_alloc"
    /\ rtOwner = "T1"
    /\ rtWaiters # {}
    /\ TryAcquireRaw("T1", "wait_lock", "t1_unlock_mark_waiter")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

\* mark_wakeup_next_waiter() (rtmutex.c:1480-1481): clears owner, picks a waiter w,
\* drops wait_lock, then calls rt_mutex_wake_up_q(&wqh) -> try_to_wake_up(w).
T1_UnlockMarkAndDropWait ==
    /\ pc["T1"] = "t1_unlock_mark_waiter"
    /\ \E w \in rtWaiters :
        /\ rtOwner' = NONE
        /\ wokenWaiter' = w
        /\ t1WakeTarget' = w
        /\ ReleaseRaw("T1", "wait_lock", "t1_wake_pi")
    /\ UNCHANGED rtWaiters

\* rt_mutex_wake_up_q() -> try_to_wake_up(t1WakeTarget) -> raw_spin_lock(&w->pi_lock)
T1_WakeAcquirePi ==
    /\ pc["T1"] = "t1_wake_pi"
    /\ t1WakeTarget # NONE
    /\ TryAcquireRaw("T1", PiLockOf(t1WakeTarget), "t1_wake_rq")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T1_WakeAcquireRq ==
    /\ pc["T1"] = "t1_wake_rq"
    /\ TryAcquireRaw("T1", "rq_lock", "t1_wake_post_rq")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Under rq_lock, CFS/RT/DL bandwidth activation may call hrtimer_start() (core.c:601)
T1_WakeAcquireHrtimer ==
    /\ EnableHrtimerWake
    /\ pc["T1"] = "t1_wake_post_rq"
    /\ TryAcquireRaw("T1", "hrtimer_lock", "t1_wake_rel_hrtimer")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T1_WakeSkipHrtimer ==
    /\ pc["T1"] = "t1_wake_post_rq"
    /\ pc' = [pc EXCEPT !["T1"] = "t1_wake_rel_rq"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T1_WakeRelHrtimer ==
    /\ pc["T1"] = "t1_wake_rel_hrtimer"
    /\ ReleaseRaw("T1", "hrtimer_lock", "t1_wake_rel_rq")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T1_WakeRelRq ==
    /\ pc["T1"] = "t1_wake_rel_rq"
    /\ ReleaseRaw("T1", "rq_lock", "t1_wake_rel_pi")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T1_WakeRelPi ==
    /\ pc["T1"] = "t1_wake_rel_pi"
    /\ ReleaseRaw("T1", PiLockOf(t1WakeTarget), "t1_release_outer")
    /\ t1WakeTarget' = NONE
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter>>

T1_ReleaseOuter ==
    /\ pc["T1"] = "t1_release_outer"
    /\ ReleaseRaw("T1", OuterLock, "idle")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

--------------------------------------------------------------------------------
\* T2: Normal RT task on CPU2 using spin_lock(&n->list_lock) (e.g. pipe/slab churn).
\*     Can hold rtOwner, or block in rtWaiters (taking wait_lock -> pi_T2).

\* Fast acquire when uncontended
T2_LockFast ==
    /\ pc["T2"] = "idle"
    /\ rtOwner = NONE
    /\ rtWaiters = {}
    /\ rtOwner' = "T2"
    /\ pc' = [pc EXCEPT !["T2"] = "t2_hold_rt"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Contended acquire: rtlock_slowlock() acquires wait_lock, then pi_T2 (its own pi_lock)
T2_SlowLockAcquireWait ==
    /\ pc["T2"] = "idle"
    /\ rtOwner # NONE
    /\ TryAcquireRaw("T2", "wait_lock", "t2_slow_acquire_pi")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T2_SlowLockAcquirePi ==
    /\ pc["T2"] = "t2_slow_acquire_pi"
    /\ TryAcquireRaw("T2", "pi_T2", "t2_slow_enqueue")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T2_SlowLockRelPi ==
    /\ pc["T2"] = "t2_slow_enqueue"
    /\ rtWaiters' = rtWaiters \cup {"T2"}
    /\ ReleaseRaw("T2", "pi_T2", "t2_slow_rel_wait")
    /\ UNCHANGED <<rtOwner, wokenWaiter, t1WakeTarget>>

T2_SlowLockRelWait ==
    /\ pc["T2"] = "t2_slow_rel_wait"
    /\ ReleaseRaw("T2", "wait_lock", "t2_blocked")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Once woken (wokenWaiter = T2), T2 re-acquires wait_lock to dequeue itself and take rtOwner
T2_WokenAcquireWait ==
    /\ pc["T2"] = "t2_blocked"
    /\ wokenWaiter = "T2"
    /\ rtOwner = NONE
    /\ TryAcquireRaw("T2", "wait_lock", "t2_woken_dequeue")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T2_WokenDequeue ==
    /\ pc["T2"] = "t2_woken_dequeue"
    /\ IF rtOwner = NONE THEN
           /\ rtOwner' = "T2"
           /\ rtWaiters' = rtWaiters \ {"T2"}
           /\ wokenWaiter' = NONE
           /\ ReleaseRaw("T2", "wait_lock", "t2_hold_rt")
       ELSE
           \* T1 stole the lock while T2 was waking up! T2 stays blocked in rtWaiters.
           /\ rtOwner' = rtOwner
           /\ rtWaiters' = rtWaiters
           /\ wokenWaiter' = NONE
           /\ ReleaseRaw("T2", "wait_lock", "t2_blocked")
    /\ UNCHANGED t1WakeTarget

\* Normal unlock by T2 (if no waiters, fast release; if waiters, mark next waiter)
T2_UnlockFast ==
    /\ pc["T2"] = "t2_hold_rt"
    /\ rtOwner = "T2"
    /\ rtWaiters = {}
    /\ rtOwner' = NONE
    /\ pc' = [pc EXCEPT !["T2"] = "idle"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtWaiters, wokenWaiter, t1WakeTarget>>

\* Model the exact state where T2 is ALREADY blocked on rt_mutex and another
\* prior holder just released rtOwner to NONE (leaving rtOwner=NONE, rtWaiters={"T2"}),
\* creating the stealing window for rt_mutex_slowtrylock().
T2_PriorHolderReleased ==
    /\ pc["T2"] = "idle"
    /\ rtOwner = NONE
    /\ rtWaiters = {}
    /\ rtWaiters' = {"T2"}
    /\ wokenWaiter' = "T2"
    /\ pc' = [pc EXCEPT !["T2"] = "t2_blocked"]
    /\ UNCHANGED <<rawOwner, waitRaw, rtOwner, t1WakeTarget>>

--------------------------------------------------------------------------------
\* T3: Ordinary scheduler wakeup/bandwidth path on CPU3 (kernel/sched/core.c:599-601)
\*     Acquires: pi_T2 -> rq_lock -> hrtimer_lock, releases in reverse order.

T3_AcquirePi ==
    /\ EnableT3
    /\ pc["T3"] = "idle"
    /\ TryAcquireRaw("T3", "pi_T2", "t3_rq")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T3_AcquireRq ==
    /\ pc["T3"] = "t3_rq"
    /\ TryAcquireRaw("T3", "rq_lock", "t3_hrtimer")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T3_AcquireHrtimer ==
    /\ pc["T3"] = "t3_hrtimer"
    /\ TryAcquireRaw("T3", "hrtimer_lock", "t3_rel_hrtimer")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T3_RelHrtimer ==
    /\ pc["T3"] = "t3_rel_hrtimer"
    /\ ReleaseRaw("T3", "hrtimer_lock", "t3_rel_rq")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T3_RelRq ==
    /\ pc["T3"] = "t3_rel_rq"
    /\ ReleaseRaw("T3", "rq_lock", "t3_rel_pi")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

T3_RelPi ==
    /\ pc["T3"] = "t3_rel_pi"
    /\ ReleaseRaw("T3", "pi_T2", "idle")
    /\ UNCHANGED <<rtOwner, rtWaiters, wokenWaiter, t1WakeTarget>>

--------------------------------------------------------------------------------
Next ==
    \/ T1_EnterOuter
    \/ T1_CheckGuard
    \/ T1_TrylockFast
    \/ T1_TrylockFailOwned
    \/ T1_TrylockSlowEnter
    \/ T1_TrylockSlowSteal
    \/ T1_UnlockFast
    \/ T1_UnlockSlowLockWait
    \/ T1_UnlockMarkAndDropWait
    \/ T1_WakeAcquirePi
    \/ T1_WakeAcquireRq
    \/ T1_WakeAcquireHrtimer
    \/ T1_WakeSkipHrtimer
    \/ T1_WakeRelHrtimer
    \/ T1_WakeRelRq
    \/ T1_WakeRelPi
    \/ T1_ReleaseOuter
    \/ T2_LockFast
    \/ T2_SlowLockAcquireWait
    \/ T2_SlowLockAcquirePi
    \/ T2_SlowLockRelPi
    \/ T2_SlowLockRelWait
    \/ T2_WokenAcquireWait
    \/ T2_WokenDequeue
    \/ T2_UnlockFast
    \/ T2_PriorHolderReleased
    \/ T3_AcquirePi
    \/ T3_AcquireRq
    \/ T3_AcquireHrtimer
    \/ T3_RelHrtimer
    \/ T3_RelRq
    \/ T3_RelPi

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
WaitsOn(a, b) ==
    /\ waitRaw[a] # NONE
    /\ rawOwner[waitRaw[a]] = b

NoSelfDeadlock ==
    \A t \in Threads : ~WaitsOn(t, t)

NoTwoCycleDeadlock ==
    \A a, b \in Threads : ~(WaitsOn(a, b) /\ WaitsOn(b, a))

NoThreeCycleDeadlock ==
    \A a, b, c \in Threads : ~(WaitsOn(a, b) /\ WaitsOn(b, c) /\ WaitsOn(c, a))

NoRawLockDeadlock ==
    /\ NoSelfDeadlock
    /\ NoTwoCycleDeadlock
    /\ NoThreeCycleDeadlock

================================================================================
