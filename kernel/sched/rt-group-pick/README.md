# RT group entity lost across a SAVE/RESTORE requeue

`kernel BUG at kernel/sched/rt.c:1694!` (`BUG_ON(idx >= MAX_RT_PRIO)` in
`pick_next_rt_entity()`) with `CONFIG_RT_GROUP_SCHED`.

Status, 2026-12-11: reproduced on mainline `v7.4-rc6` (`292ac9b693fa`) and
tip `sched/core` (`af472be82873`), with and without `PREEMPT_RT`. Nothing has
been sent. The [report](report/lkml-report.txt) and the
[patch](patch/0001-sched-rt-fix-group-entity-lost-across-save-restore.patch)
are unsigned drafts and wait for the human author (`docs/PLAN.md` §0.5).
The author chose to send one mail instead of report plus patch:
[single patch](patch/single/0001-sched-rt-fix-group-entity-lost-across-save-restore.patch),
which links the reproducer at the tag `rtg-pick-repro-20261211`.

First seen in P3.7 on `v7.4-rc5` `PREEMPT_RT`, where the allocator workload
crashed 4 of 6 boots
([P3.7 README](../../locking/rt-spin-trylock/qemu/results-20261206/p3.7/README.md)).
That workload needed perf, BPF and the whole P3.7 kernel. The reproducer
here is a single static program that runs as `/init`.

## Mechanism

A throttled group G keeps running while it holds a PI-boosted task
(`rt_rq_throttled()` is `rt_throttled && !rt_nr_boosted`). Requeueing the
boosted task L without `DEQUEUE_MOVE` loses G's entity:

```text
set_user_nice(L)                       sched_change, DEQUEUE_SAVE
  dequeue_rt_entity(L)
    L leaves G: rt_nr_boosted 1 -> 0, G is throttled again
    G still has H, so its entity is re-enqueued:
      __enqueue_rt_entity(G)           throttled: __delist_rt_entity()
  enqueue_rt_entity(L, ENQUEUE_RESTORE)
    L joins G: rt_nr_boosted 0 -> 1, G is no longer throttled
    __enqueue_rt_entity(G)             !move_entity(): on_rq = 1,
                                       rt_queued = 1, not on a list
```

