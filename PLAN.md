# Research & Formal Verification Plan (`linux-locking-formal`)

Date: 2026-12-02 (Updated after technical review of initial prototype `1f5b978`)
Pinned Kernel Reference: **Linux `v7.4-rc5` (`fe6ff8d5d67`)** (plus `slab/for-next` `94fa741f681` for upstream comparison)
Scope: **Depth-first formal verification, explicit kernel source correspondence, and empirical reproduction for Linux kernel locking, `PREEMPT_RT`, and no-lock allocators.**

---

## 0. Strategic Principle & Epistemic Rules

We prioritize **depth of verification over breadth of models**. Two rigorously validated models with ironclad source correspondence, reproducible kernel counterexamples, and deterministic regression tests are worth far more than ten loosely connected abstract specs.

Every investigation aims to establish the complete chain:

```text
Formal model -> Counterexample -> Source correspondence -> Kernel reproduction -> Regression test -> Upstream fix
```

### Binding Epistemic & Upstream Rules

1. **Separate model theorems from running-kernel claims.**
   - A TLC result or CBMC proof holds only for the stated model and bounds.
   - Claims about Linux require an explicit source-correspondence audit against a pinned commit (`v7.4-rc5`, `fe6ff8d5d67`) and empirical kernel validation (QEMU/KVM, lockdep, live GDB, KUnit, or BPF selftests).
2. **Separate lockdep cycles, static graph reachability, and runtime deadlocks.**
   - Static lock-graph cycles and lockdep splats do not automatically prove a runtime hang when guard conditions are mutually exclusive; conversely, absence of 3-thread cycles in an abstract model does not prove starvation freedom, progress, or bounded real-time latency.
3. **Permanent Upstream Maintainer Constraints (Binding — Sep–Dec 2026):**
   - **Never restore `!preemptible()` in `can_spin_trylock()` on `PREEMPT_RT`.** Rejected twice by Alexei Starovoitov (`DLJHZEZMLW0F.27OPPS218CX9Q@gmail.com`, `DN9YC72FH4X6.2K5BIJGDYC6HB@gmail.com`); `073d5f156292` intentionally relaxed `99a3e3a1cfc9` after SLUB removed cpu-slab `local_lock_irqsave()`.
   - **Preserve ordinary non-preemptible / leaf `raw_spinlock_t` callers** (BPF arena `arena->spinlock`, kprobes, `bpf_spin_lock`).
   - **Do not restore `bpf_mem_alloc` in BPF local storage alone** (`DLO3RV3IQUOV.21BNLF4QS9T4W@gmail.com`: `bpf_arena_alloc_pages()`, `bpf_stream_vprintk()`, and `bpf_task_work_schedule_*()` also call `kmalloc_nolock()`).
   - **Do not add hardirq-atomic / non-PI owners or waiters to `rtmutex` core** (`20261020152708.3atPlnSl@linutronix.de` — rejected by Sebastian Andrzej Siewior; also Harry Yoo `asZ8jmWNoGk5tYce@thinkpad`).
   - **Never introduce new failure paths or fast-path regressions on `!RT`** (`bot+bpf-ci` `512e79b4496e5fce49ead171f27601bf869950e7ae54704276e47ff50a2963e2@mail.kernel.org` and Alexei on v3 Patch 1: sleepable `bpf_arena_alloc_pages(uaddr=NULL)` at `memory.max` previously reclaimed without touching `kmalloc_nolock()`).
   - **Do not duplicate merged upstream work** (`slab/for-7.5/kmalloc_nolock` `94fa741f681` covering `obj_cgroup_release`, `memcg_alloc_abort_single`, and `init_on_free`; Yuan Chen's `3941710a504a` & `b51b058999e0`; Gregory Price's Dec 1 `mempolicy` skip in `kmalloc_nolock()`).
4. **Anti-Premature-Patch Gate:** No mailing-list submissions until P0–P3 gates are passed and independently reviewed by the human author.

---

## 1. How This Project Helps Upstream BPF (Alexei's Goals)

Rather than pushing against BPF's allocator design, our research and upstream deliverables are explicitly aligned around what BPF actually needs in production:

1. **Zero regressions and zero fast-path overhead for `bpf_arena` and `!RT`:**
   - Common-case `bpf_arena_alloc_pages(uaddr=NULL)` must remain zero-`kmalloc` in `range_tree_clear()`, and sleepable arena allocations/faults under `memory.max` must keep reclaiming cleanly.
