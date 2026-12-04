# Linux locking formal models (`linux-locking-formal`)

Formal models and counterexample studies (TLA+/TLC, CBMC, and planned LKMM `herd7` / Lean 4) for Linux kernel locking, `PREEMPT_RT`, and no-lock memory allocators (`kmalloc_nolock`, `kfree_nolock`, `alloc_pages_nolock`, `free_pages_nolock`, `local_trylock_t`, and `bpf_arena` / `range_tree`).

This repository is a **research and verification workspace**, not a patch queue. Mathematical results hold only for the stated models and explicit bounds; claims about a running Linux kernel additionally require line-by-line source correspondence against a pinned tree (**Linux `v7.4-rc5`, `fe6ff8d5d67`**) and empirical kernel reproduction.

See [PLAN.md](PLAN.md) for:
- the **Phase 1 foundation checklist (`P0`–`P4`, 22 items)** and open prototype remediation items,
- the **Phase 2 research architecture (`P5`–`P10`)** spanning an execution-context type-and-effect calculus, ownership-conserving allocator models, Dartagnan/GenMC/LKMM multi-architecture weak-memory verification, guarded lock-dependency analysis + CEGIS policy synthesis, UPPAAL/`rtla` latency verification, and trace/RV conformance, and
- companion links to [`kmehltretter82/fragma`](https://github.com/kmehltretter82/fragma) (Frama-C deductive C contracts), [`kmehltretter82/linux-rv-lean`](https://github.com/kmehltretter82/linux-rv-lean) (Lean 4 RV foundations), and [`brauner/linux-formal`](https://github.com/brauner/linux-formal) (VFS formal models).

---

## Current verified models and bounded prototypes (baseline `v7.4-rc5`)

> [!IMPORTANT]
> The P0 runner-integrity work, P1 RT-mutex refinements, and P2.1–P2.4 range-tree oracle/boundary work are complete at current HEAD. P2.5 now includes an exhaustive five-slot CBMC matrix for unmodified `range_tree.c` over semantic tree shims, plus the exhaustive Clang ASan/UBSan differential harness for actual `lib/rbtree.c`; direct CBMC pointer-SAT verification of the tagged-pointer `lib/rbtree.c` implementation remains open. Every result applies only to its documented model and bounds; it is not a general kernel guarantee.

### 1. `PREEMPT_RT` `rt_spin_trylock()` / `rt_spin_unlock()` lock-order model (TLA+ / TLC)

Model: [tla/RtSpinTrylockDeadlock.tla](tla/RtSpinTrylockDeadlock.tla)

Abstracts `rt_spin_trylock()` / `rt_spin_unlock()` (`kernel/locking/spinlock_rt.c:78-130`, `kernel/locking/rtmutex.c:1370-1485`) interacting with the scheduler raw-lock hierarchy (`kernel/sched/core.c:597-602`):

```text
rt_mutex->wait_lock -> p->pi_lock -> rq->lock -> hrtimer_cpu_base->lock
```

Checked property: `NoRawLockDeadlock` (absence of 1-, 2-, and 3-thread raw-spinlock wait cycles among the 3 modeled threads; does **not** by itself establish starvation freedom, general progress, or bounded RT latency).

| TLC Configuration | Outer raw lock (`T1`) | Guard policy | Prototype TLC result & scope |
| --- | --- | --- | --- |
| [Cfg1_V74rc5_PiLock.cfg](tla/Cfg1_V74rc5_PiLock.cfg) | `pi_T2` (`sched_waking`) | `v7.4-rc5` (`hardirq`/`NMI` only) | **Violation (9-state trace):** 1-CPU self-deadlock on `pi_T2` (corroborated empirically by live GDB trace on `v7.4-rc3`; `P1` adds full prior-owner handoff & `rt_mutex_steal` priority rules). |
| [Cfg2_OptionC_HrtimerSelfDeadlock.cfg](tla/Cfg2_OptionC_HrtimerSelfDeadlock.cfg) | `hrtimer_lock` | Option (c): block `{pi_lock, rq_lock}` | **Violation (13-state trace):** 1-CPU self-deadlock on `hrtimer_lock` via `rt_spin_unlock()` -> `try_to_wake_up()` -> bandwidth `hrtimer_start()` (candidate path; requires `P1` refinement & `P3.2` kernel validation). |
| [Cfg3_OptionC_SlowTrylock3CPU.cfg](tla/Cfg3_OptionC_SlowTrylock3CPU.cfg) | `hrtimer_lock` | Option (c): block `{pi_lock, rq_lock}` (`EnableHrtimerWake=FALSE`) | **Violation (12-state trace):** 2-CPU ABBA cycle (`T1` holds `hrtimer_lock`, waits on `pi_T2`; `T3` holds `pi_T2` + `rq_lock`, waits on `hrtimer_lock`; requires `P1` & `P3.2` validation). |
| [Cfg4_NoRtMutexUnderRaw.cfg](tla/Cfg4_NoRtMutexUnderRaw.cfg) | `hrtimer_lock` | Forbid `rt_mutex` under raw locks | **Pass** within modeled 3-thread raw-lock graph (100 distinct states). |
| [Cfg5_OptionC_ArenaLockSafe.cfg](tla/Cfg5_OptionC_ArenaLockSafe.cfg) | `arena_lock` | Option (c): block `{pi_lock, rq_lock}` | **Pass** within modeled dependencies (655 distinct states; **note:** assumes `arena_lock` is never acquired beneath scheduler/wakeup paths — leaf status must be verified independently in kernel source). |

---

### 2. `range_tree` interval invariants & `-ENOMEM` rollback prototype (CBMC)

Harness: [cbmc/range_tree_harness.c](cbmc/range_tree_harness.c)

Imported-source harness and finite partition runner: [models/bpf-arena/kernel_range_tree_cbmc.c](models/bpf-arena/kernel_range_tree_cbmc.c) and [models/bpf-arena/run_kernel_cbmc_matrix.py](models/bpf-arena/run_kernel_cbmc_matrix.py).

- **Explicit bounds (default):** `UNIVERSE = 6` slots, `MAX_NODES = 4` nodes, `NUM_STEPS = 3` nondeterministic operations from initial full range, `--unwind 8 --unwinding-assertions`.
- **Currently verified on abstract array model:** interval validity/disjointness/maximal coalescing, reference-bitmap equivalence, `-ENOMEM` rollback atomicity (`3941710a504a`, `b51b058999e0`), and zero node allocations after `range_tree_find()` (`uaddr == 0`).
- **Completed bounded checks:** exact best-fit (`range_size_root`, `s64` / `-ENOENT`) oracle and negative control, unguarded `u32` boundary arithmetic, and an inductive arbitrary-bitmap harness. A partitioned CBMC matrix checks unmodified `range_tree.c` with semantic tree shims across all 32 five-slot initial bitmaps and 1,152 one-step cases (809,050 properties, including 346 unwinding assertions). The actual unmodified `range_tree.c` + `lib/rbtree.c` differential harness separately passes 38,912 ASan/UBSan cases; direct CBMC verification of tagged-pointer `lib/rbtree.c` remains P2.5.

### 3. Additional checked protocols

- [`models/scheduler/SchedHotplugPush.tla`](models/scheduler/SchedHotplugPush.tla): CPU-hotplug/non-preferred-push ABA counterexamples and bounded safe alternatives.
- [`models/raw-local-trylock/RawLocalTrylock.tla`](models/raw-local-trylock/RawLocalTrylock.tla): proposed acquired-flag protocol across Task/HardIRQ/NMI nesting, with a missing-flag negative control.
- [`models/slub/SlubNolock.tla`](models/slub/SlubNolock.tla): bounded sheaf/barn/deferred object-token conservation and same-CPU NMI exclusion, with a reentry negative control.
- [`models/deferred-free/DeferredFree.tla`](models/deferred-free/DeferredFree.tla): independent producer interleavings around `llist_add()`/`irq_work_queue()`, with a late-PENDING-clear lost-wakeup negative control.

The exact bounds, omissions, source mappings, and epistemic limits are in each module header and [`docs/SOURCE-CORRESPONDENCE.md`](docs/SOURCE-CORRESPONDENCE.md).

---

## Running checks locally

```bash
./scripts/check_all.sh
```

The strict runner rejects missing tools, parser/runtime failures, wrong negative-control properties, unexpected CBMC failures, and zero-state TLC runs. It records logs, counterexample traces, hashes, tool versions, and the pinned kernel revision in `evidence/manifest.json`.

Environment variables (optional overrides):
- `JAVA` — path to Java 21+ binary (auto-detects `java` or `/opt/homebrew/opt/openjdk@21/bin/java`)
- `TLA2TOOLS` — path to `tla2tools.jar` (defaults to `$HOME/codex/tla/tools/tla2tools.jar`)
- `CBMC` — path to `cbmc` (defaults to `cbmc`)

## License

MPL-2.0, see [`LICENSE`](LICENSE). Code copied from or built into the
Linux kernel keeps the kernel's license, GPL-2.0, as its SPDX line says:
the kernel sources under `models/bpf-arena/kernel_v74rc5/`, the CBMC and
differential harnesses that compile kernel code, the KUnit tests, the BPF
programs, and the kernel debug hooks in `runtime/sched-npc-repro/`. The
kernel patches under `runtime/sched-npc-repro/sched-urgent-patches/` are
copies of upstream commits and keep their GPL-2.0 license.
