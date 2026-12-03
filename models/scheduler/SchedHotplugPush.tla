------------------------- MODULE SchedHotplugPush -------------------------
(*
 * Kernel-faithful TLA+ model of Linux v7.4-rc5 (fe6ff8d5d67) scheduler push
 * stoppers (__balance_push_cpu_stop and sched_non_preferred_cpu_push_stop),
 * select_fallback_rq() / is_cpu_allowed(), lockless migrate_disable()/enable(),
 * load balancing (rq->lock without p->pi_lock), and CPU hotplug teardown
 * (sched_cpu_deactivate() + synchronize_rcu() + sched_set_rq_offline()).
 *
 * Kernel source references (Linux v7.4-rc5, fe6ff8d5d67):
 *   - kernel/sched/core.c:2565-2595  is_cpu_allowed()
 *   - kernel/sched/core.c:3626-3670  select_fallback_rq()
 *   - kernel/sched/core.c:8455-8475  __balance_push_cpu_stop()
 *   - kernel/sched/core.c:11355-11395 sched_non_preferred_cpu_push_stop()
 *
 * Verifies:
 *   1. Cfg1: Peter Zijlstra's p->pi_lock + synchronize_rcu() argument holds
 *      for normal affinity updates and CPU hotplug when migrate_disable() is
 *      absent (NoMoveToOfflineRq PASSES).
 *   2. Cfg2: With direct move_queued_task() and select_fallback_rq() outside
 *      rq->lock in sched_non_preferred_cpu_push_stop(), lockless
 *      migrate_disable()/migrate_enable() + load-balance ABA lets
 *      select_fallback_rq() pick a dying CPU C already past synchronize_rcu()
 *      (rq->online == 0, cpu_online == true), violating NoMoveToOfflineRq!
 *   3. Cfg3: Moving __select_fallback_rq() inside rq_lock(rq) (when p is
 *      confirmed queued and not running) eliminates the ABA race completely
 *      (NoMoveToOfflineRq PASSES).
 *   4. Cfg4: Upstream v7.4-rc5's __migrate_task() is_cpu_allowed() recheck
 *      under rq->lock also prevents the bug (NoMoveToOfflineRq PASSES).
 *   5. Cfg5: __balance_push_cpu_stop() is not exposed because !cpu_active(A)
 *      prevents active_load_balance from returning p to A, and cpus_write_lock
 *      prevents a second CPU C from offlining concurrently (PASSES).
 *)
EXTENDS FiniteSets

CONSTANTS
    Mode,                 \* "direct_move_pre_rqlock" | "select_under_rqlock" | "recheck_in_migrate_task"
    PushKind,             \* "npc" (sched_non_preferred_cpu_push_stop) | "balance" (__balance_push_cpu_stop)
    EnableMigrateDisable  \* TRUE to model lockless migrate_disable() / migrate_enable() on running task p

CPUs == {"A", "B", "C"}
NONE == "NONE"

\* Which CPU is undergoing hotplug teardown (serialized by cpus_write_lock):
\*   - In "npc" mode, A is active & !preferred, while a third CPU C is going offline.
\*   - In "balance" mode, A itself is going offline (so !cpu_active(A), and no other CPU can offline).
HotplugCpu == IF PushKind = "npc" THEN "C" ELSE "A"

VARIABLES
    \* Locks
    piLockOwner,         \* NONE | "stopper" | "aff_setter"
    rqLockOwner,         \* [CPUs -> NONE | "stopper"]

    \* CPU hotplug & preferred masks
    hpStage,             \* "active" | "deactivated" | "rq_offline" | "offline"
    cpuActive,           \* [CPUs -> BOOLEAN]
    cpuDying,            \* [CPUs -> BOOLEAN]
    cpuOnline,           \* [CPUs -> BOOLEAN]
    rqOnline,            \* [CPUs -> BOOLEAN]
    cpuPreferred,        \* [CPUs -> BOOLEAN]
    rcuMustWaitStopper,  \* TRUE if stopper held pi_lock (IRQs/preempt off) when hp deactivated

    \* FAIR task p (!PF_KTHREAD)
    taskRq,              \* CPUs
    taskState,           \* "queued" | "running"
    taskMigDisabled,     \* BOOLEAN (p->migration_disabled; locklessly updated while running!)
    taskCpusMask,        \* SUBSET CPUs (p->cpus_mask; protected by p->pi_lock)

    \* Push stopper on CPU A
    stopperPc,           \* "idle" | "have_pi" | "selected" | "have_rq" | "done"
    chosenCpu,           \* CPUs \cup {NONE}
    movedToOfflineRq,    \* BOOLEAN (violation witness: move_queued_task moved p onto !rqOnline CPU)
    movedToSelfNpc       \* BOOLEAN (bonus witness: select_fallback_rq picked A itself in npc mode)

