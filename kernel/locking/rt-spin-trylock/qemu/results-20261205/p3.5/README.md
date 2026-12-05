# P3.5 runtime evidence — 2026-12-05

`docs/PLAN.md` P3.5: the two perf tools that create BPF task storage in
`tp_btf/sched_switch`, with the rq lock held, run unmodified on
`v7.4-rc5` PREEMPT_RT:

- `perf record --off-cpu` (`tools/perf/util/bpf_skel/off_cpu.bpf.c:271-272`,
  for a user task that goes to sleep);
- `perf kwork top -b` (`tools/perf/util/bpf_skel/kwork_top.bpf.c:164-165`,
  for every task on its first switch-in).

P3.2.2 showed the Cfg10 cycle with a program of its own that created and
deleted task storage on every switch. Neither tool deletes the entry, so
each allocates only once per task. This run asks whether the tools
themselves reach the cycle.

A hang or lockdep report below is an observation under the recorded kernel,
configuration, workload and duration. It shows that the unmodified tools
can deadlock this kernel. It does not show how often that happens on other
workloads. A run without a hang means only that none was observed.

## Instance

- `p35-20261205`, zone `us-central1-a`, `n2-standard-16` Spot, nested
  virtualization, 100 GB `pd-balanced`, Ubuntu 24.04.5 LTS (kernel
  `7.0.0-1021-gcp`). Created `2026-12-05T20:01:37Z`, `maxRunDuration`
  3 h, termination action `DELETE`. Deleted with `gcloud compute
  instances delete` at `2026-12-05T21:24:30Z`; afterwards the project listed no
  instance and no disk.
- Host tools: `run/vm-env.txt` (QEMU 8.2.2, GCC 13.3.0, clang 18.1.3,
  GDB 15.1, BusyBox 1.36.1, pahole 1.25).
- The instance's home directory is written `/home/build` in every file
  here; that path substitution is the only change made to any copied
  file. The kernels were built with `KBUILD_BUILD_USER=build
  KBUILD_BUILD_HOST=vm`.

## Kernels and perf

- `v7.4-rc5` (`fe6ff8d5d675`), built by `vm_build.sh v74rc5
  {lockdep,prod}` after `vm_setup.sh`, as in P3.2.2
  (`run/build-v74rc5-*.log`). The config SHA-256 equal P3.2.2's:
  `72a7aae4…` (lockdep) and `2ff0e85d…` (prod), see
  `kernels/`. `offsetof(struct task_struct, pi_lock)` is 0xa18 (lockdep)
  and 0x910 (prod), `offsetof(struct rq, __lock)` 0x48
  (`run/struct-offsets.txt`), as before.
