# Linux locking formal models (`linux-locking-formal`)

Formal models and counterexample studies (TLA+/TLC, CBMC, and planned LKMM `herd7` / Lean 4) for Linux kernel locking, `PREEMPT_RT`, and no-lock memory allocators (`kmalloc_nolock`, `kfree_nolock`, `alloc_pages_nolock`, `free_pages_nolock`, `local_trylock_t`, and `bpf_arena` / `range_tree`).

This repository is a **research and verification workspace**, not a patch queue. Mathematical results hold only for the stated models and explicit bounds; claims about a running Linux kernel additionally require line-by-line source correspondence against a pinned tree (**Linux `v7.4-rc5`, `fe6ff8d5d67`**) and empirical kernel reproduction.

See [PLAN.md](PLAN.md) for:
- the **Phase 1 foundation checklist (`P0`–`P4`, 22 items)** and open prototype remediation items,
- the **Phase 2 research architecture (`P5`–`P10`)** spanning an execution-context type-and-effect calculus, ownership-conserving allocator models, Dartagnan/GenMC/LKMM multi-architecture weak-memory verification, guarded lock-dependency analysis + CEGIS policy synthesis, UPPAAL/`rtla` latency verification, and trace/RV conformance, and
- companion links to [`kmehltretter82/fragma`](https://github.com/kmehltretter82/fragma) (Frama-C deductive C contracts), [`kmehltretter82/linux-rv-lean`](https://github.com/kmehltretter82/linux-rv-lean) (Lean 4 RV foundations), and [`brauner/linux-formal`](https://github.com/brauner/linux-formal) (VFS formal models).

---

## Current prototype models (baseline `v7.4-rc5`)

> [!IMPORTANT]
> Commit `1f5b978` established initial runnable prototypes. Before relying on these models for general kernel guarantees, see [PLAN.md §3](PLAN.md#3-open-review-findings-on-prototype-1f5b978-must-fix-in-p0p2) for open `P0`–`P2` fidelity items (strict exit-code/JSON property checking in `check_all.sh`, `task->pi_lock` + priority-aware `rt_mutex_steal()` + decoupled `HAS_WAITERS` + explicit prior-owner handoff in TLA+, and best-fit `-ENOENT` oracle + unguarded `u32` boundary arithmetic + compiling actual `range_tree.c` in CBMC).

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

- **Explicit bounds (default):** `UNIVERSE = 6` slots, `MAX_NODES = 4` nodes, `NUM_STEPS = 3` nondeterministic operations from initial full range, `--unwind 8 --unwinding-assertions`.
- **Currently verified on abstract array model:** interval validity/disjointness/maximal coalescing, reference-bitmap equivalence, `-ENOMEM` rollback atomicity (`3941710a504a`, `b51b058999e0`), and zero node allocations after `range_tree_find()` (`uaddr == 0`).
- **Open `P2` items before upstream test extraction:** replace lowest-address `range_tree_find()` stub with exact best-fit (`range_size_root`, `s64` / `-ENOENT`) + full search oracle + negative control, test unguarded `u32` `start - 1` / `last + 1` wraparound, switch to an inductive arbitrary-bitmap harness, and compile actual kernel `kernel/bpf/range_tree.c` + `rbtree` under CBMC.

---

## Running checks locally

```bash
./scripts/check_all.sh
```

Environment variables (optional overrides):
- `JAVA` — path to Java 21+ binary (auto-detects `java` or `/opt/homebrew/opt/openjdk@21/bin/java`)
- `TLA2TOOLS` — path to `tla2tools.jar` (defaults to `$HOME/codex/tla/tools/tla2tools.jar`)
- `CBMC` — path to `cbmc` (defaults to `cbmc`)