2. **Concrete, high-value verification & regression tests for `kernel/bpf/range_tree.c` and `arena.c` (`P2` -> `P3.3`):**
   - Compiling the **actual** `kernel/bpf/range_tree.c` + dual RB-trees (`it_root` + `range_size_root`) under CBMC against a reference bitmap + best-fit oracle directly audits invariants BPF relies on (`3941710a504a`, `b51b058999e0`, `u32` boundary preconditions, best-fit gap reuse, fault rollback) — without touching production BPF code unless a real bug is proved.
   - Turning verified coverage gaps (e.g., `-ENOMEM` rollback under `memory.max` and sleepable `uaddr == NULL` reclaim) into small, self-contained BPF selftests / KUnit tests gives `bpf-next` immediate, low-risk value.
3. **Answering the open technical question on Alexei's preferred RT direction (Option c vs. Option e) with hard evidence (`P1` + `P3` + `P4.3`):**
   - On Sep 25, Alexei chose **Option (c)** (*MM detects unsafe scheduler-lock contexts and returns `NULL`, preserving ordinary `raw_spinlock_t` callers*), while Vlastimil asked *how* to detect them and Harry noted lock-tracking overhead.
   - Our job is to answer both sides rigorously before anyone proposes MM/locking code again:
     - **For Option (c):** Establish empirically (not just on paper) whether `hrtimer_cpu_base->lock` and other locks under `rq->lock` can actually hang a non-lockdep `PREEMPT_RT` kernel, giving an exact minimal characterization of which contexts truly must return `NULL`.
     - **For Option (e) (`raw_local_trylock_t` fast path on SLUB sheaves + memcg stocks):** Evaluate whether a bounded non-`rtmutex` per-CPU fast path can do **strictly better for BPF** than Option (c) — allowing the ~99% per-CPU sheaf fast path of `bpf_task_storage_get(..., F_CREATE)`, `bpf_stream_vprintk()`, `bpf_task_work_schedule_*()`, and `bpf_arena` to **succeed** even inside `sched_waking`, `arena->spinlock`, hardirq, and NMI on `PREEMPT_RT` (returning `NULL` only on a sheaf miss when non-preemptible), with **zero lock-tracking overhead** and **no `bpf_mem_alloc` preallocation waste**.
