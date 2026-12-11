# TLA+ model of RT group run-list bookkeeping

Tree: v7.4-rc6 (`292ac9b693fa`). tip `sched/core` at `af472be82873` has
the same enqueue and dequeue code; its `rt.c` diff only changes how
`rq->rd` is read. The module header maps every operator to a function in
`kernel/sched/rt.c`, `core.c` or `syscalls.c`.
[`../README.md`](../README.md) has the runtime reproduction and the fix.

The model is one CPU with the root `rt_rq`, one child group G and G's
scheduling entity in the root. G holds H, a `SCHED_FIFO` task, and L, a
task that is `SCHED_OTHER` or `SCHED_FIFO` and can be PI-boosted to its RT
priority. P is an optional `SCHED_FIFO` task in the root group. Each kernel
function on the enqueue and dequeue path is a TLA+ operator on one record
`s`: `__enqueue_rt_entity()`, `__dequeue_rt_entity()`,
`__delist_rt_entity()`, `dequeue_rt_stack()`, `enqueue_rt_entity()`,
`dequeue_rt_entity()`, `enqueue_top_rt_rq()`, `dequeue_top_rt_rq()`,
`inc_rt_tasks()` and `dec_rt_tasks()`. Every action is one `rq->lock`
section, and the invariants hold between actions, where
`pick_task_rt()` can run.

## Files

| File | What it is |
|---|---|
| `RtGroupPick.tla` | the model |
| `Cfg<N>_<what>.cfg` | TLC configurations; the first line says what to expect |
| `check.sh`, `check-all.sh` | run one or all configurations; logs go to `logs/` |
| `RESULTS.txt` | summary of the last run of every configuration |
| `traces/` | the counterexample of every configuration that expects one |

## Switches

| Constant | Meaning |
|---|---|
| `Fix` | `none`: v7.4-rc6 and tip `sched/core`. `relist`: `__enqueue_rt_entity()` lists an entity that is not on a list, also for `ENQUEUE_RESTORE` without `ENQUEUE_MOVE` (the proposed fix). `keep_listed`: the throttled branch delists only on a real move, so a SAVE/RESTORE pair never takes the group off its list (the alternative). |
| `EnableSaveRestore` | `set_user_nice()`, `do_set_cpus_allowed()` and, on `PREEMPT_RT`, `migrate_disable_switch()`: a `DEQUEUE_SAVE`/`ENQUEUE_RESTORE` pair on H or L |
| `EnableSetsched` | `__sched_setscheduler()` moves L between `SCHED_OTHER` and `SCHED_FIFO` at the priority it is boosted to; `DEQUEUE_MOVE` is dropped while L is boosted, because its effective priority does not change |
| `WithPreempter` | P exists and can wake up and block |

Always enabled: H wakes and blocks; G throttles (`sched_rt_runtime_exceeded()`)
and unthrottles (`do_sched_rt_period_timer()`) at any time; L is boosted
and unboosted (`rt_mutex_setprio()`).

## Invariants

| Invariant | Says |
|---|---|
| `NoPickBug` | if `rq->rt.rt_queued` is set, neither `BUG_ON(idx >= MAX_RT_PRIO)` nor `WARN_ON_ONCE(list_empty(queue))` in `pick_next_rt_entity()` fires, on the root or in G |
| `ListedIffQueued` | an entity is on a run list iff it is queued (`on_list == on_rq`) |
| `ThrottledGroupNotListed` | a throttled group is not on the root's run list |
| `BitmapMatchesQueues` | a priority bit is set iff its list is not empty |
| `CountsMatch` | `rt_nr_running`, `rt_nr_boosted` and `rt_queued` match the queued entities |
| `NoListWarning` | no `WARN_ON_ONCE(on_list)` or `WARN_ON_ONCE(!on_list)` in the list helpers |

## Results

TLC 2.19 (`tla2tools.jar` pinned in `TOOLCHAIN.lock`), OpenJDK 21.