vars == <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying, cpuOnline,
          rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq, taskState,
          taskMigDisabled, taskCpusMask, stopperPc, chosenCpu,
          movedToOfflineRq, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* Exact model of kernel/sched/core.c:is_cpu_allowed(p, cpu) for a FAIR task (!PF_KTHREAD)
TaskCanMigrateToPreferred(cpu) ==
    /\ ~cpuPreferred[cpu]
    /\ \E pref \in taskCpusMask : cpuPreferred[pref] /\ cpuActive[pref]

IsCpuAllowed(cpu) ==
    IF cpu \notin taskCpusMask THEN FALSE
    ELSE IF taskMigDisabled THEN cpuOnline[cpu]   \* core.c:2574-2575 bypasses cpu_active & cpu_dying!
    ELSE IF TaskCanMigrateToPreferred(cpu) THEN FALSE
    ELSE cpuActive[cpu]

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
    /\ taskState          = "queued"   \* Push stopper (migration/A) is running on A, so p is queued
    /\ taskMigDisabled    = FALSE
    /\ taskCpusMask       = CPUs
    /\ stopperPc          = "idle"
    /\ chosenCpu          = NONE
    /\ movedToOfflineRq   = FALSE
    /\ movedToSelfNpc     = FALSE

--------------------------------------------------------------------------------
\* 1. CPU Hotplug teardown on HotplugCpu (sched_cpu_deactivate -> synchronize_rcu -> offline)

\* cpuhp_set_state + sched_cpu_deactivate() before synchronize_rcu():
\* Sets cpu_dying=TRUE, cpu_preferred=FALSE, cpu_active=FALSE.
\* Captures whether the stopper is currently inside its non-preemptible pi_lock RCU section.
Hp_Deactivate ==
    /\ hpStage = "active"
    /\ hpStage' = "deactivated"
    /\ cpuDying'     = [cpuDying     EXCEPT ![HotplugCpu] = TRUE]
    /\ cpuPreferred' = [cpuPreferred EXCEPT ![HotplugCpu] = FALSE]
    /\ cpuActive'    = [cpuActive    EXCEPT ![HotplugCpu] = FALSE]
    /\ rcuMustWaitStopper' = (piLockOwner = "stopper")
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuOnline, rqOnline, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, stopperPc,
                   chosenCpu, movedToOfflineRq, movedToSelfNpc>>

\* synchronize_rcu() completes once any pre-existing RCU reader (stopper holding pi_lock)
\* has exited, then sched_set_rq_offline() sets rq->online = 0 while cpu_online() stays TRUE
\* during smpboot_park_threads() / sched_cpu_wait_empty().
Hp_FinishSyncRcuAndOfflineRq ==
    /\ hpStage = "deactivated"
    /\ ~rcuMustWaitStopper
    /\ hpStage'  = "rq_offline"
    /\ rqOnline' = [rqOnline EXCEPT ![HotplugCpu] = FALSE]
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuActive, cpuDying, cpuOnline,
                   cpuPreferred, rcuMustWaitStopper, taskRq, taskState,
                   taskMigDisabled, taskCpusMask, stopperPc, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

