# Phase 3 controlled consistency checks

This directory contains helpers for the bounded kernel consistency checks in
`docs/PLAN.md` P3. The scripts are infrastructure, not proof artifacts. A clean
runtime result means only that the behavior was not observed under the recorded
configuration, workload, duration, and revision.

The `results-*/` directories are kept as they were published, checksums
included, so their READMEs still name the earlier layout: `runtime/phase3/`
is this directory, `runtime/kunit/` is
[`kernel/bpf/arena-range-tree/kunit/`](../../../bpf/arena-range-tree/kunit/),
`evidence/phase3/<date>/` is `results-<date>/`, `tla/` is [`../tla/`](../tla/),
and `PLAN.md` is [`docs/PLAN.md`](../../../../docs/PLAN.md).

## 2026-12-06 harness (GCP VM `p37-20261206`), P3.7

Widened `v7.4-rc5` `PREEMPT_RT` lockdep kernel (`v74rc5p37-lockdep`, built with
`CONFIG_RT_GROUP_SCHED=y`, `CONFIG_CPU_FREQ_GOV_SCHEDUTIL=y`,
`CONFIG_X86_ACPI_CPUFREQ=y`, and `CONFIG_SCHED_CLASS_EXT=y`):

- `p3_7/`: four workload groups (`base`, `rtg`, `sugov` using an ACPI P-state
  SSDT `ssdt-pstates.dsl`, and `scx` running `tools/sched_ext/scx_simple`),
  yielding 2 clean passing boots per group and widening the captured reflexive
  closure of `_T->lock` from 12 to 17 classes (`&rt_b->rt_runtime_lock`,
  `&rt_rq->rt_runtime_lock`, `&sg_policy->update_lock`, `&dsq->lock`,
  `scx_sched_lock`).
- Also reproduces and diagnoses an unmodified-kernel `BUG()` at
  `kernel/sched/rt.c:1694` in `pick_task_rt()` (4 of 6 `rtg` boots) caused by
  `migrate_disable_switch()`'s `DEQUEUE_SAVE`/`ENQUEUE_RESTORE` on a throttled
  child `rt_rq`.

Results: [`results-20261206/p3.7/README.md`](results-20261206/p3.7/README.md).

## 2026-12-05 harness (GCP VM `p35-20261205`), P3.5

The kernels of P3.2.2 (`vm_setup.sh`, `vm_build.sh v74rc5 {lockdep,prod}`,
same configs), and perf built from the same tree:

- `perf_tools/build_perf.sh <outdir>`: perf with its BPF skeletons and
  libtraceevent (`perf kwork` needs it); fails if either is off.
- `perf_tools/repro_runner_perf.c`: the P3.2 workload of the P3.2.2 runner
  without a BPF program of its own, plus children that sleep once, so
  each is new to both tools.
- `perf_tools/init_perf_tools.sh`: the workload for 120 s, and after 3 s
  one tool for 110 s: `perf record --off-cpu -a` (`perf-offcpu`), `perf
  kwork top -b` (`perf-kwork`) or none (`perf-none`).
- `perf_tools/build_initramfs.sh <perf> <outdir>`: busybox, the runner, and
  a stripped perf with the shared libraries `ldd` names. The output
  directory must be an absolute path.
- `perf_tools/run_x86_qemu.py`: the P3.2.2 runner with these modes; each
  GDB capture also prints `__per_cpu_offset[0..1]` and `&runqueues`.
- `vm_p3_5_prepare.sh`, then `vm_p3_5_campaign.sh smoke|lockdep|prod|control|kwork2`.

