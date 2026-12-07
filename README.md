# Formal models of Linux kernel locking

These are formal models of kernel code around PREEMPT_RT locking, the
no-lock allocators (kmalloc_nolock(), kfree_nolock(), free_pages_nolock()
and the per-CPU trylocks below them), the BPF arena's range_tree, and the
scheduler's push stoppers during CPU hotplug. Most of them are TLA+
specifications checked with TLC. range_tree.c went through CBMC and an
exhaustive differential test as it is in the kernel. Where a model
predicted a deadlock or a race, a kernel in QEMU was made to show it or
not, and the results are kept next to the model.

The code is concurrent, much of it lockless, and the bugs need several
CPUs to line up: a task leaving a migrate-disabled section while a
stopper picks its new CPU, a BPF program allocating under the scheduler's
raw locks while another task waits for the same rt_mutex. A reproducer
only finds the interleavings it happens to hit. A model checker goes
through all of them for a small configuration. So every variant of the
code becomes a switch in the model: with the variant that has the bug
TLC finds the trace, with the fix it shows the properties for every
interleaving of that configuration.

Most of the models were written while a fix was being discussed on the
lists, to check the proposals against each other. What they found is
listed below.

## Layout

`kernel/` has one directory per subsystem and in it one directory per
model, named for what it models. Inside a model every method has a
directory of its own:

    tla/           TLA+ models, their TLC configurations, traces and results
    cbmc/          CBMC harnesses of the C functions
    differential/  the C functions against a reference, every input up to a small size
    litmus/        litmus tests for the Linux kernel memory model
    kunit/         KUnit tests derived from the counterexamples
    qemu/          kernels, hooks and workloads that check a model on a running kernel, with the results

Next to `kernel/`:

    proofs/lean/   Lean 4 proofs (8 modules, 0 sorry, axiom-audited): lock closure,
                   interval algebra, field stabilization, execution-context calculus,
                   parameterized allocator conservation, lockdep soundness,
                   Ramadge-Wonham supervisory control, and rvgen monitor equivalence
    tools/         Z3 lock-graph extractor/closure and CEGIS policy synthesis,
                   partial-observation trace validator, RV monitors, P7 weak-memory
                   archive verifier (`herd7`/`GenMC`/`Dat3M`/ARM64 `klitmus7`), and TLC jar
    benchmarks/    P10.3 curated 9-pair historical kernel bug & mutation benchmark corpus
    scripts/       run_checks.py, which runs every check of the repository
    evidence/      manifest.json of the last full run: tool versions, results, log hashes
    docs/          PLAN.md, the file:line map of every model to v7.4-rc5
                   (SOURCE-CORRESPONDENCE.md), the upstream timeline (DESIGN-SPACE.md)

## Where the code stands

The line under the title of every model's README says where the code it
describes stands:

    mainline            the code is in Linus' tree
    queued              applied to a tree for the next pull request
    proposed            not applied anywhere
    not merged          dropped or replaced, kept as the record

followed by what that means for the model: "as modelled", or what
changed in the code after the model ran. `git grep '^Status:' kernel`
lists them all.

## The models

Scheduler, [`kernel/sched/`](kernel/sched/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`hotplug-push/`](kernel/sched/hotplug-push/) | the push stoppers against CPU hot-unplug, lockless migrate_disable() and load balancing, and where to call __select_fallback_rq() | TLA+, QEMU, Lean | queued in tip sched/urgent; fix proposed |

