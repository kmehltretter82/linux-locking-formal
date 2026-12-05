# P3.2.2 runtime evidence — 2026-12-05

Two experiments for `docs/PLAN.md` P3.2.2 on `v7.4-rc5` PREEMPT_RT:

1. Cfg10 on a running kernel: a `tp_btf/sched_switch` program creates and
   deletes task storage while the guest runs the P3.2 slab churn.
2. `/proc/lockdep` from a separate lockdep boot, and the reflexive closure
   of the rt_mutex `wait_lock` class in it.

A hang or lockdep report below is an observation under the recorded kernel,
configuration, workload and duration. A clean result means only that the
behavior was not observed under those conditions. The closure is complete
for the captured lockdep graph, not for all executions of the kernel.

## Instance

- `p322-20261205`, zone `us-central1-a`, `n2-standard-16` Spot, nested
  virtualization, 100 GB `pd-balanced`, Ubuntu 24.04.5 LTS. Created
  `2026-12-05T07:40:57Z`, `maxRunDuration` 10800 s, termination action
  `DELETE`. Every log, capture and keymap here was copied off the
  instance while it ran. The other files were made from those copies.
  It was deleted with `gcloud compute instances delete` at about
  `08:54Z`. Afterwards the project listed no instance and no disk.
- The kernels were built with `KBUILD_BUILD_USER=build` and
  `KBUILD_BUILD_HOST=vm` (`harness-as-run/builds.sh`), so the boot logs
  read `build@vm` as built. No line of any log was edited.
- Host tools: `vm/vm-env.txt` (QEMU 8.2.2, GCC 13.3.0, clang 18.1.3,
  pahole 1.25, GDB 15.1, BusyBox 1.36.1).
- Every file of the harness on the instance is listed in
  `harness-as-run.sha256` and kept in `harness-as-run/`. The scripts that
  ran on the copied results afterwards are listed in
  `post-processing.sha256`; they are the files of the same name in
  `runtime/phase3/` (this repository's `kernel/locking/rt-spin-trylock/qemu/`).

## Kernels

`v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`, clean worktree,
`kernels/source-commit.txt`), built by `harness-as-run/vm_build.sh v74rc5
{lockdep,prod}` after `harness-as-run/vm_setup.sh`, the scripts of the
2026-12-04 campaign. Releases `7.4.0-rc5-rt-lockdep-v74rc5` and
`7.4.0-rc5-rt-prod-v74rc5`.

The config SHA-256 equal the archived ones in
`../../results-20261204/kernels/`: `72a7aae4…3f94` (lockdep) and
`2ff0e85d…3e50` (prod). `bzImage` and `vmlinux` differ from the 2026-12-04
builds (build time, user and host strings); their SHA-256 are in
`kernels/sha256-v74rc5-*.txt`. The binaries are not in the repository.
`offsetof(struct task_struct, pi_lock)` is 0xa18 (lockdep) and 0x910
(prod), `offsetof(struct rq, __lock)` 0x48 (`vm/struct-offsets.txt`), as on
2026-12-04.

## Harness

`runtime/phase3/sched_switch/`, as run in `harness-as-run/sched_switch/`:

- `sched_switch_repro.bpf.c`: `on_sched_switch` is
  `SEC("tp_btf/sched_switch")` and calls `bpf_task_storage_get(&per_task,
  prev, 0, BPF_LOCAL_STORAGE_GET_F_CREATE)` on the task being switched out,
  as `tools/perf/util/bpf_skel/off_cpu.bpf.c:271-272` does. After every
  successful creation it deletes the entry, so every switch allocates. It
  counts attempted, successful and failed creations and failed deletions;
  the runner prints them in `RV_ALLOCATOR_REPRO_RTALLOC` at the end and in
  a `HEARTBEAT` line every second. Same map definition as P3.1/P3.2.
  `on_sched_switch_noalloc` only counts.
