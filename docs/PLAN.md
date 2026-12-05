# Research & Formal Verification Plan (`linux-locking-formal`)

Date: 2026-12-02, revised 2026-12-05 (Incorporating technical review of `1f5b978` + `P5`–`P10` second-generation research architecture)
Pinned Kernel Reference: **Linux `v7.4-rc5` (`fe6ff8d5d67`)** (plus `slab/for-next` `94fa741f681` for upstream comparison)

## Central Research Question

> **Under which execution contexts, memory-ordering guarantees, scheduling conditions, and lock dependencies can Linux kernel operations be proven safe, non-blocking, and functionally correct?**

While grounded in the concrete `PREEMPT_RT` + no-lock memory allocator (`kmalloc_nolock`, `kfree_nolock`, `alloc_pages_nolock`, `free_pages_nolock`, `local_trylock_t`, `bpf_arena` / `range_tree`) problem, this repository develops a compositional, architecture-aware formal verification framework for Linux kernel concurrency.

---

## 0. Strategic Principle & Epistemic Rules

1. **Depth before breadth (`P0`–`P4` gate before `P5`–`P10` expansion).**
   - Two rigorously validated models with ironclad source correspondence, reproducible kernel counterexamples, and deterministic upstream regression tests outweigh ten loosely connected abstract specs.
   - Establish the complete chain consistently:
     ```text
     Formal model -> Counterexample -> Source correspondence -> Kernel reproduction -> Regression test -> Upstream fix
     ```
2. **Add tools only when they prove properties existing tools cannot.**
   - Do **not** spend effort translating working TLA+ models into Quint, SPIN, or Alloy for syntax alone. Prioritize **Apalache** (symbolic checking on existing TLA+ specs), **Dartagnan (`Dat3M`)** and **GenMC** (weak-memory verification of concurrent C under LKMM), **Lean 4** (unbounded mathematical theorems), and **Frama-C WP** (deductive ACSL contracts via `kmehltretter82/fragma`).
3. **Strict epistemic boundaries.**
   - Separate abstract model theorems from running-kernel guarantees (requires pinned `file:line` correspondence + runtime reproduction).
   - Separate static/lockdep cycles from realizable runtime deadlocks, and measured `rtla` maxima from worst-case mathematical latency bounds.
4. **Permanent Upstream Maintainer Constraints (Binding — Sep–Dec 2026):**
   - **Never restore `!preemptible()` in `can_spin_trylock()` on `PREEMPT_RT`.** Rejected twice by Alexei Starovoitov (`DLJHZEZMLW0F.27OPPS218CX9Q@gmail.com`, `DN9YC72FH4X6.2K5BIJGDYC6HB@gmail.com`); `073d5f156292` intentionally relaxed `99a3e3a1cfc9` after SLUB removed cpu-slab `local_lock_irqsave()`.
   - **Preserve ordinary non-preemptible / leaf `raw_spinlock_t` callers** (BPF arena `arena->spinlock`, kprobes, `bpf_spin_lock`).
   - **Do not restore `bpf_mem_alloc` in BPF local storage alone** (`DLO3RV3IQUOV.21BNLF4QS9T4W@gmail.com`: `bpf_arena_alloc_pages()`, `bpf_stream_vprintk()`, and `bpf_task_work_schedule_*()` also call `kmalloc_nolock()`).
   - **Do not add hardirq-atomic / non-PI owners or waiters to `rtmutex` core** (`20261020152708.3atPlnSl@linutronix.de` — rejected by Sebastian Andrzej Siewior; also Harry Yoo `asZ8jmWNoGk5tYce@thinkpad`).
   - **Never introduce new failure paths or fast-path regressions on `!RT`** (`bot+bpf-ci` `512e79b4496e5fce49ead171f27601bf869950e7ae54704276e47ff50a2963e2@mail.kernel.org` and Alexei on v3 Patch 1: sleepable `bpf_arena_alloc_pages(uaddr=NULL)` at `memory.max` previously reclaimed without touching `kmalloc_nolock()`).
   - **Do not duplicate merged upstream work** (`slab/for-7.5/kmalloc_nolock` `94fa741f681` covering `obj_cgroup_release`, `memcg_alloc_abort_single`, and `init_on_free` — use these as historical bug-corpus benchmarks instead; Yuan Chen's `3941710a504a` & `b51b058999e0`; Gregory Price's Dec 1 `mempolicy` skip in `kmalloc_nolock()`).
5. **Anti-Premature-Patch Gate:** No mailing-list submissions until `P0`–`P3` gates are passed and independently reviewed and approved by the human author.
6. **Terminology and evidence boundaries:**
   - *Non-sleeping* means an implementation does not enter a sleepable primitive in the modeled context; *try-and-return* means it returns on contention. Neither term implies lock-free system-wide progress or wait-free per-operation termination.
   - Functional equivalence between `!RT` and `PREEMPT_RT`, measured throughput/latency, and a formal worst-case bound are separate claims and require separate evidence.
   - Percentages such as the proposed “~99% sheaf hit rate” are experimental hypotheses until a named workload, kernel configuration, sample size, and raw measurements are recorded under `evidence/`.
7. **Composition before state-space growth:** Each P5–P10 component must publish an assume–guarantee contract $M_i \models A_i \Rightarrow G_i$. Cross-component claims require either discharging the assumptions from neighboring guarantees or labeling them as open environment assumptions. Do not substitute a larger fixed-instance model for parameterized or compositional justification.

---

## 1. How This Project Helps Upstream BPF (Alexei's Goals)

1. **Zero regressions and zero fast-path overhead for `bpf_arena` and `!RT`:** Common-case `bpf_arena_alloc_pages(uaddr=NULL)` remains zero-`kmalloc` in `range_tree_clear()`, and sleepable arena allocations/faults under `memory.max` keep reclaiming cleanly.
2. **Concrete verification & regression tests for `kernel/bpf/range_tree.c` and `arena.c` (`P2` -> `P3.3` -> `P6.4`):**
   - Verify actual `kernel/bpf/range_tree.c` + dual RB-trees (`it_root` + `range_size_root`) with CBMC (and Frama-C WP + Lean `IntervalAlgebra` pilot) against a reference bitmap + best-fit oracle (`3941710a504a`, `b51b058999e0`, `u32` boundary preconditions, fault rollback), then extract small deterministic BPF selftests / KUnit tests.
