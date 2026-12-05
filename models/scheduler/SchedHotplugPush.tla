------------------------------- MODULE SchedHotplugPush -------------------------------
(*
 * TLA+ model of the scheduler push stoppers __balance_push_cpu_stop() and
 * sched_non_preferred_cpu_push_stop() against concurrent lockless
 * migrate_disable()/migrate_enable(), load balancing, active balancing, and
 * CPU hot-unplug.
 *
 * Source points:
 *   - Linux v7.4-rc5 (fe6ff8d5d675)
 *   - peterz/queue.git sched/urgent at 22bdf9cf90ec ("sched: Plug hole in
 *     set_cpus_allowed_ptr()"), four commits on top of v7.4-rc5.
 *   - ModelFallback (Cfg9-19): tip sched/urgent at 6b4390894767 (core.c blob
 *     514c4b529024), which has the same push stoppers as 22bdf9cf90ec, and
 *     three changes on top of it, each tested in QEMU/KVM
 *     (runtime/sched-npc-repro/peterz-diff-20261204/):
 *       select_after_rqlock            Peter Zijlstra's diff of 2026-12-04,
 *         https://lore.kernel.org/all/20261204124434.GT2668804@noisy.programming.kicks-ass.net/
 *         copy: peter-1344.diff
 *       select_under_rqlock            select-in-checks.diff
 *       select_under_rqlock_skipclock  select-in-checks-skipclock.diff
 *     "tip core.c:N" below.
 *
 * Kernel source references (v7.4-rc5 unless noted):
 *   include/linux/sched.h:2444-2497  __migrate_enable()/__migrate_disable():
 *                                    lockless fast paths, no pi_lock, no rq lock
 *   kernel/sched/core.c:2545-2598    task_can_migrate_to_preferred(), is_cpu_allowed()
 *                                    (migration-disabled task: only cpu_online())
 *   kernel/sched/core.c:2620         move_queued_task()
 *   kernel/sched/core.c:3626         select_fallback_rq()
 *                                    22bdf9cf90ec: wrapper takes __task_rq_lock(p)
 *                                    around __select_fallback_rq()
 *   kernel/sched/core.c:5861-5872    sched_tick() -> sched_push_current_non_preferred_cpu()
 *   kernel/sched/core.c:8450-8475    __balance_push_cpu_stop()
 *   kernel/sched/core.c:8486         balance_push()
 *   kernel/sched/core.c:8749-8790    sched_cpu_deactivate(): !preferred, !active,
 *                                    balance_push_set(), synchronize_rcu()
 *   kernel/sched/core.c:8841         sched_cpu_wait_empty()
 *   kernel/sched/core.c:8884-8900    sched_cpu_dying(): WARN "Dying CPU not properly vacated!"
 *   kernel/sched/core.c:11351-11395  sched_non_preferred_cpu_push_stop()
 *                                    rc5: __migrate_task() rechecks is_cpu_allowed()
 *                                    under rq->lock; 22bdf9cf90ec: move_queued_task()
 *                                    directly, selection still before rq_lock()
 *   kernel/sched/fair.c:11133        can_migrate_task()
 *   kernel/sched/fair.c:13770        sched_balance_rq(): env->cpus = span & cpu_preferred_mask
 *   kernel/sched/fair.c:13972        active balance is not queued if busiest->curr is dequeued
 *   kernel/sched/fair.c:14087-14160  __active_load_balance_cpu_stop(): checks cpu_active()
 *                                    of both CPUs, never takes p->pi_lock
 *   kernel/sched/fair.c:14256-14316  sched_balance_domains(): rcu_read_lock() around the pass
 *   kernel/sched/fair.c:14896        sched_balance_newidle(): !cpu_preferred(this_cpu) -> no pull
 *   kernel/stop_machine.c:485-515    cpu_stopper_thread(): callbacks run non-preemptible,
 *                                    one at a time, in queue order
 *   kernel/cpu.c:1302-1316           takedown_cpu() -> stop_machine_cpuslocked(take_cpu_down)
 *   kernel/cpu.c:1415, 1622          _cpu_down()/_cpu_up() -> cpus_write_lock(); the only
 *                                    other writers are ACPI processor hot-add/eject
 *                                    (drivers/acpi/acpi_processor.c:236, 499)
 *   kernel/locking/percpu-rwsem.c:235 percpu_down_write() -> rcu_sync_enter()
 *   kernel/rcu/sync.c:105-142        rcu_sync_enter(): synchronize_rcu() if GP_IDLE; no
 *                                    wait in GP_EXIT/GP_REPLAY, i.e. while the grace
 *                                    period after the previous writer has not ended
 *   drivers/virt/steal_governor.c    preferred-mask changes run under cpus_read_lock()
 *
 * Actors:
 *   A  non-preferred CPU running sched_non_preferred_cpu_push_stop(p)
 *      ("npc" mode) or the CPU being unplugged running __balance_push_cpu_stop(p)
 *      ("balance" mode).
 *   B  busy CPU.  A queued active balance work on B (push_cpu = A) while A was
 *      still preferred.  B was already inside a non-preemptible periodic
 *      balance pass (softirq, !PREEMPT_RT) at that point, so the queued stop
 *      work cannot run before that pass returns.
 *   C  CPU being unplugged in "npc" mode.
 *   D  CPU whose balance pass computed env->cpus while A was still preferred
 *      and is still running when A's stopper starts.  It is the only way for
 *      the preempted task p to leave A while the stopper holds p->pi_lock:
 *      wakeups, affinity changes and migration_cpu_stop() all need pi_lock,
 *      and a new balance pass ignores non-preferred A (fair.c:13770, 14896).
 *
 * Write lock: the steal governor clears A's preferred bit under
 * cpus_read_lock(), after D's pass computed env->cpus and before the offline
 * of C takes cpus_write_lock().  If cpu_hotplug_lock's rcu_sync is idle,
 * cpus_write_lock() waits for a grace period, and B's and D's passes must
 * end first.  PrevHotplugRecent = TRUE models another hotplug operation that
 * ended shortly before, so rcu_sync is still in GP_EXIT and the write lock
 * does not wait.  The grace period G1 that rcu_sync_exit() started must then
 * still be running at cpus_write_lock(), and sched_cpu_deactivate(C)'s grace
 * period G2 can only start after G1 has ended.  G1WaitsPasses = TRUE models
 * G1 waiting for B's and D's passes (Cfg8): they began before G1, or before
 * their CPUs reported a quiescent state for G1.  G2 then starts after both
 * passes, after A's stopper took pi_lock, and waits for it.  The tree has
 * one grace period at a time.
 *
 * RCU: B's and D's passes run under rcu_read_lock() with preemption disabled
 * and started before sched_cpu_deactivate(C) began its synchronize_rcu(), so
 * that grace period cannot end before both passes return.  The push stopper
 * callback is non-preemptible.  synchronize_rcu() waits for it if it already
 * held p->pi_lock when the grace period began.  Otherwise the model takes
 * the case in which A has already reported its quiescent state for this
 * grace period.  RCU may also wait for such a later reader, which only
 * removes behaviours.
 *
 * Abstractions:
 *   - Each balance pass is one boolean.  A pass is allowed to end at the
 *     moment it pulls p, which is the least constraining choice for RCU.
 *   - Preemption of p while migration is disabled is not modelled.  It points
 *     p->cpus_ptr at the current CPU, and the following migrate_enable() then
 *     takes p->pi_lock (___migrate_enable()), so it cannot complete while the
 *     stopper holds pi_lock.
 *   - The order in which select_fallback_rq() walks CPUs is not modelled: any
 *     allowed CPU may be chosen.  In the kernel, C is only chosen if it is the
 *     first online CPU in A's node that p->cpus_mask allows.
 *   - No grace period other than G1 and G2 is modelled.  In the kernel, a
 *     grace period that starts after D's pass began waits for that pass, so
 *     G2 is delayed past it.  The counterexample therefore needs G1 to last
 *     until B's synchronize_rcu() has asked for G2 (or no other grace period
 *     to be requested in between).
 *   - Time is not modelled.  The counterexample needs A's stopper to stall
 *     between select_fallback_rq() and rq_lock() for the rest of C's
 *     synchronize_rcu() and the teardown up to stop_machine(), and B's and
 *     D's passes to stall for about a tick.  In practice that means vCPU
 *     preemption by the host.
 *
 * Configurations:
 *   1. Cfg1_NormalHotplugSafe: no migrate_disable() (PASS).
 *   2. Cfg2_NpcPush_MigrateDisableABA: selection before rq_lock(), direct
 *      move_queued_task() as in 22bdf9cf90ec.  p is moved onto C after
 *      stop_machine() was queued there and is still on C in sched_cpu_dying()
 *      (VIOLATION: NoStrandedTaskOnDyingCpu).
 *   3. Cfg3_NpcPush_UnderRqLockSafe: __select_fallback_rq() under rq_lock()
 *      after the task_rq/queued/!migration_disabled checks (PASS).
 *   4. Cfg4_NpcPush_MigrateTaskRecheckSafe: v7.4-rc5 __migrate_task()
 *      is_cpu_allowed() recheck under rq->lock (PASS).
 *   5. Cfg5_BalancePush_DirectMoveSafe: __balance_push_cpu_stop() as in
 *      22bdf9cf90ec.  Only one CPU is unplugged at a time and active balance
 *      towards the inactive CPU is refused (PASS).
 *   6. Cfg6_UnboundKthread_NpcABA: as Cfg2 for an unbound FAIR kthread
 *      (VIOLATION: NoStrandedTaskOnDyingCpu).
 *   7. Cfg7_NpcPush_NoPrecedingHotplugSafe: as Cfg2, but no hotplug
 *      operation ended shortly before, so cpus_write_lock() waits for a
 *      grace period (PASS).
 *   8. Cfg8_NpcPush_PrevGpWaitsForPassesSafe: as Cfg2, but G1 waits for the
 *      passes (PASS).
 * Cfg1-6 set PrevHotplugRecent = TRUE and G1WaitsPasses = FALSE.
 *
 * ModelFallback = TRUE adds three things.  When p has no allowed CPU,
 * __select_fallback_rq() runs the cpuset fallback, which changes p on
 * task_rq(p): NoUnlockedRqEdit requires that rq's lock to be held, and
 * NoDoubleClockUpdate allows one clock update per rq_lock() section of the
 * stopper on A and of balance_push() on C.  set_cpus_allowed_ptr() moves a
 * queued p off a CPU its new mask excludes, as affine_move_task() does.  In
 * "balance" mode p may start pinned to A, the CPU being unplugged.  Cfg1-8
 * set ModelFallback = FALSE; their state spaces are unchanged, except Cfg3,
 * whose stopper now selects and moves in two steps.  Cfg9-19 set
 * ModelFallback = TRUE, EnableMigrateDisable = TRUE, PrevHotplugRecent = TRUE
 * and G1WaitsPasses = FALSE:
 *   9. Cfg9_NpcPush_SelectAfterRqLock_UnlockedRqEdit: Peter's diff.  p is
 *      pinned to C and moved there, C goes inactive, then A's stopper takes
 *      the cpuset fallback for p on C holding only rq A's lock
 *      (VIOLATION: NoUnlockedRqEdit).
 *  10. Cfg10_NpcPush_SelectAfterRqLock_NoABASafe: Peter's diff closes the
 *      original race (PASS: NoMoveToOfflineRq, NoStrandedTaskOnDyingCpu).
 *  11. Cfg11_BalancePush_SelectAfterRqLock_DoubleClock: Peter's diff, p
 *      pinned to the CPU being unplugged; the fallback updates the clock,
 *      then update_rq_clock() does again (VIOLATION: NoDoubleClockUpdate).
 *  12. Cfg12_BalancePush_SelectInChecks_DoubleClock: select after
 *      update_rq_clock() and the checks, same violation.
 *  13. Cfg13_NpcPush_SelectInChecksSkipClockSafe: select after the checks,
 *      bracketed by rq_clock_start/stop_loop_update() (PASS: all five
 *      invariants).
 *  14. Cfg14_BalancePush_SelectInChecksSkipClockSafe: the same for
 *      __balance_push_cpu_stop() (PASS: all five).
 *  15. Cfg15_UnboundKthread_SelectInChecksSkipClockSafe: as Cfg13 for an
 *      unbound kthread (PASS: all five; the same state space as Cfg13, since
 *      here a dying CPU is always inactive too).
 *  16. Cfg16_BalancePush_SelectInChecksSkipClock_FallbackReached: probe for
 *      Cfg14, the stopper does run the fallback under its rq lock
 *      (VIOLATION: NoFallbackUnderStopperRqLock, expected).
 *  17. Cfg17_NpcPush_TipWithFallback_ABA: tip, the original race is still
 *      found with the fallback modelled (VIOLATION: NoStrandedTaskOnDyingCpu).
 *  18. Cfg18_NpcPush_TipWithFallback_LockAndClockSafe: tip's
 *      select_fallback_rq() before rq_lock() has neither new problem
 *      (PASS: NoUnlockedRqEdit, NoDoubleClockUpdate).
 *  19. Cfg19_BalancePush_TipWithFallbackSafe: tip, "balance" mode (PASS: all
 *      five).
 * Not modelled: migration_cpu_stop(), which in tip also calls
 * __select_fallback_rq() before update_rq_clock().
 *)
