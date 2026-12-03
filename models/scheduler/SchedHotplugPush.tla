------------------------- MODULE SchedHotplugPush -------------------------
(*
 * Kernel-faithful TLA+ model of Linux v7.4-rc5 (fe6ff8d5d67) scheduler push
 * stoppers (__balance_push_cpu_stop and sched_non_preferred_cpu_push_stop),
 * select_fallback_rq() / is_cpu_allowed(), lockless migrate_disable()/enable(),
 * __active_load_balance_cpu_stop() (kernel/sched/fair.c:14090-14165), and
 * full CPU hotplug teardown through sched_cpu_deactivate() -> synchronize_rcu()
 * -> sched_set_rq_offline() -> sched_cpu_wait_empty() -> takedown_cpu() ->
 * stop_machine(take_cpu_down) -> sched_cpu_dying() (WARN "Dying CPU not
 * properly vacated!").
 *
 * Kernel source references (Linux v7.4-rc5, fe6ff8d5d67):
 *   - kernel/sched/core.c:2543-2595  task_can_migrate_to_preferred(), is_cpu_allowed()
 *   - kernel/sched/core.c:2620-2638  move_queued_task()
 *   - kernel/sched/core.c:2666-2678  __migrate_task()
 *   - kernel/sched/core.c:2877-2898  set_cpus_allowed_force()
 *   - kernel/sched/core.c:3626-3670  select_fallback_rq()
 *   - kernel/sched/core.c:8455-8475  __balance_push_cpu_stop()
 *   - kernel/sched/core.c:8749-8910  sched_cpu_deactivate(), sched_cpu_wait_empty(), sched_cpu_dying()
 *   - kernel/sched/core.c:11355-11395 sched_non_preferred_cpu_push_stop()
 *   - kernel/sched/fair.c:11133-11220 can_migrate_task()
 *   - kernel/sched/fair.c:14090-14165 __active_load_balance_cpu_stop()
 *   - kernel/cpu.c:1304-1325          takedown_cpu() -> stop_machine(take_cpu_down)
 *   - kernel/cgroup/cpuset.c:4299-4312 cpuset_cpus_allowed_fallback() -> set_cpus_allowed_force()
 *
 * Configurations verified:
 *   1. Cfg1_NormalHotplugSafe:
 *        Peter's p->pi_lock + synchronize_rcu() holds for normal affinity updates,
 *        steal_governor cpu_preferred flips, and CPU hotplug when migrate_disable()
 *        is absent (PASS).
 *   2. Cfg2_NpcPush_MigrateDisableABA:
 *        sched_non_preferred_cpu_push_stop() with pre-rq_lock select_fallback_rq()
 *        + direct move_queued_task() + lockless migrate_disable()/enable() +
 *        in-flight __active_load_balance_cpu_stop(B -> A) moves FAIR task p onto
 *        dying CPU C past sched_cpu_wait_empty(), triggering sched_cpu_dying(C)
 *        WARN("Dying CPU not properly vacated!") and stranding p on offline rq(C)
 *        (VIOLATION: NoStrandedTaskOnDyingCpu, exit 12).
 *   3. Cfg3_NpcPush_UnderRqLockSafe:
 *        Moving __select_fallback_rq() inside rq_lock(rq) (when p is confirmed
 *        queued on A and !is_migration_disabled(p)) eliminates BOTH offline-rq
 *        migration and dying-CPU stranding (PASS).
 *   4. Cfg4_NpcPush_MigrateTaskRecheckSafe:
 *        Upstream v7.4-rc5 __migrate_task() is_cpu_allowed() recheck under
 *        rq->lock prevents the bug (PASS).
 *   5. Cfg5_BalancePush_DirectMoveSafe:
 *        __balance_push_cpu_stop() is immune because !cpu_active(A) blocks
 *        __active_load_balance_cpu_stop(B -> A) and cpus_write_lock prevents a
 *        second CPU C from offlining concurrently (PASS).
 *   6. Cfg6_UnboundKthread_NpcABA:
 *        Unbound FAIR kthread (PF_KTHREAD && !kthread_is_per_cpu) is ALSO
 *        exposed to the exact same migrate_disable() ABA bug in npc push
 *        because is_migration_disabled(p) short-circuits before cpu_dying(C)
 *        at core.c:2574 (VIOLATION: NoStrandedTaskOnDyingCpu, exit 12).
 *)
EXTENDS FiniteSets

CONSTANTS
    Mode,                 \* "direct_move_pre_rqlock" | "select_under_rqlock" | "recheck_in_migrate_task"
    PushKind,             \* "npc" | "balance"
    EnableMigrateDisable, \* TRUE to model lockless migrate_disable() / migrate_enable()
    IsUnboundKthread      \* FALSE = regular user FAIR task (!PF_KTHREAD); TRUE = unbound FAIR kthread

CPUs == {"A", "B", "C"}
NONE == "NONE"

\* Hotplug CPU (serialized by cpus_write_lock): C in "npc" mode, A in "balance" mode.
HotplugCpu == IF PushKind = "npc" THEN "C" ELSE "A"

VARIABLES
    \* Locks
    piLockOwner,         \* NONE | "stopper"
    rqLockOwner,         \* [CPUs -> NONE | "stopper"]

    \* Multi-stage CPU hotplug & preferred masks
    hpStage,             \* "active" | "deactivated" | "rq_offline" | "takedown_stop" | "dying_warn" | "offline"
    cpuActive,           \* [CPUs -> BOOLEAN]
    cpuDying,            \* [CPUs -> BOOLEAN]
    cpuOnline,           \* [CPUs -> BOOLEAN]
    rqOnline,            \* [CPUs -> BOOLEAN]
    cpuPreferred,        \* [CPUs -> BOOLEAN]
    rcuMustWaitStopper,  \* TRUE if stopper held pi_lock when HotplugCpu deactivated

    \* FAIR task p
    taskRq,              \* CPUs
    taskState,           \* "queued" | "running"
    taskMigDisabled,     \* BOOLEAN (p->migration_disabled; locklessly updated while running)
    taskCpusMask,        \* SUBSET CPUs (p->cpus_mask; protected by p->pi_lock)

    \* Explicit in-flight __active_load_balance_cpu_stop() on migration/B targeting push_cpu=A
    \* (queued before A lost cpu_preferred, or while A is active)
    albBtoAQueued,       \* BOOLEAN

    \* Push stopper on CPU A
    stopperPc,           \* "idle" | "have_pi" | "selected" | "have_rq" | "done"
    chosenCpu,           \* CPUs \cup {NONE}
    movedToOfflineRq,    \* Witness: move_queued_task() moved p onto a CPU with rqOnline = FALSE
    dyingCpuNotVacated,  \* Witness: sched_cpu_dying(C) fired WARN("Dying CPU not properly vacated!")
    movedToSelfNpc       \* Witness: npc push selected A itself when preferred active CPU exists

vars == <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying, cpuOnline,
          rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq, taskState,
          taskMigDisabled, taskCpusMask, albBtoAQueued, stopperPc, chosenCpu,
          movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* Exact model of kernel/sched/core.c:2543-2595
TaskCanMigrateToPreferred(cpu) ==
    /\ ~cpuPreferred[cpu]
    /\ taskRq \in taskCpusMask
    /\ \E pref \in taskCpusMask : cpuPreferred[pref] /\ cpuActive[pref]

IsCpuAllowed(cpu) ==
    IF cpu \notin taskCpusMask THEN FALSE
    ELSE IF taskMigDisabled THEN cpuOnline[cpu]   \* core.c:2574-2575: bypasses cpu_active & cpu_dying!
    ELSE IF ~IsUnboundKthread THEN
        IF TaskCanMigrateToPreferred(cpu) THEN FALSE ELSE cpuActive[cpu]
    ELSE
        \* Unbound FAIR kthread (PF_KTHREAD && !kthread_is_per_cpu, core.c:2585-2595)
        IF cpuDying[cpu] THEN FALSE
        ELSE IF TaskCanMigrateToPreferred(cpu) THEN FALSE
        ELSE cpuOnline[cpu]

--------------------------------------------------------------------------------
Init ==
    /\ piLockOwner        = NONE
    /\ rqLockOwner        = [c \in CPUs |-> NONE]
    /\ hpStage            = IF PushKind = "balance" THEN "deactivated" ELSE "active"
    /\ cpuActive          = [c \in CPUs |-> IF PushKind = "balance" /\ c = "A" THEN FALSE ELSE TRUE]
    /\ cpuDying           = [c \in CPUs |-> IF PushKind = "balance" /\ c = "A" THEN TRUE  ELSE FALSE]
    /\ cpuOnline          = [c \in CPUs |-> TRUE]
    /\ rqOnline           = [c \in CPUs |-> TRUE]
    /\ cpuPreferred       = [c \in CPUs |-> IF c = "A" THEN FALSE ELSE TRUE]
    /\ rcuMustWaitStopper = FALSE
    /\ taskRq             = "A"
    /\ taskState          = "queued"   \* Push stopper (migration/A) is running on A
    /\ taskMigDisabled    = FALSE
    /\ taskCpusMask       = CPUs
    /\ albBtoAQueued      = TRUE       \* An active_load_balance_cpu_stop on B with push_cpu=A may be pending
    /\ stopperPc          = "idle"
    /\ chosenCpu          = NONE
    /\ movedToOfflineRq   = FALSE
    /\ dyingCpuNotVacated = FALSE
    /\ movedToSelfNpc     = FALSE

--------------------------------------------------------------------------------
\* 1. Multi-stage CPU hotplug teardown (core.c:8749-8910, kernel/cpu.c:1304-1325)

\* sched_cpu_deactivate(): sets cpu_dying, !cpu_preferred, !cpu_active, balance_push_set(true).
Hp_Deactivate ==
    /\ hpStage = "active"
    /\ hpStage'      = "deactivated"
    /\ cpuDying'     = [cpuDying     EXCEPT ![HotplugCpu] = TRUE]
    /\ cpuPreferred' = [cpuPreferred EXCEPT ![HotplugCpu] = FALSE]
    /\ cpuActive'    = [cpuActive    EXCEPT ![HotplugCpu] = FALSE]
    /\ rcuMustWaitStopper' = (piLockOwner = "stopper")
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuOnline, rqOnline, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   stopperPc, chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* synchronize_rcu() completes (only when ~rcuMustWaitStopper) -> sched_set_rq_offline()
Hp_FinishSyncRcuAndOfflineRq ==
    /\ hpStage = "deactivated"
    /\ ~rcuMustWaitStopper
    /\ hpStage'  = "rq_offline"
    /\ rqOnline' = [rqOnline EXCEPT ![HotplugCpu] = FALSE]
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuActive, cpuDying, cpuOnline,
                   cpuPreferred, rcuMustWaitStopper, taskRq, taskState,
                   taskMigDisabled, taskCpusMask, albBtoAQueued, stopperPc,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* sched_cpu_wait_empty() returns once rq is empty -> takedown_cpu() queues
\* stop_machine_cpuslocked(take_cpu_down, ..., cpumask_of(HotplugCpu)).
\* Note: cpu_online(HotplugCpu) is STILL TRUE here, and multi_cpu_stop on CPU A
\* queues behind any already-running stopper on CPU A!
Hp_WaitEmptyAndEnterTakedown ==
    /\ hpStage = "rq_offline"
    /\ taskRq # HotplugCpu
    /\ hpStage' = "takedown_stop"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuActive, cpuDying, cpuOnline,
                   rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   stopperPc, chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* Once CPU A's stopper finishes ("done") or hasn't started ("idle"), stop_machine
\* enters take_cpu_down(HotplugCpu) -> __cpu_disable() (clears cpu_online) ->
\* sched_cpu_dying(HotplugCpu): fires WARN("Dying CPU not properly vacated!") if
\* any task (besides migration/HotplugCpu) is enqueued on rq(HotplugCpu)!
Hp_TakeCpuDownAndDyingCheck ==
    /\ hpStage = "takedown_stop"
    /\ stopperPc \in {"idle", "done"}
    /\ hpStage'            = "offline"
    /\ cpuOnline'          = [cpuOnline EXCEPT ![HotplugCpu] = FALSE]
    /\ dyingCpuNotVacated' = (dyingCpuNotVacated \/ (taskRq = HotplugCpu))
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuActive, cpuDying, rqOnline,
                   cpuPreferred, rcuMustWaitStopper, taskRq, taskState,
                   taskMigDisabled, taskCpusMask, albBtoAQueued, stopperPc,
                   chosenCpu, movedToOfflineRq, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* 2. Concurrent steal_governor & affinity updates

Governor_TogglePreferredB ==
    /\ cpuActive["B"]
    /\ cpuPreferred' = [cpuPreferred EXCEPT !["B"] = ~@]
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, rcuMustWaitStopper, taskRq, taskState,
                   taskMigDisabled, taskCpusMask, albBtoAQueued, stopperPc,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

AffSetter_UpdateMask ==
    /\ piLockOwner = NONE
    /\ \E newMask \in (SUBSET CPUs) :
        /\ \E c \in newMask : cpuActive[c] /\ c # "A"
        /\ taskCpusMask' = newMask
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskMigDisabled, albBtoAQueued, stopperPc,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* 3. Load balancing & __active_load_balance_cpu_stop() (fair.c:14090-14165)

\* CPU B pulls queued p from CPU A via sched_balance_rq() / sched_balance_newidle()
\* (takes rq locks only, never p->pi_lock).
LoadBalance_PullAtoB ==
    /\ taskRq = "A"
    /\ taskState = "queued"
    /\ ~taskMigDisabled
    /\ rqLockOwner["A"] = NONE
    /\ rqLockOwner["B"] = NONE
    /\ "B" \in taskCpusMask
    /\ cpuActive["B"]
    /\ taskRq' = "B"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   stopperPc, chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* Task p runs on CPU B
Task_StartRunningOnB ==
    /\ taskRq = "B"
    /\ taskState = "queued"
    /\ rqLockOwner["B"] = NONE
    /\ taskState' = "running"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   stopperPc, chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* Lockless migrate_disable() fast path while p runs on CPU B (zero locks!)
Task_MigrateDisable ==
    /\ EnableMigrateDisable
    /\ taskRq = "B"
    /\ taskState = "running"
    /\ ~taskMigDisabled
    /\ taskMigDisabled' = TRUE
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskCpusMask, albBtoAQueued, stopperPc,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* Lockless migrate_enable() fast path while p runs on CPU B (p->cpus_ptr == &p->cpus_mask)
Task_MigrateEnable ==
    /\ EnableMigrateDisable
    /\ taskRq = "B"
    /\ taskState = "running"
    /\ taskMigDisabled
    /\ taskMigDisabled' = FALSE
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskCpusMask, albBtoAQueued, stopperPc,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

\* In-flight __active_load_balance_cpu_stop() on migration/B with push_cpu = A
\* (kernel/sched/fair.c:14090-14165):
\*   - Preempts p on CPU B (automatically making p queued / !task_on_cpu)
\*   - Checks cpu_active(B) && cpu_active(A) — NOT cpu_preferred(A)!
\*   - Never takes p->pi_lock!
\*   - Detaches p via detach_one_task() (can_migrate_task checks cpus_ptr) and
\*     attaches p onto rqA via attach_one_task(rqA, p) (acquiring rqA->lock only).
ActiveLB_StopperMoveBtoA ==
    /\ albBtoAQueued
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
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskMigDisabled, taskCpusMask, stopperPc, chosenCpu,
                   movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* 4. Push stopper on CPU A (sched_non_preferred_cpu_push_stop / __balance_push_cpu_stop)

Stopper_AcquirePiLock ==
    /\ stopperPc = "idle"
    /\ piLockOwner = NONE
    /\ piLockOwner' = "stopper"
    /\ stopperPc'   = "have_pi"
    /\ UNCHANGED <<rqLockOwner, hpStage, cpuActive, cpuDying, cpuOnline,
                   rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

Stopper_SelectFallbackPreRqLock ==
    /\ Mode \in {"direct_move_pre_rqlock", "recheck_in_migrate_task"}
    /\ stopperPc = "have_pi"
    /\ \E d \in CPUs :
        /\ IsCpuAllowed(d)
        /\ chosenCpu' = d
    /\ stopperPc' = "selected"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

Stopper_AcquireRqLock ==
    /\ \/ (Mode \in {"direct_move_pre_rqlock", "recheck_in_migrate_task"} /\ stopperPc = "selected")
       \/ (Mode = "select_under_rqlock" /\ stopperPc = "have_pi")
    /\ rqLockOwner["A"] = NONE
    /\ rqLockOwner' = [rqLockOwner EXCEPT !["A"] = "stopper"]
    /\ stopperPc'   = "have_rq"
    /\ UNCHANGED <<piLockOwner, hpStage, cpuActive, cpuDying, cpuOnline,
                   rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, albBtoAQueued,
                   chosenCpu, movedToOfflineRq, dyingCpuNotVacated, movedToSelfNpc>>

Stopper_CheckAndMove ==
    /\ stopperPc = "have_rq"
    /\ LET canMoveBase ==
               /\ taskRq = "A"
               /\ taskState = "queued"
               /\ (PushKind = "npc" => ~taskMigDisabled)
       IN
       IF Mode = "select_under_rqlock" THEN
           IF canMoveBase THEN
               \E d \in CPUs :
                   /\ IsCpuAllowed(d)
                   /\ taskRq'           = d
                   /\ chosenCpu'        = d
                   /\ movedToOfflineRq' = (movedToOfflineRq \/ ~rqOnline[d])
                   /\ movedToSelfNpc'   = (movedToSelfNpc   \/ (PushKind = "npc" /\ d = "A" /\ TaskCanMigrateToPreferred("A")))
                   /\ rqLockOwner'      = [rqLockOwner EXCEPT !["A"] = NONE]
                   /\ piLockOwner'      = NONE
                   /\ rcuMustWaitStopper' = FALSE
                   /\ stopperPc'        = "done"
           ELSE
               /\ taskRq'           = taskRq
               /\ chosenCpu'        = chosenCpu
               /\ movedToOfflineRq' = movedToOfflineRq
               /\ movedToSelfNpc'   = movedToSelfNpc
               /\ rqLockOwner'      = [rqLockOwner EXCEPT !["A"] = NONE]
               /\ piLockOwner'      = NONE
               /\ rcuMustWaitStopper' = FALSE
               /\ stopperPc'        = "done"
       ELSE
           LET doMove ==
                   /\ canMoveBase
                   /\ (Mode = "recheck_in_migrate_task" => IsCpuAllowed(chosenCpu))
           IN
           /\ taskRq'           = IF doMove THEN chosenCpu ELSE taskRq
           /\ chosenCpu'        = chosenCpu
           /\ movedToOfflineRq' = IF doMove THEN (movedToOfflineRq \/ ~rqOnline[chosenCpu]) ELSE movedToOfflineRq
           /\ movedToSelfNpc'   = IF doMove THEN (movedToSelfNpc \/ (PushKind = "npc" /\ chosenCpu = "A")) ELSE movedToSelfNpc
           /\ rqLockOwner'      = [rqLockOwner EXCEPT !["A"] = NONE]
           /\ piLockOwner'      = NONE
           /\ rcuMustWaitStopper' = FALSE
           /\ stopperPc'        = "done"
    /\ UNCHANGED <<hpStage, cpuActive, cpuDying, cpuOnline, rqOnline,
                   cpuPreferred, taskState, taskMigDisabled, taskCpusMask,
                   albBtoAQueued, dyingCpuNotVacated>>

--------------------------------------------------------------------------------
Next ==
    \/ Hp_Deactivate
    \/ Hp_FinishSyncRcuAndOfflineRq
    \/ Hp_WaitEmptyAndEnterTakedown
    \/ Hp_TakeCpuDownAndDyingCheck
    \/ Governor_TogglePreferredB
    \/ AffSetter_UpdateMask
    \/ LoadBalance_PullAtoB
    \/ Task_StartRunningOnB
    \/ Task_MigrateDisable
    \/ Task_MigrateEnable
    \/ ActiveLB_StopperMoveBtoA
    \/ Stopper_AcquirePiLock
    \/ Stopper_SelectFallbackPreRqLock
    \/ Stopper_AcquireRqLock
    \/ Stopper_CheckAndMove

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
\* Safety Invariants

\* 1. move_queued_task() never moves p onto a CPU whose runqueue is already offline
NoMoveToOfflineRq == ~movedToOfflineRq

\* 2. sched_cpu_dying() never sees a stranded task ("Dying CPU not properly vacated!")
NoStrandedTaskOnDyingCpu == ~dyingCpuNotVacated

\* 3. npc push never selects A itself when a preferred active CPU exists
NoSelfMoveToNpc == ~movedToSelfNpc

================================================================================