Locking, [`kernel/locking/`](kernel/locking/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`rt-spin-trylock/`](kernel/locking/rt-spin-trylock/) | rt_spin_trylock() and rt_spin_unlock() reached from kmalloc_nolock() under the scheduler's and the hrtimer's raw locks, timed latency budgets, bare-VM rtla profiling, and in-kernel `rvgen` monitor | TLA+ (TLC, Apalache), QEMU, Z3, Lean, UPPAAL/TChecker, `rtla`, `rvgen` | mainline at v7.4-rc5 |
| [`raw-local-trylock/`](kernel/locking/raw-local-trylock/) | a per-CPU trylock with an acquired flag across task, hardirq and NMI | TLA+, generated code (LTO/sanitizers), E1 counting, `herd7`/GenMC/Dat3M/ARM64 `klitmus7` | proposed |
| [`execution-context/`](kernel/locking/execution-context/) | type-and-effect calculus of kernel execution contexts (`!RT` vs `PREEMPT_RT`) | TLA+, Lean 4 (`ContextCalculus`), Z3 | proposed |
| [`rtmutex/`](kernel/locking/rtmutex/) | multi-lock transitive PI chain walk, `TASK_RTLOCK_WAIT` saved-state wakeup, P3.7 `rt.c:1694` `pick_task_rt()` bug, and weak-memory owner handoff | TLA+, `herd7`/GenMC/Dat3M/ARM64 `klitmus7` | mainline at v7.4-rc5 |
| [`lockdep/`](kernel/locking/lockdep/) | lockdep class-level closure vs per-instance soundness gap | TLA+, Lean 4 (`LockdepSoundness`) | mainline at v7.4-rc5 |

Memory management, [`kernel/mm/`](kernel/mm/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`slub-nolock/`](kernel/mm/slub-nolock/) | SLUB per-CPU sheaves (main/spare/RCU), barn, capacity bounds, hotplug drain, and linearization histories | TLA+ (abstract + refined), Lean 4 (`ParameterizedAllocator`) | mainline at v7.4-rc5 |
| [`deferred-free/`](kernel/mm/deferred-free/) | llist_add() and irq_work_queue() ordering, fairness/hotplug liveness, and weak-memory Dekker barrier | TLA+ (safety + liveness), `herd7`/GenMC/Dat3M/ARM64 `klitmus7` | mainline at v7.4-rc5 |
| [`page-allocator/`](kernel/mm/page-allocator/) | per-CPU pages (PCP), `FPI_NOLOCK` try/defer fallback, draining, and migration | TLA+, Lean 4 (`ParameterizedAllocator`) | mainline at v7.4-rc5 |
| [`memcg/`](kernel/mm/memcg/) | nolock stock batching, charge conservation, aborts, and deferred `obj_cgroup` release (`94fa741f681`) | TLA+, CBMC | `slab/for-7.5` `94fa741f681` |

RCU & Hotplug, [`kernel/rcu/`](kernel/rcu/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`object-lifetime/`](kernel/rcu/object-lifetime/) & [`cpu-hotplug/`](kernel/rcu/cpu-hotplug/) | grace-period reclamation (`call_rcu`/`synchronize_rcu`) and `cpus_read_lock` per-CPU teardown | TLA+ | mainline at v7.4-rc5 |

BPF, [`kernel/bpf/`](kernel/bpf/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`arena-range-tree/`](kernel/bpf/arena-range-tree/) | range_tree.c under allocation failure, and the lifecycle of an arena slot | CBMC, KLEE, differential, KUnit, TLA+, Lean | mainline at v7.4-rc5 |

## What the models found

The model READMEs have the details and the traces. In short:

- **Push stoppers**: tip's sched/urgent drops the is_cpu_allowed()
  recheck after the push stoppers' select_fallback_rq(), which runs
  before rq_lock(). A task that is migration-disabled at that moment can
  then be moved onto the CPU being unplugged. Reproduced in QEMU with
  injected delays. Of the proposed fixes, selecting under rq_lock() right
  away has the cpuset fallback change a task on another runqueue without
  its lock, and selecting after update_rq_clock() updates the clock twice.
  Selecting inside the checks between rq_clock_start_loop_update() and
  rq_clock_stop_loop_update() passes the model and both QEMU tests.
  [`kernel/sched/hotplug-push/`](kernel/sched/hotplug-push/)
- **rt_spin_trylock() under raw locks**: kmalloc_nolock() from a BPF
  program under a wakee's p->pi_lock deadlocks on PREEMPT_RT, in the
  model and on v7.4-rc5 and the slab tree in QEMU. A guard that refuses
  only pi_lock and rq locks still deadlocks under hrtimer_cpu_base->lock
  in the model. From hrtimer_start the kernels hung in every run through
  the rq lock a PI boost takes. The model finds that two-CPU cycle too,
  and the guard refuses it.
  [`kernel/locking/rt-spin-trylock/`](kernel/locking/rt-spin-trylock/)