- `repro_runner_sched_switch.c`: the P3.2 runner with two more modes.
  `sched-switch` runs the P3.2 `hrtimer` workload unchanged (rfc-v1 slab
  churn, four `clock_nanosleep()` threads, the `SCHED_DEADLINE` thread).
  `lockdep-graph` adds a PI-futex chain: three threads on two
  `PTHREAD_PRIO_INHERIT` mutexes (`SCHED_OTHER` holds m1 for 200 µs,
  `SCHED_FIFO` 10 takes m2 then m1, `SCHED_FIFO` 20 takes m2), so
  `FUTEX_LOCK_PI` blocks and boosts through a chain of two owners.
- `init_sched_switch.sh`: `init_hrtimer.sh` with these modes. In
  `lockdep-graph` it then runs `dmesg -n 1`, copies `/proc/lockdep_stats`,
  `/proc/lockdep`, `/proc/lockdep_stats` again and `/proc/lockdep_chains`
  to tmpfs, and prints each copy between
  `=== P322_FILE_BEGIN name=… bytes=… sha256=… ===` and
  `=== P322_FILE_END name=… ===`, with size and SHA-256 computed in the
  guest.
- `run_x86_qemu.py`: the P3.2 launcher plus these modes, `--append-extra`
  and a saved `command.txt`. Hang rule unchanged: 12 s of serial silence,
  then a GDB backtrace of all four vCPUs.
- `build_initramfs.sh`: BTF from `vmlinux-lockdep` (the program reads no
  structure field).
- `vm_p3_2_2_campaign.sh graph|cfg10`.

Artifacts (`vm/sched-switch-artifacts.sha256`): initramfs
`962eb907…f682`, BPF object `724b37ea…95d5` (kept in `bin/`), static runner
`cbc0b7ef…19c0`. Initramfs and runner are not in the repository;
`build_initramfs.sh` rebuilds them, though not byte for byte (cpio and gzip
timestamps). Build log: `vm/initramfs-build.log`.

As in P3.2, the `SCHED_DEADLINE` thread fails `sched_setattr()` with
`EPERM` (`DEADLINE_SETATTR_FAILED errno=1`), so no user deadline task runs.

## Cfg10: `tp_btf/sched_switch` → `bpf_task_storage_get(F_CREATE)`

`trace_sched_switch()` fires in `__schedule()` with the CPU's `rq->__lock`
held and no hrtimer lock (`kernel/sched/core.c:7434`,
`vm/source-facts.txt`). Commands: `cfg10/*/command.txt`; log
`vm/p3_2_2-cfg10.log`.

| Kernel | Workload | Runs | Hung | Lockdep circular report |
|---|---|---:|---:|---:|
| `v74rc5` lockdep | `sched-switch`, 20 s | 3 | 3 | 3 |
| `v74rc5` prod | `sched-switch`, 40 s | 24 | 24 | — |

- Every run attached the program (`REPRO_ATTACHED`) and went silent soon
  after: the last `HEARTBEAT` line, where there is one (2 lockdep and 15
  prod runs), is from second 1 to 6 of the workload and shows between
  30,766 and 259,881 successful creations and no failure.
- Lockdep, 3 of 3 runs (`cfg10/lockdep-summary.txt`): the task holds
  `&rq->__lock` (taken at `__schedule+0xfb`) and takes the rt_mutex
  `wait_lock` class `_T->lock` in `rt_mutex_slowtrylock()`. The recorded
  chain is `_T->lock --> &p->pi_lock --> &rq->__lock`, with no hrtimer lock
  in it.