The root's bitmap is empty while `rt_queued` is set, so the next pick on
that CPU hits the `BUG_ON`. `on_list`, `move_entity()` and the throttled
branch came with `ff77e4685359` ("sched/rt: Fix PI handling vs.
sched_setscheduler()", 2016).

Requeues without `DEQUEUE_MOVE` on `v7.4-rc6`:

| Caller | Source | Tested |
| --- | --- | --- |
| `set_user_nice()` | `kernel/sched/syscalls.c:88` | `-m nice` |
| `migrate_disable_switch()` → `do_set_cpus_allowed()`, `PREEMPT_RT` | `kernel/sched/core.c:2499`, `:2849` | `-m preempt` |
| `__sched_setscheduler()` on a boosted task whose effective priority stays | `kernel/sched/syscalls.c:674` | `-m setsched` |
| The same, with the policy unchanged: `sched_setscheduler(SCHED_OTHER)` on a boosted `SCHED_OTHER` task without a custom slice | `kernel/sched/syscalls.c:593`, `:739` | v1 teardown, see Results |
| `do_set_cpus_allowed()` from affinity changes | `kernel/sched/core.c:2849` | code reading only |

`-m setsched` needs no `nice()` and no SAVE-side delisting. Switching L to
`SCHED_FIFO` at the waiter's priority stops counting it as boosted, so its
own run time throttles G and `sched_rt_rq_dequeue()` delists G. Switching L
back to `SCHED_OTHER` keeps its effective priority, so `DEQUEUE_MOVE` is
dropped, and the `ENQUEUE_RESTORE` unthrottles G without listing it.

## Configuration

`qemu/rtg-arm64.config` is a fragment for `make allnoconfig`
(`KCONFIG_ALLCONFIG`). What matters is `CONFIG_RT_GROUP_SCHED=y` with
`CONFIG_RT_GROUP_SCHED_DEFAULT_DISABLED` unset, `CGROUPS`, `CGROUP_SCHED`,
`FAIR_GROUP_SCHED`, `SMP` and `FUTEX`. `PANIC_ON_OOPS` stops the boot at
the first BUG. `qemu/preempt-nonrt.config` (`CONFIG_PREEMPT=y`) and
`qemu/preempt-rt.config` (`CONFIG_PREEMPT_RT=y`) choose the preemption
model; nothing else differs. All kernels were built with `LLVM=1` on macOS
for arm64; `.config`, `System.map`, `kernel.release`, the applied diff and
the source commit sit next to each `Image` in
`~/codex/linux-work/rtg-artifacts-20261211/` (outside the repository).
`results-20261211/kernels.sha256` lists the image digests.

## Procedure

[`repro/rtg_pi_requeue.c`](repro/rtg_pi_requeue.c), GPL-2.0, runs as PID 1:

1. It mounts `/proc`, `/sys` and the cgroup-v1 cpu controller, creates
   group `rtg` and writes `cpu.rt_runtime_us=10000` (of the 1 s period).
2. H, `SCHED_FIFO` 10 in G on CPU 1, spins and throttles G.
3. L, `SCHED_OTHER` in G on CPU 1, takes a PI futex in user space and
   wakes W, `SCHED_FIFO` 20 in the root group on CPU 0, which blocks in
   `FUTEX_LOCK_PI`. L confirms the boost from `/proc/thread-self/stat`
   (priority < 0), triggers the requeue, and unlocks.
4. The trigger is `setpriority()` (`-m nice`); `fork()` of a 64 MiB
   mapping while P, `SCHED_FIFO` 30 in the root group, wakes on CPU 1 every
   100 µs (`-m preempt`); or a changer task on CPU 2 that switches L to
   `SCHED_FIFO` 20, sleeps 30 ms and switches it back (`-m setsched`).
5. After `-t` seconds it stops P or the changer, makes H and then W
   `SCHED_OTHER` (which ends L's boost), resets L only if it is not
   `SCHED_OTHER`, kills the children and powers off, printing `RESULT: no crash after N s: T triggers, B with
   the owner boosted`. If a child does not exit in 20 s it prints
   `RESULT: STUCK` and the `rt_rq` lines of `/sys/kernel/debug/sched/debug`.

```sh
. ~/codex/linux-work/scripts/env.sh
GEN_INIT_CPIO=$WORK/toolchain/gen_init_cpio \
  qemu/build_initramfs.sh <linux-src> <build-dir-with-usr/include> <out>
qemu/run_repro.sh <Image> <out>/initramfs.cpio.gz <log> -m nice -t 10
qemu/run_campaign.sh <artifacts> <out>/initramfs.cpio.gz qemu/results-20261211 5 10 <kernel>:<mode>...
```

`run_repro.sh` boots QEMU `virt` with 4 CPUs and 512 MiB. The Homebrew QEMU
11.1.4 on the host has no HVF, so it used TCG (`-accel tcg,thread=multi
-cpu max,pauth-impdef=on`). Its verdict is `BUG` (`kernel BUG at` in the
log), `PASS` (a `RESULT: no crash` line), `HANG` (300 s timeout) or
`OTHER`.

## Candidate fixes

- **A, relist** ([patch](patch/0001-sched-rt-fix-group-entity-lost-across-save-restore.patch)):
  `__enqueue_rt_entity()` lists the entity when `move_entity(flags) ||
  !rt_se->on_list`. The tested kernels carried an earlier wording of the
  comment; the code lines are identical.
- **C, keep_listed**: the throttled branch delists only on a move
  (`rt_se->on_list && move_entity(flags)`), so a SAVE/RESTORE pair never
  takes the entity off its list. It handles `-m nice`, but in `-m setsched`
  G was delisted when it throttled, before the requeue, so there is no list
  position to keep. The model also shows C leaving a throttled group on its
  parent's list.
- **A + probe**: A plus a test-only `printk_deferred()` each time the new
  `!on_list` branch runs (at counts 1, 2, 4, …), to show the tested path is
  the fixed one.

The [TLA+ model](tla/README.md) checks the same bookkeeping: `v7.4-rc6`
violates `NoPickBug` with SAVE/RESTORE (`Cfg2`) and with setscheduler
(`Cfg4`); A passes every invariant with all triggers (`Cfg5`); C passes
SAVE/RESTORE (`Cfg6`) but fails with setscheduler (`Cfg7`, `Cfg8`).

## Results

Each boot ran its trigger for 10 seconds (`-t 10`). The verdicts below are
re-derived from the logs by [`qemu/summarize.py`](qemu/summarize.py).
`summary.tsv` holds the verdicts from `run_repro.sh` at run time. Those
predate the `WARN` verdict, so the two non-RT `WARN` boots appear there as
`OTHER`. The probe column is the highest power of two printed, so it is a
lower bound. Sites are file and line as printed: the `BUG_ON` is at 1694 on
`v7.4-rc6`, 1695 with C applied and 1703 on `sched/core`.

### Main matrix (initramfs v1)

| Kernel | Trigger | Boots | Verdicts | Triggers per PASS boot | Probe count | Site |
| --- | --- | ---: | --- | --- | --- | --- |
| `rc6-nonrt-base` | `nice` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-nonrt-base` | `preempt` | 5 | 3 PASS, 2 WARN | 1,613–1,668 | – | `WARNING: kernel/sched/rt.c:1371` |
| `rc6-nonrt-base` | `setsched` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-nonrt-fixA` | `nice` | 5 | 5 PASS | 103,997–139,775 | – | – |
| `rc6-nonrt-fixA` | `setsched` | 5 | 5 PASS | 13–16 | – | – |
| `rc6-nonrt-fixAprobe` | `nice` | 2 | 2 PASS | 106,353–107,830 | ≥65,536 | – |
| `rc6-nonrt-fixAprobe` | `setsched` | 2 | 2 PASS | 17–19 | ≥16 | – |
| `rc6-nonrt-fixC` | `nice` | 5 | 5 PASS | 109,125–145,155 | – | – |
| `rc6-nonrt-fixC` | `setsched` | 5 | 4 BUG, 1 PASS | 20–20 | – | `kernel BUG at kernel/sched/rt.c:1695` |
| `rc6-rt-base` | `nice` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-rt-base` | `preempt` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-rt-base` | `setsched` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-rt-fixA` | `nice` | 5 | 5 PASS | 85,880–92,652 | – | – |
| `rc6-rt-fixA` | `preempt` | 5 | 5 PASS | 1,256–2,185 | – | – |
| `rc6-rt-fixA` | `setsched` | 5 | 5 PASS | 251–256 | – | – |
| `rc6-rt-fixAprobe` | `nice` | 2 | 2 PASS | 94,115–119,188 | ≥65,536 | – |
| `rc6-rt-fixAprobe` | `preempt` | 2 | 2 PASS | 1,480–1,488 | ≥4,096 | – |
| `rc6-rt-fixAprobe` | `setsched` | 2 | 2 PASS | 248–252 | ≥128 | – |
| `rc6-rt-fixC` | `nice` | 5 | 5 PASS | 72,656–115,927 | – | – |
| `rc6-rt-fixC` | `preempt` | 5 | 5 PASS | 1,622–2,175 | – | – |
| `rc6-rt-fixC` | `setsched` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1695` |
| `schedcore-nonrt-base` | `nice` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1703` |
| `schedcore-nonrt-base` | `setsched` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1703` |
| `schedcore-nonrt-fixA` | `nice` | 5 | 5 PASS | 105,491–145,667 | – | – |
| `schedcore-nonrt-fixA` | `setsched` | 5 | 5 PASS | 14–20 | – | – |
| `schedcore-rt-base` | `nice` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1703` |
| `schedcore-rt-base` | `preempt` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1703` |
| `schedcore-rt-base` | `setsched` | 5 | 5 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1703` |
| `schedcore-rt-fixA` | `nice` | 5 | 5 PASS | 91,518–125,462 | – | – |
| `schedcore-rt-fixA` | `preempt` | 5 | 5 PASS | 1,567–2,178 | – | – |
| `schedcore-rt-fixA` | `setsched` | 5 | 5 PASS | 251–254 | – | – |

- Every unpatched kernel crashed on every trigger it was run with: 50 of
  50 boots, `-m preempt` on `PREEMPT_RT` only.
- A passed all 60 boots, including the 10 with the probe; the probe shows
  the new branch running in every mode. On non-RT `-m setsched` it ran
  about once per trigger: 16 or more relists against 17–19 triggers.
- C passed `-m nice` and `-m preempt` (15 boots) and crashed `-m setsched`
  in 9 of 10, as the model predicts (`Cfg8`).
- Non-RT `-m preempt` was meant as a control: without `PREEMPT_RT` nothing
  in it requeues without `DEQUEUE_MOVE`. In 2 of 5 boots the test's own
  teardown hit `WARN_ON_ONCE(!rt_se->on_list)` (rt.c:1371) in
  `__dequeue_rt_entity()`. The v1 teardown called
  `sched_setscheduler(owner, SCHED_OTHER)` while the owner was boosted, to
  get it out of the throttled group. `_sched_setscheduler()` leaves
  `sched_runtime` at 0 unless the task has a custom slice, so even this
  no-op request on a `SCHED_OTHER` task goes on to `change:`. There the
  boost keeps the effective priority, so `DEQUEUE_MOVE` is dropped: the
  `-m setsched` mechanism again. The next dequeue with `DEQUEUE_MOVE`, by
  the hog's switch to `SCHED_OTHER` or by the owner blocking in
  `waitpid()`, found the group entity queued off its list.

### Controls (initramfs v2)

Reproducer v2 tears down in a different order: it stops the preempter or
changer, makes the hog and then the waiter `SCHED_OTHER`, which ends the
owner's boost, and only then resets the owner, if it is not `SCHED_OTHER`.
[`reproducer-v1-to-v2.diff`](qemu/results-20261211/reproducer-v1-to-v2.diff)
shows the change. The v1 source reconstructed from that diff rebuilds to
the same SHA-256 as the binary used in the main matrix (`f2a23dae…`).

| Kernel | Trigger | Boots | Verdicts | Triggers per PASS boot | Probe count | Site |
| --- | --- | ---: | --- | --- | --- | --- |
| `rc6-nonrt-base` | `nice` | 2 | 2 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-nonrt-base` | `preempt` | 10 | 10 PASS | 1,651–2,264 | – | – |
| `rc6-nonrt-fixA` | `preempt` | 5 | 5 PASS | 1,644–2,274 | – | – |
| `rc6-nonrt-fixAprobe` | `preempt` | 2 | 2 PASS | 1,558–1,654 | – | – |
| `rc6-rt-base` | `preempt` | 2 | 2 BUG | – | – | `kernel BUG at kernel/sched/rt.c:1694` |
| `rc6-rt-fixA` | `setsched` | 2 | 2 PASS | 256–258 | – | – |
| `schedcore-nonrt-base` | `preempt` | 5 | 5 PASS | 1,666–1,682 | – | – |
| `schedcore-nonrt-fixA` | `preempt` | 5 | 5 PASS | 1,634–2,281 | – | – |

- With v2, non-RT `-m preempt` is a clean control: 10 of 10 unpatched
  boots on `v7.4-rc6` and 5 of 5 on `sched/core` passed without a warning.
  With the probe, the new branch never ran in that mode. The `WARN`s in the
  main matrix came from the v1 teardown.
- v2 still crashes the unpatched kernel, and A still passes `-m setsched`
  with it.
- The main matrix stands. Its `BUG` boots crashed within 7 seconds, before
  any teardown. Its `PASS` boots logged no warning, teardown included.

## Files

| Path | What it is |
| --- | --- |
| `repro/rtg_pi_requeue.c` | the reproducer |
| `qemu/rtg-arm64.config`, `qemu/preempt-*.config` | kernel configuration fragments |
| `qemu/build_initramfs.sh`, `qemu/run_repro.sh`, `qemu/run_campaign.sh` | build, boot and campaign scripts |
| `qemu/results-20261211/` | boot logs, `summary.tsv`, digests |
| `tla/` | the TLA+ model; its eight TLC configurations are the suite's `tlc_rtg_*` checks |
| `patch/` | fix A as an unsigned draft, with checkpatch output; `patch/single/` is the one-mail version to send |
| `report/lkml-report.txt` | the bug report draft |