| Configuration | Fix | Triggers | Expected and found | Distinct states |
|---|---|---|---|---:|
| [`Cfg1_V74rc6_NoSaveOnlyRequeueSafe`](Cfg1_V74rc6_NoSaveOnlyRequeueSafe.cfg) | none | P, no SAVE-only requeue | pass, all 6 invariants | 16 |
| [`Cfg2_V74rc6_SaveRestore_PickBug`](Cfg2_V74rc6_SaveRestore_PickBug.cfg) | none | SAVE/RESTORE | violation of `NoPickBug` ([trace](traces/Cfg2_V74rc6_SaveRestore_PickBug.txt)) | 9 |
| [`Cfg3_V74rc6_SaveRestore_GroupDelisted`](Cfg3_V74rc6_SaveRestore_GroupDelisted.cfg) | none | SAVE/RESTORE | violation of `ListedIffQueued` ([trace](traces/Cfg3_V74rc6_SaveRestore_GroupDelisted.txt)) | 9 |
| [`Cfg4_V74rc6_Setsched_PickBug`](Cfg4_V74rc6_Setsched_PickBug.cfg) | none | setscheduler | violation of `NoPickBug` ([trace](traces/Cfg4_V74rc6_Setsched_PickBug.txt)) | 17 |
| [`Cfg5_Relist_AllTriggersSafe`](Cfg5_Relist_AllTriggersSafe.cfg) | relist | all, with P | pass, all 6 invariants | 32 |
| [`Cfg6_KeepListed_SaveRestoreSafe`](Cfg6_KeepListed_SaveRestoreSafe.cfg) | keep_listed | SAVE/RESTORE, with P | pass, all 6 invariants | 16 |
| [`Cfg7_KeepListed_Setsched_ThrottledListed`](Cfg7_KeepListed_Setsched_ThrottledListed.cfg) | keep_listed | setscheduler | violation of `ThrottledGroupNotListed` ([trace](traces/Cfg7_KeepListed_Setsched_ThrottledListed.txt)) | 15 |
| [`Cfg8_KeepListed_Setsched_PickBug`](Cfg8_KeepListed_Setsched_PickBug.cfg) | keep_listed | setscheduler | violation of `NoPickBug` ([trace](traces/Cfg8_KeepListed_Setsched_PickBug.txt)) | 21 |

The state space is small. Whenever the bookkeeping is right, it is fixed
by five control bits: H queued, P queued, the throttle, L's policy and
L's boost. L's class follows from the last two. A correct variant
therefore has at most 2^5 distinct states.

## The counterexamples

`Cfg2` is the path of the QEMU crash, in four steps:

1. H wakes up; G is queued and listed on the root at H's priority.
2. G throttles. Nothing in G is boosted, so `sched_rt_rq_dequeue()`
   dequeues and delists G.
3. L is boosted. G has a boosted task again, so `rt_rq_throttled()` is
   false. `enqueue_rt_entity(L, ENQUEUE_RESTORE | ENQUEUE_MOVE)` lists G
   again.
4. A SAVE/RESTORE requeue of L. `dequeue_rt_entity(L, DEQUEUE_SAVE)`
   drops `rt_nr_boosted` to 0. Its re-enqueue of G then sees a throttled
   group and delists it. `enqueue_rt_entity(L, ENQUEUE_RESTORE)` raises
   `rt_nr_boosted` back to 1, so G is no longer throttled. But
   `move_entity()` is false, so G is queued (`on_rq = 1`, the root's
   `rt_nr_running = 2`, `rt_queued = 1`) without being listed. The root
   bitmap is empty.

`Cfg4` and `Cfg8` reach the same state without any `nice()`. L is boosted
and switched to `SCHED_FIFO` at the boosting priority, so it no longer
counts as boosted. L's own run time throttles G, which is dequeued and
delisted. L is then switched back to `SCHED_OTHER`. Its boost now counts
again, and the `ENQUEUE_RESTORE` unthrottles G without listing it. The
`keep_listed` alternative cannot help here, because G was never on a list
to keep. `Cfg7` shows that the same alternative leaves a throttled G on the
root's list when the SAVE side unthrottles and the RESTORE side throttles.
Only `relist` passes everything (`Cfg5`).

## Abstractions

- One CPU, one group level. Nested groups repeat the same
  `__enqueue_rt_entity()` step one level up.
- Runtime accounting is a nondeterministic throttle and unthrottle, which
  includes every real timing.
- The waiter that boosts L has L's RT priority, so `sched_setscheduler()`
  to that priority keeps the effective priority. That is the case where
  the kernel drops `DEQUEUE_MOVE`. For the same reason, boosting or
  unboosting a `SCHED_FIFO` L changes no priority, and
  `rt_mutex_setprio()` returns without a requeue.
- Push/pull, `cpupri`, `rr_nr_running`, the rq's `nr_running` and L's
  `SCHED_OTHER` side are not modelled.