- Hangs, 27 of 27 captures, one two-vCPU cycle
  (`cfg10/hang-classification.tsv`; per-CPU detail in
  `cfg10/hang-classification-{lockdep,prod}.txt`):
  - The BPF vCPU took a SLUB `spinlock_t` with a trylock inside
    `__kmalloc_nolock_noprof()` and spins in `rt_mutex_slowunlock()` on its
    `wait_lock`. The unlock is in `barn_replace_empty_sheaf()` (14
    captures) or `get_from_partial_node()` (13).
  - A second vCPU holds that `wait_lock` (same address in all 27). It is a
    waiter in `task_blocks_on_rt_mutex()` → `rt_mutex_adjust_prio()` →
    `rt_mutex_setprio()` and spins in `___task_rq_lock()` on the rq lock of
    the BPF vCPU: in all 27 the address is the BPF vCPU's
    `0xffff88803ea2c708` (prod) or `0xffff88803ea2f308` (lockdep)
    `+ cpu * 0x80000` (column `wants_bpf_cpu_rq_lock`).
  - The BPF program's caller holds that rq lock by construction
    (`trace_sched_switch()` runs under it); the unwind stops at the BPF JIT
    frame. Of the other 54 vCPUs, 28 spin on the same rq lock, 13 wait in
    `csd_lock_wait()`, 7 wait for another `wait_lock` in
    `rtlock_slowlock()`, 3 spin on a task's `pi_lock` in a wakeup (2 of
    them from an rt_mutex unlock), and 3 are running (2 programming the
    local APIC timer, 1 in `rtmutex_spin_on_owner()`).
- Model relation (`tla/RtSpinTrylockDeadlock.tla`):
  `Cfg10_V74rc5_RqLockPiBoost` (`OuterLock = "rq1"`, no hrtimer wake, no
  third task) violates `NoRawLockDeadlock` in 10 states: the allocating task
  holds only the rq lock, and a waiter's PI boost needs that rq lock while
  it holds `wait_lock`. That is the captured cycle. P3.2 found the same
  two-vCPU shape with `hrtimer_cpu_base->lock` also held (54 of 54); here
  the caller holds the rq lock and no hrtimer lock.

The program allocates on every context switch on every CPU. perf does not
delete its entries: `off_cpu.bpf.c` creates storage for `prev` (if
`can_record()`), and `kwork_top.bpf.c:164-165` creates storage for `next`,
so each allocates on the first recorded switch of each task. The runs show
that one allocation in `__schedule()` can complete this cycle. They do not
measure how often perf's allocation pattern does.

## `/proc/lockdep` and the closure of `wait_lock`

Two boots of the lockdep kernel, separate from the Cfg10 runs
(`lockdep/command.txt`, with `--append-extra no_hash_pointers` so keys print
as raw addresses; `nokaslr` as always). The workload is `sched-switch` with
`on_sched_switch_noalloc` attached, which allocates nothing, so no
BPF-made `rq->__lock → wait_lock` dependency enters the graph and no
lockdep report turns lockdep off. The PI-futex chain ran 35,425 / 142,909 /
118,142 (boot-01) and 35,605 / 144,873 / 117,340 (boot-02) rounds
(low/mid/high), with no error. `debug_locks` was 1 before and after the
dump, and no chain hlocks were lost (`lockdep/boot-0N/lockdep_stats-*.txt`).

| Boot | Classes | Direct dependencies (stats) | Printed edges | Chains |
|---|---:|---:|---:|---:|
| boot-01 | 1262 | 9138 | 3515 | 17614 |
| boot-02 | 1266 | 9230 | 3562 | 17844 |

"Direct dependencies" counts every entry of every `locks_after` list;
`/proc/lockdep` prints only those of distance 1. The read is not atomic:
2 (boot-01) and 6 (boot-02) dependencies were added between the stats
copies before and after it.

Extraction (`extract_serial_files.py`, output in
`lockdep/boot-0N/extract.log`): the serial CR before each LF is removed.
Each `/proc/lockdep` dump contained one console message that `dmesg -n 1`
does not hold back, `[   41.…] Disabling IRQ #4` (KERN_EMERG): during the
serial flood the 8250 interrupt was counted as unhandled and disabled.
Taking out exactly that message makes size and SHA-256 equal to the
guest's, so the saved files are byte for byte the guest's copies. The
`/proc/lockdep_chains` dump of boot-01 lost its last 2,843 bytes and end
marker when the guest powered off (`poweroff -f` does not wait for the
UART to drain), so boot-01 has no chains file. Its other three files
verify.

