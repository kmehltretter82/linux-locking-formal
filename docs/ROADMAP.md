# Project review and next milestones

12 December 2026 · Reviewed `7441716` and the local working tree.

**Prioritize [RFC v4 for BPF allocation under PREEMPT_RT scheduler locks](RFC-V4-PLAN.md).**
Start with the original `sched_waking` case. Compare targeted refusal with
a cache-only raw local trylock path. Require TLA+ checks, independent
runtime verification and evidence of useful output before selecting a
kernel patch. The perf work can proceed independently.

All 111 existing checks met expectations in an isolated working-tree
export. Preserve that baseline alongside the v4 work. Keep RT group pick
as a stable-kernel regression benchmark. Its future upstream role is
uncertain. Revisit HCBS when a new revision is available for comparison.
[PLAN.md](PLAN.md) records the
research history and maintainer constraints. [PLAN-NEXT-SUBMISSION.md](PLAN-NEXT-SUBMISSION.md)
tracks the perf and allocator decisions. Several links below refer to local
files absent from `7441716`. Upstream status comes from the repository
records and needs refreshing before submission.

## What the evidence supports

| Area | Strongest result | Limit |
|---|---|---|
| [BPF allocation and priority inheritance](../kernel/locking/rt-spin-trylock/README.md) | The PI model and kernel captures cover slow trylock and unlock/wakeup cycles. [Nine production hangs](../kernel/locking/rt-spin-trylock/qemu/results-20261204/README.md) were recorded in 48 `sched_waking` boots. | Existing controls assume a known lock context. The proposed cache-only transaction and its detection still need validation together. |
| [RT group pick](../kernel/sched/rt-group-pick/README.md) | In the arm64 main matrix, all 50 affected baseline boots hit the BUG. Relisting passed 50 ordinary and 10 instrumented boots. The alternative still failed 9 of 10 policy-change boots. [Four stable branches](../kernel/sched/rt-group-pick/lts/README.md) add 70 baseline failures and 70 patched passes on x86. | The [model](../kernel/sched/rt-group-pick/tla/README.md) has one CPU and one group level. Keep the separate teardown controls out of the affected-case counts. |
| [CPU hotplug](../kernel/sched/hotplug-push/README.md) | Nineteen TLC configurations, Lean field-stability proofs and QEMU tests distinguish candidate fixes on migration, runqueue locking and clock updates. | The kernel tests used injected delays. They establish feasibility, with no estimate of production frequency. |
| [BPF range tree](../kernel/bpf/arena-range-tree/README.md) | The differential test covers 38,912 cases. [KLEE](../kernel/bpf/arena-range-tree/klee/results-20261206/README.md) completed 18,559 paths at eight slots on the actual tagged-pointer trees. KUnit distinguishes the two reverted fixes. | Single-threaded and bounded. The five-slot CBMC matrix uses tree shims. |
| [Perf on PREEMPT_RT](../kernel/locking/rt-spin-trylock/qemu/results-r1-20261211/results/summary.txt) | On the same production RT kernel, stock perf hung in 4 of 48 boots and the perf-only draft in 0 of 48. All 102 perf-only boots across three configurations met the output checks. | Evidence for two workloads on the pinned slab base. General allocator safety remains open. |
| [Hierarchical Constant Bandwidth Server (HCBS)](../kernel/sched/hcbs/README.md) | RFC v7 review combines eleven TLC configurations, two Lean modules, build checks and guest measurements. [Runtime monitoring](../kernel/sched/hcbs/rv/README.md) exposed a separate budget replenishment question, HCBS-15. | The three TLC scenarios cover admission, balance queues and migration. They omit replenishment. The monitor has known false positives and coverage gaps. |

## 1. Establish a reproducible baseline first

| Snapshot | Checks | What was verified |
|---|---:|---|
| Commit `7441716` | 90 | The manifest predates registration of the eight RT group configurations. The working directory now has different logs for 71 checks. All 35 indexed traces still match. |
| [11 December working tree](../evidence/verification-20261211.txt) | 100 | Added those eight checks and two candidate validator self-tests. All 140 local log and trace hashes matched. |
| 12 December review export | 111 | Added eleven HCBS configurations. The [runner](../scripts/run_checks.py) recorded 57 passes and 54 expected counterexamples, including probes and deliberate mutations. All 159 log and trace hashes matched. |

