------------------------- MODULE SchedulerWakeup -------------------------
(*
 * Scheduler wakeup saved-state preservation (`TASK_RTLOCK_WAIT`,
 * kernel/sched/core.c) AND Linux v7.4-rc5 `kernel/sched/rt.c:1694`
 * `pick_task_rt()` `DEQUEUE_SAVE`/`ENQUEUE_RESTORE` `rt_rq_throttled` bug
 * observed during P3.7 (P6.6b).
 *
 * Models two coupled scheduler-wakeup invariants on PREEMPT_RT:
 *   1. `TASK_RTLOCK_WAIT` saved-state consistency (`saved_state`):
 *      When a task with state TASK_INTERRUPTIBLE blocks on an `rt_mutex`
 *      sleeping spinlock, `rt_spin_lock_slowlock` saves TASK_INTERRUPTIBLE
 *      into `p->saved_state` and sets `p->__state = TASK_RTLOCK_WAIT`.
 *      If a normal wakeup arrives while waiting, `try_to_wake_up()` promotes
 *      `saved_state -> TASK_RUNNING` so that upon acquiring the lock the
 *      wakeup is NOT lost (`SavedWakeupPreserved`).
 *      Negative control `BrokenSavedState = TRUE`: overwrites `saved_state`
 *      or fails to restore it on lock acquire -> lost wakeup!
 *
 *   2. Exact P3.7 `v7.4-rc5` `kernel/sched/rt.c:1694` `pick_task_rt()` BUG():
 *      Under `CONFIG_RT_GROUP_SCHED`, a child `rt_rq` with a queued FIFO task
 *      can become throttled (`childThrottled = TRUE`), dequeuing its group
 *      `rt_se` from `parentRq`.  When `migrate_disable_switch()` performs
 *      `dequeue_task(DEQUEUE_SAVE)` followed by `enqueue_task(ENQUEUE_RESTORE)`
 *      on a task in that throttled child `rt_rq`:
 *        - Unmodified `v7.4-rc5` (`CheckThrottledOnRestore = FALSE`, `rt.c:1344-1362`):
 *          `enqueue_rt_entity` blindly re-enqueues the group `rt_se` onto
 *          `parentRq` even though `childThrottled = TRUE`!
 *          Then `pick_task_rt()` sees `parentNrRunning > 0`, descends into the
 *          throttled child `rt_rq`, finds no eligible unthrottled task, and
 *          hits `BUG()` at `kernel/sched/rt.c:1694` (`NoThrottledChildPickedBug`)!
 *        - Fixed (`CheckThrottledOnRestore = TRUE`): skips parent `rt_se`
 *          enqueue while `rt_rq_throttled(group_rt_rq(rt_se))` is TRUE.
 *
 * Assume-Guarantee Contract (P6.6b-Wakeup):
 *   A_wakeup: `p->pi_lock` and `rq->__lock` serialize `saved_state` updates
 *             and `rt_rq` enqueue/dequeue operations.
 *   G_wakeup: `SavedWakeupPreserved` (no lost concurrent normal wakeups across
 *             `TASK_RTLOCK_WAIT`) and `NoThrottledChildPickedBug` (every group
 *             `rt_se` queued on `parentRq` has `!childThrottled`).
 *   Progress class: lock-serialized finite-step state machine.
 *)
EXTENDS Naturals

CONSTANTS
    CheckThrottledOnRestore, \* TRUE = safe; FALSE = v7.4-rc5 rt.c:1344-1362 bug!
    BrokenSavedState         \* FALSE = safe; TRUE = loses concurrent normal wakeup

VARIABLES
    taskState,       \* "RUNNING" | "INTERRUPTIBLE" | "RTLOCK_WAIT"
    savedState,      \* "NONE" | "RUNNING" | "INTERRUPTIBLE"
    normalWakeSent,  \* BOOLEAN: concurrent normal wakeup arrived during RTLOCK_WAIT
    wakeupLost,      \* BOOLEAN witness: task finished lock wait without seeing wake
    childHasTask,    \* BOOLEAN: child rt_rq has queued SCHED_FIFO task
    childThrottled,  \* BOOLEAN: child rt_rq exceeded its RT runtime quota
    groupOnParent,   \* BOOLEAN: group rt_se is enqueued on root parent rt_rq
    inSaveRestore,   \* BOOLEAN: between DEQUEUE_SAVE and ENQUEUE_RESTORE
    pickBugHit       \* BOOLEAN witness: pick_task_rt() hit BUG() at rt.c:1694

vars == <<taskState, savedState, normalWakeSent, wakeupLost,
          childHasTask, childThrottled, groupOnParent, inSaveRestore, pickBugHit>>

Init ==
    /\ taskState      = "RUNNING"
    /\ savedState     = "NONE"
    /\ normalWakeSent = FALSE
    /\ wakeupLost     = FALSE
    /\ childHasTask   = TRUE
    /\ childThrottled = FALSE
    /\ groupOnParent  = TRUE
    /\ inSaveRestore  = FALSE
    /\ pickBugHit     = FALSE

\* --- Part 1: TASK_RTLOCK_WAIT saved_state protocol ---