\* take_cpu_down() clears cpu_online() once sched_cpu_wait_empty() sees no task on HotplugCpu
Hp_TakeCpuDown ==
    /\ hpStage = "rq_offline"
    /\ taskRq # HotplugCpu
    /\ hpStage'   = "offline"
    /\ cpuOnline' = [cpuOnline EXCEPT ![HotplugCpu] = FALSE]
    /\ UNCHANGED <<piLockOwner, rqLockOwner, cpuActive, cpuDying, rqOnline,
                   cpuPreferred, rcuMustWaitStopper, taskRq, taskState,
                   taskMigDisabled, taskCpusMask, stopperPc, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* 2. Concurrent steal_governor & affinity updates

\* steal_governor.c: decrease_preferred_cpus() updates cpu_preferred without synchronize_rcu()
Governor_TogglePreferredB ==
    /\ cpuActive["B"]
    /\ cpuPreferred' = [cpuPreferred EXCEPT !["B"] = ~@]
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, rcuMustWaitStopper, taskRq, taskState,
                   taskMigDisabled, taskCpusMask, stopperPc, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

\* __set_cpus_allowed_ptr_locked(): requires p->pi_lock; keeps at least one active CPU allowed
AffSetter_UpdateMask ==
    /\ piLockOwner = NONE
    /\ \E newMask \in (SUBSET CPUs) :
        /\ \E c \in newMask : cpuActive[c] /\ c # "A"
        /\ taskCpusMask' = newMask
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskMigDisabled, stopperPc, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* 3. Load balancing (takes rq->lock ONLY, NOT p->pi_lock!) and task p execution on CPU B

\* Load balancing / active load balancing moving queued p between A and B.
\* Specifically, B -> A while CPU A is running the stopper maps to an in-flight
\* __active_load_balance_cpu_stop() (kernel/sched/fair.c) running on migration/B
\* with busiest_rq->push_cpu == A (queued before A became non-preferred):
\* it checks cpu_active(target_cpu) (NOT cpu_preferred(target_cpu)), never takes
\* p->pi_lock, preempts p on B (supplying Task_PreemptOnB automatically), and
\* detaches/attaches p onto rqA before CPU A acquires rq_lock(rqA).
LoadBalance_Move(src, dst) ==
    /\ src # dst
    /\ src \in {"A", "B"} /\ dst \in {"A", "B"}
    /\ taskRq = src
    /\ taskState = "queued"
    /\ ~taskMigDisabled
    /\ rqLockOwner[src] = NONE
    /\ rqLockOwner[dst] = NONE
    /\ dst \in taskCpusMask
    /\ cpuActive[dst]
    /\ taskRq' = dst
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskState, taskMigDisabled, taskCpusMask, stopperPc,
                   chosenCpu, movedToOfflineRq, movedToSelfNpc>>

\* Task p runs on CPU B (cannot run on A while stopper is running on A)
Task_StartRunningOnB ==
    /\ taskRq = "B"
    /\ taskState = "queued"
    /\ rqLockOwner["B"] = NONE
    /\ taskState' = "running"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskMigDisabled, taskCpusMask, stopperPc,
                   chosenCpu, movedToOfflineRq, movedToSelfNpc>>

\* Lockless migrate_disable() fast path while p runs on CPU B (does NOT touch pi_lock!)
Task_MigrateDisable ==
    /\ EnableMigrateDisable
    /\ taskRq = "B"
    /\ taskState = "running"
    /\ ~taskMigDisabled
    /\ taskMigDisabled' = TRUE
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskCpusMask, stopperPc, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

\* Lockless migrate_enable() fast path (p->cpus_ptr == &p->cpus_mask; does NOT touch pi_lock!)
Task_MigrateEnable ==
    /\ EnableMigrateDisable
    /\ taskRq = "B"
    /\ taskState = "running"
    /\ taskMigDisabled
    /\ taskMigDisabled' = FALSE
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskCpusMask, stopperPc, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

\* Task p is preempted back to queued on CPU B (note: lazy cpus_ptr stays &cpus_mask if enabled)
Task_PreemptOnB ==
    /\ taskRq = "B"
    /\ taskState = "running"
    /\ ~taskMigDisabled  \* If preempted while mig_disabled, migrate_disable_switch takes pi_lock
    /\ rqLockOwner["B"] = NONE
    /\ taskState' = "queued"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskMigDisabled, taskCpusMask, stopperPc,
                   chosenCpu, movedToOfflineRq, movedToSelfNpc>>