4. **Auditing BPF's other `kmalloc_nolock()` callers (`bpf_local_storage`, `bpf_stream_vprintk`, `bpf_task_work`):**
   - Ensure error/cleanup paths and interactions with ongoing BPF work (such as Emil Tsalapatis's `kmalloc` vs `kmalloc_nolock` selection series) are tested on both `!RT` and `PREEMPT_RT`.

---

## 2. Architecture: Bounded Tool Roles & Source Correspondence Layer

Each formal and empirical method has a strictly bounded role, joined by an explicit **Source Correspondence Layer** (`docs/SOURCE-CORRESPONDENCE.md`):

| Layer / Tool | Bounded Responsibility | What It Cannot Prove Alone |
| --- | --- | --- |
| **TLA+ / TLC** | Lock-acquisition/release protocols, wakeup interleavings, priority/stealing rules, safety & liveness/progress properties | C pointer/integer bugs, weak memory ordering, unmodeled kernel callgraphs |
| **CBMC** | Bounded verification of actual C algorithms (`range_tree.c` + `rbtree`), `u32` wraparound arithmetic, memory safety, `-ENOMEM` rollback | Unbounded input sizes, multi-CPU weak memory ordering |
| **LKMM (`herd7`)** | Memory ordering (`READ_ONCE`, `WRITE_ONCE`, `cmpxchg`, barriers) for per-CPU/atomic primitives (`raw_local_trylock_t`) | High-level scheduler/PI state machines |
| **Lean 4** | Unbounded mathematical theorems (lock-closure acyclicity theorem, unbounded interval-algebra invariants) | Correspondence with C code without an explicit refinement audit |
| **Source Correspondence (`docs/SOURCE-CORRESPONDENCE.md`)** | Maps every TLA+ action / CBMC assumption to exact `v7.4-rc5` (`fe6ff8d5d67`) functions, `file:line`, locks held on entry/exit, branch conditions, and intentional abstractions | Runtime reachability on real hardware |
| **KUnit / BPF selftests & QEMU/KVM** | Concrete runtime reproduction on unmodified `PREEMPT_RT` / `!RT` kernels and deterministic upstream regression tests | Exhaustive schedule coverage |

---

## 3. Open Review Findings on Prototype `1f5b978` (Must Fix in P0–P2)

A technical audit of commit `1f5b978` against Linux `v7.4-rc5` (`fe6ff8d5d67`) identified the following concrete gaps that take priority over adding new models:

### A. Verification Runner Integrity (`scripts/check_all.sh` — **Critical / P0**)
- **Arbitrary nonzero exit status accepted on negative controls:** `expect == "fail" && rc -ne 0` treats syntax errors, missing Java/JARs, tool crashes, timeouts, and unrelated assertion failures as passing counterexample checks (both for TLC and `cbmc -DTEST_V3_PREALLOC_BUG`).
- **Discarded logs & optional CBMC:** CBMC is skipped if missing instead of failing CI; passing outputs and counterexample traces are deleted instead of retained with tool versions and hashes; TLC runs with `-deadlock`, so acceptance must explicitly verify TLC exit code `12` (`EC.TLC_INVARIANT_VIOLATED_BEHAVIOR`) and the exact violated invariant name.

### B. TLA+ `PREEMPT_RT` Model Fidelity (`tla/RtSpinTrylockDeadlock.tla` — **High / P1**)
1. **Missing `pi_lock` acquisitions inside `rtmutex.c`:**
   - `try_to_take_rt_mutex()` (`kernel/locking/rtmutex.c:1184-1193`) acquires `raw_spin_lock(&task->pi_lock)` under `lock->wait_lock` when taking over a lock that has waiters (`rt_mutex_has_waiters(lock)`), inserting the top waiter into `task->pi_waiters`.
   - `task_blocks_on_rt_mutex()` (`rtmutex.c:1242-1291`) acquires both `task->pi_lock` (line 1242) and `owner->pi_lock` (line 1276) under `lock->wait_lock`.
   - `mark_wakeup_next_waiter()` (`rtmutex.c:1331-1367`) acquires `raw_spin_lock(&current->pi_lock)` under `lock->wait_lock`.
   - Omitting these nested `pi_lock` acquisitions can both hide deadlocks and alter counterexample reachability.
2. **Unconditional lock stealing vs. `rt_mutex_steal()` (`rtmutex.c:436-451, 1158`):**
   - Under `RT_MUTEX_BUILD_SPINLOCKS`, `rt_mutex_steal()` allows stealing only when the stealer has strictly higher priority (or earlier DL deadline), **or** equal priority for non-RT/DL (`!rt_or_dl_prio`) tasks — equal-priority lateral steals by RT/DL tasks are explicitly rejected (`rtmutex.c:447-448`). The model must represent scheduling classes/priorities and `CanSteal(task, topWaiter)`.
3. **`RT_MUTEX_HAS_WAITERS` conflated with `rtWaiters # {}` (`rtmutex.c:1167-1175, 1353, 1379`):**
   - Linux stores `RT_MUTEX_HAS_WAITERS` as a bit in `lock->owner` that can remain transiently set when the waiter RB-tree is empty (e.g., before `fixup_rt_mutex_waiters()` or `unlock_rt_mutex_safe()`), forcing contenders into `rt_mutex_slowtrylock()` where line 1174 (`goto takeit`) skips `task->pi_lock`. `hasWaitersBit` must be a separate state variable linked by transition rules and invariants.
4. **Synthetic `T2_PriorHolderReleased` shortcut & missing CPU/IRQ state:**
   - `T2_PriorHolderReleased` injects the handoff-race state directly instead of deriving it from a complete prior-owner execution from `Init`. Replace it with an explicit prior owner thread and model CPU assignment, IRQ masking, and preemption state so minimum-CPU claims are proved rather than assumed.
5. **Scope of `Cfg5` and `NoRawLockDeadlock`:**
   - `Cfg5_OptionC_ArenaLockSafe` builds in the assumption that `arena_lock` is never acquired beneath scheduler/wakeup paths; leaf-lock status requires independent kernel source verification.
   - `NoRawLockDeadlock` only checks ≤3-thread raw-spinlock wait cycles; add separate invariants/temporal properties for mutual exclusion, state consistency, no abandoned waiters, and eventual progress under weak fairness.

### C. CBMC `range_tree` Harness Fidelity (`cbmc/range_tree_harness.c` — **High / P2**)
1. **Search algorithm mismatch (`range_tree.c:55-104`):**
   - `range_tree_harness.c` picks the fitting interval with the lowest `rn_start` and returns `int` / `-ESRCH`.
   - Upstream `range_tree_find()` (`range_tree.c:74-82`) uses `__find_range()` over `rt->range_size_root` (best-fit: smallest `rn_size >= len`, returning `s64` and `-ENOENT`).
2. **Missing `range_tree_find()` correctness oracle & negative control:**
   - Currently assertions only fire when `start >= 0`, so a broken `return -ENOENT;` mutation would pass all checks! Must assert: failure iff no fitting interval exists in the reference bitmap, returned range is completely set, its size equals the minimal fitting interval size in the tree, and `start` equals an interval start — plus a `-DTEST_BROKEN_FIND` negative control.
3. **Boundedness (`UNIVERSE=6, MAX_NODES=4, NUM_STEPS=3` from full):**
   - Bounds must be stated prominently alongside every claim, and supplemented by an **inductive 1-step harness** starting from an *arbitrary* canonical interval state (covering all valid states up to `UNIVERSE` regardless of operation depth).
4. **Guarded boundary arithmetic vs. `u32` wraparound (`range_tree.c:212-213`, `arena.c:302-304`):**
   - Upstream `range_tree_set()` evaluates `start - 1` and `last + 1` unguarded in `u32` (`start == 0` -> `0xFFFFFFFFU`; `last == 0xFFFFFFFFU` -> `0`). In `bpf_arena`, `arena_map_alloc()` (`arena.c:302-304`) caps `max_entries <= SZ_4G / PAGE_SIZE <= 2^20`, preventing slot `0xFFFFFFFFU` from ever being set; the harness must test unguarded `u32` arithmetic directly and establish exact caller preconditions (`max_entries < UINT32_MAX` vs `0xFFFFFFFFU`).
5. **Abstract array vs. actual dual RB-trees (`it_root` + `range_size_root`):**
   - Array modeling cannot catch augmented interval-tree propagation bugs (`__rn_subtree_last`), `rb_root_cached` leftmost corruption, dual-tree desynchronization, or node UAF. Add a second CBMC harness compiling the **actual kernel `kernel/bpf/range_tree.c` + `rbtree`** checked against the bitmap + best-fit oracle.

---

## 4. Target Mathematical Formulation (Track P4 — Lean 4)

To generalize beyond one tracepoint or lock pair, let:
- $G = (V, E)$ be the kernel lock-dependency graph (initially assumed complete for raw/sleeping wait edges and acyclic on valid kernel executions),
- $A \subseteq V$ be the set of locks potentially acquired during a nolock allocator operation (including both `trylock` slowpaths such as `rt_mutex->wait_lock` / `task->pi_lock` and `unlock` wakeup paths such as `waiter->pi_lock`, `rq->lock`, `hrtimer_cpu_base->lock`),
- $H \subseteq V$ be the set of locks held by the caller on entry.

Define the reflexive transitive reachability closure from $A$:
$$F = \bigcup_{a \in A} \operatorname{Reach}^*_G(a)$$

**Sufficient Graph-Level Safety Theorem (Target for Lean 4):**
If $G$ is acyclic and the allocator operation introduces dependencies only from $H$ to $A$ (and internal edges already in $G$), then
$$H \cap F = \varnothing$$
guarantees that the augmented dependency graph $G' = (V, E \cup (H \times A))$ remains acyclic.

**Planned Refinement:** Because static lock-class graphs over-approximate mutually incompatible runtime conditions, extend $G$ toward a **context-sensitive dependency graph** incorporating scheduling class (`SCHED_NORMAL` vs `RT`/`DL`), CPU locality (`this_cpu` vs remote `rq`), interrupt masking, and lock-instance identity (`current->pi_lock` vs `p->pi_lock`).

---

## 5. Prioritized 22-Item Execution Roadmap (`P0` -> `P4`)

The earlier broad five-track exploration is temporarily sequenced behind `P0`–`P2` so verification integrity and kernel fidelity come first.

### P0 — Verification Integrity (`scripts/check_all.sh` & `evidence/`)
- [ ] **P0.1** Reject unrelated tool failures (distinguish parse/runtime/timeout/unwind errors from expected counterexamples).
- [ ] **P0.2** Check exact property violations: require TLC exit code `12` + exact invariant name; require CBMC `--json-ui` exact failing property ID with `0` failures on all other properties (including `--unwinding-assertions`, bounds, pointer, and overflow checks) and fail if CBMC is absent.
- [ ] **P0.3** Pin kernel baseline (`v7.4-rc5` `fe6ff8d5d67`) and record exact tool versions (`TLC`, `Java`, `CBMC`, `Z3`, `Lean`) in runner output.
- [ ] **P0.4** Preserve verification logs, counterexample traces, and SHA-256 digests under `evidence/` (with deterministic verification mode).

### P1 — Correct the `PREEMPT_RT` TLA+ Model & Source Correspondence
- [ ] **P1.1** Model acquiring/blocking/unlocking tasks' `pi_lock` acquisitions (`rtmutex.c:1184`, `1242`, `1276`, `1331`) and create `docs/SOURCE-CORRESPONDENCE.md` mapping every TLA+ action to `v7.4-rc5` `file:line`.
- [ ] **P1.2** Introduce scheduling classes (`NORMAL`, `RT`, `DL`), effective priorities, PI boosting, and `CanSteal(task, topWaiter)` matching `rt_mutex_steal()` (`rtmutex.c:436-451`), including the RT/DL lateral-stealing prohibition.
- [ ] **P1.3** Separate `hasWaitersBit` (`RT_MUTEX_HAS_WAITERS`) from `rtWaiters` queue emptiness (`rtmutex.c:1167-1175, 1353, 1379`), modeling transient empty-queue `HAS_WAITERS` states and `fixup_rt_mutex_waiters()`.
- [ ] **P1.4** Remove synthetic `T2_PriorHolderReleased`; derive the wakeup handoff race from an explicit prior owner thread starting from `Init`, and add explicit CPU IDs + IRQ/preemption state.
- [ ] **P1.5** Add mutual-exclusion, state-consistency, no-abandoned-waiter, and weak-fairness progress properties; recheck all configurations (`Cfg1`–`Cfg5`, plus RT vs `SCHED_NORMAL` priority regimes) and verify `arena->spinlock` leaf status in kernel source.

### P2 — Strengthen `range_tree` CBMC Verification
- [ ] **P2.1** Implement exact best-fit reference oracle (`__find_range` semantics, `s64` return, `-ENOENT` on miss).
- [ ] **P2.2** Add full `range_tree_find()` correctness assertions (iff-existence, set-membership, minimal fitting size, interval start) plus a `-DTEST_BROKEN_FIND` negative control that must fail on the exact oracle assertion ID.
- [ ] **P2.3** Test unguarded `u32` boundary arithmetic (`start == 0` -> `start - 1 == UINT32_MAX`, `last == UINT32_MAX` -> `last + 1 == 0`) and formalize the exact caller precondition (`max_entries <= SZ_4G / PAGE_SIZE` in `arena.c:302-304` vs full `u32` space).
- [ ] **P2.4** Add an **inductive 1-step CBMC harness** over arbitrary valid initial bitmaps/canonical trees so verification covers all states within `UNIVERSE` independent of operation depth (and state all bounds prominently in `README.md`).
- [ ] **P2.5** Add a second CBMC harness compiling the **actual Linux `v7.4-rc5` `kernel/bpf/range_tree.c` + `rbtree`** implementation against the bitmap & best-fit oracle (verifying dual RB-tree consistency, `__rn_subtree_last` augmentation, `rb_root_cached`, and node lifetime).

### P3 — Kernel Validation & Upstream Regression Tests
- [ ] **P3.1** Revalidate the `sched_waking` -> `kmalloc_nolock()` `PREEMPT_RT` deadlock reproducer on clean `v7.4-rc5` and `slab/for-next` (`94fa741f681`), separating lockdep warnings from non-lockdep production hangs.
- [ ] **P3.2** Validate empirical feasibility of the `hrtimer_cpu_base->lock` counterexamples (`Cfg2`/`Cfg3`) on a clean `PREEMPT_RT` kernel (`tp_btf/hrtimer_start` + CFS/DL bandwidth + cross-CPU slab churn).
- [ ] **P3.3** Translate verified `range_tree` edge cases (`-ENOMEM` rollback on split/set, best-fit gap filling, sleepable `uaddr == NULL` under `memory.max`) into deterministic kernel KUnit / BPF selftest candidates.
- [ ] **P3.4** Document exact source-level kernel execution paths and check status of the already-acked standalone `mm/page_alloc: fix shuffling and reporting for no-lock frees` v2 patch (`20261022062523.97082-1-kmehltretter@gmail.com`).

### P4 — Generalization (`Lean 4`, `raw_local_trylock_t`, `LKMM`)
- [ ] **P4.1** Formalize the lock-closure acyclicity theorem ($H \cap F = \varnothing$) and unbounded `range_tree` interval algebra in Lean 4.
- [ ] **P4.2** Extend static lock-closure analysis to context-sensitive dependency graphs (priority class, CPU locality, IRQ state, per-instance `pi_lock`) and execution-context classification (Peter Zijlstra's Nov 25 direction).
- [ ] **P4.3** Audit all `local_lock` variants (`include/linux/local_lock*.h`) and every `s->cpu_sheaves->lock`, `barn->lock`, `memcg_stock.lock`, and `obj_stock.lock` critical section for O(1) RT latency bounds; develop `tla/RawLocalTrylock.tla` (Option e).
- [ ] **P4.4** Add LKMM (`herd7`) litmus tests (`litmus/`) for per-CPU `raw_local_trylock_t` memory ordering across task, hardirq, and NMI reentrancy.