- perf `7.4.rc5.gfe6ff8d5d675`, built from the same worktree by
  `perf_tools/build_perf.sh` with BPF skeletons and libtraceevent. Its
  `perf version --build-options` and the source lines this run relies on
  are in `run/perf-build-driver.log`: the
  `BPF_LOCAL_STORAGE_GET_F_CREATE` at `off_cpu.bpf.c:272` behind
  `can_record()` (no `PF_KTHREAD`, state `TASK_INTERRUPTIBLE` or
  `TASK_UNINTERRUPTIBLE`), and at `kwork_top.bpf.c:165`. Both maps are
  `BPF_F_NO_PREALLOC` task storage. The build failed twice before:
  `run/prepare-1.log` (perf finds Python through `python3-config`, which
  needed `python3-dev`) and `run/prepare-2.log` (perf names the option
  `bpf_skeletons`, which the script's check did not match). The kernels
  were built once, in the first attempt.
- The guest runs a stripped copy of that perf with the 12 shared libraries
  `ldd` names (`run/initramfs-build.log`), taken from the instance's
  Ubuntu 24.04.
- The binaries are not in the repository. Their SHA-256 are in
  `kernels/` and `run/initramfs-build*.log`. The author keeps the
  bzImages, vmlinux files, perf and both initramfs images.
- Lost when the results were copied: the instance's copy of perf's build
  log, its record of the SHA-256 of the two BPF sources, and its file
  list of the initramfs. `perf/bpf-sources.sha256` was recomputed from
  the files of commit `fe6ff8d5d675` as git.kernel.org serves them; the
  `BPF_LOCAL_STORAGE_GET_F_CREATE` lines in them are 272 and 165, as the
  instance recorded. `perf/initramfs-files.txt` was listed from the kept
  initramfs images, whose SHA-256 equal the ones in
  `run/initramfs-build*.log`. Both images have these 27 entries.

## Harness

`perf_tools/` in this repository's `kernel/locking/rt-spin-trylock/qemu/`,
as run in `harness-as-run/` (`harness-as-run-1/` for the first kwork
campaign, see below):

- `repro_runner_perf.c`: the P3.2 workload of the P3.2.2 runner with the
  same threads on the same vCPUs (slab churn, cross-CPU pipe batches, UDP
  ping-pong, two fork loops, nanosleep threads, a `SCHED_DEADLINE`
  thread, the eventfd waker/wakee pair), with no BPF program of its own.
  The children of the P3.2 fork loops exit without sleeping, so the
  off-CPU program never records them. Two added threads fork children
  that sleep 50 µs once before they exit, so each is new to both tools.
- `init_perf_tools.sh`: the P3.2.2 mounts and the `cpu.max` 250000/100000
  cgroup, then the workload for 120 s. After 3 s it starts one tool for
  110 s:
  - `perf-offcpu`: `perf record --off-cpu -a -F 100 -N -B -o
    /tmp/perf.data -- sleep 110`, then `perf script` counts the
    `offcpu-time` samples and the distinct tasks they name. Each such
    task had its storage created.
  - `perf-kwork`: `timeout -s INT 110 perf kwork top -b`, then the line
    count of its report.
  - `perf-none`: no perf, as a control.
- `run_x86_qemu.py`: the P3.2.2 runner (4 vCPUs, 1 GiB, KVM in the
  instance). A boot counts as hung after 12 s of console silence or at
  the wall timeout. GDB then captures every vCPU, and now also
  `__per_cpu_offset[0..1]` and `&runqueues`. The address of a vCPU's rq
  lock is computed from those for `cfg10_hang_table.py`.
- `vm_p3_5_prepare.sh`, `vm_p3_5_campaign.sh` drive the instance. `smoke`
  (one 30 s boot per tool, not counted), `lockdep` (3 boots per tool),
  `prod` (24 per tool), `control` (6), `kwork2` (24 more with `perf kwork
  top`, see below).

`build_initramfs.sh` needs an absolute output directory. Given a relative
one it fails after `perf/initramfs-files.txt`, and the first attempt at
the kwork rerun did so (`run/initramfs-build-2-failed.log`). That attempt
had started 3 boots with the old initramfs; they were killed and deleted
before the rebuild.

## Results

| Kernel | Tool | Boots | Lockdep report | Deadlocked | The other boots |
|---|---|---:|---:|---:|---|
| lockdep | `perf record --off-cpu` | 3 | 3 | 0 | ran 120 s; perf recorded 9,032 to 9,743 distinct tasks |
| lockdep | `perf kwork top -b` | 3 | 3 | 1, at 111 s | ran 120 s; reports of 22,717 and 24,231 lines |
| prod | `perf record --off-cpu` | 24 | – | 5, at 8, 36, 49, 50 and 53 s | ran 120 s; perf recorded 18,445 to 19,645 distinct tasks (median 18,771) |
| prod | `perf kwork top -b`, first campaign | 24 | – | 2, at 53 and 93 s | ran the workload to the end; the harness stopped them while perf was writing its report (below) |
| prod | `perf kwork top -b`, rerun | 24 | – | 3, at 9, 62 and 69 s | ran 120 s, then perf reported for about 25 s; reports of 32,530 to 32,536 lines |
| prod | none | 6 | – | 0 | ran 120 s |

The times are the last heartbeat of the workload before the console fell
silent.

**Lockdep.** All six lockdep boots report the chain of P3.2.2:
`_T->lock` (the rt_mutex `wait_lock`) `--> &p->pi_lock --> &rq->__lock`.
The task holds `&rq->__lock` from `__schedule()` (once
`raw_spin_rq_lock_nested()`) and tries to take the wait_lock in
`rt_mutex_slowtrylock()`. That trylock comes from `rt_spin_trylock()` in
`__kmalloc_nolock_noprof()`, `bpf_task_storage_get()`, and the tool's own
`on_switch` program under `__bpf_trace_sched_switch`. The program tags are
`bpf_prog_23ca1fe9df5482c1_on_switch` (off-CPU) and
`bpf_prog_457d8057a49291e9_on_switch` (kwork). See `lockdep-table.tsv`.
In the uncounted smoke boot the off-CPU report came 6.8 s after boot.

**Deadlocks.** Every deadlock capture shows the Cfg10 cycle with no
hrtimer lock: the BPF vCPU is in `rt_spin_unlock()`, in
`barn_replace_empty_sheaf()` (8) or `get_from_partial_node()` (3),
spinning in `rt_mutex_slowunlock()` on the wait_lock of the SLUB lock it
took with a trylock. The vCPU that holds that wait_lock is in
`rt_mutex_setprio()` and spins on the BPF vCPU's own rq lock
(`hang-table.tsv`, column `wants_bpf_cpu_rq_lock`: yes in all
11). The only BPF programs in these guests are perf's.

**The first kwork campaign.** 22 of its 24 boots ran the workload to the
end (last heartbeat at 120 s, then the runner's final line). They were
then stopped for 12 s of console silence while `perf kwork top` built its
report after SIGINT. In each capture the one running vCPU executes user
code at a PIE address, which is perf (`classify-first-kwork.txt`). The
guest printed a ticker only after perf had exited, which was a fault in
`init_perf_tools.sh`. These 22 boots count as runs of 110 s with the tool
attached and no deadlock, but without perf's report. In the rerun
(`kwork2`) the ticker runs from the end of the workload until perf
exits, with a wall timeout of 400 s.

## What this shows

Both unmodified tools reach the deadlock that DETECTION.md predicts for
`tp_btf/sched_switch`. `perf record --off-cpu` hung 5 of 24 production
boots. It created about 170 task-storage entries a second under this
workload, against about 40,000 in the P3.2.2 program. `perf kwork top -b`
hung 5 of 48: 2 in the first campaign, 3 in the rerun. The workload is artificial: heavy SLUB churn across
CPUs to make the sheaf and barn locks contended, and two loops that fork
short-lived tasks. A system with less contention on these locks would
reach the cycle less often. These runs do not measure how often.

## Files

- `run/`: everything the instance wrote under `results/p3.5`: logs of
  setup, builds and campaigns; per campaign directory `boot-NN.log`,
  `boot-NN.gdb.txt` for every hung boot, `summary.json` and
  `command.txt`; `inputs-*.sha256` (kernels and initramfs of each stage).
- `harness-as-run-1/`: the scripts of the smoke, lockdep, prod and
  control stages; `harness-as-run/`: the same after the ticker fix
  (`init_perf_tools.sh`, `vm_p3_5_campaign.sh`), which the kwork rerun
  used. `harness-as-run*.sha256` list them.
- `kernels/`: configs, releases, SHA-256.
- `perf/`: the recomputed BPF source hashes and the initramfs file list
  (see Kernels and perf).
- `lockdep-table.tsv`, `run-table.tsv`: `p3_5_table.py` over the lockdep
  and production directories.
- `hang-table.tsv`: `cfg10_hang_table.py` over every hung boot (11
  `UNLOCK_ABBA`, and the 22 harness stops of the first kwork campaign as
  `OTHER`); `classify-first-kwork.txt`: `classify_hangs.py -v` over the
  first kwork campaign.
- `post-processing.sha256`: the scripts that made the tables.
- `SHA256SUMS`: every file in this directory.

Reproduce the tables from this directory:

```sh
python3 ../../p3_5_table.py run/lockdep-offcpu-3 run/lockdep-kwork-3
python3 ../../p3_5_table.py run/prod-offcpu-24 run/prod-kwork-24 \
  run/prod-kwork-r2-24 run/prod-none-6
python3 ../../cfg10_hang_table.py --pi-off 0xa18 --rq0 0xffff88803e62f308 \
  run/lockdep-kwork-3
python3 ../../cfg10_hang_table.py --pi-off 0x910 --rq0 0xffff88803e62c708 \
  run/prod-offcpu-24 run/prod-kwork-24 run/prod-kwork-r2-24
python3 ../../classify_hangs.py -v --pi-off 0x910 run/prod-kwork-24
```

`--rq0` is CPU 0's `&rq->__lock`: `__per_cpu_offset[0] + &runqueues +
0x48` from the captures, with a stride of 0x80000 between vCPUs. The two
kernels place `runqueues` differently.
