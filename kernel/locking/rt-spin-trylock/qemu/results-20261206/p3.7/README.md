# P3.7 runtime evidence — 2026-12-06

Widening the `/proc/lockdep` reflexive closure of `rt_mutex` `wait_lock` (`_T->lock`) from P3.2.2 to the three lock classes P3.2.2 named as missing in `DETECTION.md`:

- `rt_rq->rt_runtime_lock` (`CONFIG_RT_GROUP_SCHED`, `p37=rtg`),
- `sg_policy->update_lock` (`CONFIG_CPU_FREQ_GOV_SCHEDUTIL` + `acpi-cpufreq` with QEMU SSDT P-states, `p37=sugov`),
- `dsq->lock` (`CONFIG_SCHED_CLASS_EXT` with `tools/sched_ext/scx_simple`, `p37=scx`).

Every closure statement below is complete for the captured `/proc/lockdep` graph only, not for all executions of the kernel.

## Instance

- `p37-20261206`, project `lean-complexity-20261101`, zone `us-central1-a`, `n2-standard-16` Spot, nested virtualization, 100 GB `pd-balanced`, Ubuntu 24.04.5 LTS.
- Created `2026-12-06T21:52:49Z` (`2026-12-06T13:52:49.454-08:00`), `maxRunDuration` 21600 s, termination action `DELETE`.
- Host tools (`vm/vm-env.txt`, `tools-versions.txt`): QEMU 8.2.2, GCC 13.3.0, Clang 18.1.3, GDB 15.1, ACPICA `iasl`, BusyBox 1.36.1.

## Kernel and inputs

- Clean `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`, `kernels/source-commit.txt`, `src-status.txt` empty).
- Lockdep config (`kernels/config-v74rc5p37-lockdep`): the P3.2.2 lockdep config plus `p3_7/kernel-options.txt` (`config-vs-p3.2.2.diff`: `CONFIG_RT_GROUP_SCHED=y`, `# CONFIG_RT_GROUP_SCHED_DEFAULT_DISABLED is not set`, `CONFIG_SCHED_CLASS_EXT=y`, `CONFIG_EXT_GROUP_SCHED=y`, `CONFIG_EXT_SUB_SCHED=y`, `CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y`).
- Input SHA-256 (`kernels/sha256-v74rc5p37.txt`, `inputs-graph.sha256`):
  - `bzImage-lockdep`: `0fefb0119213fbfc7bb2d6324a13b0167c60a0098052ad9031851bc189260617`
  - `vmlinux-lockdep`: `96cf6156e161c5440f243896c4123ba709a2c6e37ea6042863aded921db7a584`
  - `config-v74rc5p37-lockdep`: `544aacfb7f018a53f794e5b8e4de16d1283fb8591fc6ed6653336a56c986c5d1`
  - `initramfs-p3-7.cpio.gz`: `161a7a19bc4d05fbd4f4e4d9721007070441d4546dec9a073b1bc04e5e759ba2`
  - `cpufreq-ssdt.aml`: `edbf9b65b3fcbe4924289a4e094d2b9c8edf32d672ae7e4f41be2178038460ca`

## Smoke checks

All three functional smoke boots (`smoke-rtg`, `smoke-scx`, `smoke-sugov`) passed (`pass=1, hang=0, circular_lockdep=0` each) and verified that the targeted subsystem actually ran:

- `smoke-rtg`: `P37_RTG: root 1000000 work 300000 rtg 50000/1000000`, two `rt_hog` `SCHED_FIFO` priority-5 tasks in cgroup v1 `/rtg`, `P37_RTG_THROTTLED: 1` (`sched: RT throttling activated`).
- `smoke-scx`: `P37_SCX: pid=147 state=enabled ops=simple`, still enabled after the workload (`P37_SCX_AFTER: state=enabled`), cleanly disabled on exit (`P37_SCX_STOPPED: state=disabled`).
- `smoke-sugov`: `P37_CPUFREQ: driver=acpi-cpufreq governor=schedutil cpus=0 1 2 3 freqs=2000000,1500000,1000000,`, `P37_CPUFREQ_CUR: 2000000`.

## Recorded `/proc/lockdep` graph captures

All recorded boots ran `repro_mode=lockdep-graph repro_dur=30 no_hash_pointers` (non-allocating `on_sched_switch_noalloc` + P3.2 slab churn + fork loops + 3-thread PI-futex chain) with `p37={base,rtg,scx,sugov}`.

