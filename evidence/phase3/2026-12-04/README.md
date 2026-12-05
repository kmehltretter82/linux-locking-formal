# Phase 3 runtime evidence — 2026-12-04

Runs for `PLAN.md` P3.1, P3.2 and P3.3 on the two pinned source points. A
hang or lockdep report below is an observation under the recorded kernel,
configuration, workload and duration. A clean run means only that the
behavior was not observed under those conditions.

## Instance

- Instance `p3rt-20261204`, zone `us-central1-a`, `n2-standard-16` Spot,
  nested virtualization, 250 GB `pd-balanced`, Ubuntu 24.04.
- Created `2026-12-04T01:55:22Z`, `maxRunDuration` 28800 s, termination
  action `DELETE`. Deleted after the results were copied, at
  `2026-12-04T03:27:17Z`; the project's instance and disk lists were empty
  afterwards.
- Before publishing, the build user and host in the `Linux version` line of
  the boot logs were replaced by `build@vm`, and the host name in `vm-env.txt`
  by `vm` (the instance's internal host name contains the GCP project ID).
  `SHA256SUMS` was regenerated afterwards. No other line was changed.
- Host tools: `vm-env.txt` (QEMU 8.2.2, GCC 13.3.0, clang 18.1.3 for the
  reproducer BPF objects, clang 20.1.2 for the BPF selftests, pahole 1.25,
  GDB 15.1).
- Harness: `runtime/phase3/` and `runtime/kunit/kernel/`. The files as run
  for P3.2 are kept in `p3.2/harness-as-run/` because P3.2b changed three of
  them afterwards (additions only, see P3.2b). `harness-final.sha256` lists
  every harness file on the instance at the end; all 28 match the files in
  the repository.

## Kernels

| Name | Source | Release |
|---|---|---|
| `v74rc5` | `fe6ff8d5d675c01793b9f051d16055dd4aa75244` (`v7.4-rc5`) | `7.4.0-rc5-rt-{lockdep,prod}-v74rc5` |
| `slab94fa` | `94fa741f6811adb21ed611c31ba5d1fe24435eca` (slab merge point, rc3 based) | `7.4.0-rc3-rt-{lockdep,prod}-slab94fa+` |

Four `PREEMPT_RT` kernels, built by `runtime/phase3/vm_build.sh` with the
options of the v7.4-rc3 `sched_waking` campaign
(`linux-work/dmabug2/v7.4-rc3-sched-waking-retest-20261120/gcp_setup_and_build.sh`)
plus `CFS_BANDWIDTH`. The `lockdep` variant adds `PROVE_LOCKING`,
`PROVE_RAW_LOCK_NESTING`, `DEBUG_RT_MUTEXES`, `DEBUG_ATOMIC_SLEEP`,
`DEBUG_PREEMPT` and `DETECT_HUNG_TASK`; `prod` has none of them. Configs,
release strings and SHA-256 of `bzImage`/`vmlinux`/config are in `kernels/`.

All four have `CONFIG_HRTIMER_REARM_DEFERRED=y`, the x86 default in v7.4
(`kernel/time/Kconfig:54`), which turns the `HRTICK` and `HRTICK_DL`
scheduler features on (`kernel/sched/features.h`). `hrtick_start()` then
calls `hrtimer_start()` with `rq->__lock` held on many context switches,
which matters for P3.2.

All 89 boots of a `slab94fa` kernel in this directory print a `WARNING`
from the boot-time W+X check (`x86/mm: Found insecure W+X mapping at address
0xffffffffc0000000`, `arch/x86/mm/dump_pagetables.c:246`); all 89 `v74rc5`
boots pass it. The `v7.4-rc3` kernels of the earlier campaign print the same
warning under KVM and pass under TCG, so the slab branch did not introduce
it. It happens before any test starts.

The guests are 4-vCPU QEMU/KVM machines started by `run_x86_qemu.py`. A run
counts as hung when the serial console is silent for 12 s before the run's
end marker; every hung run has a GDB backtrace of all four vCPUs
(`boot-NN.gdb.txt`).

## Results

| Item | Kernel | Workload | Runs | Hung | Lockdep circular report |
|---|---|---|---:|---:|---:|
| P3.1 | `v74rc5` lockdep | `targeted`, 20 s | 3 | 0 | 3 |
| P3.1 | `v74rc5` lockdep | `rfc-v1`, 15 s | 2 | 0 | 2 |
| P3.1 | `v74rc5` prod | `rfc-v1`, 40 s | 24 | 7 | — |
| P3.1 | `slab94fa` lockdep | `targeted`, 20 s | 3 | 0 | 3 |
| P3.1 | `slab94fa` lockdep | `rfc-v1`, 15 s | 2 | 0 | 2 |
| P3.1 | `slab94fa` prod | `rfc-v1`, 40 s | 24 | 2 | — |
| P3.2 | `v74rc5` lockdep | `hrtimer`, 20 s | 3 | 3 | 3 |
| P3.2 | `v74rc5` prod | `hrtimer`, 40 s | 24 | 24 | — |
| P3.2 | `slab94fa` lockdep | `hrtimer`, 20 s | 3 | 3 | 3 |
| P3.2 | `slab94fa` prod | `hrtimer`, 40 s | 24 | 24 | — |
| P3.2b | `v74rc5` lockdep | `hrtimer-sleeper`, 20 s | 3 | 0 | 3 |
| P3.2b | `v74rc5` prod | `hrtimer-sleeper`, 40 s | 24 | 0 | — |
| P3.2b | `slab94fa` lockdep | `hrtimer-sleeper`, 20 s | 3 | 0 | 3 |
| P3.2b | `slab94fa` prod | `hrtimer-sleeper`, 40 s | 24 | 0 | — |

Per-run results are in each campaign directory (`summary.json`,
`boot-NN.log`, `boot-NN.gdb.txt`) and in `p3_1.log`, `p3_2.log`,
`p3.2b/p3_2b.log`. `pN/lockdep-summary.txt` lists every lockdep report
(`runtime/phase3/summarize_lockdep.py`); `pN/hang-classification.txt` lists
every GDB capture with the lock each vCPU spins on
(`runtime/phase3/classify_hangs.py`, `--pi-off 0x910` for prod and `0xa18`
for lockdep kernels, from `offsetof(struct task_struct, pi_lock)` in each
`vmlinux`).

## P3.1: `sched_waking` → `bpf_task_storage_get(F_CREATE)`

Reproducer unchanged from the rc3 campaign (`runtime/phase3/sched_waking/`,
archived initramfs SHA-256 `96c89146…2b96`). The guest init puts the
workload in a cgroup with the memory controller; `rfc-v1` adds cross-CPU
churn in `kmalloc-cg-192`, the cache of `bpf_local_storage_elem` and
`bpf_local_storage` (sizes in the rc3 `REPORT.md`).

- Lockdep, 10 of 10 runs: the task holds `&p->pi_lock` (`try_to_wake_up()`)
  and takes an rtmutex `wait_lock` in `rt_mutex_slowtrylock()` from
  `__kmalloc_nolock_noprof()`. Same report as rc3.
- Prod hangs, 9 captures (`p3.1/hang-classification.txt`):
  - 7 (`v74rc5` boot-01/04/14/17/18/22, `slab94fa` boot-19): a BPF vCPU
    spins in `rt_mutex_slowtrylock()` on a `wait_lock` that a second vCPU
    holds (same address). That vCPU, in `rtlock_slowlock_locked()` →
    `try_to_take_rt_mutex()`, spins on the `pi_lock` of its own task. In 3
    of them two BPF vCPUs wait on the same `wait_lock`. No other stack holds
    that `pi_lock`; the BPF program runs under the wakee's `pi_lock`, so the
    wakee is presumably that task (the unwind stops at the BPF JIT frame).
  - 2 (`v74rc5` boot-02, `slab94fa` boot-20): in `get_from_partial_node()`
    the BPF vCPU's `spin_unlock_irqrestore(&n->list_lock)` goes through
    `rt_mutex_slowunlock()` → `rt_mutex_wake_up_q()` → `try_to_wake_up(p)`
    and spins on `p->pi_lock`, which no other stack holds. This is the rc3
    `boot-09` pattern. In `v74rc5` boot-02 a second vCPU, inside an OOM
    report (`dump_unreclaimable_slab()` → `count_partial_free_approx()`),
    spins on the same `pi_lock` through the same unlock and wakeup.
  - The other vCPUs are idle, running, waiting for the same `wait_lock` in
    `rtlock_slowlock()`, or in `csd_lock_wait()`.
- 7/24 against 2/24 is not a significant difference (two-sided Fisher exact
  test p = 0.14). Both revisions hang, both paths occur on both, and the
  slab merge point (with `slab/for-7.5/kmalloc_nolock`) removes neither.

## P3.2: `tp_btf/hrtimer_start` → `bpf_task_storage_get(F_CREATE)`

Workload (`runtime/phase3/hrtimer/`, as run in `p3.2/harness-as-run/`): the
`rfc-v1` churn, 4 pinned threads in `clock_nanosleep()` with 20 µs sleeps,
and `cpu.max` 250000/100000 on the workload cgroup. The program allocates on
every `hrtimer_start()`. The `SCHED_DEADLINE` thread failed
`sched_setattr()` with `EPERM` in every P3.2 and P3.2b run: it pins itself
first, and `SCHED_DEADLINE` needs an affinity that spans the root domain. So
no user deadline task ran; the fair server and HRTICK still start hrtimers
under `rq->__lock`.

- Lockdep, 6 of 6 runs: the task holds `hrtimer_bases.lock`
  (`hrtimer_start_range_ns()`) and takes an rtmutex `wait_lock` in
  `rt_mutex_slowtrylock()`. The recorded chain is `_T->lock` →
  `&p->pi_lock` (rtmutex slow path: `rtlock_slowlock_locked()` in five
  reports, `__rt_mutex_slowlock_locked()` in one) → `&rq->__lock`
  (`___task_rq_lock()`) → `hrtimer_bases.lock` (`hrtimer_start_range_ns()`),
  printed as `_T->lock --> &rq->__lock --> hrtimer_bases.lock`. In `v74rc5`
  boot-01, for example, the last two links were recorded in
  `wake_up_new_task()` and in `start_dl_timer()` from `dl_server_start()`.
  Callers of
  `hrtimer_start_range_ns()` in the six reports:
  `tick_nohz_restart_sched_tick()` 2, `hrtick_start()` 2,
  `start_dl_timer()` 1, `finish_task_switch()` 1. Each lockdep guest then
  hung.
- Hangs, 54 of 54 captures, all one two-vCPU cycle
  (`p3.2/hang-classification.txt`):
  - The BPF vCPU took a SLUB `spinlock_t` with a trylock inside
    `__kmalloc_nolock_noprof()` (called from `bpf_task_storage_get()`). In
    the unlock it spins in `rt_mutex_slowunlock()` on that lock's
    `wait_lock`. The unlock is in `barn_replace_empty_sheaf()` (36
    captures), `get_from_partial_node()` (17) or `alloc_from_new_slab()`
    (1).
  - The vCPU that holds the `wait_lock` (same address) is a waiter. In
    `task_blocks_on_rt_mutex()` → `rt_mutex_adjust_prio()` →
    `rt_mutex_setprio(owner)` it spins in `___task_rq_lock()` on the rq lock
    of the BPF vCPU (53 captures). In one capture (`v74rc5` lockdep boot-02)
    it spins earlier, on the owner's `pi_lock` (`rtmutex.c:1276`). The owner
    is the BPF vCPU's current task.
  - The rq lock address is the BPF vCPU's in all 53 (`0xffff88803ea2c708`
    on prod and `0xffff88803ea2f308` on lockdep kernels, plus
    `cpu * 0x80000`); in one of them two waiters spin on it. No other stack
    holds that rq lock or `pi_lock`, so presumably the BPF program's caller
    does (the unwind stops at the BPF JIT frame). Its callers include
    `hrtick_start()` and `start_dl_timer()`, which run with `rq->__lock`
    held.