3. **Hard evidence on Option (c) vs. Option (e) (`P1` + `P3` + `P4.3` + `E1`/`E2` + `P8`):**
   - **Option (c) (Alexei's Sep 25 pick):** Determine empirically on clean `PREEMPT_RT` whether `hrtimer_cpu_base->lock` and other locks under `rq->lock` actually hang without lockdep, establishing the minimal exact forbidden lock set.
   - **Option (e) (`raw_local_trylock_t` fast path on SLUB sheaves + memcg stocks):** Test whether a bounded non-`rtmutex` per-CPU fast path gives BPF strictly better behavior than Option (c), including from `sched_waking`, `arena->spinlock`, hardirq, and NMI on `PREEMPT_RT`. The previously suggested “~99%” success rate is an **unmeasured experimental hypothesis**, not a design guarantee (`E1` measures it); NMI-enabling also requires a fresh audit of every newly reachable sheaf critical section.

---

## 2. Verification Architecture, Toolchain Tiers & Ecosystem Links

### 2.1 Tiered Toolchain Strategy

| Tier | Tool | Bounded Responsibility |
| --- | --- | --- |
| **Core** | **TLA+ / TLC** | Explicit-state model checking of lock protocols, scheduler interleavings, safety & fairness/progress |
| **Core** | **CBMC** | Bounded verification of actual kernel C (`range_tree.c` + `rbtree`), `u32` arithmetic, memory safety, `-ENOMEM` rollback |
| **Core** | **`herdtools7` / `klitmus7`** | LKMM & architectural weak-memory litmus tests (`x86-64`, `ARM64`, `RISC-V`, `POWER`, `ARM32`, `LoongArch`) |
| **Core** | **Lean 4** | Mechanized mathematical theorems (lock-closure iff characterization, execution-context calculus, interval algebra) |
| **Very High** | **Apalache** | Symbolic SMT model checking & inductive invariant verification on existing TLA+ specifications |
| **Very High** | **Dartagnan (`Dat3M`)** | SMT bounded verification of substantial concurrent C algorithms directly under LKMM and arch memory models |
| **Very High** | **GenMC** | Stateless model checking (with DPOR) of extracted concurrent C algorithms under RC11/IMM/LKMM (cross-checking Dartagnan) |
| **Very High** | **Z3** (and `cvc5`) | Guarded lock-graph satisfiability, bitvector arithmetic, and CEGIS locking-policy synthesis |
| **High** | **Frama-C (WP/Eva)** | Deductive ACSL contract verification of C implementations (shared infrastructure with `kmehltretter82/fragma`) |
| **High** | **UPPAAL** + **`rtla`** | Timed-automata latency-budget models paired with empirical `rtla timerlat` / `rtla osnoise` profiling |
| **High (Long-term)** | **Iris / Rocq** | Concurrent separation logic reserved strictly for narrow concurrent ownership/RCU reclamation problems |

### 2.2 Explicit Source Correspondence Layer (`docs/SOURCE-CORRESPONDENCE.md`)

Every model transition and C harness assumption must document its exact `v7.4-rc5` (`fe6ff8d5d67`) kernel function, `file:line`, locks held on entry/exit, branch conditions, and intentionally omitted behavior.

### 2.3 Companion & Reference Repositories

- **[`kmehltretter82/fragma`](https://github.com/kmehltretter82/fragma)** — Concrete C deductive verification (Frama-C WP/Eva, ACSL contracts, architecture profiles). Pilot bridge: verifying actual `kernel/bpf/range_tree.c` jointly with CBMC (`linux-locking-formal`), Frama-C WP (`fragma`), and Lean 4 `IntervalAlgebra`.
- **[`kmehltretter82/linux-rv-lean`](https://github.com/kmehltretter82/linux-rv-lean)** — Lean 4 formalizations of Linux Runtime Verification (RV) automata, table compilation, and monitor lifetime (`P10.2` RV monitor synthesis).
- **[`brauner/linux-formal`](https://github.com/brauner/linux-formal)** — Methodological sibling in VFS (combining TLA+, CBMC, LKMM, Dartagnan, and concrete kernel trace validation for mount/file protocols, complementing our locking/allocator focus).

---

## 3. Open Review Findings on Prototype `1f5b978` (Mandatory `P0`–`P2` Gate)

1. **`P0` — Verification Runner (`scripts/check_all.sh`, Critical):**
   - Negative controls currently accept any `rc != 0` (masking syntax/parse errors, missing dependencies, crashes, timeouts, or unrelated failures).
   - Must require TLC exit code `12` (`EC.TLC_INVARIANT_VIOLATED_BEHAVIOR`) + exact invariant name, require CBMC `--json-ui` exact failing property ID with `0` failures on all other checks (`--unwinding-assertions`, bounds, pointer, overflow), fail if CBMC is missing, pin versions in `TOOLCHAIN.lock`, and retain logs/traces/hashes in `evidence/`.
2. **`P1` — `PREEMPT_RT` TLA+ Fidelity (`kernel/locking/rt-spin-trylock/tla/RtSpinTrylockDeadlock.tla`, High):**
   - Model `raw_spin_lock(&task->pi_lock)` in `try_to_take_rt_mutex()` (`rtmutex.c:1184-1193`), `task->pi_lock` + `owner->pi_lock` in `task_blocks_on_rt_mutex()` (`1242`, `1276`), and `current->pi_lock` in `mark_wakeup_next_waiter()` (`1331`).
   - Model `rt_mutex_steal()` (`rtmutex.c:436-451`) priority/deadline rules and the `RT_MUTEX_BUILD_SPINLOCKS` prohibition on equal-priority lateral steals for RT/DL tasks (`CanSteal(task, topWaiter)`).
   - Separate `hasWaitersBit` (`RT_MUTEX_HAS_WAITERS`) from `rtWaiters` queue emptiness (`rtmutex.c:1167-1175, 1353, 1379`).
   - Replace synthetic `T2_PriorHolderReleased` with a complete prior-owner execution from `Init`, add explicit CPU IDs + IRQ/preempt state, narrow `Cfg5` (leaf-lock assumption requires source audit), and add mutual-exclusion, no-abandoned-waiter, and weak-fairness progress properties.
3. **`P2` — `range_tree` CBMC Fidelity (`kernel/bpf/arena-range-tree/cbmc/range_tree_harness.c`, High):**
   - Replace lowest-address `int`/`-ESRCH` stub with exact `range_size_root` best-fit (`range_tree.c:55-104`, `s64` / `-ENOENT`), add a complete search-correctness oracle + `-DTEST_BROKEN_FIND` negative control, test unguarded `u32` `start - 1` / `last + 1` wraparound (`range_tree.c:212-213` vs `arena.c:302-304` `max_entries <= SZ_4G / PAGE_SIZE`), add an inductive 1-step arbitrary-bitmap harness, and compile actual kernel `kernel/bpf/range_tree.c` + `rbtree` under CBMC.

---

## 4. Phase 1 Foundation Checklist (`P0`–`P4`)

### P0 — Verification Integrity
- [x] **P0.1** Reject unrelated tool failures (parse, crash, timeout, unwind).
- [x] **P0.2** Check exact property violations (TLC exit `12` + invariant name; CBMC `--json-ui` exact property ID; mandatory CBMC).
- [x] **P0.3** Pin kernel baseline (`v7.4-rc5` `fe6ff8d5d67`) and tool versions (`TOOLCHAIN.lock`).
- [x] **P0.4** Preserve verification logs, counterexample traces, and SHA-256 manifests under `evidence/` (traces now in each model's `tla/traces/`).

### P1 — Correct the `PREEMPT_RT` TLA+ Model & Source Correspondence
- [x] **P1.1** Model `pi_lock` acquisitions in `try_to_take_rt_mutex`, `task_blocks_on_rt_mutex`, and `mark_wakeup_next_waiter`; write `docs/SOURCE-CORRESPONDENCE.md`.
- [x] **P1.2** Introduce scheduling classes (`NORMAL`, `FIFO`, `RR`, `DL`), effective priorities, PI boosting, and `CanSteal(task, topWaiter)` (`rtmutex.c:436-451`).
- [x] **P1.3** Separate `hasWaitersBit` from `rtWaiters` queue emptiness (`rtmutex.c:1167-1175, 1353, 1379`).
- [x] **P1.4** Derive wakeup handoff from an explicit prior owner thread (removing `T2_PriorHolderReleased`) and model CPU IDs + IRQ/preempt state.
- [x] **P1.5** Add mutual-exclusion, task-state, no-abandoned-waiter, and fairness progress properties; reverify `Cfg1`–`Cfg5` and audit `arena->spinlock` leaf status in source.

### P2 — Strengthen `range_tree` CBMC Verification
- [x] **P2.1** Implement best-fit reference oracle (`__find_range`, `s64`, `-ENOENT`).
- [x] **P2.2** Add independent `range_tree_find()` assertions (iff-existence, set-membership, minimal fitting size, interval start) + `-DTEST_BROKEN_FIND` negative control.
- [x] **P2.3** Verify unguarded `u32` boundary arithmetic (`start == 0`, `last == UINT32_MAX`) and caller preconditions (`arena.c:302-304`).
- [x] **P2.4** Add inductive 1-step CBMC harness over arbitrary valid canonical bitmaps (with bounds prominently documented).
- [ ] **P2.5** Compile and verify actual kernel `kernel/bpf/range_tree.c` + `rbtree` (`it_root` + `range_size_root`) under CBMC against the oracle *(the unmodified `v7.4-rc5` `range_tree.c` now passes a partitioned CBMC matrix over all 32 five-slot initial bitmaps and 1,152 one-step cases—809,050 properties, including 346 unwinding assertions—but this check uses the non-tagged semantic tree shim; exhaustive Clang ASan/UBSan differential verification of actual `range_tree.c` + `lib/rbtree.c` separately passes 38,912 cases. Direct CBMC verification of tagged-pointer `lib/rbtree.c` remains open)*.

### P3 — Kernel Validation & Upstream Regression Tests
- [x] **P3.1** Revalidate `sched_waking` -> `kmalloc_nolock()` `PREEMPT_RT` reproducer on clean `v7.4-rc5` and `slab/for-next` (`94fa741f681`). *(2026-12-04, `kernel/locking/rt-spin-trylock/qemu/results-20261204/`: reproduced on both. Lockdep reports the circular `pi_lock` -> rtmutex `wait_lock` dependency in 5 of 5 runs per revision. Prod kernels hang in 7/24 (`v74rc5`) and 2/24 (`slab94fa`) runs, a difference that is not significant (Fisher p = 0.14). The GDB captures show the trylock ABBA (`pi_lock` against `wait_lock`) and the rc3 unlock -> `try_to_wake_up()` path on both revisions.)*
- [x] **P3.2** Empirically test `hrtimer_cpu_base->lock` counterexample feasibility (`Cfg2`/`Cfg3`) on clean `PREEMPT_RT` (`tp_btf/hrtimer_start` + CFS/DL bandwidth + slab churn). *(2026-12-04, `kernel/locking/rt-spin-trylock/qemu/results-20261204/`. Allocating on every `hrtimer_start()`: lockdep reports the predicted `hrtimer_bases.lock` -> `wait_lock` -> `pi_lock` -> `rq->__lock` cycle in 6 of 6 runs, and all 54 lockdep and prod runs hang. The 54 GDB captures all show one two-CPU cycle, which is not the Cfg2/Cfg3 shape. The BPF caller holds `rq->__lock` (`hrtick_start()`, `start_dl_timer()`; HRTICK is on by default on x86 in v7.4). Its trylocked SLUB lock's `rt_spin_unlock()` waits for a `wait_lock` whose holder, a waiter boosting the owner, waits for that rq lock in `rt_mutex_setprio()` (53 captures) or for the owner's `pi_lock` (1). The model leaves out that rq lock (`docs/SOURCE-CORRESPONDENCE.md` §1.6). P3.2b allocated only under `hrtimer_cpu_base->lock` (sleeper timers, the Cfg2/Cfg3 premise): 0 of 54 runs hung over 24.3 M allocations, though lockdep still reports the class-level cycle. So with `rq->__lock` held the unmodified kernels hang without lockdep (48/48 prod runs); with `hrtimer_cpu_base->lock` alone no hang was observed.)*
- [x] **P3.2.1** Add the owner's rq lock to the PI boost in `kernel/locking/rt-spin-trylock/tla/RtSpinTrylockDeadlock.tla` (`rt_mutex_adjust_prio()` -> `rt_mutex_setprio()` -> `__task_rq_lock()`), allow an outer lock set (`rq_lock` + `hrtimer_lock`) under the unmodified-kernel guard (`v74rc5_hardirq_nmi`), and reverify Cfg1-Cfg7; the P3.2 hang is the expected counterexample. *(2026-12-05: one rq lock per CPU; boost and deboost take the task's rq lock unless `rt_mutex_setprio()` returns early (`pi_top_task` and priority unchanged, not SCHED_DEADLINE); `OuterHoldsRq` gives T1 its own rq lock outside `OuterLock`. `Cfg8_V74rc5_RqHrtimerPiBoost` finds the P3.2 two-CPU cycle in 11 states: T1 holds `rq1` and `hrtimer_lock` and waits for `wait_lock` in `rt_spin_unlock()`, T2 holds `wait_lock` and `pi_T1` and waits for `rq1` in the boost. Option (c) refuses the allocation and passes safety and progress (`Cfg9_OptionC_RqHrtimerRefused`). Cfg1-Cfg7 keep their results and their deadlock states.)*
- [x] **P3.2.2** Work out the two ways of detecting the contexts `kmalloc_nolock()` has to refuse: a mark checked in mm/ (Alexei, Option (c)) and classes of attach points where allocation is allowed (Peter). *(2026-12-05, `kernel/locking/rt-spin-trylock/DETECTION.md`: the rq lock alone deadlocks too (`Cfg10_V74rc5_RqLockPiBoost`, the cycle of Cfg8 without the hrtimer lock, as from `tp_btf/sched_switch`); under `arena_lock` T1 does allocate (`Cfg11_Probe_ArenaLockAllocates`). The unsafe set is every raw lock reflexively reachable from `wait_lock`, including the generic rt_mutex wait-lock class itself. A mark needs the rt_mutex wait-lock paths, the rq-lock helper paths, 54 `pi_lock` acquisition statements, 16 hrtimer-base sites and the rest of that set; attach classes cost nothing at run time but cannot see the locks of fentry and kprobe targets. `perf record --off-cpu` and `perf kwork top` create task storage in `tp_btf/sched_switch` and lose those entries under either. Running kernel, `kernel/locking/rt-spin-trylock/qemu/results-20261205/p3.2.2/`: Cfg10 as a `tp_btf/sched_switch` program that creates and deletes task storage gives a lockdep report in 3 of 3 runs and hangs in 24 of 24 production runs, all 27 GDB captures in the rq-lock-only cycle (SLUB unlock spinning on `wait_lock`, PI-boosting waiter spinning on the BPF CPU's rq lock). In `/proc/lockdep` of two separate lockdep boots (`qemu/lockdep_closure.py`, classes keyed by address) the reflexive closure of the generic rt_mutex `wait_lock` class has the same 12 classes, equal to lockdep's own `FD`; the PI-futex class and the 345 static `wait_lock` classes are not in it, and each reaches only itself and part of those 12. Complete for the captured graph only.)*
- [x] **P3.3** Generate deterministic KUnit / BPF selftest candidates for `range_tree` `-ENOMEM` rollback, best-fit gap reuse, and sleepable `uaddr == NULL` under `memory.max` *(2026-12-04, `kernel/locking/rt-spin-trylock/qemu/results-20261204/`. The in-tree `arena_memcg` test passes 3 of 3 runs on each of the four RT kernels, run from ext4 so it does not skip. The in-kernel KUnit port `kernel/bpf/arena-range-tree/kunit/kernel/range_tree_kunit.c` passes 6 of 6 on both revisions, with and without `PREEMPT_RT`, under KASAN and UBSAN. Reverting 3941710a504a or b51b058999e0 makes exactly one case fail each time. The b51b058999e0 case was added to the port and the host candidate after the revert check showed that the original five cases miss it.)*
- [x] **P3.4** Document source-level execution paths and check status of the already-acked standalone `mm/page_alloc` v2 patch (`20261022062523.97082-1-kmehltretter@gmail.com`). *Source paths, scope boundaries, Zi Yan's Acked-by, and the 2026-12-03 not-observed-merged check against mainline `d06ce6f1eb5e` and `slab/for-next` `d59573a33dcc` are recorded in `docs/SOURCE-CORRESPONDENCE.md`.*

P3.5 to P3.8 (added 2026-12-05) are what [`kernel/locking/rt-spin-trylock/DETECTION.md`](../kernel/locking/rt-spin-trylock/DETECTION.md) does not show yet. It names perf as a user but has not run it, it has not measured the cost of the mark, its unsafe lock set comes from one workload, and it has no answer for fentry, fexit and kprobe programs. These are the first questions its readers on the lists would ask. Do them in this order. P3.5 to P3.7 need a machine that runs the test kernels; P3.8 does not.

- [x] **P3.5** Run the unmodified perf tools that allocate under the rq lock, `perf record --off-cpu` and `perf kwork top -b`, built from `v7.4-rc5` `tools/perf` with their BPF skeletons, on the `v7.4-rc5` `PREEMPT_RT` lockdep and production kernels of P3.2.2. Both allocate only on the first recorded switch of a task, so the P3.2 slab churn needs a fork loop next to it. *Done when:* for each tool, the lockdep reports and the number of hangs over a stated number and length of runs are recorded under `kernel/locking/rt-spin-trylock/qemu/`, with GDB captures of every hang. If no run hangs, that bounds how often the unmodified tools hit the cycle under this workload. It does not show that they cannot. *(2026-12-05, `kernel/locking/rt-spin-trylock/qemu/results-20261205/p3.5/`: both tools, built from `v7.4-rc5` and unmodified, deadlock the `PREEMPT_RT` kernel in the Cfg10 cycle. `perf record --off-cpu -a`: lockdep in 3 of 3 runs, 5 of 24 production runs of 120 s hung, at about 170 new task-storage entries a second. `perf kwork top -b`: lockdep in 3 of 3 runs, one of which then hung, and 5 of 48 production runs hung. Without perf, 0 of 6. All 11 GDB captures show the BPF vCPU in the SLUB unlock on a `wait_lock` whose holder spins on that vCPU's rq lock in `rt_mutex_setprio()`. The workload contends SLUB's locks on purpose, so this shows that the tools can deadlock the kernel, not how often on other workloads. A fault in the guest script stopped 22 of the first 24 kwork runs after their workload, while perf wrote its report; the 24 were rerun with it fixed.)*
- [ ] **P3.6** Measure the cost of the mark of DETECTION.md (a), which Harry Yoo asked about. A measurement patch, not for posting, raises a per-CPU count at the sites (a) lists: at least the rq lock helpers, the `pi_lock` of `try_to_wake_up()` and the rt_mutex `wait_lock` paths. `can_spin_trylock()` checks the count. Measure with and without the patch, on `PREEMPT_RT` and on `!RT` (Peter Zijlstra asked for the same rules on both): `perf bench sched pipe`, `hackbench` and `perf bench futex lock-pi`. A nested KVM guest is too noisy for a few instructions per `schedule()`, so boot the kernels on the VM itself or on bare metal. Measure the noise with two runs of the same kernel. *Done when:* the raw times of a number of runs fixed beforehand, with median and spread per kernel and workload, and the configs are recorded. "Below the noise of this setup" is a valid result if the noise is stated.
- [ ] **P3.7** Widen the lockdep closure of P3.2.2 to the three classes it names as missing, each checked in `v7.4-rc5`:
  - `rt_rq->rt_runtime_lock` is taken only with `CONFIG_RT_GROUP_SCHED` and `rt_group_sched_enabled()` (`kernel/sched/rt.c`), so it needs SCHED_FIFO tasks in a group that runs out of its RT runtime.
  - `sg_policy->update_lock` is taken under the rq lock in `sugov_update_shared()`, and in `sugov_update_single_freq()` without fast switching. It needs the schedutil governor and a cpufreq driver, which a KVM guest does not have.
  - sched_ext's `dsq->lock` needs `CONFIG_SCHED_CLASS_EXT` and a running scheduler such as `tools/sched_ext/scx_simple`.

  *Done when:* `qemu/lockdep_closure.py` has been run again with each workload that can be run, DETECTION.md's set and site counts are updated, and every class still not reached is listed with the reason.
- [ ] **P3.8** List the attach targets that run under the unsafe locks. The verifier does not know which locks an fentry, fexit or kprobe target runs under, and DETECTION.md has no answer for that. From the `v7.4-rc5` call graph, list the functions that can run while a lock of the P3.2.2 set (P3.7 when done) is held, keeping those a program can attach to (`available_filter_functions` of the built kernel). Indirect calls through `sched_class` methods and hrtimer callbacks have to be resolved, or the list is not an over-approximation. This applies P4.2 and P8.1 to one question. *Done when:* the list, its method and a cross-check are in `kernel/locking/rt-spin-trylock/`. For the cross-check, every function in the recorded lockdep chains that ran with one of these locks held must be on the list.

### P4 — Initial Generalization (`Lean 4`, `RawLocalTrylock`, `LKMM`)
- [x] **P4.1** Prove the strengthened graph-level **iff** lock-closure theorem in Lean 4: for acyclic $G = (V, E)$, held locks $H \subseteq V$, and acquired locks $A \subseteq V$,
  $$\operatorname{Acyclic}\big(G \cup (H \times A)\big) \iff H \cap \operatorname{Reach}^*_G(A) = \varnothing$$
  followed by weaker conditions for partial and context-guarded edge insertion, `IntervalAlgebra` for `range_tree`, and a **`FieldStabilization` kernel-invariant pilot** (formalizing which `is_cpu_allowed(p, cpu)` predicates are stabilized by `p->pi_lock` + RCU vs. `p->pi_lock` + `rq->lock`).
- [ ] **P4.2** Extend static lock-closure analysis to context-sensitive graphs *(Z3 guarded lock-closure analyzer `tools/lockclosure/analyze_lockclosure.py` verified across 16 cases)* and run **Apalache** symbolically against `RtSpinTrylockDeadlock.tla` *(pending `apalache-mc` installation)*. P3.8 is its first use on the allocator question.
- [x] **P4.3** Audit `include/linux/local_lock*.h` variants and every `s->cpu_sheaves->lock`, `barn->lock`, `memcg_stock.lock`, and `obj_stock.lock` critical section; build `RawLocalTrylock.tla` (Option e). *(2026-12-05. The audit is [`kernel/locking/raw-local-trylock/AUDIT.md`](../kernel/locking/raw-local-trylock/AUDIT.md). The model in its `tla/` covers the proposed protocol and the `v7.4-rc5` `!RT` `local_trylock_t`. Its `codegen/` checked the `!RT` flag stores in the generated code of 12 builds and found no section access outside them. Results and what stays open are in its [README](../kernel/locking/raw-local-trylock/README.md). What a patch for Option (e) would still need is now E2, and the open compiler-barrier question is B1.)*
- **P4.4** *Withdrawn 2026-12-05.* It asked for LKMM litmus tests of same-CPU reentrancy across task, hardirq and NMI. LKMM has no interrupts and each litmus process is a CPU of its own, so it cannot express that question. `RawLocalTrylock.tla` and `codegen/` cover it (P4.3). The cross-CPU litmus tests in `kernel/locking/raw-local-trylock/litmus/` move to P7 stage 2, to be run once `herd7` is installed.

### Outside the Phase 1 gate

Option (e) is the only answer in DETECTION.md that could keep `perf record --off-cpu` and `perf kwork top` working on `PREEMPT_RT`, and only on its per-CPU fast path. Whether it is worth building depends on E1.

- [ ] **E1** Measure how often the per-CPU fast path alone could serve `kmalloc_nolock()` and `kfree_nolock()` in the contexts Option (e) is meant for: from programs on `tp_btf/sched_switch`, `sched_waking` and `hrtimer_start` under the P3.2 churn, and from perf `--off-cpu` (P3.5), on `v7.4-rc5` `PREEMPT_RT`. Count per call whether the main sheaf could serve it (allocation: not empty; free: not full) and whether the per-CPU stocks covered the memcg charge. This needs a counting patch or SLUB statistics, not Option (e) itself. It discharges AUDIT.md obligation 6, and turns “~99%” into a number or drops it. *Done when:* the counts, workloads, config and number of calls are recorded as §0 rule 6 requires.
- [ ] **E2** Only if E1 and the outcome of the detection question favour Option (e): AUDIT.md obligations 1 to 5 for a `raw_local_trylock_t` on the sheaves and stocks. They cover the admitted contexts per call site, try-and-return on barn contention, and the KASAN, RCU, irq-work, memcg, css and objcg operations inside the sections. They also need ownership and accounting across the detach transformations (P6.1, P6.4), and `PREEMPT_RT` lockdep, KASAN/KCSAN, NMI-stress and CPU-hotplug tests. Obligation 7 applies again to the new code's flag stores, as `codegen/` did for `v7.4-rc5`. The slow path (`n->list_lock`, `zone->lock`) still takes an rt_mutex and needs the detection of P3.5 to P3.8 or a coarser rule (DETECTION.md, "Who loses what").
- [ ] **B1** In `v7.4-rc5` without `CONFIG_DEBUG_LOCK_ALLOC`, the `!RT` `local_trylock_t` has no compiler barrier between its flag stores and the section. `codegen/` found no access outside them in 12 builds. It did not check Clang LTO, where code is generated at the vmlinux link, or sanitizer builds. Check an LTO build, then decide whether to raise a `barrier()` in `local_lock_internal.h` on its own, apart from the detection question.

---

## 5. Second-Generation Research Roadmap (`P5`–`P10`)

Once `P0`–`P4` are solid, expand systematically along six research tracks.

Which parts serve the allocator question (2026-12-05):
- P8.1: P3.8 is its first use.
- P6.1 (`SlubNolock.tla`) and P6.4 (`MemcgAccounting.tla`): only with E2, if Option (e) is pursued.
- P7 stage 2 (`herd7`): runs the cross-CPU litmus tests of the former P4.4.

P6.6 (`SchedHotplugPush.tla`) belongs to a separate upstream thread and is already under way. The rest of P5–P10 does not bear on the allocator question and comes after the detection question is settled.

### P5 — Formal Linux Execution-Context Calculus (`kernel/locking/execution-context/` & `proofs/lean/ContextCalculus/`)
- Represent kernel execution state as:
  $$C = (\mathit{cpu}, \mathit{task}, \mathit{irq}, \mathit{nmi}, \mathit{preempt}, \mathit{migrate}, H, \mathit{policy})$$
  spanning context (`Task`, `softirq`, `hardirq`, `NMI`), IRQ/preempt/migration flags, scheduling class (`NORMAL`, `FIFO`, `RR`, `DL`), kernel config (`RT`, `!RT`, `SMP`, `UP`), held lock instances/classes/nesting, RCU read-side depth, and GFP/reclaim permissions.
- Formalize type-and-effect judgments $\Gamma \vdash \mathit{op} : C_{\mathrm{in}} \to C_{\mathrm{out}}$ (TLA+, Lean 4, Z3) for `raw_spin_lock/unlock`, `spin_trylock/unlock`, `local_lock/trylock`, `preempt_disable`, `migrate_disable`, `local_irq_save/restore`, `kmalloc_nolock`, `kfree_nolock`, and `wake_up_process` — characterizing whether an operation can sleep, invoke the scheduler, acquire locks, migrate, or trigger reclaim/deferred work.
- **Lock + RCU Field-Stabilization Calculus (`proofs/lean/ContextCalculus/Stabilization.lean`):** Formalize which kernel state predicates stay invariant across a critical section given held locks $H$, IRQ/preempt state (inducing an RCU read-side section, including `raw_spin_lock_irq` on `PREEMPT_RT`), and task execution state (`p->on_cpu`, `task_on_rq_queued(p)`). Anchor directly to scheduler migration predicates (`is_cpu_allowed(p, cpu)`):
  - `p->cpus_mask` / `p->cpus_ptr`: stabilized by `p->pi_lock`.
  - `cpu_active(c)` / `cpu_dying(c)` / `rq(c)->online`: stabilized across `sched_cpu_deactivate()`'s `synchronize_rcu()` *only* when `c` was observed active/non-dying before the grace period.
  - `cpu_preferred(c)`: soft hint updated without `synchronize_rcu()` (`steal_governor.c`).
  - `p->migration_disabled`: written locklessly by `p` while running on another CPU; stabilized **only** when `p` is guaranteed not running (`rq->lock` + queued / `!p->on_cpu`), exposing TOCTOU/ABA gaps when `select_fallback_rq()` runs before `rq_lock()`.

### P6 — Modular Allocator, Accounting & Lifecycle Protocol Models (`kernel/`)
Avoid a monolithic kernel state machine; maintain focused, composable specs. Each model must state its environment assumptions, ownership boundary, progress vocabulary, and refinement gap to C. Connect them with assume–guarantee contracts rather than silently sharing state:
1. **`SlubNolock.tla` (`kernel/mm/slub-nolock/`):** Start with bounded unique ownership-token conservation across per-CPU sheaves, barn, interrupted operations, failed trylocks, and deferred fallback. Add partial lists, spare/RCU sheaves, capacity, memcg, hotplug, weak memory, and use-after-free tracking only as separately checked refinements; do not claim those properties from the initial token model.
2. **`DeferredFree.tla` (`kernel/mm/deferred-free/`):** Model independent MPSC producers, `llist_add()` -> `irq_work_queue()`, callback claim clearing, `llist_del_all()`, concurrent draining, and a lost-wakeup negative control. Distinguish ownership/at-most-once safety from eventual reclamation, which requires explicit fairness, CPU-hotplug, and worker-liveness assumptions.
3. **`PerCpuPages.tla` (`kernel/mm/page-allocator/`):** PCP ownership, draining, and migration.
4. **`MemcgAccounting.tla` + CBMC (`kernel/mm/memcg/`):** Stock batching and hierarchical accounting conservation ($C_{\mathrm{recorded}} = C_{\mathrm{live}} + C_{\mathrm{reserved}} + C_{\mathrm{pending}}$) across charge failures, aborts, stock drains, and deferred `obj_cgroup` release (benchmarking against `slab/for-7.5/kmalloc_nolock` `94fa741f681`).
5. **`BpfArenaLifecycle.tla` (`kernel/bpf/arena-range-tree/`):** End-to-end `Free -> Reserved -> PageAlloc -> Mapped -> Unmapped -> Deferred/Immediate Release -> Free` with failure transitions at every stage (no double virtual-address allocation, no page leak, no lost range, no dangling mapping).
6. **`PriorityInheritance.tla`, `SchedulerWakeup.tla` & `SchedHotplugPush.tla` (`kernel/locking/rtmutex/`, `kernel/sched/hotplug-push/`):**
   - Transitive PI chains and wakeup/saved-state (`TASK_RTLOCK_WAIT`) consistency.
   - **Scheduler push-stopper & CPU-hotplug migration protocol (`SchedHotplugPush.tla`):** Explicit multi-CPU model of `__balance_push_cpu_stop()`, `sched_non_preferred_cpu_push_stop()`, `select_fallback_rq()` / `__select_fallback_rq()`, `move_queued_task()`, `load_balance` / `active_load_balance_cpu_stop` (`rq->lock` without `p->pi_lock`), lockless `migrate_disable()`/`migrate_enable()`, and multi-stage `sched_cpu_deactivate()` (`cpu_dying` -> `!cpu_preferred` -> `!cpu_active` -> `balance_push` -> `synchronize_rcu()` -> `rq->online = 0` -> `sched_cpu_wait_empty` -> `!cpu_online`). Verifies:
     1. Soundness of `p->pi_lock` + `synchronize_rcu()` for ordinary affinity/hotplug races;
     2. Reachability of the `is_migration_disabled(p)` ABA counterexample when `select_fallback_rq()` runs outside `rq->lock` in `sched_non_preferred_cpu_push_stop()` and `move_queued_task()` follows without a recheck, as in `peterz/queue.git sched/urgent` `22bdf9cf90ec` (moving `p` onto a dying CPU `C` after `stop_machine()` was queued there). *2026-12-03 refinement: four CPUs, stop-work ordering, `cpu_preferred_mask` filtering of balance passes, balance passes as RCU readers, and `balance_push()` eviction. The `v7.4-rc5` `__migrate_task()` recheck closes the window (`Cfg4`). Reaching it needs multi-millisecond vCPU stalls. `cpus_write_lock()` waits for a grace period unless a preceding CPU hotplug operation's rcu_sync grace period G1 is still running (`PrevHotplugRecent`; `Cfg7` without it passes), and G1 must not wait for the passes (`G1WaitsPasses`; `Cfg8` passes). 2026-12-04: reproduced in QEMU with injected delays and steered balance passes (5/5 base runs warn and hang the offline; 3/3 runs with `__select_fallback_rq()` under `rq_lock()` are clean), `kernel/sched/hotplug-push/qemu/`. See `kernel/sched/hotplug-push/ANALYSIS.md`.*
     3. Elimination of the ABA window when `__select_fallback_rq()` runs under `rq->lock` (while `p` is queued and `!on_cpu`).
7. **`RcuObjectLifetime.tla` & `CpuHotplug.tla` (`kernel/rcu/`, P7):** Grace-period reclamation and general per-CPU teardown races.
8. **Allocator API histories:** Add invocation/response histories and linearization points for allocation/free operations. Token conservation is necessary but does not establish linearizability; progress results must separately state try-and-return, lock-free, wait-free, or fairness-dependent termination.

### P7 — Multi-Level Weak-Memory Verification (`litmus/` & `dat3m/` next to each model)
Five-stage memory-consistency pipeline from abstract protocol to silicon:
1. **TLA+ / TLC & Apalache:** Logical protocol correctness.
2. **`herd7` / LKMM:** Litmus-level weak-memory outcomes. First: the cross-CPU litmus tests in `kernel/locking/raw-local-trylock/litmus/` (formerly P4.4).
3. **Dartagnan (`Dat3M`) & GenMC:** SMT bounded verification and stateless DPOR exploration of concurrent C implementations (`raw_local_trylock`, `slub_freelist`, `deferred_free`, `rtmutex_owner`, `page_allocator`) directly under LKMM/RC11/IMM.
4. **Architecture Memory Models:** Verify correspondence across `x86-64` (TSO), `ARM64` (acquire/release & weak ordering), `RISC-V` (RVWMO, LR/SC, AMOs), `POWER` (cumulative barriers), `ARM32`, and `LoongArch`.
5. **`klitmus7` / Hardware:** Convert litmus tests into runnable kernel modules for empirical observation.

### P8 — Automated Guarded Lock-Dependency Analysis, Lockdep Soundness & CEGIS Policy Synthesis (`tools/`)
1. **`tools/lockclosure/` (building on Sparse / Coccinelle / Smatch):** Extract **guarded dependency graphs** $G = (V, E, \phi)$ with edge guards $u \xrightarrow{\phi(u,v)} v$ (e.g., `CONFIG_PREEMPT_RT`, `HAS_WAITERS`, scheduling class, wakeup branch); check guard conjunction satisfiability with Z3/`cvc5` before checking temporal reachability in TLC/Apalache.
2. **`LockdepSemantics.tla` + Lean:** Formalize the soundness gap and correspondence between lockdep lock-class closure, individual lock instances (`current->pi_lock` vs `p->pi_lock`), trylock vs. blocking edges, IRQ nesting, and realizable runtime wait-for cycles.
3. **`tools/policy-synthesis/` (CEGIS via Z3/SMT):** Synthesize minimal-cost locking/guard policies $P^* = \arg\min_P \operatorname{Cost}(P)$ subject to $\operatorname{NoDeadlock}(P) \land \operatorname{NoSleepInAtomicContext}(P) \land \operatorname{PreserveLeafLockCallers}(P) \land \operatorname{PreserveNonRTBehavior}(P) \land \operatorname{BoundedCriticalSection}(P)$.
4. **Supervisory-control cross-check (`linux-rv-lean`):** Recast synthesized policies as maximally permissive supervisors, separating controllable allocator choices from uncontrollable interrupts, scheduling transitions, hotplug, and memory pressure. Prove safety and nonblocking only under explicit plant assumptions, and compare the supervisor against the SMT/CEGIS optimum.

### P9 — Real-Time Latency Verification (`UPPAAL` + `rtla`)
- Build timed-automata models (`UPPAAL`) of raw-spinlock hold times, allocation critical sections, IRQ-disabled durations, PI chains, deferred freeing, and interference (`A[] (Allocation.CriticalSection imply Allocation.clock <= B)`).
- Pair with empirical `rtla timerlat` and `rtla osnoise` tracing on `PREEMPT_RT` hosts (explicitly separating observed latency maxima from formal WCET/interference bounds).

### P10 — Refinement, Runtime Monitors (`rvgen`) & Historical Bug Benchmark (`kunit/`, `qemu/` & `benchmarks/`)
1. **`tools/trace-validator/`:** Standard JSON kernel trace schema (`lock_acquire`, `cpu`, `task`, `lock_class`, `lock_instance`, `irq_disabled`, `preempt_count`) checked against TLA+ next-state relations via simulation $K \longrightarrow K' \implies \alpha(K) \longrightarrow_M^* \alpha(K')$ — both validating kernel conformance and catching errors in our models. The observation model must represent dropped events, ring-buffer overflow, per-CPU clock skew/partial ordering, and uninstrumented transitions; a trace mismatch is inconclusive unless the required observation coverage is established.
2. **Linux RV Monitors (`tools/rv-monitors/`, `rvgen`):** Synthesize deterministic monitors for monitorable safety properties (`nolock_context`, `rtmutex_handoff`, `raw_local_owner`, `deferred_free`, `irq_balance`, `lock_budget`), connecting directly with `kmehltretter82/linux-rv-lean`.
3. **Historical Kernel Bug & Mutation Corpus (`benchmarks/`):** Curate real historical bugs (pre-`3941710a504a`/`b51b058999e0` `range_tree`, pre-`5541d897584` `kfree_rcu_sheaf` under `pi_lock`, pre-`94fa741f681` `memcg`/`objcg` nolock deadlocks, pre-`20261129` `mems_allowed_seq`, v3 Patch 1 `!RT` prealloc regression, and the `sched_non_preferred_cpu_push_stop()` pre-`rq->lock` `is_migration_disabled()` ABA window) and seeded mutations to benchmark detection power across TLC, Apalache, CBMC, Dartagnan, GenMC, and RV.

---

## 6. Repository Layout

Since 2026-12-05 the repository follows the layout of
[`brauner/linux-formal`](https://github.com/brauner/linux-formal): one
directory per modelled kernel object, `kernel/<subsystem>/<model>/`, with one
subdirectory per method (`tla/`, `cbmc/`, `litmus/`, `kunit/`, `qemu/`, ...);
see the top-level [README](../README.md). New models of `P5`–`P10` go there
too, for example `kernel/mm/page-allocator/` (`PerCpuPages.tla`),
`kernel/mm/memcg/`, `kernel/locking/rtmutex/` (`PriorityInheritance.tla`) and
`kernel/rcu/`. Work that spans models stays at the top: `proofs/lean/`,
`tools/`, `scripts/`, `evidence/` (the runner's manifest) and `docs/`.

---

## 7. Three Long-Term Flagship Research Streams & Execution Sequence

- **Project A — A Formal Calculus of Linux Kernel Execution Contexts** (`Lean 4` · `TLA+/Apalache` · `SMT`): Type-and-effect characterization of legal locking, allocation, scheduling, and context transitions (`P5`, `P8`).
- **Project B — Multi-Level Verification of Non-Blocking Linux Memory Allocation** (`CBMC` · `Dartagnan` · `GenMC` · `LKMM` · `Frama-C` · `Lean 4`): End-to-end ownership, failure rollback, weak-memory ordering, and concrete C verification across SLUB, page allocator, memcg, and BPF arena (`P2`, `P6`, `P7`).
- **Project C — Context-Sensitive Deadlock Analysis, Policy Synthesis & Runtime Conformance** (`Sparse/Smatch/Clang` · `Lean 4` · `Z3` · `TLC` · `Kernel RV`): Guarded lock-closure extraction, SMT feasibility, CEGIS policy synthesis, and trace/RV validation (`P1`, `P4`, `P8`, `P10`).

**Preferred sequence immediately after completing `P0`–`P4`:**
1. **`SchedHotplugPush.tla` + Lean 4 `FieldStabilization` (`P5`/`P6.6`):** Mechanically verify the `select_fallback_rq()` / `move_queued_task()` / `is_migration_disabled()` ABA window and the `__select_fallback_rq()`-under-`rq->lock` fix.
2. Small **Dartagnan (`Dat3M`)** pilot on extracted C locking/sheaf primitives.
3. Core **execution-context calculus** (`ExecutionContext.tla` + Lean 4).
4. Automatic **kernel trace conformance validator** (`trace-validator`).
5. **SLUB token-ownership (`SlubNolock.tla`)** and **deferred-free (`DeferredFree.tla`)** models.

Apalache against `RtSpinTrylockDeadlock.tla` is part of P4.2, and the iff lock-closure theorem is done (P4.1).

Before adding further phases, strengthen P5–P10 along four cross-cutting axes: parameterized verification beyond fixed CPU/task counts, relational `!RT`/`PREEMPT_RT` verification, configuration-aware proof coverage, and partial-observation trace semantics. These are obligations inside the existing architecture, not new roadmap breadth.
