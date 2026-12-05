# Scheduler push stoppers against CPU hotplug

Status: queued in tip sched/urgent (6b4390894767), as modelled. The push
stoppers there still call select_fallback_rq() before rq_lock(), and the
race below is still found (Cfg17). Where to call __select_fallback_rq()
instead is proposed and discussed on LKML, nothing is applied yet.

__balance_push_cpu_stop() and sched_non_preferred_cpu_push_stop() ("npc")
push a task off a CPU from that CPU's stopper. The sched/urgent series
that ends in "sched: Plug hole in set_cpus_allowed_ptr()" drops their
is_cpu_allowed() recheck in __migrate_task(), since the CPU
select_fallback_rq() returns is allowed by construction. The stoppers
select under p->pi_lock but before rq_lock(), and p->pi_lock does not
keep p->migration_disabled stable: migrate_disable() and
migrate_enable() change it without a lock, and is_cpu_allowed() lets a
migration-disabled task onto any online CPU, a dying one included.

The model has four CPUs, one task and one hot-unplug, with lockless
migrate_disable(), balance passes that computed their CPU mask earlier,
active balancing, the RCU grace periods of the hotplug code, and both
stoppers. Every variant of the stopper is a value of `Mode`. With
`ModelFallback` the cpuset fallback of __select_fallback_rq() is in the
model too, with checks for the lock it needs and for a second rq clock
update.

Tree: v7.4-rc5 (fe6ff8d5d675) with peterz/queue.git sched/urgent at
22bdf9cf90ec for Cfg1-8, tip sched/urgent at 6b4390894767 (core.c blob
514c4b529024) for Cfg9-19.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `SchedHotplugPush`, 19 configurations |
| QEMU/KVM | [`qemu/`](qemu/README.md) | the race on a running kernel, held in place by injected busy-waits, and Peter Zijlstra's diff of 2026-12-04 with two alternatives on tip ([`qemu/peterz-diff-20261204/`](qemu/peterz-diff-20261204/README.md)) |
| Lean 4 | [`FieldStabilization.lean`](../../../proofs/lean/FieldStabilization.lean) | which inputs of is_cpu_allowed() stay stable under p->pi_lock, and under p->pi_lock plus the rq lock ([`ANALYSIS.md`](ANALYSIS.md) section 6 says what it does not show) |

[`ANALYSIS.md`](ANALYSIS.md) has the interleaving step by step, the
timing it needs, the corrections to an earlier version of the model, and
the source references.

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| A task inside a migrate_disable() section when the npc stopper selects can be moved onto the CPU being unplugged after stop_machine() was queued there, and sched_cpu_dying() finds it. User tasks and unbound kthreads alike. | Cfg2, Cfg6, Cfg17 (tip); QEMU with injected delays: 5 of 5 runs warned and the offline did not return | open in tip |
| v7.4-rc5, with the recheck, does not have it | Cfg4 | — |
| __balance_push_cpu_stop() does not have it: one CPU is unplugged at a time, and active balance towards an inactive CPU is refused | Cfg5, Cfg19 | — |
| Selecting under rq_lock() after the task_rq(), queued and migration-disabled checks closes the window | Cfg3; QEMU: 3 of 3 runs moved p to an active CPU | proposed |
| Peter's diff (select right after rq_lock(), before the checks) closes the window as well. But when p has already left this rq and has no allowed CPU, the cpuset fallback changes p on task_rq(p) with only this rq locked. | Cfg10 (window closed), Cfg9; QEMU test B: lockdep assertions in 3 of 3 runs | proposed, not applied |
| With p still on this rq, the fallback updates the rq clock and update_rq_clock() runs a second time in the same section (WARN_DOUBLE_CLOCK). Selecting inside the checks, after update_rq_clock(), has the same problem the other way round. | Cfg11, Cfg12; QEMU test A: 2 of 2 runs each | proposed, not applied |
| Selecting inside the checks between rq_clock_start_loop_update() and rq_clock_stop_loop_update() passes all five invariants, and the fallback is reached there | Cfg13-15, Cfg16; QEMU: no warning in either test | proposed |

## Not modelled

- migration_cpu_stop(), which in tip also calls __select_fallback_rq()
  before update_rq_clock().
- More than one task or one hotplug operation, PREEMPT_RT, preemption of
  p inside its migrate-disabled section, and time.
- The order in which select_fallback_rq() walks the CPUs: any allowed CPU
  may be chosen.

The full list is in the module header and in [`tla/README.md`](tla/README.md).