- Model relation (`tla/RtSpinTrylockDeadlock.tla`): Cfg2 (self deadlock
  through a wake-time `hrtimer_start()`) and Cfg3 (three-CPU cycle: the BPF
  caller holds `hrtimer_lock` and waits for `wait_lock`, the `wait_lock`
  holder waits for `pi_T2`, and a third CPU holds `pi_T2` and `rq_lock` and
  waits for `hrtimer_lock`) give the BPF caller only `hrtimer_lock`, under
  the Option (c) guard (`option_c_pi_rq`). Neither shape was captured. The
  captured cycle is outside the model as configured:
  - `OuterLock` is a single lock, while here the caller also holds
    `rq->__lock`.
  - The waiter's boost step (`T2_SlowLockBoostRelOwnerPi`) changes the
    owner's priority without taking the owner's rq lock, which
    `rt_mutex_setprio()` does (`rtmutex.c:1281` → `:547` →
    `kernel/sched/core.c:7821`, `__task_rq_lock()`).

  Option (c) rejects allocations with an rq lock held, so this cycle is no
  counterexample to it. It is a real deadlock of the unmodified kernels
  through a step the model leaves out (recorded in
  `docs/SOURCE-CORRESPONDENCE.md` §1.6).

## P3.2b: sleeper timers only (the Cfg2/Cfg3 premise)