- **range_tree**: KUnit cases that each fail exactly when one of the two
  -ENOMEM fixes is reverted. Allocating a node up front, as an RFC did,
  fails at memory.max where no allocation is needed. range_tree_set()'s
  u32 arithmetic relies on arena.c's size limit.
  [`kernel/bpf/arena-range-tree/`](kernel/bpf/arena-range-tree/)

## Reading a TLA+ directory

The `tla/` directories share their conventions.

- `<Name>.tla` is the model, one per directory. Its header maps the
  actions to the kernel source and lists what it leaves out.
- `Cfg<N>_<what>.cfg` or `Cfg_<what>.cfg` is a TLC configuration. Its
  first line says what to expect: `\* expected: pass`, or
  `\* expected: violation <Invariant>` with the invariant that has to
  fail.
- The constants are the switches, and the README of each `tla/`
  directory explains them: a value for each variant of the code, a
  negative control that takes a protection away, the bounds.
- A probe states that some case never happens and is expected to fail.
  That shows the case is reached and the passing configurations are not
  vacuous (`Cfg16` of `hotplug-push`).
- `traces/` has the counterexample of every configuration that expects
  one. `RESULTS.txt` has the verdict, distinct states and time of the
  last run of every configuration, on an 8-core laptop. A configuration
  that has to pass runs with two TLC workers, a violation with one, so
  that its counterexample is the same on every run.

## Running

The TLA+ models need Java 21 and `tla2tools.jar` (TLC 2.19, see
[`tools/README.md`](tools/README.md)):

    export TLA2TOOLS=/path/to/tla2tools.jar    # or put it into tools/
    cd kernel/sched/hotplug-push/tla
    ./check-all.sh                                   # all 19 configurations, about a minute
    ./check.sh Cfg9_NpcPush_SelectAfterRqLock_UnlockedRqEdit 4   # one, with 4 workers

`check.sh` logs to `logs/<configuration>.log` and prints one line with
the expected and the actual result. `TLC_WORKERS`, `TLC_METADIR` and
`JAVA` tune a run.

`scripts/run_checks.py` (or `scripts/check_all.sh`) runs everything:
every TLC configuration, the CBMC harnesses and matrix, the differential
and KUnit host tests, the Lean proofs and the tools. It is strict: a
parse error, a missing tool or file, a negative control that fails for
the wrong reason, or a cfg whose first line disagrees with the runner's
registry fails the run. It checks the tool versions against
[`TOOLCHAIN.lock`](TOOLCHAIN.lock), rewrites the traces and records every
result with the hash of its log in `evidence/manifest.json`. It takes
about five minutes, most of it the CBMC matrix.

The QEMU directories say in their READMEs how the kernels were built and
run. They need a Linux host with KVM.

## Caveats

- A model describes the tree it names, and its status line says how far
  the code has moved since.
- TLC checks every interleaving of a small configuration: one task and
  four CPUs, two slots, three objects. A pass is a proof for that
  configuration and no more.
- Every model leaves things out, listed in its module header and under
  "Not modelled" in its README. A pass says nothing about what is not in
  the model.
- A clean QEMU run means the behaviour was not seen with that kernel,
  configuration, workload and duration.

## Related

- [`brauner/linux-formal`](https://github.com/brauner/linux-formal): the
  VFS models whose layout this repository follows.
- [`kmehltretter82/linux-rv-lean`](https://github.com/kmehltretter82/linux-rv-lean):
  Lean 4 foundations for runtime verification monitors.
- [`kmehltretter82/fragma`](https://github.com/kmehltretter82/fragma):
  Frama-C contracts.

## License

MPL-2.0, see [`LICENSE`](LICENSE). Code copied from or built into the
Linux kernel keeps the kernel's license, GPL-2.0, as its SPDX line says:
the kernel sources under `kernel/bpf/arena-range-tree/kernel_v74rc5/`,
the CBMC and differential harnesses and KUnit tests that compile kernel
code, the BPF programs under `kernel/locking/rt-spin-trylock/qemu/`, and
the kernel debug hooks under `kernel/sched/hotplug-push/qemu/`. The
patches under `kernel/sched/hotplug-push/qemu/sched-urgent-patches/` are
copies of upstream commits and keep their GPL-2.0 license.