EXTENDS FiniteSets

CONSTANTS
    Mode,                 \* "direct_move_pre_rqlock" | "recheck_in_migrate_task"
                          \* | "select_after_rqlock" | "select_under_rqlock"
                          \* | "select_under_rqlock_skipclock" (see section 4)
    PushKind,             \* "npc" | "balance"
    EnableMigrateDisable, \* TRUE to model lockless migrate_disable() / migrate_enable()
    IsUnboundKthread,     \* FALSE = user FAIR task; TRUE = unbound FAIR kthread
    PrevHotplugRecent,    \* TRUE: cpu_hotplug_lock's rcu_sync is not idle (see header)
    G1WaitsPasses,        \* TRUE: G1 waits for the passes (see header)
    ModelFallback         \* TRUE: cpuset fallback, rq lock and rq clock checks (see header)

CPUs == {"A", "B", "C", "D"}
NONE == "NONE"

\* CPU being unplugged (cpus_write_lock serializes hotplug): C for "npc", A for "balance".
HotplugCpu == IF PushKind = "npc" THEN "C" ELSE "A"

VARIABLES
    \* Locks
    piLockOwner,         \* NONE | "stopper"
    rqLockOwner,         \* [CPUs -> NONE | "stopper"]

    \* Hotplug of HotplugCpu and CPU masks
    hpStage,             \* "pre_lock" | "lock_gp" | "active" | "deact_gp_pending"
                         \* | "deactivated" | "rq_offline" | "wait_empty_done"
                         \* suffix "_g1": G1 still running
                         \* | "takedown_stop" | "offline"
    cpuActive,           \* [CPUs -> BOOLEAN]
    cpuDying,            \* [CPUs -> BOOLEAN]
    cpuOnline,           \* [CPUs -> BOOLEAN]
    rqOnline,            \* [CPUs -> BOOLEAN]
    cpuPreferred,        \* [CPUs -> BOOLEAN]

    \* Readers the synchronize_rcu() in sched_cpu_deactivate() must wait for
    rcuMustWaitStopper,  \* push stopper held pi_lock when the grace period began
    rcuMustWaitB,        \* B's pass was running when the grace period began
    rcuMustWaitD,        \* D's pass was running when the grace period began

    \* FAIR task p
    taskRq,              \* CPUs
    taskState,           \* "queued" | "running"
    taskMigDisabled,     \* p->migration_disabled, changed locklessly while p runs
    taskCpusMask,        \* p->cpus_mask, protected by p->pi_lock

    \* Balancing
    albBtoAQueued,       \* active balance work on B with push_cpu = A is queued
    bLoadBalanceActive,  \* B's pre-existing balance pass has not returned
    dLoadBalanceActive,  \* D's pre-existing balance pass has not returned

    \* Push stopper on CPU A
    stopperPc,           \* "idle" | "have_pi" | "selected" | "have_rq" | "done"
    chosenCpu,           \* CPUs \cup {NONE}

    stopperClockUpdated, \* RQCF_UPDATED of rq A in the stopper's rq_lock() section
    \* Witnesses
    movedToOfflineRq,    \* move_queued_task() moved p onto a CPU whose rq is offline
    dyingCpuNotVacated,  \* sched_cpu_dying() found p on the dying CPU
    movedToSelfNpc,      \* npc push moved p to A although a preferred CPU was allowed
    fallbackSites,       \* where the cpuset fallback ran: SUBSET {"task_rq_lock",
                         \* "stopper_rq_lock", "no_rq_lock", "balance_push"}
    unlockedRqEdit,      \* the fallback changed p on task_rq(p) without that rq's lock
    doubleClockUpdate    \* two update_rq_clock() in one rq_lock() section, no RQCF_ACT_SKIP