The review run covered 86 TLC configurations across 17 models, seven CBMC
entries and 18 other checks. Lean built ten library targets and the axiom
audit covered 59 declarations. With `KERNEL_SOURCE` set, the runner regenerated
and matched the archived graphs for `fe6ff8d5d675`, `292ac9b693fa` and
`c6e6bf9b097d`. Kernel boot results below come from archive review.
The temporary run left the local 100-check manifest and logs intact.

- [ ] Preserve the current evidence before rerunning in place. Separate the
  work by topic so each commit includes the inputs its checks need. Keep
  local kernel worktrees, build directories and correspondence drafts out
  of the evidence package.
- [ ] Record the source revision, runner hash, individual kernel revisions,
  configuration hashes and check IDs. Distinguish fresh executions, archive
  validation and validator self-tests. Put each run in a separate directory.
- [ ] Update the [project index](../README.md), [scheduler index](../kernel/sched/README.md)
  and [source map](SOURCE-CORRESPONDENCE.md) with the two newer scheduler
  cases and their own baselines. Pin Lean locally and reconcile the TLC jar
  lookup and Z3 versions with [TOOLCHAIN.lock](../TOOLCHAIN.lock).
- [ ] Use the same verdict checks in the suite and the benchmarks. Match
  CBMC failures by property ID. For a temporal counterexample, verify which
  property was checked and retain the trace. Add tests that substitute a
  different failing property. Ensure optimized Python cannot disable checks.

**Done when** a fresh checkout can list the same checks as the manifest,
verify every digest with [the bundle verifier](../scripts/evidence_bundle.py),
and reproduce all expected verdicts in a clean export with `KERNEL_SOURCE`
set. Automate the inventory and archive checks on each change. Run the full
suite on a prepared host before tagging a result.

## 2. Retain the RT group case as a historical benchmark

These are maintenance tasks for affected kernels. They can wait until
the v4 comparison is ready.

- [ ] Extend [benchmark B08](../benchmarks/run_benchmarks.py) beyond the
  original `SchedulerWakeup` observation. Include `RtGroupPick` configurations
  2 and 4 for the baseline, 5 for relisting and 7–8 for the alternative.
  Retain the original case as provenance.
- [ ] Turn [the log summarizer](../kernel/sched/rt-group-pick/qemu/summarize.py)
  into a checked comparison against the expected cells. Verify boot IDs,
  kernel and patch identity, failure site, nonzero trigger counts, probe
  activity and the v2 controls. Add portable log hashes for the stable runs.
  Four 6.12 RT logs have shutdown output interleaved with the final line.
  All 70 patched stable logs show positive trigger and boost counts in the
  ten-second progress sample. Use that sample to cross-check the verdict.
- [ ] Reconcile the one-mail draft with the tested diff, stable results
  and dated review status. Keep author approval and sending separate.

**Done when** one offline command regenerates both tables from raw logs,
rejects a missing boot or unrelated failure, and explains why the alternative
fails. Label each of the nine benchmark pairs by evidence type. A score of
9/9 describes this selected corpus. It provides no population error rate.

## 3. Separate the perf decision from the allocator decision

**Advance perf alone for review.** On production RT the [perf-only runs](../kernel/locking/rt-spin-trylock/qemu/results-r1-20261211/results/perf-only/)
recorded 39,013–42,594 off-CPU samples per boot. Kwork measured 1.008–1.011
times the reference task's CPU time. Keep the [combined 204-boot run](../kernel/locking/rt-spin-trylock/qemu/results-20261211/all-campaigns-validation.json)
as a separate experiment. Leave global lock tracking on hold.

- [ ] Register replay of the archived campaigns alongside the two self-tests.
  Report the stock control separately. Check off-CPU duration against known
  sleep intervals, capacity exhaustion, PID reuse, migration, hotplug and
  lost observations. Require accurate output or an explicit loss indication.
- [ ] Correct the S3 table using the [loader](../kernel/locking/rt-spin-trylock/qemu/arena_null_memcg/arena_null_memcg.c)
  and [validator](../kernel/locking/rt-spin-trylock/qemu/perf_tools/validate_candidate_results.py).
  In 24 non-RT boots the NULL kfunc faced memory pressure. In 27 RT boots
  the kfunc ran with headroom and mmap faults tested reclaim. Agree on the
  expected RT behavior under pressure before claiming that case is covered.