| Group | Recorded boots | Passed | Crashed / hung | Printed-edge closure of `_T->lock` | New classes vs P3.2.2 (12 classes) |
|---|---:|---:|---:|---:|---|
| `graph-base` | 2 | 2 | 0 | 14 (both boots) | `&rt_b->rt_runtime_lock`, `&rt_rq->rt_runtime_lock` |
| `graph-rtg` + `diag-rtg` | 6 (2 + 4) | 2 | 4 (`kernel BUG at kernel/sched/rt.c:1694`) | 14 (both passing boots, byte-identical `closure.tsv`) | `&rt_b->rt_runtime_lock`, `&rt_rq->rt_runtime_lock` |
| `graph-sugov` | 2 | 2 | 0 | 15 (both boots) | above + `&sg_policy->update_lock` |
| `graph-scx` | 2 | 2 | 0 | 16 (both boots) | above + `&dsq->lock`, `scx_sched_lock` |

Union across all passing P3.7 boots: **17 classes** (max depth 3 from `_T->lock`, witness self-check PASS on every passing boot, 0 additional classes from graph-only chain order):

1. `_T->lock` (depth 0, seed in `rtmutex_api.c`)
2. `&p->pi_lock` (depth 1)
3. `&rq->__lock`, `&rq->__lock/1`, `&cfs_rq->removed.lock` (depth 2)
4. `hrtimer_bases.lock`, `&mm->mm_cid.lock`, `&cfs_b->lock`, `&dl_b->lock`, `&cp->lock`, `&rd->rto_lock`, `&____s->seqcount` (depth 3, already in P3.2.2)
5. `&rt_b->rt_runtime_lock`, `&rt_rq->rt_runtime_lock` (depth 3, added by `CONFIG_RT_GROUP_SCHED` in `base`, `rtg`, `sugov`, `scx`)
6. `&sg_policy->update_lock` (depth 3, added by `sugov`)
7. `&dsq->lock`, `scx_sched_lock` (depth 3, added by `scx`)

Witness paths (all depth 3 via `_T->lock -> &p->pi_lock -> &rq->__lock -> <class>`):
- `_T->lock -> &p->pi_lock -> &rq->__lock -> &rt_b->rt_runtime_lock`
- `_T->lock -> &p->pi_lock -> &rq->__lock -> &rt_rq->rt_runtime_lock`
- `_T->lock -> &p->pi_lock -> &rq->__lock -> &sg_policy->update_lock`
- `_T->lock -> &p->pi_lock -> &rq->__lock -> &dsq->lock`
- `_T->lock -> &p->pi_lock -> &rq->__lock -> scx_sched_lock`

In every passing boot, no other `rt_mutex` `wait_lock` class (`&pi_futex_key` or the 348–360 static `<lock>.wait_lock` classes) is reachable from `_T->lock`, and each reaches only itself and a subset of the seed closure (`outside the seed closure and the wait_lock classes themselves: 0`). In `graph-rtg/boot-02` and `diag-rtg/boot-01`, `&pi_futex_key` reaches `_T->lock` (as in P3.2.2).

## Upstream `v7.4-rc5` `PREEMPT_RT` + `CONFIG_RT_GROUP_SCHED` finding (`kernel/sched/rt.c:1694`)

During the `p37=rtg` boots, 1 of 2 boots in `graph-rtg` (`boot-01.log`) and 3 of 4 follow-up confirmation boots in `diag-rtg` (`boot-02.log`, `boot-03.log`, `boot-04.log`) — **4 of 6 recorded `rtg` boots** (plus 0 of 1 in `smoke-rtg`) — hit an identical kernel `BUG()` on unmodified `v7.4-rc5` `PREEMPT_RT`:

- `kernel BUG at kernel/sched/rt.c:1694!` (`BUG_ON(idx >= MAX_RT_PRIO)` inside `pick_next_rt_entity()`, inlined into `pick_task_rt+0x6f/0x90`).
- All 4 crashes occurred at `t = 14.18s–16.17s` on CPU 2 (`Comm: repro_runner_sc`, the `fork_pipe_thread` running in cgroup `/work`, `cpu.rt_runtime_us=300000`, sharing its `mm` with the `SCHED_FIFO` PI-futex threads in `/work`, while `rt_hog` ran in `/rtg`, `cpu.rt_runtime_us=50000`).
- Register and disassembly inspection of `vmlinux-lockdep`:
  - `RBX = 0xffff88803e92f300` (`rq`), `RDI = 0xffff88803e92f600` (`&rq->rt`, offset `0x300`), `RAX = 0x64` (`100 = MAX_RT_PRIO`).
  - `pick_task_rt()` passed `sched_rt_runnable(rq)` (`rq->rt.rt_queued > 0` at `rq+0x978`), then immediately found `rq->rt.active.bitmap` empty on the very first loop iteration (the root `rq->rt`), with zero prior `WARN_ON`s.
  - All 4 stack traces enter `__schedule()` directly from `copy_page_range()` (under `rt_spin_lock_nested`, `rt_spin_unlock`, or `sysvec_reschedule_ipi` -> `preempt_schedule_irq` while `migration_disabled > 0`).
- Source diagnosis (`kernel/sched/rt.c:1344-1363` + `kernel/sched/core.c:2499-2514, 2867-2871, 7285`):
  - The cgroup setup does not violate any RT-group invariant (`root=1000000`, `work=300000`, `rtg=50000`, sum `350000 <= 1000000`).
  - On `PREEMPT_RT`, when a PI-boosted task holding an `rt_spinlock` (`migration_disabled > 0`) is preempted inside `__schedule()`, `migrate_disable_switch()` calls `do_set_cpus_allowed()` -> `scoped_guard(sched_change, p, DEQUEUE_SAVE)`.
  - `DEQUEUE_SAVE` without `DEQUEUE_MOVE` makes `move_entity(flags)` return `false` (`rt.c:1204-1210`).
  - If `p` was the sole boosted task keeping a throttled child `group_rq` (`rt_throttled == 1`, `rt_nr_running >= 2`, `rt_nr_boosted == 1`) unthrottled (`rt_rq_throttled(group_rq) == rt_throttled && !rt_nr_boosted`), then `dequeue_rt_entity(..., DEQUEUE_SAVE)` decrements `rt_nr_boosted` to `0` and calls `__enqueue_rt_entity(group_se, DEQUEUE_SAVE)`. Because `rt_rq_throttled(group_rq)` is now transiently `true`, line `1345-1346` unconditionally calls `__delist_rt_entity(group_se, &rq->rt.active)`, clearing `group_se->on_list = 0` and clearing its bit in `rq->rt.active.bitmap`.
  - Immediately afterward, `sched_change_end()` calls `enqueue_task_rt(..., ENQUEUE_RESTORE)` (`move_entity(ENQUEUE_RESTORE)` is still `false`). Re-enqueuing `p` restores `rt_nr_boosted = 1`, making `rt_rq_throttled(group_rq)` `false` again, so `__enqueue_rt_entity(group_se, ENQUEUE_RESTORE)` reaches line `1350`: `if (move_entity(flags))` is `false`, so it skips re-inserting `group_se` into `rq->rt.active.bitmap` even though `group_se->on_list` is `0`, then sets `group_se->on_rq = 1`, increments `rq->rt.rt_nr_running`, and `enqueue_top_rt_rq()` sets `rq->rt.rt_queued = 1`.
  - Twenty lines later in the same `__schedule()`, `pick_task_rt()` sees `rq->rt.rt_queued == 1` with an empty `rq->rt.active.bitmap` and hits `BUG_ON(idx >= MAX_RT_PRIO)` at `rt.c:1694`.

This is recorded as an unmodified-kernel observation; no upstream patch is proposed from this run.

## Classes still not reached

- `init_task.pi_lock` and `&stop_pi_lock`: distinct lockdep classes for `init_task` and CPU-stopper tasks; not reachable from generic `wait_lock` in these captures.
- `sched_ext` sub-scheduler locks (`&cu->lock`, `&pshard->lock` in `kernel/sched/ext/sub.c`): `scx_simple` runs a single root scheduler and does not exercise hierarchical sub-schedulers.
- Architecture- or platform-specific cpufreq / topology / NUMA / core-scheduling / hotplug raw locks not present in this 4-vCPU single-node QEMU Q35 guest (e.g., `sched_core` cookie locks, multi-node NUMA load-balancing paths, non-ACPI cpufreq drivers).