lockVars == <<piLockOwner, rqLockOwner>>
maskVars == <<cpuActive, cpuDying, cpuOnline, rqOnline, cpuPreferred>>
rcuVars  == <<rcuMustWaitStopper, rcuMustWaitB, rcuMustWaitD>>
taskVars == <<taskRq, taskState, taskMigDisabled, taskCpusMask>>
lbVars   == <<albBtoAQueued, bLoadBalanceActive, dLoadBalanceActive>>
stopVars == <<stopperPc, chosenCpu, stopperClockUpdated>>
witVars  == <<movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc,
              fallbackSites, unlockedRqEdit, doubleClockUpdate>>

vars == <<lockVars, hpStage, maskVars, rcuVars, taskVars, lbVars, stopVars, witVars>>

--------------------------------------------------------------------------------
\* kernel/sched/core.c:2545-2598

TaskCanMigrateToPreferredM(cpu, mask) ==
    /\ ~cpuPreferred[cpu]
    /\ taskRq \in mask
    /\ \E pref \in mask : cpuPreferred[pref] /\ cpuActive[pref]

IsCpuAllowedM(cpu, mask) ==
    IF cpu \notin mask THEN FALSE
    ELSE IF taskMigDisabled THEN cpuOnline[cpu]   \* skips cpu_active() and cpu_dying()
    ELSE IF ~IsUnboundKthread THEN
        IF TaskCanMigrateToPreferredM(cpu, mask) THEN FALSE ELSE cpuActive[cpu]
    ELSE
        IF cpuDying[cpu] THEN FALSE
        ELSE IF TaskCanMigrateToPreferredM(cpu, mask) THEN FALSE
        ELSE cpuOnline[cpu]

