# Peter's 2026-12-04 diff: __select_fallback_rq() right after rq_lock()

Peter's reply of 2026-12-04 13:44 (<20261204124434.GT2668804@noisy.programming.kicks-ass.net>)
proposes `peter-1344.diff`: in `__balance_push_cpu_stop()` and
`sched_non_preferred_cpu_push_stop()`, call `__select_fallback_rq()` under
`rq_lock()`, before the `task_rq(p) == rq && task_on_rq_queued(p)` checks.

Kernels: tip `sched/urgent` at 6b4390894767 (core.c blob 514c4b529024, the
diff's base), x86_64 defconfig + kvm_guest + PREFERRED_CPU + PREEMPT_LAZY +
PROVE_LOCKING, gcc 13.3, built on a GCP n2-standard-16 VM and booted in
KVM with `-smp 4`. Variants (`apply.py`):

| variant     | where the CPU is chosen |
|-------------|-------------------------|
| `base`      | tip as is: `select_fallback_rq()` before `rq_lock()` |
| `peter`     | `peter-1344.diff` |
| `after`     | `__select_fallback_rq()` under `rq_lock()`, inside the checks |
| `afterskip` | as `after`, bracketed by `rq_clock_start_loop_update()`/`rq_clock_stop_loop_update()` |

## Test A: offline a CPU while a task pinned to it runs (no injected delays)

`init-a`: `echo WARN_DOUBLE_CLOCK > /sys/kernel/debug/sched/features`,
`taskset 2 sh -c 'while :; do :; done' &`, `echo 0 > /sys/devices/system/cpu/cpu1/online`.
`balance_push()` pushes the shell through `__balance_push_cpu_stop()`, which
takes the cpuset fallback (`process N (sh) no longer affine to cpu1`). The
fallback's `sched_change_begin()` updates the rq clock; with the select under
`rq_lock()`, the stopper's own `update_rq_clock()` is then the second update.

| variant     | runs | WARNING at kernel/sched/core.c:909 (update_rq_clock, WARN_DOUBLE_CLOCK) |
|-------------|------|------|
| `base`      | 2 | 0/2 |
| `peter`     | 2 | 2/2, from `__balance_push_cpu_stop()` |
| `after`     | 2 | 2/2, from `sched_change_begin()` in the fallback |
| `afterskip` | 2 | 0/2 |

WARN_DOUBLE_CLOCK is off by default. tip's `migration_cpu_stop()` has the same
order (`__select_fallback_rq()`, then `update_rq_clock()`); that path was not
tested here.

## Test B: npc push stopper reaches the fallback after p left its rq

`npcf.c` + `init-b`: A=CPU2 (made non-preferred), Y=CPU1 (offlined), Z=CPU3.
p is a busy kthread on A with mask {A,Z}. Steps, held in place by hooks:

1. Offlining Y takes `cpus_write_lock()`; only then A's tick queues the npc
   push for p. A's stopper waits before `p->pi_lock` (stands in for a vCPU
   preemption of A).
2. Still in `_cpu_down()`, p's mask is set to {Y}. p is queued on A but not
   running, so `affine_move_task()` moves it to Y.
3. `sched_cpu_deactivate(Y)` clears Y from `cpu_active_mask` and then waits
   before `synchronize_rcu()` until A's stopper is done, so that Y's own
   `balance_push()` does not move p first.
4. A's stopper continues: p is on CPU1, mask {1}, CPU1 inactive and dying.

| variant     | runs | result |
|-------------|------|--------|
| `base`      | 3 | 0 warnings; `select_fallback_rq()` takes CPU1's rq lock for the fallback, A then bails out |
| `peter`     | 3 | 3/3: 10 lockdep assertions (`kernel/sched/sched.h:1729`, `lockdep_assert_rq_held()`) on CPU2 in `do_set_cpus_allowed()`, `sched_change_begin()`, `update_rq_clock()`, `update_se()`, `update_load_avg()`, `sched_change_end()`: CPU2 dequeues/enqueues p on CPU1's runqueue holding only CPU2's rq lock |
| `after`     | 3 | 0 warnings; checks fail, no select; Y's `balance_push()` does the fallback later |
| `afterskip` | 3 | 0 warnings, same as `after` |

First splat (peter, b-1):

```
npcf: A=CPU2 stopper continues: p on CPU1, CPU1 active=0 dying=1, p mask 1
WARNING: kernel/sched/sched.h:1729 at do_set_cpus_allowed+0x8d/0xa0, CPU#2: migration/2/28
Stopper: sched_non_preferred_cpu_push_stop+0x0/0x2d0 <- sched_tick+0x260/0x2e0
Call Trace:
 __set_cpus_allowed_force+0x35/0x70
 cpuset_cpus_allowed_fallback+0x12b/0x1d0
 __select_fallback_rq+0x23f/0x400
 sched_non_preferred_cpu_push_stop+0xd3/0x2d0
 cpu_stopper_thread+0xa0/0x150
```

In this test CPU1 sits in the hook while CPU2 edits its runqueue, so the
unlocked updates do not collide with anything; without the hook CPU1 would be
running its hotplug thread and `balance_push()` at that time. All guests
finished the offline with rc=0 and powered off (the `peter` b logs lack the
`GUEST_DONE` marker only because it was lost in the console output just
before "reboot: Power down").

## Model

[`SchedHotplugPush.tla`](../../tla/SchedHotplugPush.tla) models the same four variants
(`ModelFallback = TRUE`): Cfg9 finds the `peter` lockdep case and Cfg11 its
double clock update, Cfg12 the double clock update of `after`; Cfg13-15 pass
`afterskip` for both stoppers; Cfg17 still finds the original race in `base`.

## Files

- `peter-1344.diff` Peter's diff as posted
  (<https://lore.kernel.org/all/20261204124434.GT2668804@noisy.programming.kicks-ass.net/>),
  `select-in-checks.diff` (`after`) and `select-in-checks-skipclock.diff`
  (`afterskip`) the same variants as plain diffs without the hooks; all three
  apply to tip's `core.c` blob 514c4b529024
- `apply.py` variant + hooks, `npcf.c` hook module, `init-common`, `init-a`,
  `init-b`, `vm.sh setup|build|run <runs-a> <runs-b>`
- `results-run1/res/<variant>/{a,b}-N.log` serial logs, `results-run1/art/<variant>/`
  `.config` and the source diff of each kernel, `results-run1/log-run1.txt`
- In each log's `Linux version` line the build user and host were replaced
  by `build@vm` before publishing (the host name contained the GCP project
  ID). No other line was changed.