Key map (`lockdep_keymap.py`, run on the instance against `vmlinux-lockdep`
`91241aa5…b8c8`; `lockdep/boot-0N/keymap.tsv`): each class key is mapped to
the vmlinux symbol that contains it and, for local symbols, the
translation unit named by the preceding `STT_FILE` entry. 1150 and 1154
keys resolve; 112 in each boot do not (dynamic keys, and per-CPU static
locks, whose key is their runtime address).

Closure (`lockdep_closure.py`; grammar, seed rule and checks in its
docstring; output in `lockdep/boot-0N/closure/`):

- Nodes are classes, identified by key address (subclass n of key K is
  K + n), never merged by name. Edges are the printed dependency lines. No
  line was left unparsed, no edge target lacks a class record, and no
  edge's printed target name differs from its class record.
- Seed: the class of `rt_mutex_base::wait_lock` set by
  `__rt_mutex_base_init()` (`rtmutex_common.h:181-186`) through
  `scoped_guard(raw_spinlock_init, ...)`. It prints as `_T->lock`. The
  guard's constructor is an inline function (`spinlock.h:606`), so every
  translation unit that uses it has its own key. `__rt_mutex_base_init()`
  is called only in `rtmutex_api.c`, whose only two static keys are
  `__key.2` and `pi_futex_key.0` (`vm/source-facts.txt`). One seed in each
  boot: `0xffffffff83f6d760` (`__key.2`). The second `_T->lock` class
  (`_T->lock#2`, keyed in `drivers/scsi/hosts.c`) is not an rt_mutex
  `wait_lock` and stays separate.
- The reflexive closure has **12 classes** in both boots, identical sets,
  with a witness path from the seed for each (`closure/closure.tsv`).
  Every witness edge is a line of the input (self-check PASS):

  | Depth | Classes |
  |---:|---|
  | 0 | `_T->lock` |
  | 1 | `&p->pi_lock` |
  | 2 | `&rq->__lock`, `&rq->__lock/1`, `&cfs_rq->removed.lock` |
  | 3 | `hrtimer_bases.lock`, `&mm->mm_cid.lock`, `&cfs_b->lock`, `&dl_b->lock`, `&cp->lock`, `&rd->rto_lock`, `&____s->seqcount` |

- Checks of the printed-edge limit. Lockdep's own `FD` of the seed, its
  forward closure over all stored entries, is 12 in both boots, the size
  of the printed-edge closure. In boot-02 the held-lock order of all 17,853
  chains in `/proc/lockdep_chains` was added as edges (this also covers
  distance > 1 and trylocks). Without the 46 classes that have no printed
  edge at all, the closure stays at the same 12. With them it grows to
  449, all through `rcu_read_lock`. That map is acquired with check=0
  (`rcupdate.h:309`), so lockdep never records dependencies for it. RCU
  readers do not wait for each other, so that is not a wait-for path.
  Over all classes, `FD` equals the printed-edge closure for 825 of 1266
  classes (boot-02); for 428 it is larger, through dependencies of
  distance > 1; for 13 it is smaller.