TaskCanMigrateToPreferred(cpu) == TaskCanMigrateToPreferredM(cpu, taskCpusMask)
IsCpuAllowed(cpu)              == IsCpuAllowedM(cpu, taskCpusMask)

\* __select_fallback_rq() (tip core.c:3611).  If no CPU is allowed, the
\* cpuset fallback (cpuset_cpus_allowed_fallback() or task_cpu_fallback_mask())
\* widens p->cpus_mask through __set_cpus_allowed_force() ->
\* do_set_cpus_allowed() (core.c:2844), which asserts the lock of task_rq(p)
\* and dequeues/enqueues p there in sched_change(), whose
\* sched_change_begin() (core.c:11246) calls update_rq_clock() on that rq.
\* The model widens the mask to all CPUs.  Without ModelFallback there is no
\* fallback and a select with no allowed CPU cannot happen.
NeedFallback    == ModelFallback /\ ~(\E d \in CPUs : IsCpuAllowed(d))
MaskAfterSelect == IF NeedFallback THEN CPUs ELSE taskCpusMask
SelectableCpus  == {d \in CPUs : IsCpuAllowedM(d, MaskAfterSelect)}

--------------------------------------------------------------------------------
Init ==
    /\ piLockOwner        = NONE
    /\ rqLockOwner        = [c \in CPUs |-> NONE]
    \* "balance": sched_cpu_deactivate(A) has started its grace period.
    /\ hpStage            = IF PushKind = "balance" THEN "deactivated"
                            ELSE IF PrevHotplugRecent THEN "pre_lock_g1" ELSE "pre_lock"
    /\ cpuActive          = [c \in CPUs |-> ~(PushKind = "balance" /\ c = "A")]
    /\ cpuDying           = [c \in CPUs |-> PushKind = "balance" /\ c = "A"]
    /\ cpuOnline          = [c \in CPUs |-> TRUE]
    /\ rqOnline           = [c \in CPUs |-> TRUE]
    /\ cpuPreferred       = [c \in CPUs |-> c # "A"]
    \* Both passes began before any grace period of this hotplug operation.
    /\ rcuMustWaitStopper = FALSE
    /\ rcuMustWaitB       = (PushKind = "balance")
    /\ rcuMustWaitD       = (PushKind = "balance")
    /\ taskRq             = "A"
    /\ taskState          = "queued"   \* preempted by migration/A
    /\ taskMigDisabled    = FALSE
    \* ModelFallback, "balance": p may be pinned to the CPU being unplugged.
    /\ taskCpusMask       \in IF ModelFallback /\ PushKind = "balance"
                              THEN {CPUs, {"A"}} ELSE {CPUs}
    /\ albBtoAQueued      = TRUE
    /\ bLoadBalanceActive = TRUE
    /\ dLoadBalanceActive = TRUE
    /\ stopperPc          = "idle"
    /\ chosenCpu          = NONE
    /\ stopperClockUpdated = FALSE
    /\ movedToOfflineRq   = FALSE
    /\ dyingCpuNotVacated = FALSE
    /\ movedToSelfNpc     = FALSE
    /\ fallbackSites      = {}
    /\ unlockedRqEdit     = FALSE
    /\ doubleClockUpdate  = FALSE

--------------------------------------------------------------------------------
\* 1. Hot-unplug of HotplugCpu (core.c:8749-8900, cpu.c:1302-1316)

\* cpus_write_lock() in _cpu_down().  The governor has already cleared A's
\* preferred bit under cpus_read_lock().  With rcu_sync idle, rcu_sync_enter()
\* runs synchronize_rcu(); the readers running at its start must finish.
Hp_WriteLockStart ==
    /\ hpStage \in {"pre_lock", "pre_lock_g1"}
    /\ hpStage' = IF hpStage = "pre_lock_g1" THEN "active_g1" ELSE "lock_gp"
    /\ rcuMustWaitStopper' = (hpStage = "pre_lock" /\ piLockOwner = "stopper")
    /\ rcuMustWaitB'       = (hpStage = "pre_lock" /\ bLoadBalanceActive)
    /\ rcuMustWaitD'       = (hpStage = "pre_lock" /\ dLoadBalanceActive)
    /\ UNCHANGED <<lockVars, maskVars, taskVars, lbVars, stopVars, witVars>>

\* G1 (left pending by the preceding hotplug operation's rcu_sync_exit())
\* ends.  If the passes began before it, it waits for them.
G1_End ==
    /\ hpStage \in {"pre_lock_g1", "active_g1", "deact_gp_pending_g1"}
    /\ G1WaitsPasses => (~bLoadBalanceActive /\ ~dLoadBalanceActive)
    /\ hpStage' = CASE hpStage = "pre_lock_g1" -> "pre_lock"
                   [] hpStage = "active_g1"   -> "active"
                   [] OTHER                   -> "deact_gp_pending"
    /\ UNCHANGED <<lockVars, maskVars, rcuVars, taskVars, lbVars, stopVars, witVars>>

Hp_WriteLockGpEnd ==
    /\ hpStage = "lock_gp"
    /\ ~rcuMustWaitStopper
    /\ ~rcuMustWaitB
    /\ ~rcuMustWaitD
    /\ hpStage' = "active"
    /\ UNCHANGED <<lockVars, maskVars, rcuVars, taskVars, lbVars, stopVars, witVars>>

\* sched_cpu_deactivate(): !preferred, !active, balance_push_set(), then
\* synchronize_rcu().
Hp_Deactivate ==
    /\ hpStage \in {"active", "active_g1"}
    /\ hpStage'      = IF hpStage = "active" THEN "deact_gp_pending" ELSE "deact_gp_pending_g1"
    /\ cpuDying'     = [cpuDying     EXCEPT ![HotplugCpu] = TRUE]
    /\ cpuPreferred' = [cpuPreferred EXCEPT ![HotplugCpu] = FALSE]
    /\ cpuActive'    = [cpuActive    EXCEPT ![HotplugCpu] = FALSE]
    /\ UNCHANGED <<lockVars, cpuOnline, rqOnline, rcuVars, taskVars, lbVars, stopVars, witVars>>

\* G2, the grace period synchronize_rcu() waits for, starts once G1 is over.
\* Readers already running must finish first.
Hp_GpStart ==
    /\ hpStage = "deact_gp_pending"
    /\ hpStage' = "deactivated"
    /\ rcuMustWaitStopper' = (piLockOwner = "stopper")
    /\ rcuMustWaitB'       = bLoadBalanceActive
    /\ rcuMustWaitD'       = dLoadBalanceActive
    /\ UNCHANGED <<lockVars, maskVars, taskVars, lbVars, stopVars, witVars>>

\* synchronize_rcu() returns, then sched_set_rq_offline().
Hp_FinishSyncRcuAndOfflineRq ==
    /\ hpStage = "deactivated"
    /\ ~rcuMustWaitStopper
    /\ ~rcuMustWaitB
    /\ ~rcuMustWaitD
    /\ hpStage'  = "rq_offline"
    /\ rqOnline' = [rqOnline EXCEPT ![HotplugCpu] = FALSE]
    /\ UNCHANGED <<lockVars, cpuActive, cpuDying, cpuOnline, cpuPreferred,
                   rcuVars, taskVars, lbVars, stopVars, witVars>>

\* sched_cpu_wait_empty() returns once only per-CPU tasks are left.  The CPU
\* is still online and takedown_cpu() has not queued stop_machine work yet.
Hp_WaitEmpty ==
    /\ hpStage = "rq_offline"
    /\ taskRq # HotplugCpu
    /\ hpStage' = "wait_empty_done"
    /\ UNCHANGED <<lockVars, maskVars, rcuVars, taskVars, lbVars, stopVars, witVars>>

\* takedown_cpu() queues multi_cpu_stop on every online CPU.  The stopper on
\* HotplugCpu starts at once, so p can no longer run there and balance_push()
\* can no longer evict it.  Callbacks already running or queued earlier on
\* other CPUs (A's push stopper, B's active balance work) go first.
Hp_QueueStopMachine ==
    /\ hpStage = "wait_empty_done"
    /\ hpStage' = "takedown_stop"
    /\ UNCHANGED <<lockVars, maskVars, rcuVars, taskVars, lbVars, stopVars, witVars>>

\* All CPUs have entered multi_cpu_stop: take_cpu_down() -> __cpu_disable() ->
\* sched_cpu_dying(), which warns if anything but the stopper is on the rq.
Hp_TakeCpuDownAndDyingCheck ==
    /\ hpStage = "takedown_stop"
    /\ stopperPc \in {"idle", "done"}
    /\ ~albBtoAQueued
    /\ ~bLoadBalanceActive
    /\ ~dLoadBalanceActive
    /\ hpStage'            = "offline"
    /\ cpuOnline'          = [cpuOnline EXCEPT ![HotplugCpu] = FALSE]
    /\ dyingCpuNotVacated' = (dyingCpuNotVacated \/ (taskRq = HotplugCpu))
    /\ UNCHANGED <<lockVars, cpuActive, cpuDying, rqOnline, cpuPreferred,
                   rcuVars, taskVars, lbVars, stopVars, movedToOfflineRq,
                   movedToSelfNpc, fallbackSites, unlockedRqEdit, doubleClockUpdate>>

\* A task that lands on C before stop_machine work is queued there runs on C,
\* and balance_push() (core.c:8486) hands it to __balance_push_cpu_stop() on
\* C, which needs p->pi_lock and moves it to an allowed CPU.  With
\* ModelFallback, if no CPU is allowed it runs the cpuset fallback with p on
\* C's rq, locked in every Mode.  In select_after_rqlock and
\* select_under_rqlock that is a second clock update in its rq_lock() section
\* (same code as the stopper on A, run here as one step).
BalancePush_EvictFromHotplugCpu ==
    /\ PushKind = "npc"
    /\ hpStage \in {"deact_gp_pending", "deact_gp_pending_g1", "deactivated",
                    "rq_offline", "wait_empty_done"}
    /\ taskRq = HotplugCpu
    /\ taskState = "queued"
    /\ ~taskMigDisabled
    /\ piLockOwner = NONE
    /\ rqLockOwner[HotplugCpu] = NONE
    /\ \E d \in SelectableCpus \ {HotplugCpu} : taskRq' = d
    /\ taskCpusMask'      = MaskAfterSelect
    /\ fallbackSites'     = IF NeedFallback THEN fallbackSites \cup {"balance_push"}
                            ELSE fallbackSites
    /\ doubleClockUpdate' = (doubleClockUpdate \/
                             (NeedFallback /\ Mode \in {"select_after_rqlock", "select_under_rqlock"}))
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskState,
                   taskMigDisabled, lbVars, stopVars, movedToOfflineRq,
                   dyingCpuNotVacated, movedToSelfNpc, unlockedRqEdit>>

--------------------------------------------------------------------------------
\* 2. Preferred-mask and affinity updates

\* Steal governor.  Over-approximation: it is not blocked during hotplug.
Governor_TogglePreferredB ==
    /\ cpuActive["B"]
    /\ cpuPreferred' = [cpuPreferred EXCEPT !["B"] = ~@]
    /\ UNCHANGED <<lockVars, hpStage, cpuActive, cpuDying, cpuOnline, rqOnline,
                   rcuVars, taskVars, lbVars, stopVars, witVars>>

\* set_cpus_allowed_ptr() needs p->pi_lock.  Without ModelFallback only the
\* mask changes, and it keeps an active CPU other than A.  With ModelFallback
\* the new mask needs an active CPU (cpu_valid_mask), and if it does not hold
\* task_cpu(p), affine_move_task() moves the queued p to an active CPU of
\* the new mask under both rq locks.  Moving a running p (through
\* migration_cpu_stop()) is not modelled; such updates are left out.
AffSetter_UpdateMask ==
    /\ piLockOwner = NONE
    /\ \E newMask \in (SUBSET CPUs) :
        /\ IF ModelFallback THEN \E c \in newMask : cpuActive[c]
           ELSE \E c \in newMask : cpuActive[c] /\ c # "A"
        /\ taskCpusMask' = newMask
        /\ IF ModelFallback /\ taskRq \notin newMask
           THEN /\ hpStage # "takedown_stop"
                /\ taskState = "queued"
                /\ ~taskMigDisabled
                /\ rqLockOwner[taskRq] = NONE
                /\ \E d \in newMask :
                     /\ cpuActive[d]
                     /\ rqLockOwner[d] = NONE
                     /\ taskRq' = d
           ELSE taskRq' = taskRq
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskState,
                   taskMigDisabled, lbVars, stopVars, witVars>>

--------------------------------------------------------------------------------
\* 3. Load balancing and p on CPU D

\* D's pre-existing pass pulls p off A (rq locks only, no pi_lock) and returns.
LoadBalance_PullAtoD ==
    /\ dLoadBalanceActive
    /\ taskRq = "A"
    /\ taskState = "queued"
    /\ ~taskMigDisabled
    /\ rqLockOwner["A"] = NONE
    /\ rqLockOwner["D"] = NONE
    /\ "D" \in taskCpusMask
    /\ cpuActive["D"]
    /\ taskRq'             = "D"
    /\ dLoadBalanceActive' = FALSE
    /\ rcuMustWaitD'       = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuMustWaitStopper, rcuMustWaitB,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   bLoadBalanceActive, stopVars, witVars>>

D_FinishLoadBalanceWithoutP ==
    /\ dLoadBalanceActive
    /\ dLoadBalanceActive' = FALSE
    /\ rcuMustWaitD'       = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuMustWaitStopper, rcuMustWaitB,
                   taskVars, albBtoAQueued, bLoadBalanceActive, stopVars, witVars>>

\* D has no stop work pending before stop_machine is queued, so p may run.
Task_StartRunningOnD ==
    /\ hpStage \notin {"takedown_stop", "offline"}
    /\ taskRq = "D"
    /\ taskState = "queued"
    /\ rqLockOwner["D"] = NONE
    /\ taskState' = "running"
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskMigDisabled,
                   taskCpusMask, lbVars, stopVars, witVars>>

\* __migrate_disable() fast path: no locks.
Task_MigrateDisable ==
    /\ EnableMigrateDisable
    /\ hpStage \notin {"takedown_stop", "offline"}
    /\ taskRq = "D"
    /\ taskState = "running"
    /\ ~taskMigDisabled
    /\ taskMigDisabled' = TRUE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskState,
                   taskCpusMask, lbVars, stopVars, witVars>>

\* __migrate_enable() fast path: p did not schedule while migration was
\* disabled, so p->cpus_ptr == &p->cpus_mask and no lock is taken.
Task_MigrateEnable ==
    /\ EnableMigrateDisable
    /\ hpStage \notin {"takedown_stop", "offline"}
    /\ taskRq = "D"
    /\ taskState = "running"
    /\ taskMigDisabled
    /\ taskMigDisabled' = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskState,
                   taskCpusMask, lbVars, stopVars, witVars>>

\* p is preempted on D after migrate_enable().
Task_PreemptOnD ==
    /\ hpStage \notin {"takedown_stop", "offline"}
    /\ taskRq = "D"
    /\ taskState = "running"
    /\ ~taskMigDisabled
    /\ taskState' = "queued"
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskMigDisabled,
                   taskCpusMask, lbVars, stopVars, witVars>>

\* multi_cpu_stop on D preempts p, whether or not migration is disabled.
Task_PreemptedByStopMachineOnD ==
    /\ hpStage = "takedown_stop"
    /\ taskRq = "D"
    /\ taskState = "running"
    /\ taskState' = "queued"
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskMigDisabled,
                   taskCpusMask, lbVars, stopVars, witVars>>

\* B's pre-existing pass pulls p off D and returns.  Only now can the active
\* balance work queued on B run.
LoadBalance_PullDtoB ==
    /\ bLoadBalanceActive
    /\ taskRq = "D"
    /\ taskState = "queued"
    /\ ~taskMigDisabled
    /\ rqLockOwner["D"] = NONE
    /\ rqLockOwner["B"] = NONE
    /\ "B" \in taskCpusMask
    /\ cpuActive["B"]
    /\ taskRq'             = "B"
    /\ bLoadBalanceActive' = FALSE
    /\ rcuMustWaitB'       = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuMustWaitStopper, rcuMustWaitD,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   dLoadBalanceActive, stopVars, witVars>>

B_FinishLoadBalanceWithoutP ==
    /\ bLoadBalanceActive
    /\ bLoadBalanceActive' = FALSE
    /\ rcuMustWaitB'       = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuMustWaitStopper, rcuMustWaitD,
                   taskVars, albBtoAQueued, dLoadBalanceActive, stopVars, witVars>>

\* __active_load_balance_cpu_stop() on B with push_cpu = A (fair.c:14087-14160):
\* checks cpu_active() of B and A only, never takes p->pi_lock, detaches p
\* (can_migrate_task()) and attaches it to rq(A).
ActiveLB_StopperMoveBtoA ==
    /\ albBtoAQueued
    /\ ~bLoadBalanceActive
    /\ taskRq = "B"
    /\ ~taskMigDisabled
    /\ rqLockOwner["B"] = NONE
    /\ rqLockOwner["A"] = NONE
    /\ "A" \in taskCpusMask
    /\ cpuActive["B"]
    /\ cpuActive["A"]
    /\ taskRq'        = "A"
    /\ taskState'     = "queued"
    /\ albBtoAQueued' = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskMigDisabled,
                   taskCpusMask, bLoadBalanceActive, dLoadBalanceActive,
                   stopVars, witVars>>

ActiveLB_StopperCompleteNoMove ==
    /\ albBtoAQueued
    /\ ~bLoadBalanceActive
    /\ ~(taskRq = "B" /\ taskState = "queued" /\ ~taskMigDisabled /\
          "A" \in taskCpusMask /\ cpuActive["B"] /\ cpuActive["A"])
    /\ albBtoAQueued' = FALSE
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskVars,
                   bLoadBalanceActive, dLoadBalanceActive, stopVars, witVars>>

--------------------------------------------------------------------------------
\* 4. Push stopper on CPU A
\*
\* Where the stopper calls __select_fallback_rq() (Mode):
\*   direct_move_pre_rqlock         before rq_lock(), through select_fallback_rq(),
\*                                  which takes __task_rq_lock(p) (22bdf9cf90ec,
\*                                  tip sched/urgent 6b4390894767)
\*   recheck_in_migrate_task        the same, plus the v7.4-rc5 __migrate_task()
\*                                  recheck
\*   select_after_rqlock            right after rq_lock(rq), before update_rq_clock()
\*                                  and the task_rq()/queued checks (Peter's diff of
\*                                  2026-12-04, peter-1344.diff)
\*   select_under_rqlock            after update_rq_clock() and the checks
\*                                  (select-in-checks.diff)
\*   select_under_rqlock_skipclock  the same, bracketed by
\*                                  rq_clock_start_loop_update()/rq_clock_stop_loop_update()
\*                                  (select-in-checks-skipclock.diff)
\* The diffs are in runtime/sched-npc-repro/peterz-diff-20261204/.
\*
\* update_rq_clock() (core.c:898) warns under WARN_DOUBLE_CLOCK if
\* RQCF_UPDATED is already set and returns early if RQCF_ACT_SKIP is set;
\* rq_pin_lock() in rq_lock() clears RQCF_UPDATED (sched.h:1999).

PreSelectModes == {"direct_move_pre_rqlock", "recheck_in_migrate_task"}
InChecksModes  == {"select_under_rqlock", "select_under_rqlock_skipclock"}

\* task_rq(p) == rq && task_on_rq_queued(p), and !is_migration_disabled(p) for npc.
CanMoveBase ==
    /\ taskRq = "A"
    /\ taskState = "queued"
    /\ (PushKind = "npc" => ~taskMigDisabled)

StopperRelease ==
    /\ rqLockOwner'        = [rqLockOwner EXCEPT !["A"] = NONE]
    /\ piLockOwner'        = NONE
    /\ rcuMustWaitStopper' = FALSE
    /\ stopperPc'          = "done"

\* A push stopper queued after multi_cpu_stop runs after the CPU is gone.
Stopper_AcquirePiLock ==
    /\ stopperPc = "idle"
    /\ piLockOwner = NONE
    /\ hpStage \notin {"takedown_stop", "offline"}
    /\ piLockOwner' = "stopper"
    /\ stopperPc'   = "have_pi"
    /\ UNCHANGED <<rqLockOwner, hpStage, maskVars, rcuVars, taskVars, lbVars,
                   chosenCpu, stopperClockUpdated, witVars>>

\* select_fallback_rq() before rq_lock(rq).  It runs under __task_rq_lock(p),
\* the lock of whichever rq p is on, and drops it again, so a cpuset
\* fallback changes p under the right lock, in a lock section of its own.
Stopper_SelectFallbackPreRqLock ==
    /\ Mode \in PreSelectModes
    /\ stopperPc = "have_pi"
    /\ rqLockOwner[taskRq] = NONE
    /\ \E d \in SelectableCpus : chosenCpu' = d
    /\ taskCpusMask'  = MaskAfterSelect
    /\ fallbackSites' = IF NeedFallback THEN fallbackSites \cup {"task_rq_lock"}
                        ELSE fallbackSites
    /\ stopperPc'     = "selected"
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskState,
                   taskMigDisabled, lbVars, stopperClockUpdated, movedToOfflineRq,
                   dyingCpuNotVacated, movedToSelfNpc, unlockedRqEdit, doubleClockUpdate>>

\* rq_lock(rq).  Every Mode but select_after_rqlock calls update_rq_clock()
\* right after it.
Stopper_AcquireRqLock ==
    /\ \/ (Mode \in PreSelectModes /\ stopperPc = "selected")
       \/ (Mode \notin PreSelectModes /\ stopperPc = "have_pi")
    /\ rqLockOwner["A"] = NONE
    /\ rqLockOwner'         = [rqLockOwner EXCEPT !["A"] = "stopper"]
    /\ stopperClockUpdated' = (Mode # "select_after_rqlock")
    /\ stopperPc'           = "have_rq"
    /\ UNCHANGED <<piLockOwner, hpStage, maskVars, rcuVars, taskVars, lbVars,
                   chosenCpu, witVars>>

\* CPU chosen before rq_lock(): move p there if it is still queued on A
\* (v7.4-rc5: and only if that CPU is still allowed).
Stopper_PreSelectCheckAndMove ==
    /\ Mode \in PreSelectModes
    /\ stopperPc = "have_rq"
    /\ LET doMove ==
               /\ CanMoveBase
               /\ (Mode = "recheck_in_migrate_task" => IsCpuAllowed(chosenCpu))
       IN
       /\ taskRq'           = IF doMove THEN chosenCpu ELSE taskRq
       /\ movedToOfflineRq' = IF doMove THEN (movedToOfflineRq \/ ~rqOnline[chosenCpu]) ELSE movedToOfflineRq
       /\ movedToSelfNpc'   = IF doMove THEN (movedToSelfNpc \/ (PushKind = "npc" /\ chosenCpu = "A")) ELSE movedToSelfNpc
    /\ StopperRelease
    /\ UNCHANGED <<hpStage, maskVars, rcuMustWaitB, rcuMustWaitD, taskState,
                   taskMigDisabled, taskCpusMask, lbVars, chosenCpu, stopperClockUpdated,
                   dyingCpuNotVacated, fallbackSites, unlockedRqEdit, doubleClockUpdate>>

\* Peter's diff: __select_fallback_rq() right after rq_lock(rq), then
\* update_rq_clock(rq).  Only rq A is locked and p may be on another rq.  A
\* cpuset fallback changes p on task_rq(p): without that rq's lock if p is
\* not on A; with p on A it updates rq A's clock, and the update_rq_clock()
\* that follows is the second update.
Stopper_SelectAfterRqLock ==
    /\ Mode = "select_after_rqlock"
    /\ stopperPc = "have_rq"
    /\ \E d \in SelectableCpus : chosenCpu' = d
    /\ taskCpusMask'        = MaskAfterSelect
    /\ fallbackSites'       = IF ~NeedFallback THEN fallbackSites
                              ELSE IF taskRq = "A" THEN fallbackSites \cup {"stopper_rq_lock"}
                              ELSE fallbackSites \cup {"no_rq_lock"}
    /\ unlockedRqEdit'      = (unlockedRqEdit \/ (NeedFallback /\ taskRq # "A"))
    /\ doubleClockUpdate'   = (doubleClockUpdate \/ (NeedFallback /\ taskRq = "A"))
    /\ stopperClockUpdated' = TRUE
    /\ stopperPc'           = "selected_locked"
    /\ UNCHANGED <<lockVars, hpStage, maskVars, rcuVars, taskRq, taskState,
                   taskMigDisabled, lbVars, movedToOfflineRq, dyingCpuNotVacated,
                   movedToSelfNpc>>

Stopper_SelectAfterRqLockCheckAndMove ==
    /\ Mode = "select_after_rqlock"
    /\ stopperPc = "selected_locked"
    /\ taskRq'           = IF CanMoveBase THEN chosenCpu ELSE taskRq
    /\ movedToOfflineRq' = IF CanMoveBase THEN (movedToOfflineRq \/ ~rqOnline[chosenCpu]) ELSE movedToOfflineRq
    /\ movedToSelfNpc'   = IF CanMoveBase
                           THEN (movedToSelfNpc \/ (PushKind = "npc" /\ chosenCpu = "A" /\ TaskCanMigrateToPreferred("A")))
                           ELSE movedToSelfNpc
    /\ StopperRelease
    /\ UNCHANGED <<hpStage, maskVars, rcuMustWaitB, rcuMustWaitD, taskState,
                   taskMigDisabled, taskCpusMask, lbVars, chosenCpu, stopperClockUpdated,
                   dyingCpuNotVacated, fallbackSites, unlockedRqEdit, doubleClockUpdate>>

\* Checks first, then __select_fallback_rq() with p known to be queued on
\* rq A, so a cpuset fallback changes p under rq A's lock.  Its
\* sched_change_begin() is the second clock update in this lock section
\* unless RQCF_ACT_SKIP is set.  If the checks fail the stopper selects
\* nothing and returns.
Stopper_CheckThenSelect ==
    /\ Mode \in InChecksModes
    /\ stopperPc = "have_rq"
    /\ IF CanMoveBase
       THEN /\ \E d \in SelectableCpus :
                 /\ chosenCpu'      = d
                 /\ movedToSelfNpc' = (movedToSelfNpc \/
                                       (PushKind = "npc" /\ d = "A" /\ TaskCanMigrateToPreferred("A")))
            /\ taskCpusMask'      = MaskAfterSelect
            /\ fallbackSites'     = IF NeedFallback THEN fallbackSites \cup {"stopper_rq_lock"}
                                    ELSE fallbackSites
            /\ doubleClockUpdate' = (doubleClockUpdate \/ (NeedFallback /\ Mode = "select_under_rqlock"))
            /\ stopperPc'         = "selected_locked"
            /\ UNCHANGED <<lockVars, rcuMustWaitStopper>>
       ELSE /\ StopperRelease
            /\ UNCHANGED <<chosenCpu, movedToSelfNpc, taskCpusMask, fallbackSites,
                           doubleClockUpdate>>
    /\ UNCHANGED <<hpStage, maskVars, rcuMustWaitB, rcuMustWaitD, taskRq, taskState,
                   taskMigDisabled, lbVars, stopperClockUpdated, movedToOfflineRq,
                   dyingCpuNotVacated, unlockedRqEdit>>