`on_hrtimer_start_sleeper` (same object, added after P3.2) allocates only
when `timer->function == hrtimer_wakeup`, i.e. for timers started by
`hrtimer_sleeper_start_expires()`, which a task calls just before it sleeps.
The program then runs with only `hrtimer_cpu_base->lock` held, the premise
of Cfg2/Cfg3. The workload and kernels are those of P3.2. Initramfs and
harness hashes: `p3.2b/harness.sha256`.

- Lockdep, 6 of 6 runs report the same class-level cycle, now from
  `hrtimer_sleeper_start_expires()` (`p3.2b/lockdep-summary.txt`). None of
  the lockdep guests hung.
- Prod: 0 of 48 runs hung. By the runner's final counters the program made
  24,288,180 allocations in the 54 runs (459,726 to 497,705 per 40 s prod
  run), and all of them succeeded.
- So the Cfg2/Cfg3 interleavings were not observed under this workload. That
  is not evidence that they cannot happen.

## P3.3: arena under `memory.max`, and `range_tree`

In-tree `arena_memcg` test (`runtime/phase3/arena_memcg/`): it joins a
memory cgroup, sets `memory.max` to the current usage plus 8 MiB, and faults
64 MiB through the arena mapping, which requires reclaim of its own
`O_TMPFILE` page cache. `test_progs` was built per revision with clang
20.1.2, with `vmlinux.h` from a non-booted build of the same tree with
`tools/testing/selftests/bpf/config{,.x86_64}` (the RT kernels lack kfuncs
that other selftest programs reference). It ran from an ext4 virtio disk,
since on tmpfs the test skips itself.

| Kernel | Runs | Result |
|---|---:|---|
| `v74rc5` lockdep | 3 | 3 × `arena_memcg:OK`, 0 skipped, no kernel warning |
| `v74rc5` prod | 3 | 3 × `arena_memcg:OK`, 0 skipped, no kernel warning |
| `slab94fa` lockdep | 3 | 3 × `arena_memcg:OK`, 0 skipped, only the boot W+X warning |
| `slab94fa` prod | 3 | 3 × `arena_memcg:OK`, 0 skipped, only the boot W+X warning |

Logs in `p3.3/<kernel>/<variant>/run-N.log`, artifact hashes in
`p3.3/artifacts.sha256`. Both build logs end with `arena_memcg not in
test_progs`, a false failure of an earlier build check that ran
`test_progs --list`: for `v74rc5` from the wrong directory, for `slab94fa`
in a detached job, where `test_progs` cannot add its signing key to the
session keyring. `build_selftests.sh` now looks for the
`serial_test_arena_memcg` symbol instead. Every run above executed the test
(`#10 arena_memcg:OK`).

`range_tree` KUnit: see `p3.3-kunit/README.md`.
