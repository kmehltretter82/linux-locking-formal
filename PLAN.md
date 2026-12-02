# Research & Formal Verification Plan (`linux-locking-formal`)

Date: 2026-12-02
Scope: **Evidence-driven formal modeling, kernel code auditing, and empirical validation for Linux kernel locking, `PREEMPT_RT`, and no-lock allocators (`kmalloc_nolock`, `kfree_nolock`, `alloc_pages_nolock`, `free_pages_nolock`, `local_trylock_t`, `bpf_arena` / `range_tree`).**

---

## 0. Ground Rules & Epistemic Discipline

This repository exists to build **deep, verified understanding** *before* proposing kernel changes.

1. **Separate model theorems from running-kernel claims.**
   - A TLC counterexample or CBMC proof holds for the formal model.
   - Any claim about the running Linux kernel additionally requires direct source verification (file, line, commit SHA) and empirical reproduction (e.g., QEMU/KVM, lockdep, live GDB, or KUnit/BPF selftest).
2. **Separate lockdep warnings from observed runtime hangs.**
   - Lockdep proves a lock-order cycle exists in the lock graph; a runtime deadlock additionally requires a reachable concurrent interleaving (which a formal model can prove and GDB can confirm).
3. **Permanent Upstream Maintainer Constraints (Binding).**
   Derived directly from public LKML/BPF/MM/RT reviews (Sep–Dec 2026):
   - **Never restore `!preemptible()` in `can_spin_trylock()` on `PREEMPT_RT`.** Rejected twice by Alexei Starovoitov (`DLJHZEZMLW0F.27OPPS218CX9Q@gmail.com`, `DN9YC72FH4X6.2K5BIJGDYC6HB@gmail.com`); commit `073d5f156292` intentionally relaxed `99a3e3a1cfc9` after SLUB removed cpu-slab `local_lock_irqsave()`.
   - **Preserve ordinary non-preemptible / leaf `raw_spinlock_t` callers** (e.g., BPF arena `arena->spinlock`, kprobes, `bpf_spin_lock`).
   - **Do not restore `bpf_mem_alloc` in BPF local storage alone** (`DLO3RV3IQUOV.21BNLF4QS9T4W@gmail.com`: `bpf_arena_alloc_pages()`, `bpf_stream_vprintk()`, `bpf_task_work_schedule_*()` also call `kmalloc_nolock()`).
   - **Do not add hardirq-atomic / non-PI owners or waiters to `rtmutex` core** (`20261020152708.3atPlnSl@linutronix.de` — rejected by Sebastian Andrzej Siewior; also Harry Yoo `asZ8jmWNoGk5tYce@thinkpad`).
   - **Never introduce new failure paths or fast-path regressions on `!RT`** (caught by `bot+bpf-ci` `512e79b4496e5fce49ead171f27601bf869950e7ae54704276e47ff50a2963e2@mail.kernel.org` and Alexei on v3 Patch 1: sleepable `bpf_arena_alloc_pages(uaddr=NULL)` at `memory.max` previously reclaimed without touching `kmalloc_nolock()`).
   - **Do not duplicate merged upstream work** (e.g., Harry Yoo's 7-patch `slab/for-7.5/kmalloc_nolock` series merged in `slab/for-next` `94fa741f681`, which covers `obj_cgroup_release` deferral, `memcg_alloc_abort_single`, and `kfree_nolock` `init_on_free`; Yuan Chen's `3941710a504a` & `b51b058999e0` for `range_tree` `-ENOMEM` rollback; Gregory Price's Dec 1 takeover of skipping `mempolicy` in `kmalloc_nolock()`).
4. **Anti-Premature-Patch Gate.**
   - Do **not** draft or submit a kernel RFC/patch from this repo until:
     1. Every binding constraint above is satisfied,
     2. The model matches exact mainline C semantics line-for-line,
     3. The concrete runtime behavior is empirically validated on a clean current kernel (`torvalds/master` / `bpf-next` / `slab/for-next`), and
     4. The human author has independently reviewed and approved every line of reasoning.

---

## 1. Upstream Design-Space Map (As of December 2026)

Public discussions between August and December 2026 show **no upstream consensus yet** on fixing `PREEMPT_RT` `kmalloc_nolock()` deadlocks under scheduler locks. Instead, three distinct architectural directions are competing:

| Direction | Proponent(s) | Core Idea | Key Public References | Open Technical Question |
|---|---|---|---|---|
| **Direction 1: Transitive lock-context detection in MM (Option c)** | Alexei Starovoitov | Keep `kmalloc_nolock()` callable from any context; preserve ordinary `raw_spinlock_t` callers; return `NULL` only when scheduler locks (`pi_lock`, `rq->lock`) are held. | Sep 19 `DLJHZEZMLW0F.27OPPS218CX9Q@gmail.com`, Sep 25 `DLO3RV3IQUOV.21BNLF4QS9T4W@gmail.com` | (a) Tracking locks adds overhead everywhere (Harry Yoo, Nov 24 `awWRZ9xCzWLnj_R6@thinkstation`); (b) **Incomplete against transitive raw locks below `rq->lock`**, e.g. `hrtimer_cpu_base->lock` (proved in Track 1!). |
| **Direction 2: Consolidate `local_lock` variants + `raw_local_trylock_t` (Option e)** | Vlastimil Babka, Harry Yoo, Sebastian Andrzej Siewior | Consolidate existing `local_lock` variants first, then give O(1)-bounded per-CPU allocator fast paths (`cpu_sheaves`, `memcg` stocks) a non-`rtmutex` trylock so fast-path `kmalloc_nolock()` / `kfree_nolock()` / `kfree_rcu_sheaf()` never enter `rt_mutex->wait_lock` or `rt_spin_unlock()` wakeup; refuse `rtmutex` slowpaths (`n->list_lock`, `zone->lock`) in unsafe contexts. | Sep 25 `c2f8eb01-7a10-4ccb-92f1-eece29c06cd4@kernel.org`, `arZVV6Vq-ZJuCyun@thinkstation`, `20260925143157._HIZ9lrl@linutronix.de`; Oct 20 `20261020152708.3atPlnSl@linutronix.de`; Aug 31 `5541d897584` (`kvfree_call_rcu` `pi_lock` revert) | Are **all** critical sections of `cpu_sheaves->lock`, `barn->lock`, `memcg_stock.lock`, `obj_stock.lock` strictly O(1) bounded for `PREEMPT_RT`? What happens on sheaf miss and in `alloc_pages_nolock()`? |
| **Direction 3: Tracepoint/context classification + RT/`!RT` parity** | Peter Zijlstra (with David Hildenbrand criticizing `kmalloc_nolock` fragility) | Locking constructs must behave identically on RT and `!RT`; explicitly classify tracepoints/contexts where allocation is permitted instead of allowing arbitrary allocation under arbitrary locks. | Nov 25–26 `20261125140902.GE2668804`, `20261125160409.GF2668804`, `20261126094403.GA49833`, `aecebb39-47c9-4b0f-a076-ac0ddc7724d9@kernel.org` | Conflicts with Alexei's desire for a single universal "callable anywhere, NULL is normal" allocator API. |

---

## 2. Five-Track Research & Formal Verification Roadmap

### Track 1 — `PREEMPT_RT` `rt_spin_trylock` / `rt_spin_unlock` Transitive Lock-Order Closure
**Core Question:** *What is the exact set of raw spinlocks under which calling an `rt_mutex`-backed `spin_trylock()` / `local_trylock()` on `PREEMPT_RT` can deadlock — and is detecting only `{pi_lock, rq->lock}` (Option c) provably incomplete?*

- **Milestone 1.1 (Implemented & TLC-verified):**
  - Model: `tla/RtSpinTrylockDeadlock.tla` mapped directly to `v7.4-rc5` (`kernel/sched/core.c:597-602`, `kernel/locking/spinlock_rt.c:78-130`, `kernel/locking/rtmutex.c:1370-1485`).
  - Verified 5 configurations with TLC:
    - `Cfg1_V74rc5_PiLock`: reproduces the exact 1-CPU `p->pi_lock` self-deadlock via `__rt_mutex_slowtrylock()` stealing an unowned lock with `HAS_WAITERS` set, matching live GDB `boot-09`.
    - `Cfg2_OptionC_HrtimerSelfDeadlock`: proves Option (c) (`{pi_lock, rq_lock}` blocked) **still admits a 1-CPU `hrtimer_cpu_base->lock` self-deadlock** via `rt_spin_unlock()` -> `try_to_wake_up()` -> CFS/RT/DL bandwidth `hrtimer_start()`.
    - `Cfg3_OptionC_SlowTrylock3CPU`: proves Option (c) **still admits a 2-CPU ABBA deadlock (`hrtimer_lock` <-> `pi_lock`)** even when `rt_spin_unlock()` itself never invokes `hrtimer_start()`.
    - `Cfg4_NoRtMutexUnderRaw`: proves 0 raw-lock deadlocks when `rt_mutex`-backed trylock is forbidden under raw locks.
    - `Cfg5_OptionC_ArenaLockSafe`: proves 0 raw-lock deadlocks for a true leaf raw spinlock (`arena_lock`) outside the scheduler lock closure — pinpointing the exact mathematical boundary (**downward transitive closure of `rt_mutex->wait_lock` and `try_to_wake_up()`**, not `{pi_lock, rq_lock}` and not all raw locks indiscriminately).
- **Milestone 1.2 (Static + Lockdep Closure Enumeration):**
  - Systematically enumerate every `raw_spinlock_t` acquirable under:
    1. `rt_mutex_slowlock()` / `rt_mutex_adjust_prio_chain()` / `mark_wakeup_next_waiter()`, and
    2. `rt_mutex_wake_up_q()` -> `try_to_wake_up()` -> `ttwu_queue()` -> `enqueue_task_*()` (CFS, RT, DL, `sched_ext`).
  - Document the full lock-order DAG (`wait_lock -> pi_lock -> rq->lock -> {hrtimer_cpu_base->lock, cfs_b->lock, rt_b->rt_runtime_lock, clockevents_lock, smp_call_function / csd, ...}`) with exact file:line citations in `v7.4-rc5`.
- **Milestone 1.3 (Multi-Task PI Chain & 3-CPU Stealing Model):**
  - Extend `RtSpinTrylockDeadlock.tla` to include `rt_mutex_adjust_prio_chain()` PI boosting (where `T2` holding `wait_lock` acquires a *different* task's `pi_lock`) and verify the pure 3-CPU `slowtrylock` stealing cycle (`T1: hrtimer -> wait_lock`, `T2: wait_lock -> pi_lock`, `T3: pi_lock -> rq_lock -> hrtimer`).
- **Milestone 1.4 (Empirical Kernel Revalidation — Clean Kernels Only):**
  - Re-run the existing `sched_waking` `PREEMPT_RT` reproducer (`dmabug2/v7.4-rc3-sched-waking-retest-20261120`) on clean `v7.4-rc5` and `slab/for-next` (`94fa741f681`) to confirm what Harry's 7-patch series fixes vs. leaves open.
  - Test empirically whether `tp_btf/hrtimer_start` + CFS/DL bandwidth + `kmalloc-cg-192` churn reproduces a real non-lockdep hang on `PREEMPT_RT`, validating Milestone 1.1's `Cfg2`/`Cfg3` predictions in hardware/KVM.

---

### Track 2 — `local_lock` Consolidation & `raw_local_trylock_t` (Option e)
**Core Question:** *Can SLUB's per-CPU sheaves (`s->cpu_sheaves->lock`) and memcg per-CPU stocks (`memcg_stock.lock`, `obj_stock.lock`) use a non-`rtmutex` per-CPU lock (`raw_local_trylock_t`) on `PREEMPT_RT` with strictly O(1) latency bounds, eliminating `rt_mutex` involvement from the nolock fast path (and restoring `kfree_rcu_sheaf()` on RT)?*

- **Milestone 2.1 (`local_lock` Variant Inventory — Sebastian's Sep 25 Prerequisite):**
  - Catalog every `local_lock` variant, macro, `_Generic()` dispatch, and lockdep annotation in `include/linux/local_lock*.h` and its callers tree-wide.
  - Review the 2024–2026 lore history of `localtry_lock_t` / `local_trylock_t` (including the `_Generic()` + `__seg_gs` bug fix) to understand exactly what consolidation Sebastian wants before any new variant is even discussed.
- **Milestone 2.2 (Exhaustive Critical-Section Latency & Nesting Audit):**
  - Audit **every single caller** of:
    - `s->cpu_sheaves->lock` (`mm/slub.c`: all ~12 `local_lock`/`local_trylock` sites — `alloc_from_pcs`, `alloc_from_pcs_bulk`, `free_to_pcs`, `__pcs_replace_empty_main`, `__pcs_replace_full_main`, `__kfree_rcu_sheaf`, flush/drain/teardown paths),
    - `barn->lock` (`mm/slub.c:3173-3365` — currently O(1) list ops, but nested *inside* `cpu_sheaves->lock`),
    - `memcg_stock.lock` and `obj_stock.lock` (`mm/memcontrol.c` — check `css_put()` at line 2182, `obj_cgroup_put()` post-`ac6615d926a`, `drain_local_*_stock`).
  - Classify every critical section as:
    - `O(1)` raw-safe,
    - `O(sheaf_capacity)` bounded (check RT latency acceptability), or
    - Nested sleeping lock / non-raw-safe (must be moved outside lock or refused).
- **Milestone 2.3 (Formal Concurrency Verification of `raw_local_trylock_t`):**
  - Write `tla/RawLocalTrylock.tla` modeling single-CPU nested execution (`Task1`, `Task2` via preemption, `SoftIRQ`, `HardIRQ`, `NMI`) + `preempt_disable()` / `local_irq_save()` + `acquired` flag + sheaf operations.
  - Verify mutual exclusion, sheaf object conservation (no double-alloc, no leak), zero `rt_mutex` entry in raw/IRQ/NMI contexts, and deadlock freedom.
  - Write **LKMM `herd7` litmus tests** (`litmus/`) verifying exact `READ_ONCE`/`WRITE_ONCE`/barrier ordering for per-CPU `acquired` flag across interrupt/NMI reentrancy and compiler reordering (matching `tools/memory-model/`).
- **Milestone 2.4 (Slowpath & `alloc_pages_nolock()` Gap Analysis):**
  - Explicitly model what happens when `raw_local_trylock_t` fast path **misses** (empty sheaf / debug cache / >`KMALLOC_MAX_CACHE_SIZE` / `alloc_pages_nolock()` needing `pcp->lock` or `zone->lock`).
  - Determine how a two-tier nolock allocator interacts with:
    - BPF arena (`arena_alloc_pages()` / `arena_vm_fault()` already preallocate pages outside `arena->spinlock`, but non-sleepable BPF progs still call `alloc_pages_nolock()` under preemption-disabled contexts),
    - `kfree_nolock()` (already falls back cleanly to lockless `irq_work` `defer_free()`!),
    - `kfree_rcu_sheaf()` (currently completely disabled on `PREEMPT_RT` by `5541d897584` because of `set_cpus_allowed_force()`'s `pi_lock`!).

---

### Track 3 — Context Classification Lattice & RT / `!RT` Parity (Peter Zijlstra's Direction)
**Core Question:** *Can we formalize the complete matrix of Linux execution contexts vs. allocator operations across `!RT` and `PREEMPT_RT`, exposing every divergence and hidden assumption?*

- **Milestone 3.1 (Formal Context-Safety Lattice):**
  - Define an explicit state-machine / lattice specification (in TLA+ / Quint and optionally Lean 4 in the style of `linux-rv-lean`):
    - Context states: `Preemptible`, `MigrateDisabled`, `RcuReadLocked`, `BhDisabled`, `PreemptDisabled`, `LeafRawLock`, `SchedClosureRawLock`, `HardIRQ`, `NMI`.
    - Operations: `kmalloc(GFP_KERNEL)`, `kmalloc(GFP_NOWAIT)`, `kmalloc_nolock()`, `kfree_nolock()`, `kfree_rcu_nolock()`, `alloc_pages_nolock()`, `free_pages_nolock()`.
  - Encode exact `!RT` vs `PREEMPT_RT` legality, blocking, wakeup, and lock-nesting rules in machine-checkable form.
- **Milestone 3.2 (Divergence & Tracepoint-Class Audit):**
  - Audit all BPF-attachable scheduler and timer tracepoints (`sched_waking`, `sched_wakeup`, `sched_switch`, `hrtimer_start`, `hrtimer_expire_entry`, etc.) to document which raw spinlocks are held at each callsite.
  - Evaluate whether tracepoint classification (Peter's Nov 25 suggestion) is feasible for BPF or whether non-tracepoint hooks (`kprobe`/`fentry` inside arbitrary raw-lock functions) make pure tracepoint classification insufficient on its own.

---

### Track 4 — `kernel/bpf/range_tree.c` & Arena Failure-Path Verification -> Upstream Tests
**Core Question:** *Are there any remaining interval-tree corruption or failure-path bugs in `range_tree.c` / `arena.c`, and what minimal deterministic upstream tests close the confirmed coverage gaps?*

- **Milestone 4.1 (Implemented & CBMC-verified):**
  - Harness: `cbmc/range_tree_harness.c` checking `range_tree_clear()`, `range_tree_set()`, and `range_tree_find()` against a reference bitmask under arbitrary nondeterministic operation sequences and injected `-ENOMEM` failures.
  - Verifies:
    1. Disjointness, sortedness, validity, and maximal coalescing,
    2. Exact equivalence to reference bitmask,
    3. `-ENOMEM` rollback atomicity (`3941710a504a`, `b51b058999e0`),
    4. Zero-allocation guarantee after `range_tree_find()` (and reproduces v3 Patch 1's `!RT` failure under `-DTEST_V3_PREALLOC_BUG`).
- **Milestone 4.2 (Extended Edge-Case & Rollback Verification):**
  - Extend CBMC harness to cover `u32` boundary arithmetic (`start == 0` where `start - 1` underflows to `UINT32_MAX` in `range_tree_set()`! **Wait — check `kernel/bpf/range_tree.c:247` (`start - 1`) and `last + 1` wraparound in real kernel code!**), `last == UINT32_MAX`, and `arena_vm_fault()` rollback (`range_tree_clear` followed by `apply_to_page_range` failure -> `range_tree_set`).
  - *(Note: checking `start == 0` underflow `start - 1 = 0xFFFFFFFFU` in `range_it_iter_first(rt, start - 1, start - 1)` when `max_entries` is near 4G is a real concrete edge case to audit!)*
- **Milestone 4.3 (Upstream Test Candidate Design — Only After Full Verification):**
  - Design focused, small upstream test candidates:
    - KUnit suite for `kernel/bpf/range_tree.c` (split, left/right/3-way merge, overlapping clear+set, `-ENOMEM` rollback), and/or
    - BPF selftest extending `arena_memcg.c` / `verifier_arena_large.c` for sleepable `bpf_arena_alloc_pages(uaddr=NULL)` reclaim under `memory.max` + fixed-address split consistency.

---

### Track 5 — `kmalloc_nolock` Side-Path Audits, Existing Follow-Ups & Tooling
- **Milestone 5.1 (Existing High-Value Standalone Follow-Up):**
  - Revalidate `mm/page_alloc: fix shuffling and reporting for no-lock frees` v2 (`20261022062523.97082-1-kmehltretter@gmail.com`, `Acked-by: Zi Yan`) against `v7.4-rc5` / `akpm/mm-everything`; evaluate Zi's optional shared per-CPU PRNG helper suggestion.
- **Milestone 5.2 (`kmalloc_nolock` / `alloc_pages_nolock` Side-Path Audit):**
  - Audit every helper reachable from `kmalloc_nolock()`, `kfree_nolock()`, `alloc_pages_nolock()`, and `free_pages_nolock()` on `slab/for-next` for hidden locks/seqlocks/wait-context bugs (`mempolicy`, `memcg`, `irq_work` on RT, `kasan`, `kmemleak`, `alloc_tagging`, `slab_debug`).
- **Milestone 5.3 (Verification Tooling Upgrades):**
  - Currently running locally: **TLC 2.19** (`tla2tools.jar` + OpenJDK 21), **CBMC 6.10.0**, **Z3 4.16.0**, **Lean 4 / Lake**.
  - Planned additions when needed for Tracks 2–3:
    - **Quint** (typed modern TLA+ frontend + Apalache SMT checker) for larger multi-layer RT locking protocols,
    - **LKMM `herd7`** (`opam install herdtools7`) for `tools/memory-model/` litmus tests on `raw_local_trylock_t`,
    - **GenMC** for stateless model checking of small C prototypes under LKMM/C11.

---

## 3. Repository Layout

```text
linux-locking-formal/
├── README.md                              # Overview, verified results table, reproduction commands
├── PLAN.md                                # This multi-track research & verification roadmap
├── docs/
│   └── DESIGN-SPACE.md                    # Distilled maintainer review timeline & constraints
├── tla/
│   ├── RtSpinTrylockDeadlock.tla          # Track 1: PREEMPT_RT rt_spin_trylock/unlock lock closure
│   ├── Cfg1_V74rc5_PiLock.cfg             # Expects violation (1-CPU pi_lock self-deadlock)
│   ├── Cfg2_OptionC_HrtimerSelfDeadlock.cfg # Expects violation (1-CPU hrtimer_lock under Option c)
│   ├── Cfg3_OptionC_SlowTrylock3CPU.cfg   # Expects violation (2-CPU ABBA under Option c)
│   ├── Cfg4_NoRtMutexUnderRaw.cfg         # Expects PASS (no rt_mutex under raw locks)
│   └── Cfg5_OptionC_ArenaLockSafe.cfg     # Expects PASS (leaf arena_lock outside sched closure)
├── cbmc/
│   └── range_tree_harness.c               # Track 4: range_tree invariants, -ENOMEM rollback, uaddr==0
├── litmus/                                # Track 2 (planned): LKMM herd7 litmus tests
└── scripts/
    └── check_all.sh                       # Reproducible runner for all TLC + CBMC checks
```

---

## 4. Immediate Next Execution Order

1. **Finish Track 1.2 + Track 4.2** (audit the `start == 0` underflow check in `range_tree_set()`, and map the full `raw_spinlock_t` closure under `try_to_wake_up()` on `v7.4-rc5`).
2. **Execute Track 2.1 + 2.2** (complete audit of `local_lock` variants + every `cpu_sheaves->lock` / `memcg_stock.lock` / `obj_stock.lock` critical section) and write `tla/RawLocalTrylock.tla`.
3. **Execute Track 1.4** (revalidate the `sched_waking` reproducer on `slab/for-next` `94fa741f681` and test the `hrtimer_start` prediction empirically).
4. **Decide with Karl** whether any single, narrow upstream deliverable (e.g., the already-acked Oct 22 `mm/page_alloc` follow-up, a `Tested-by:` on `slab/for-next`, or a focused `range_tree` KUnit/BPF selftest) is ready — keeping the larger RT locking architecture strictly in research mode until fully understood.