\* move_queued_task() to the CPU just selected, both locks still held.
Stopper_MoveToSelected ==
    /\ Mode \in InChecksModes
    /\ stopperPc = "selected_locked"
    /\ taskRq'           = chosenCpu
    /\ movedToOfflineRq' = (movedToOfflineRq \/ ~rqOnline[chosenCpu])
    /\ StopperRelease
    /\ UNCHANGED <<hpStage, maskVars, rcuMustWaitB, rcuMustWaitD, taskState,
                   taskMigDisabled, taskCpusMask, lbVars, chosenCpu, stopperClockUpdated,
                   dyingCpuNotVacated, movedToSelfNpc, fallbackSites, unlockedRqEdit,
                   doubleClockUpdate>>

--------------------------------------------------------------------------------
Next ==
    \/ Hp_WriteLockStart
    \/ Hp_WriteLockGpEnd
    \/ G1_End
    \/ Hp_Deactivate
    \/ Hp_GpStart
    \/ Hp_FinishSyncRcuAndOfflineRq
    \/ Hp_WaitEmpty
    \/ Hp_QueueStopMachine
    \/ Hp_TakeCpuDownAndDyingCheck
    \/ BalancePush_EvictFromHotplugCpu
    \/ Governor_TogglePreferredB
    \/ AffSetter_UpdateMask
    \/ LoadBalance_PullAtoD
    \/ D_FinishLoadBalanceWithoutP
    \/ Task_StartRunningOnD
    \/ Task_MigrateDisable
    \/ Task_MigrateEnable
    \/ Task_PreemptOnD
    \/ Task_PreemptedByStopMachineOnD
    \/ LoadBalance_PullDtoB
    \/ B_FinishLoadBalanceWithoutP
    \/ ActiveLB_StopperMoveBtoA
    \/ ActiveLB_StopperCompleteNoMove
    \/ Stopper_AcquirePiLock
    \/ Stopper_SelectFallbackPreRqLock
    \/ Stopper_AcquireRqLock
    \/ Stopper_PreSelectCheckAndMove
    \/ Stopper_SelectAfterRqLock
    \/ Stopper_SelectAfterRqLockCheckAndMove
    \/ Stopper_CheckThenSelect
    \/ Stopper_MoveToSelected

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
\* Safety invariants

\* move_queued_task() never moves p onto a CPU whose runqueue is already offline.
NoMoveToOfflineRq == ~movedToOfflineRq

\* sched_cpu_dying() never finds p on the dying CPU.
NoStrandedTaskOnDyingCpu == ~dyingCpuNotVacated

\* npc push never moves p to A itself when an allowed preferred CPU exists.
NoSelfMoveToNpc == ~movedToSelfNpc

\* do_set_cpus_allowed() always runs with the lock of task_rq(p) held
\* (its lockdep_assert_rq_held()).
NoUnlockedRqEdit == ~unlockedRqEdit

\* No rq_lock() section updates the rq clock twice (WARN_DOUBLE_CLOCK).
NoDoubleClockUpdate == ~doubleClockUpdate

\* Probe, expected to be violated: a push stopper ran the cpuset fallback
\* under its own rq lock, so the fallback path is reachable in that config.
NoFallbackUnderStopperRqLock == "stopper_rq_lock" \notin fallbackSites

====================================================================================
