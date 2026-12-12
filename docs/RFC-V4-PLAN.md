# RFC v4 plan for BPF allocation under PREEMPT_RT scheduler locks

12 December 2026 · Design for discussion. No v4 kernel patch has been verified or sent.

**Try a restricted, cache-only allocation path first.** Start with the
`sched_waking` callback inside the wakee's `p->pi_lock` critical section.
Let a lookup hit return its value. On a create miss, try existing per-CPU
objects and matching memcg credit. If either is busy or missing, return
`NULL` without entering an RT-mutex path. Hand any partial allocation to
safe cleanup. Compare this with refusing creation immediately in the same
scope. The extra machinery has to earn its place by serving real requests.

This combines two ideas from the review. The caller identifies a restricted
context. MM decides what it can do there. A raw local trylock is one way
to protect the short cache operations. It cannot decide when a fallback is
safe. Keep the two perf fixes independent and keep RT group scheduling as a
historical benchmark. Neither is a prerequisite for studying `p->pi_lock`.

## What the reviewers actually said

I cross-checked the public archives for the [RCU sheaf fix](https://lore.kernel.org/all/20260831-b4-kfree_rcu_hotfix-v1-1-4f0fb882638b@kernel.org/T/)
(11 messages), [v1](https://lore.kernel.org/all/20260919171443.90512-1-kmehltretter@gmail.com/T/)
(8), [v2](https://lore.kernel.org/all/20261005070625.8871-1-kmehltretter@gmail.com/T/)
(10), [Emil's allocator selection series](https://lore.kernel.org/all/20261124060357.11700-1-emil@etsalapatis.com/T/)
(28) and [v3](https://lore.kernel.org/all/20261202023506.35176-1-kmehltretter@gmail.com/T/)
(6) against the list archives. The latest snapshots checked on 12 December
were linux-rt-devel at 09:05, bpf at 09:41 and linux-mm at 09:51 UTC.
The positions below are individual views. None of the three approved
this proposed combination.

| Reviewer | Evidence | Implication for v4 |
|---|---|---|
| Harry Yoo | [2 September](https://lore.kernel.org/r/apfwshahN_C6jBSn@nixos/) suggested checking the context in MM. On [25 September](https://lkml.iu.edu/2609.3/03785.html) he endorsed exploring Vlastimil's raw local trylock. On [7 October](https://lore.kernel.org/r/asZ8jmWNoGk5tYce@thinkpad/) he asked for RT locking input before an invasive series. He [objected to global tracking cost](https://lore.kernel.org/r/awWRZ9xCzWLnj_R6@thinkstation/) and [still had no PI solution](https://lore.kernel.org/r/awbvek-HS3OJYJGF@thinkstation/) in November. | The smiley reads as friendly interest. Show what a cache hit buys, what a miss costs and who else pays. |
| Sebastian Andrzej Siewior | [31 August](https://lore.kernel.org/r/20260831143500.x-saxdAs@linutronix.de/) distinguished `pi_lock` from ordinary raw locks. He [suggested consolidating local-lock variants](https://lore.kernel.org/r/20260925143157._HIZ9lrl@linutronix.de/) and [questioned the need for RT-mutex-backed allocation](https://lore.kernel.org/r/20261020152708.3atPlnSl@linutronix.de/). He opposed v2's atomic waiter. | Show the bounded operations and their latency. Ask whether existing primitives can express them before introducing a type. |
| Alexei Starovoitov | On [25 September](https://lore.kernel.org/r/DLO3RV3IQUOV.21BNLF4QS9T4W@gmail.com/) he chose targeted MM refusal and pointed out other helpers reachable from the same program. In November he [defended the nullable API](https://lore.kernel.org/r/DN5FLAUM107A.TFWY9O1V23F3@gmail.com/) and [wanted fewer avoidable failures](https://lore.kernel.org/r/DN5G409Y1VV6.FWWRMP1I8IB1@gmail.com/). His [v3 review](https://lore.kernel.org/r/DN9YC72FH4X6.2K5BIJGDYC6HB@gmail.com/) rejected both the blanket guard and new non-RT failures. | Use targeted refusal as the reference. Preserve ordinary raw-lock callers. Count successful creates as well as prevented lock entries. |

### What changed since October

- [Harry's seven fixes](https://lore.kernel.org/r/f64021c9-21c2-43c9-a847-c44129d8ca75@kernel.org/)
  reached the slab tree. The [December cpuset change](https://lists.openwall.net/linux-kernel/2026/12/08/3035)
  also received [Alexei's ack](https://lore.kernel.org/r/DNFQAUOXNSK2.2IV1C3OHBZ1JO@gmail.com/)
  and was [applied to the slab branch](https://lore.kernel.org/r/d93d3bd5-187b-4872-be5c-8f36e2254ec4@kernel.org/).
  Recheck both on the chosen base. These address other allocator paths.
- [Emil on 9 December](https://lore.kernel.org/r/CABFh=a5qr40EZaUrkdAVohffRebTEJfzTX-1PB=OBSv9csJDUg@mail.gmail.com/)
  proposed choosing a less restrictive allocator where possible.
  [Vlastimil on 10 December](https://lore.kernel.org/r/7c53269d-c576-45d6-a43e-2ce489bf9c30@kernel.org/)
  asked whether BPF can supply context from the attachment and what it
  would miss. Neither resolves a callback that must avoid RT locks.
  [Peter's parity concern](https://lore.kernel.org/r/20261126094403.GA49833@noisy.programming.kicks-ass.net/)
  remains open. Compare one API contract across configurations, keeping
  existing non-RT success paths intact.
- [Kernel captures](../kernel/locking/rt-spin-trylock/qemu/results-20261204/README.md)
  now distinguish seven slow-trylock cycles and two unlock/wakeup hangs
  in 48 production `sched_waking` boots across rc5 and slab `94fa741f6811`.
  Some task identities are inferred through a BPF JIT frame. Report the
  ten lockdep warnings separately.
- [E1](../kernel/locking/raw-local-trylock/e1/results-20261206/README.md)
  found the main sheaf nonempty on 85.1% of marked `sched_waking` attempts.
  Refusal left the objects untouched. It measured neither successful
  transactions nor depletion. A [guard-only perf run](../kernel/locking/rt-spin-trylock/mark-cost/README.md)
  completed with zero off-CPU samples. The separate perf-only draft passed
  output checks in 102 boots. Neither campaign tested this design.

## 1. Pin the scope and the competing behavior

- [ ] Rebase the source map onto a selected BPF or slab commit and record
  the config, queued patches and compiler. Use slab `c6e6bf9b097d` for
  comparison with the perf results. Recheck the changed local-storage
  code on bpf-next. Keep v3's rc5 base for historical comparisons.
- [ ] Start with the actual locked call site. On the slab comparison tree,
  `kernel/sched/core.c` calls `trace_sched_waking()` at 4360 for self-wake
  and 4377 under `p->pi_lock`. On rc6 the lines are 4379 and 4396.
  A tracepoint name cannot distinguish them. Self-wake can inherit outer
  restrictions. Compare a name-only rule against a nested scope around the
  locked callback. Require inheritance through tail calls and nested hooks,
  restoration on every exit and isolation from unrelated tasks.
- [ ] Enumerate each relevant allocation, error unwind and free. On the
  slab base start at `kernel/bpf/bpf_task_storage.c` lines 168–190 and
  `kernel/bpf/bpf_local_storage.c` lines 78, 515 and 602–636. First creation
  can require both an element and owner storage. Include arena, stream
  output and task work in the coverage table. Record unknown probe contexts
  explicitly. A helper-only result cannot establish general MM safety.
- [ ] Keep hardirq and NMI admission unchanged. Exclude a blanket
  `!preemptible()` guard, changes to every raw lock, a private BPF
  allocator, v2's new RT-mutex ownership mode and v3's spare arena node.
  Recheck the [specific v3 regression](https://lore.kernel.org/r/512e79b4496e5fce49ead171f27601bf869950e7ae54704276e47ff50a2963e2@mail.kernel.org/).
  A sleepable `bpf_arena_alloc_pages(uaddr=NULL)` on non-RT must still
  reach reclaim at `memory.max` without a new prerequisite allocation.

## 2. Compare the designs in TLA+

Reuse [RtSpinTrylockDeadlock](../kernel/locking/rt-spin-trylock/tla/README.md)
and [RawLocalTrylock](../kernel/locking/raw-local-trylock/tla/README.md).
The first models lock interleavings. The second checks single-CPU flag
ownership. Neither represents the complete BPF transaction.

| Experiment | Required result |
|---|---|
| Original behavior | Keep Cfg1, Cfg8 and Cfg10 failing on the named deadlock property. Give slow trylock and wakeup reentry separate witnesses so the shortest trace cannot hide either. |
| Refuse creation in the restricted scope | Preserve lookup hits and allow ordinary arena allocation. Check safety and progress. Count every lost create. |
| Raw cache-only attempt in that scope | Check zero, one and two objects, matching charge credit, contention at either resource, repeated requests, publication races and deferred rollback. Require a successful first create with sufficient resources and no interference. |
| Deliberate errors | Detect unsafe barn or stock fallback, early free, double acquisition, leaked credit, lost outer scope and refusal of all eligible hits. Require the precise property and a trace for each. |

- [ ] Prove resource conservation across available, reserved, live and
  pending states. Check that failed publication exposes no partial value.
  Separate bounded work before callback exit from eventual cleanup under
  a live-worker assumption. State CPU-offline assumptions.
- [ ] Link the allocator decisions to the PI model. A successful raw hit
  must bypass both RT acquisition and unlock. Check the same for failure
  and cleanup. Keep Cfg2/3 as timer-only limits and Cfg5/11 as leaf
  allocation controls. Preserve the existing `SpecFair` strong fairness
  assumptions for `T1Progress` and `T2Unblocks`.

**Preliminary result on 12 December.** In an isolated TLC run with Cfg1's
constants, the default check stopped at state 7 on slow unlock. Separate
predicates reached the two-thread slow-trylock cycle at state 25 and the
wakee self-wait at state 27. Substituting `option_c_pi_rq` under `SpecFair`
passed `Safety`, `T1Progress` and `T2Unblocks` over 140 distinct states.
That reference assumes correct detection. A first scratch model of one
cached request ran over 398 states. Recheck it with the controls above
before drawing conclusions.

## 3. Check the same contract with runtime verification

- [ ] Replay exported TLC histories through the existing
  [context and ownership monitors](../tools/rv-monitors/check_monitors.py).
  Track owner per CPU and resource. Add transaction events for a hit,
  failed try, debit, publication, refusal, handoff and completion. Reject
  silent loss of charge or objects even when lock order passes.
- [ ] Extend the [Linux RV monitor](../kernel/locking/rt-spin-trylock/rv/README.md)
  in a test build. Observe the actual lock-held scope independently of
  the candidate's decision. Instrument entry to the RT-backed paths in
  allocation, abort and free. The old event just after `can_spin_trylock()`
  would also flag a legitimate raw cache hit. Exercise a disabled-guard
  control and a known-good hit. Check the generated table and replay
  captured events through the [trace validator](../tools/trace-validator/validate_trace.py).
  Classify gaps, dropped events and unobserved paths as inconclusive.
- [ ] Require both offline replay and live kernel RV on the exact candidate.
  The archived rc5 RV controls passed offline revalidation on 12 December.
  They cover the earlier `sched_switch` instrumentation only.

## 4. Decide whether to draft v4

Before changing shared locks, use the [critical-section audit](../kernel/locking/raw-local-trylock/AUDIT.md)
to show how **every** existing user synchronizes with the raw operation.
An independent flag beside an unchanged RT lock cannot protect the same
data. Keep barn, page stock, refill, reclaim, callbacks and ordinary free
outside the restricted path. Account for the cost and safety of the
handoff itself. Stop this design if those requirements cannot be met.

Compare stock, targeted refusal and the cache-only candidate on the same
base under RT lockdep, production RT and non-RT. Require exercised hits
and misses, balanced charges after drain, unchanged non-RT arena reclaim
at `memory.max`, and usable output from both perf tools. Include old
perf binaries before expanding to `sched_switch`. Collect successful
creates per distinct request, consecutive failures, lost observations,
IRQ-off duration and tail latency under sustained consumption. Report
timer and runqueue coverage separately.

**Decision.** Prefer cache-only support if it adds sustained useful
creates over refusal and meets the safety, cleanup, compatibility and
latency checks. Otherwise take the simpler scoped refusal result to
discussion with its measured functionality loss. If both lose required
behavior, report the evidence and keep the kernel change open.

**Question for review.** Would a restricted allocation scope at known
scheduler callbacks be acceptable, and is the measured benefit of cache
hits worth changing how shared per-CPU state is protected? Bring a small
source map, two PI traces, the comparison table and one RV control.
Keep a local RFC draft separate from author review and sending.
