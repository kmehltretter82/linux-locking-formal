# Linux locking formal models (`linux-locking-formal`)

Formal models and counterexample studies (TLA+/TLC, CBMC, and planned LKMM `herd7` / Quint / Lean) for Linux kernel locking, `PREEMPT_RT`, and no-lock memory allocators (`kmalloc_nolock`, `kfree_nolock`, `alloc_pages_nolock`, `free_pages_nolock`, `local_trylock_t`, and `bpf_arena` / `range_tree`).

This repository is a **research and verification workspace**, not a patch queue. Every mathematical claim below applies to the stated formal model; claims about a running Linux kernel additionally require source correspondence and runtime reproduction on clean mainline trees.

See [PLAN.md](PLAN.md) for the full five-track research roadmap, upstream maintainer alignment map, and binding design constraints.

---

## Verified models

### 1. `PREEMPT_RT` `rt_spin_trylock()` / `rt_spin_unlock()` lock-order closure (TLA+ / TLC)

Model: [tla/RtSpinTrylockDeadlock.tla](tla/RtSpinTrylockDeadlock.tla)

Faithfully models Linux `v7.4-rc5` `rt_spin_trylock()` / `rt_spin_unlock()` (`kernel/locking/spinlock_rt.c:78-130`, `kernel/locking/rtmutex.c:1370-1485`) together with the official scheduler raw-lock hierarchy (`kernel/sched/core.c:597-602`):

```text
rt_mutex->wait_lock -> p->pi_lock -> rq->lock -> hrtimer_cpu_base->lock
```

Key subtle kernel mechanics captured by the model:
- `rt_mutex_slowtrylock()` (`rtmutex.c:1397-1406`) fails without `wait_lock` when `rt_mutex_owner(lock) != NULL`, **but** when the lock is unowned with `HAS_WAITERS` set (the wakeup handoff window), it acquires `wait_lock` and can **steal** the lock via `try_to_take_rt_mutex()` while waiters remain queued.
- `rt_mutex_slowunlock()` (`rtmutex.c:1480-1483`) clears the owner, drops `wait_lock`, and then calls `rt_mutex_wake_up_q()` -> `try_to_wake_up(w)` -> `w->pi_lock` -> `rq->lock` -> (for CFS/RT/DL bandwidth) `hrtimer_cpu_base->lock`.

| TLC Configuration | Outer raw lock (`T1`) | Guard policy | Expected / Verified result |
| --- | --- | --- | --- |
| [Cfg1_V74rc5_PiLock.cfg](tla/Cfg1_V74rc5_PiLock.cfg) | `pi_T2` (`sched_waking`) | `v7.4-rc5` (`hardirq`/`NMI` only) | **Violation (9-state trace):** 1-CPU self-deadlock on `pi_T2` via `slowtrylock` steal + `slowunlock` wakeup (matches live GDB trace on `v7.4-rc3`). |
| [Cfg2_OptionC_HrtimerSelfDeadlock.cfg](tla/Cfg2_OptionC_HrtimerSelfDeadlock.cfg) | `hrtimer_lock` | Option (c): block `{pi_lock, rq_lock}` | **Violation (13-state trace):** 1-CPU self-deadlock on `hrtimer_lock` via `rt_spin_unlock()` -> `try_to_wake_up()` -> bandwidth `hrtimer_start()`. |
| [Cfg3_OptionC_SlowTrylock3CPU.cfg](tla/Cfg3_OptionC_SlowTrylock3CPU.cfg) | `hrtimer_lock` | Option (c): block `{pi_lock, rq_lock}` (`EnableHrtimerWake=FALSE`) | **Violation (12-state trace):** 2-CPU ABBA deadlock (`T1` holds `hrtimer_lock`, spins on `pi_T2`; `T3` holds `pi_T2` + `rq_lock`, spins on `hrtimer_lock`). |
| [Cfg4_NoRtMutexUnderRaw.cfg](tla/Cfg4_NoRtMutexUnderRaw.cfg) | `hrtimer_lock` | Forbid `rt_mutex` under raw locks | **PASS** (100 distinct states, 0 errors). |
| [Cfg5_OptionC_ArenaLockSafe.cfg](tla/Cfg5_OptionC_ArenaLockSafe.cfg) | `arena_lock` (leaf raw lock) | Option (c): block `{pi_lock, rq_lock}` | **PASS** (655 distinct states, depth 26, 0 errors). |

**Takeaway:** The exact mathematical hazard boundary is **not** `{pi_lock, rq_lock}` alone (Option (c) is incomplete for `hrtimer_cpu_base->lock`), and **not** all raw spinlocks identically (leaf locks like `arena->spinlock` outside the scheduler closure do not cycle); it is the **downward transitive closure of `rt_mutex->wait_lock` and `try_to_wake_up()`** in the raw-spinlock hierarchy.

---

### 2. `kernel/bpf/range_tree.c` invariants & `-ENOMEM` rollback (CBMC)

Harness: [cbmc/range_tree_harness.c](cbmc/range_tree_harness.c)

Bounded model checking of the `range_tree_clear()`, `range_tree_set()`, and `range_tree_find()` algorithms (`v7.4-rc5`, including commits `3941710a504a` and `b51b058999e0`) against a reference slot bitmask under arbitrary nondeterministic operation sequences and injected `kmalloc_nolock()` failures:
- Structural invariants: valid bounds, disjointness, maximal coalescing (no adjacent intervals).
- Exact equivalence to reference bitmask.
- `-ENOMEM` rollback atomicity: failed `range_tree_clear()` or `range_tree_set()` leaves the tree completely unchanged.
- Zero-allocation guarantee after `range_tree_find()` (`uaddr == 0`): allocates 0 nodes and never fails with `-ENOMEM` (and `-DTEST_V3_PREALLOC_BUG` reproduces the `!RT` unconditional-preallocation failure caught in review).

---

## Reproducing checks locally

```bash
./scripts/check_all.sh
```

Environment variables (optional overrides):
- `JAVA` — path to Java 21+ binary (auto-detects `java` or `/opt/homebrew/opt/openjdk@21/bin/java`)
- `TLA2TOOLS` — path to `tla2tools.jar` (defaults to `$HOME/codex/tla/tools/tla2tools.jar`)
- `CBMC` — path to `cbmc` (defaults to `cbmc`)
