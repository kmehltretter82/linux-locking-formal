# TLA+ model of the push stoppers against CPU hotplug

Tree: v7.4-rc5 with peterz/queue.git sched/urgent at 22bdf9cf90ec
(Cfg1-8), tip sched/urgent at 6b4390894767 (Cfg9-19). The module header
maps every action to the kernel source and explains the RCU and
grace-period reasoning; [`../ANALYSIS.md`](../ANALYSIS.md) walks through
the counterexample.

## Files

| File | What it is |
|---|---|
| `SchedHotplugPush.tla` | the model |
| `Cfg<N>_<what>.cfg` | TLC configurations, the first line says what to expect |
| `check.sh`, `check-all.sh` | run one or all configurations, logs land in `logs/` |
| `RESULTS.txt` | the summary of the last run of every configuration |
| `traces/` | the counterexample of every configuration that expects one |

## Switches

| Constant | Meaning |
|---|---|
| `Mode` | where the stopper selects: `direct_move_pre_rqlock` before rq_lock(), then move_queued_task() (sched/urgent, tip); `recheck_in_migrate_task` before rq_lock(), then __migrate_task() rechecks (v7.4-rc5); `select_after_rqlock` right after rq_lock() (Peter's diff); `select_under_rqlock` after the checks; `select_under_rqlock_skipclock` after the checks, between rq_clock_start_loop_update() and rq_clock_stop_loop_update() |
| `PushKind` | `npc`: sched_non_preferred_cpu_push_stop() on non-preferred A while C is unplugged; `balance`: __balance_push_cpu_stop() on the CPU being unplugged |
| `EnableMigrateDisable` | p may enter and leave a migrate_disable() section without a lock |
| `IsUnboundKthread` | p is an unbound FAIR kthread rather than a user task |
| `PrevHotplugRecent` | another hotplug operation ended shortly before, so cpus_write_lock() does not wait for a grace period |
| `G1WaitsPasses` | the grace period of that operation waits for the balance passes |
| `ModelFallback` | the cpuset fallback of __select_fallback_rq(), affinity changes that move a queued p, and the lock and clock checks |

## Invariants

| Invariant | Says |
|---|---|
| `NoMoveToOfflineRq` | move_queued_task() never moves p onto a CPU whose runqueue is offline |
| `NoStrandedTaskOnDyingCpu` | sched_cpu_dying() never finds p on the dying CPU |
| `NoSelfMoveToNpc` | the npc push never moves p to A itself when an allowed preferred CPU exists |
| `NoUnlockedRqEdit` | do_set_cpus_allowed() runs with the lock of task_rq(p) held, as its lockdep_assert_rq_held() demands |
| `NoDoubleClockUpdate` | no rq_lock() section updates the rq clock twice (WARN_DOUBLE_CLOCK) |
| `NoFallbackUnderStopperRqLock` | a probe that has to fail: it shows the stopper does reach the cpuset fallback under its own rq lock |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a
violation (`RESULTS.txt` has the times).

| Configuration | Mode | Push | Other | Invariants | Expected and found | Distinct states |
|---|---|---|---|---:|---|---:|
| [`Cfg1_NormalHotplugSafe`](Cfg1_NormalHotplugSafe.cfg) | `direct_move_pre_rqlock` | `npc` | no migrate_disable() | 2 | pass | 45,564 |
| [`Cfg2_NpcPush_MigrateDisableABA`](Cfg2_NpcPush_MigrateDisableABA.cfg) | `direct_move_pre_rqlock` | `npc` | — | 1 | violation of `NoStrandedTaskOnDyingCpu` ([trace](traces/Cfg2_NpcPush_MigrateDisableABA.txt)) | 59,881 |
| [`Cfg3_NpcPush_UnderRqLockSafe`](Cfg3_NpcPush_UnderRqLockSafe.cfg) | `select_under_rqlock` | `npc` | — | 3 | pass | 41,994 |
| [`Cfg4_NpcPush_MigrateTaskRecheckSafe`](Cfg4_NpcPush_MigrateTaskRecheckSafe.cfg) | `recheck_in_migrate_task` | `npc` | — | 2 | pass | 62,224 |
| [`Cfg5_BalancePush_DirectMoveSafe`](Cfg5_BalancePush_DirectMoveSafe.cfg) | `direct_move_pre_rqlock` | `balance` | — | 2 | pass | 13,408 |
| [`Cfg6_UnboundKthread_NpcABA`](Cfg6_UnboundKthread_NpcABA.cfg) | `direct_move_pre_rqlock` | `npc` | kthread | 1 | violation of `NoStrandedTaskOnDyingCpu` ([trace](traces/Cfg6_UnboundKthread_NpcABA.txt)) | 59,881 |
| [`Cfg7_NpcPush_NoPrecedingHotplugSafe`](Cfg7_NpcPush_NoPrecedingHotplugSafe.cfg) | `direct_move_pre_rqlock` | `npc` | no preceding hotplug | 1 | pass | 34,530 |
| [`Cfg8_NpcPush_PrevGpWaitsForPassesSafe`](Cfg8_NpcPush_PrevGpWaitsForPassesSafe.cfg) | `direct_move_pre_rqlock` | `npc` | G1 waits | 1 | pass | 45,632 |
| [`Cfg9_NpcPush_SelectAfterRqLock_UnlockedRqEdit`](Cfg9_NpcPush_SelectAfterRqLock_UnlockedRqEdit.cfg) | `select_after_rqlock` | `npc` | fallback | 1 | violation of `NoUnlockedRqEdit` ([trace](traces/Cfg9_NpcPush_SelectAfterRqLock_UnlockedRqEdit.txt)) | 6,472 |
| [`Cfg10_NpcPush_SelectAfterRqLock_NoABASafe`](Cfg10_NpcPush_SelectAfterRqLock_NoABASafe.cfg) | `select_after_rqlock` | `npc` | fallback | 2 | pass | 85,520 |
| [`Cfg11_BalancePush_SelectAfterRqLock_DoubleClock`](Cfg11_BalancePush_SelectAfterRqLock_DoubleClock.cfg) | `select_after_rqlock` | `balance` | fallback | 1 | violation of `NoDoubleClockUpdate` ([trace](traces/Cfg11_BalancePush_SelectAfterRqLock_DoubleClock.txt)) | 378 |
| [`Cfg12_BalancePush_SelectInChecks_DoubleClock`](Cfg12_BalancePush_SelectInChecks_DoubleClock.cfg) | `select_under_rqlock` | `balance` | fallback | 1 | violation of `NoDoubleClockUpdate` ([trace](traces/Cfg12_BalancePush_SelectInChecks_DoubleClock.txt)) | 378 |
| [`Cfg13_NpcPush_SelectInChecksSkipClockSafe`](Cfg13_NpcPush_SelectInChecksSkipClockSafe.cfg) | `select_under_rqlock_skipclock` | `npc` | fallback | 5 | pass | 63,840 |
| [`Cfg14_BalancePush_SelectInChecksSkipClockSafe`](Cfg14_BalancePush_SelectInChecksSkipClockSafe.cfg) | `select_under_rqlock_skipclock` | `balance` | fallback | 5 | pass | 11,312 |
| [`Cfg15_UnboundKthread_SelectInChecksSkipClockSafe`](Cfg15_UnboundKthread_SelectInChecksSkipClockSafe.cfg) | `select_under_rqlock_skipclock` | `npc` | kthread, fallback | 5 | pass | 63,840 |
| [`Cfg16_BalancePush_SelectInChecksSkipClock_FallbackReached`](Cfg16_BalancePush_SelectInChecksSkipClock_FallbackReached.cfg) | `select_under_rqlock_skipclock` | `balance` | fallback | 1 | violation of `NoFallbackUnderStopperRqLock` ([trace](traces/Cfg16_BalancePush_SelectInChecksSkipClock_FallbackReached.txt)) | 378 |
| [`Cfg17_NpcPush_TipWithFallback_ABA`](Cfg17_NpcPush_TipWithFallback_ABA.cfg) | `direct_move_pre_rqlock` | `npc` | fallback | 1 | violation of `NoStrandedTaskOnDyingCpu` ([trace](traces/Cfg17_NpcPush_TipWithFallback_ABA.txt)) | 95,524 |
| [`Cfg18_NpcPush_TipWithFallback_LockAndClockSafe`](Cfg18_NpcPush_TipWithFallback_LockAndClockSafe.cfg) | `direct_move_pre_rqlock` | `npc` | fallback | 2 | pass | 97,746 |
| [`Cfg19_BalancePush_TipWithFallbackSafe`](Cfg19_BalancePush_TipWithFallbackSafe.cfg) | `direct_move_pre_rqlock` | `balance` | fallback | 5 | pass | 15,532 |

## Abstractions

- Each balance pass is one boolean, and may end at the moment it pulls p,
  the least constraining choice for RCU.
- Preemption of p while migration is disabled is left out. It points
  p->cpus_ptr at the current CPU, and the migrate_enable() after it then
  takes p->pi_lock, which the stopper holds.
- Any allowed CPU may be selected. In the kernel C is only chosen if it
  is the first online CPU in A's node that p->cpus_mask allows.
- Only the grace periods G1 and G2 are in the model, and time is not.
  The counterexample needs A's stopper to stall between
  select_fallback_rq() and rq_lock() for the rest of C's
  synchronize_rcu() and the teardown up to stop_machine(), and two balance
  passes to stall for about a tick. In practice that is vCPU preemption by
  the host.
- migration_cpu_stop() is not modelled.