PrepareSleepInterruptible ==
    /\ taskState = "RUNNING"
    /\ savedState = "NONE"
    /\ taskState'      = "INTERRUPTIBLE"
    /\ normalWakeSent' = FALSE
    /\ UNCHANGED <<savedState, wakeupLost, childHasTask, childThrottled,
                   groupOnParent, inSaveRestore, pickBugHit>>

EnterRtLockWait ==
    /\ taskState \in {"RUNNING", "INTERRUPTIBLE"}
    /\ savedState = "NONE"
    /\ savedState' = taskState
    /\ taskState'  = "RTLOCK_WAIT"
    /\ UNCHANGED <<normalWakeSent, wakeupLost, childHasTask, childThrottled,
                   groupOnParent, inSaveRestore, pickBugHit>>

ConcurrentNormalWakeup ==
    /\ taskState = "RTLOCK_WAIT"
    /\ savedState = "INTERRUPTIBLE"
    /\ ~normalWakeSent
    /\ normalWakeSent' = TRUE
    /\ savedState'     = IF BrokenSavedState THEN savedState ELSE "RUNNING"
    /\ UNCHANGED <<taskState, wakeupLost, childHasTask, childThrottled,
                   groupOnParent, inSaveRestore, pickBugHit>>

AcquireRtLockAndRestoreState ==
    /\ taskState = "RTLOCK_WAIT"
    /\ savedState # "NONE"
    /\ taskState'      = savedState
    /\ savedState'     = "NONE"
    /\ wakeupLost'     = (wakeupLost \/ (normalWakeSent /\ savedState # "RUNNING"))
    /\ normalWakeSent' = FALSE
    /\ UNCHANGED <<childHasTask, childThrottled, groupOnParent, inSaveRestore, pickBugHit>>

NormalWakeupOutsideLock ==
    /\ taskState = "INTERRUPTIBLE"
    /\ savedState = "NONE"
    /\ taskState' = "RUNNING"
    /\ UNCHANGED <<savedState, normalWakeSent, wakeupLost, childHasTask,
                   childThrottled, groupOnParent, inSaveRestore, pickBugHit>>

\* --- Part 2: RT_GROUP_SCHED throttle + migrate_disable_switch DEQUEUE_SAVE/ENQUEUE_RESTORE ---

ThrottleChildRtRq ==
    /\ childHasTask
    /\ ~childThrottled
    /\ ~inSaveRestore
    /\ childThrottled' = TRUE
    /\ groupOnParent'  = FALSE  \* throttle dequeues group rt_se from parent rt_rq
    /\ UNCHANGED <<taskState, savedState, normalWakeSent, wakeupLost,
                   childHasTask, inSaveRestore, pickBugHit>>

UnthrottleChildRtRq ==
    /\ childThrottled
    /\ ~inSaveRestore
    /\ childThrottled' = FALSE
    /\ groupOnParent'  = childHasTask
    /\ UNCHANGED <<taskState, savedState, normalWakeSent, wakeupLost,
                   childHasTask, inSaveRestore, pickBugHit>>

\* migrate_disable_switch(): DEQUEUE_SAVE on a task belonging to child rt_rq
DequeueSaveTask ==
    /\ childHasTask
    /\ ~inSaveRestore
    /\ inSaveRestore' = TRUE
    /\ childHasTask'  = FALSE
    /\ groupOnParent' = FALSE
    /\ UNCHANGED <<taskState, savedState, normalWakeSent, wakeupLost,
                   childThrottled, pickBugHit>>

\* migrate_disable_switch(): ENQUEUE_RESTORE (kernel/sched/rt.c:1344-1362)
EnqueueRestoreTask ==
    /\ inSaveRestore
    /\ inSaveRestore' = FALSE
    /\ childHasTask'  = TRUE
    /\ groupOnParent' = IF CheckThrottledOnRestore
                        THEN ~childThrottled
                        ELSE TRUE  \* v7.4-rc5 bug: re-enqueues throttled child rt_se on parent!
    /\ UNCHANGED <<taskState, savedState, normalWakeSent, wakeupLost,
                   childThrottled, pickBugHit>>

\* pick_task_rt() (kernel/sched/rt.c:1694): sees groupOnParent = TRUE,
\* descends into child rt_rq; if childThrottled = TRUE -> BUG()!
PickTaskRt ==
    /\ groupOnParent
    /\ ~inSaveRestore
    /\ pickBugHit' = (pickBugHit \/ childThrottled)
    /\ UNCHANGED <<taskState, savedState, normalWakeSent, wakeupLost,
                   childHasTask, childThrottled, groupOnParent, inSaveRestore>>

Next ==
    \/ PrepareSleepInterruptible
    \/ EnterRtLockWait
    \/ ConcurrentNormalWakeup
    \/ AcquireRtLockAndRestoreState
    \/ NormalWakeupOutsideLock
    \/ ThrottleChildRtRq
    \/ UnthrottleChildRtRq
    \/ DequeueSaveTask
    \/ EnqueueRestoreTask
    \/ PickTaskRt

Spec == Init /\ [][Next]_vars

SavedWakeupPreserved == ~wakeupLost

NoThrottledChildPickedBug ==
    /\ ~pickBugHit
    /\ groupOnParent => ~childThrottled

Safety ==
    /\ SavedWakeupPreserved
    /\ NoThrottledChildPickedBug

=============================================================================