- Other rt_mutex `wait_lock` classes, 346 in each boot
  (`closure/rtmutex-wait-lock-classes.tsv`): `&pi_futex_key`
  (`rt_mutex_init_proxy_locked()`, `rtmutex_api.c:281-293`) and 345 classes
  of statically initialized rt_mutexes, named `<lock>.wait_lock` by
  `__RT_MUTEX_BASE_INITIALIZER` and keyed by their own address. **None is
  in the closure of the seed** (result: not observed in this capture).
  The PI-futex class is a predecessor instead: `&pi_futex_key -> _T->lock`
  is an edge (the hash-bucket `spin_unlock()` under the PI `wait_lock`
  that `rtmutex_api.c:284-292` describes). Its own closure is the 12 plus
  itself (its `FD` is 13). Taken one by one, each of the 346 reaches only
  itself and classes of the seed's closure: 331 (boot-01: 328) reach none
  of them, 14 (17) reach the 11 from `&p->pi_lock` down, and the PI-futex
  class reaches all 12. The closure from all 347 `wait_lock` classes
  together has 358 classes: the 12 and the 346, nothing else.
- `init_task.pi_lock` and `&stop_pi_lock` (the stopper tasks' class) are
  `pi_lock` classes apart from `&p->pi_lock`, and neither is in the
  closure. `rt_rq->rt_runtime_lock`, `sg_policy->update_lock` and
  sched_ext's `dsq->lock` do not occur in the capture at all.

## Limitations

- One configuration (x86_64 KVM guest, 4 vCPUs, the P3 options), one
  revision, boot plus 30 s of one workload. A dependency that this did not
  exercise is not in the graph: CPU hotplug after boot, cgroup migration,
  RT bandwidth, sched_ext, cpufreq, deadline user tasks (the deadline
  thread failed with `EPERM`) and requeue-PI (glibc's condvars no longer
  use it) among them.
- Lockdep records a dependency only between checked locks in the same
  context, and none for a trylock. `/proc/lockdep` prints only distance-1
  dependencies; the `FD` and chain cross-checks above bound what that
  leaves out for the seed, not for other classes.
- The Cfg10 workload allocates on every switch, more often than perf does.
  27 of 27 hung; that the cycle occurs is shown, how likely it is under
  perf is not.

## Files

- `cfg10/`: `lockdep-sched-switch-kvm/`, `prod-sched-switch-kvm-24/`
  (`boot-NN.log`, `boot-NN.gdb.txt`, `summary.json`, `command.txt`), the
  campaign output (`*.out`), `hang-classification.tsv`,
  `hang-classification-{lockdep,prod}.txt`, `lockdep-summary.txt`.
- `lockdep/`: `boot-0N.log`, `summary.json`, `command.txt`,
  `lockdep-graph.out`; `boot-0N/` with `proc-lockdep.raw`,
  `lockdep_stats-{before,after}.txt`, `proc-lockdep_chains.raw` (boot-02),
  `keymap.tsv`, `extract.log` and `closure/` (`summary.txt`, `nodes.tsv`,
  `edges.tsv`, `seeds.tsv`, `closure.tsv`, `fd-check.tsv`,
  `rtmutex-wait-lock-classes.tsv`, `unparsed.txt`, and for boot-02
  `chain-order-extra-{all,graph-only}.tsv`).
- `kernels/`: configs, releases, SHA-256, source commit.
- `vm/`: setup, build and campaign logs, host tools, struct offsets,
  initramfs build log and hashes, `source-facts.txt` (the source lines the
  seed rule relies on).
- `bin/sched_switch_repro.bpf.o`.
- `SHA256SUMS`: every file in this directory.

Reproduce the post-processing from this directory:

```sh
python3 ../../extract_serial_files.py lockdep/boot-02.log /tmp/x
python3 ../../lockdep_closure.py --lockdep lockdep/boot-02/proc-lockdep.raw \
  --keymap lockdep/boot-02/keymap.tsv \
  --chains lockdep/boot-02/proc-lockdep_chains.raw --outdir /tmp/closure
python3 ../../cfg10_hang_table.py --pi-off 0x910 --rq0 0xffff88803ea2c708 \
  cfg10/prod-sched-switch-kvm-24
python3 ../../classify_hangs.py -v --pi-off 0x910 cfg10/prod-sched-switch-kvm-24
```