--------------------------------------------------------------------------------
\* 4. Push stopper on CPU A (sched_non_preferred_cpu_push_stop / __balance_push_cpu_stop)

Stopper_AcquirePiLock ==
    /\ stopperPc = "idle"
    /\ piLockOwner = NONE
    /\ piLockOwner' = "stopper"
    /\ stopperPc'   = "have_pi"
    /\ UNCHANGED <<rqLockOwner, hpStage, cpuActive, cpuDying, cpuOnline,
                   rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

\* Pre-rq_lock select_fallback_rq(rq->cpu, p) (core.c:3640, 8464, 11373):
\* Iterates nodemask / cpus_ptr and returns ANY allowed CPU (without holding rq->lock).
Stopper_SelectFallbackPreRqLock ==
    /\ Mode \in {"direct_move_pre_rqlock", "recheck_in_migrate_task"}
    /\ stopperPc = "have_pi"
    /\ \E d \in CPUs :
        /\ IsCpuAllowed(d)
        /\ chosenCpu' = d
    /\ stopperPc' = "selected"
    /\ UNCHANGED <<piLockOwner, rqLockOwner, hpStage, cpuActive, cpuDying,
                   cpuOnline, rqOnline, cpuPreferred, rcuMustWaitStopper,
                   taskRq, taskState, taskMigDisabled, taskCpusMask,
                   movedToOfflineRq, movedToSelfNpc>>

Stopper_AcquireRqLock ==
    /\ \/ (Mode \in {"direct_move_pre_rqlock", "recheck_in_migrate_task"} /\ stopperPc = "selected")
       \/ (Mode = "select_under_rqlock" /\ stopperPc = "have_pi")
    /\ rqLockOwner["A"] = NONE
    /\ rqLockOwner' = [rqLockOwner EXCEPT !["A"] = "stopper"]
    /\ stopperPc'   = "have_rq"
    /\ UNCHANGED <<piLockOwner, hpStage, cpuActive, cpuDying, cpuOnline,
                   rqOnline, cpuPreferred, rcuMustWaitStopper, taskRq,
                   taskState, taskMigDisabled, taskCpusMask, chosenCpu,
                   movedToOfflineRq, movedToSelfNpc>>

\* Execute migration check & move_queued_task() under rq_lock(rqA) + p->pi_lock, then release both.
Stopper_CheckAndMove ==
    /\ stopperPc = "have_rq"
    /\ LET canMoveBase ==
               /\ taskRq = "A"
               /\ taskState = "queued"
               /\ (PushKind = "npc" => ~taskMigDisabled)
       IN
       IF Mode = "select_under_rqlock" THEN
           IF canMoveBase THEN
               \* Under rq_lock(rqA) + p->pi_lock, p is queued on A and cannot be running!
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
                   cpuPreferred, taskState, taskMigDisabled, taskCpusMask>>

--------------------------------------------------------------------------------
Next ==
    \/ Hp_Deactivate
    \/ Hp_FinishSyncRcuAndOfflineRq
    \/ Hp_TakeCpuDown
    \/ Governor_TogglePreferredB
    \/ AffSetter_UpdateMask
    \/ LoadBalance_Move("A", "B")
    \/ LoadBalance_Move("B", "A")
    \/ Task_StartRunningOnB
    \/ Task_MigrateDisable
    \/ Task_MigrateEnable
    \/ Task_PreemptOnB
    \/ Stopper_AcquirePiLock
    \/ Stopper_SelectFallbackPreRqLock
    \/ Stopper_AcquireRqLock
    \/ Stopper_CheckAndMove

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
\* Safety Invariants

\* Primary invariant: move_queued_task() NEVER moves a FAIR task onto a CPU
\* whose runqueue is already offline (rq->online == 0, past synchronize_rcu()).
NoMoveToOfflineRq == ~movedToOfflineRq

\* Secondary invariant: in npc mode, move_queued_task() never moves p to A itself
\* when a preferred active CPU exists.
NoSelfMoveToNpc == ~movedToSelfNpc

================================================================================