- [ ] Report memory gauges separately. Slab returned to baseline, while the
  validator permits up to 16 KiB extra for both `current` and `kernel`.
  In the 51 deferred-free runs, `current` finished above baseline once and
  `kernel` did so 20 times. Repeat allocate/free/drain cycles in one cgroup,
  compare with idle controls and record the trend through teardown.
- [ ] For the allocator audit, pair each source graph with its own [resolved
  configurations](../kernel/locking/rt-spin-trylock/qemu/results-20261211/configs-x11/).
  All three revisions project to 41 edges and 12 classes in each production
  mode and 66 edges and 17 classes with RT lockdep. Check the actual edges,
  guards and uncovered sites. Equal counts alone cannot establish coverage.

**Done when** the perf-only candidate has a target, agreed behavior and
functional checks on its final diff. A broader allocator proposal still
needs its own allocation and free audit, including callers whose lock
context cannot be inferred from the attach point.

## 4. Strengthen the proofs behind the claims

**Follow-up for the v4 cleanup path.** In a temporary
copy of [DeferredFree.tla](../kernel/mm/deferred-free/tla/DeferredFree.tla),
adding `ProbeOfflineDrained == ~cpuOnline => pending = {}` and checking
`INVARIANT ProbeOfflineDrained` in the [fair, live-worker configuration](../kernel/mm/deferred-free/tla/Cfg_DeferredFreeLivenessSafe.cfg)
produced a six-state TLC counterexample.
Both producers enqueue, both request work, then the CPU goes offline with
both items pending. The consumer can still run afterward. This explains
how `EventualReclaim` can hold while the offline transition leaves work
queued. This observation concerns the abstraction only.

- [ ] Update §6 of the source map, which still describes the earlier model
  without fairness. Map the actual teardown boundary to the pinned source.
  Model draining or transfer to a live worker. Check ownership before and after
  handoff, state the fairness assumptions, and add a control that loses the
  handoff. Connect one deferred object to the [allocator](../proofs/lean/ParameterizedAllocator.lean)
  and [memcg](../kernel/mm/memcg/tla/MemcgAccounting.tla) models, including
  the temporary charge during abort. Check that it is reclaimed and
  accounted for exactly once.
- [ ] Narrow two claims immediately. The [refined SLUB model](../kernel/mm/slub-nolock/refinement/tla/SlubNolockRefined.tla)
  checks a Boolean updated by atomic actions. Full linearizability needs
  invocation and response histories checked against a sequential specification.
  [The RV proof](../proofs/lean/RvMonitorEquiv.lean) equates two Lean
  representations of the monitor on finite traces. The [RV README](../kernel/locking/rt-spin-trylock/rv/README.md)
  also claims a refinement to `ContextCalculus` that remains to be proved.

**Done when** the teardown model has a reachable handoff, a passing ownership
and progress check and a failing control with the expected property. Link
each advertised guarantee to an executable check or theorem and label any
remaining environment assumptions.

## 5. Keep HCBS review focused

Use the [review ledger](../kernel/sched/hcbs/review/ledger.md) to avoid
duplicate reports. For HCBS-15, compare budget conservation and forward
progress separately. In the archived `parentzero` common window, fix 2b
reduced the parent's task from 26% under fix 2 to **0%**. That finite window
cannot establish starvation or acceptable service. Specify the service
expected once updates stop, then measure recovery. Use common-window CPU
accounting alongside monitor events and mark gaps as inconclusive.

**Done when** a pinned revision has a repeatable comparison with controls
and a disposition for each finding. Recheck the next series against that
record before revisiting any held reply.

## Review run record

The input was a temporary copy of 4,038 tracked and non-ignored untracked
files before the roadmap edits, excluding `.worktrees/`. The command was
`python3 -u scripts/run_checks.py` with TLC local sockets available and
`KERNEL_SOURCE` pointing to a local Linux Git checkout. The export and
its generated evidence were temporary. A committed baseline and its
matching evidence bundle remain to be made.

| SHA-256 input | Digest |
|---|---|
| `scripts/run_checks.py` | `96e7f6b689b9a22e53a3d85b7f6741de11dafd182816f0e5b4906389e3411b32` |
| Export, concatenating each byte-sorted relative path, NUL and raw SHA-256 of its contents | `b0e6f814fdf1949201f0282f8159d1e7589642b0329054e619e8d76269ef6c3a` |