Post-processing: `p3_5_table.py <dirs>`, one TSV row per boot (hang,
lockdep chain, BPF program, perf's own counts), with `classify_hangs.py`
and `cfg10_hang_table.py` as for P3.2.2.

Results: [`results-20261205/p3.5/README.md`](results-20261205/p3.5/README.md).

## 2026-12-05 harness (GCP VM `p322-20261205`), P3.2.2

Same instance type and kernels (`vm_setup.sh`, `vm_build.sh v74rc5
{lockdep,prod}`), built with `KBUILD_BUILD_USER=build
KBUILD_BUILD_HOST=vm`:

- `sched_switch/`: Cfg10 on a running kernel. `sched_switch_repro.bpf.c`
  creates and deletes task storage for `prev` in `tp_btf/sched_switch`
  (`on_sched_switch`), or only counts (`on_sched_switch_noalloc`). The
  runner, init, launcher and initramfs builder are the `hrtimer/` ones with
  a `sched-switch` mode (the P3.2 workload) and a `lockdep-graph` mode (the
  same plus a PI-futex chain, then `/proc/lockdep`, `/proc/lockdep_stats`
  and `/proc/lockdep_chains` printed between markers with their in-guest
  size and SHA-256).
- `vm_p3_2_2_campaign.sh graph|cfg10`: two `lockdep-graph` boots with
  `no_hash_pointers`; then 3 lockdep and 24 prod `sched-switch` runs.

Post-processing, run on the copied results:

- `extract_serial_files.py <boot.log> <dir>`: the files between the
  markers, written only if size and SHA-256 equal the guest's.
- `lockdep_keymap.py <vmlinux> <proc-lockdep.raw> <keymap.tsv>`: class key
  → vmlinux symbol and translation unit (needs the vmlinux; run on the
  instance).
- `lockdep_closure.py`: the reflexive closure of the rt_mutex `wait_lock`
  class over the printed dependencies, with witness paths and the checks
  described in its docstring.
- `cfg10_hang_table.py`: a TSV of the `classify_hangs.py` matches, with a
  check that the rq lock the PI-boosting waiter spins on is the BPF vCPU's.

Results: [`results-20261205/p3.2.2/README.md`](results-20261205/p3.2.2/README.md).

## 2026-12-04 harness (GCP VM `p3rt-20261204`)

Run on an `n2-standard-16` Spot VM with nested KVM, Ubuntu 24.04:

- `vm_setup.sh`: packages, `v7.4-rc5` and the slab merge point
  `94fa741f6811` as worktrees `~/p3/src-{v74rc5,slab94fa}`.
- `vm_build.sh <name> <lockdep|prod>`: one `PREEMPT_RT` QEMU kernel. The
  options are those of the v7.4-rc3 `sched_waking` campaign
  (`linux-work/dmabug2/v7.4-rc3-sched-waking-retest-20261120/gcp_setup_and_build.sh`),
  plus `CFS_BANDWIDTH` (for P3.2; inactive unless `cpu.max` is set) and
  explicit `VIRTIO_BLK`/`EXT4_FS` (already on in that config).
- `vm_p3_1_campaign.sh <name>`: P3.1. `sched_waking/` holds the proven
  reproducer unchanged: `run_x86_qemu.py`, `repro_runner.c`,
  `sched_waking_repro.bpf.c`, `dump_vmlinux_h.c` and the `/init` of the
  archived initramfs (`init.sh`). The campaign boots the archived initramfs
  (`initramfs.cpio.gz` from `vm-pull-20261121/final-small.tar.zst`, SHA-256
  `96c89146ccb2b827caff185ef0e7bf46b0708a5e1845373dcb009720ed392b96`).
- `vm_p3_2_campaign.sh <name>`: P3.2. `hrtimer/` has the same allocation
  from `tp_btf/hrtimer_start` (`hrtimer_cpu_base->lock` held), a runner copy
  with `--prog` and an `hrtimer` mode (rfc-v1 slab churn, task-context
  `clock_nanosleep()` threads, a `SCHED_DEADLINE` thread), and an init that
  puts the workload under `cpu.max` 250000/100000.
- `vm_p3_2b_campaign.sh <name>`: P3.2b, the P3.2 workload with
  `--mode hrtimer-sleeper`. The guest then attaches
  `on_hrtimer_start_sleeper`, which allocates only for sleeper timers
  (`timer->function == hrtimer_wakeup`): `hrtimer_cpu_base->lock` is the
  only lock its caller holds, the premise of `RtSpinTrylockDeadlock`
  Cfg2/Cfg3.
- `arena_memcg/`: P3.3. `build_btf_kernel.sh` builds a never-booted kernel
  of the same tree with `tools/testing/selftests/bpf/config{,.x86_64}`, as
  the BTF source for `vmlinux.h` (the RT kernels lack kfuncs that other
  selftest programs reference). `build_selftests.sh` builds the in-tree
  `test_progs` with clang-20 (`TEST_KMODS=` because the kernels have
  `CONFIG_MODULES=n`), `make_disk.sh` puts it on an ext4 image, and
  `run_arena_memcg.sh` runs `test_progs -t arena_memcg` from that disk on an
  RT kernel. On tmpfs the test skips itself.
- `../kunit/kernel/run_kunit_vm.sh <name> <default|rt> [mutants/<fix>.diff]`:
  P3.3, the in-kernel KUnit port of the `range_tree` candidate, run with
  `kunit.py` in a separate worktree, optionally with an upstream fix
  reverted.

Post-processing, run on the copied results:

- `classify_hangs.py --pi-off <offset> <dirs>`: for each GDB capture, the
  lock each vCPU spins on and what it holds at that point, matched on lock
  addresses across vCPUs (`TRYLOCK_ABBA`, `UNLOCK_ABBA`, `UNLOCK_WAKE`).
- `summarize_lockdep.py <dirs>`: one line per lockdep circular-dependency
  report, with the lockdep chain and the caller of the traced function.

Results and their interpretation: [`results-20261204/README.md`](results-20261204/README.md).

## 2026-12-03 build-only helper

`build_rt_kernels.sh` prepares and builds the exact P3 comparison points:

- `fe6ff8d5d675c01793b9f051d16055dd4aa75244` (`v7.4-rc5`)
- `94fa741f6811adb21ed611c31ba5d1fe24435eca` (requested slab merge point)

It enables `PREEMPT_RT`, lockdep/raw-lock nesting diagnostics, BPF tracing,
memcg, KUnit, page shuffling/reporting, BTF, and the built-in devices needed by
the planned QEMU guests. It only configures/builds kernels; it does not boot a
guest or run P3.1/P3.3.

For P3.3, both pinned source points already contain
`tools/testing/selftests/bpf/prog_tests/arena_memcg.c`. That test joins a memcg,
creates the arena there, leaves only 8 MiB of headroom under `memory.max`, and
faults 64 MiB through the arena mapping, requiring reclaim for success. Use the
in-tree test rather than duplicating it in this repository.
