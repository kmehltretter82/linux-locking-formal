# `local_trylock_t`, SLUB Sheaves, and Memcg Stocks Audit (P4.3)

Pinned source: Linux `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`).  Upstream comparison: `slab/for-7.5/kmalloc_nolock` (`94fa741f681`).

This document is a source audit and design-risk register.  It does **not** establish that the proposed `raw_local_trylock_t` conversion is correct.  The companion TLA+ model proves only the bounded protocol stated in [`RawLocalTrylock.tla`](tla/RawLocalTrylock.tla); it does not cover the full SLUB or memcg call graphs.

## 1. What `local_trylock_t` actually does

| Configuration | `local_trylock()` behavior | Consequence |
|---|---|---|
| `!CONFIG_PREEMPT_RT` | Disables preemption, checks the per-CPU `acquired` byte, and returns false on same-CPU reentry (`include/linux/local_lock_internal.h:145-177`). | No `spinlock_t`/`rt_mutex` is touched. NMI reentry is rejected by the explicit flag. The non-irqsave form, which every SLUB sheaf and memcg stock site uses (10 `local_trylock()` and 5 `local_lock()` on `s->cpu_sheaves->lock`; 3 `local_trylock()` and 2 `local_lock()` on `memcg_stock.lock` and `obj_stock.lock` together), leaves hardirqs on, so the flag also has to keep out a same-CPU hardirq. With `CONFIG_DEBUG_LOCK_ALLOC=n` no compiler barrier lies between the flag stores (`:118`, `:155`, `:172`, `:193`) and the section, so that exclusion rests on the order the compiler emits (`SectionOutsideFlag` in [`RawLocalTrylock.tla`](tla/RawLocalTrylock.tla)). |
| `CONFIG_PREEMPT_RT`, hardirq/NMI | Returns false at `local_lock_internal.h:294-295`, before `migrate_disable()` or `spin_trylock()`. | The current implementation does **not** enter an `rt_mutex` from hardirq or NMI. Any proposal that starts succeeding there broadens the reachable call graph and needs a new context audit. |
| `CONFIG_PREEMPT_RT`, task/softirq | Calls `migrate_disable()` and `spin_trylock()` (`:297-300`); `spinlock_t` is backed by an RT mutex. | Slow trylock/unlock paths can touch `rt_mutex->wait_lock`, `p->pi_lock`, `rq->lock`, and wakeup/timer paths. This is the relevant raw-lock nesting hazard. |

A proposed raw variant can remove that task/softirq `rt_mutex` dependency.  It cannot be declared “safe under any raw lock” merely from per-CPU mutual exclusion: every operation executed while the raw lock is held must also be legal in the newly admitted contexts.

## 2. SLUB source findings

### 2.1 `barn->lock`

`struct node_barn::lock` is a `spinlock_t` at `mm/slub.c:452-459`.  Its protected mutations are short and structurally bounded:

- `barn_get_empty_sheaf()` (`:3173-3197`)
- `barn_put_empty_sheaf()` (`:3205-3215`)
- `barn_put_full_sheaf()` (`:3217-3227`)
- `barn_get_full_or_empty_sheaf()` (`:3229-3254`)
- `barn_replace_empty_sheaf()` (`:3261-3288`)
- `barn_replace_full_sheaf()` (`:3294-3326`)
- the detach portion of `barn_shrink()` (`:3338-3356`); the list walks and frees occur after unlock (`:3358-3364`).

The list/counter work under the lock is O(1), so conversion to `raw_spinlock_t` is plausible.  Two constraints remain:

1. no-lock paths pass `allow_spin = false` and rely on `spin_trylock_irqsave()` (`:3184`, `:3273`, `:3309`); a raw conversion must preserve try-and-return behavior rather than block in an NMI or beneath an unrelated raw lock;
2. all unconditional `barn_put_*()` callers must be proven unreachable from contexts that can interrupt a same-CPU holder or otherwise form a raw-lock cycle.

### 2.2 `s->cpu_sheaves->lock`

The common allocation/free transfers are bounded, but the complete critical-section body is larger than a pointer pop/push:

- `alloc_from_pcs()` takes the lock at `mm/slub.c:4881`, may call `__pcs_replace_empty_main()` and the barn while still locked, performs an optional NUMA check, and unlocks at `:4909`.
- `alloc_from_pcs_bulk()` may take the barn lock and copies up to the requested batch before unlocking (`:4925-4980`).
- `free_to_pcs()` may call `__pcs_replace_full_main()` and the barn under the local lock (`:6140-6154`).
- `__free_to_pcs_batch()` performs bounded array copying and barn operations under the local lock (`:6424-6467`).
- sheaf flushing copies at most `PCS_BATCH_MAX == 32` pointers, unlocks, then calls `__kmem_cache_free_bulk()` (`:2930-3005`).
- `__kfree_rcu_sheaf()` runs `kasan_slab_pre_free()`, KASAN marking, a sheaf update, and either `llist_add()` + `irq_work_queue()` or `call_rcu()` before unlocking (`:6233-6344`).

The last path is a material audit blocker for any proposal that newly allows NMI acquisition.  Current PREEMPT_RT `local_trylock()` rejects NMI/hardirq, so those bodies are not presently reachable through a successful local trylock there.  A raw replacement must prove each hook and callback-enqueue operation NMI-safe or retain a context guard/fallback.

## 3. Memcg stock findings

### 3.1 `memcg_stock.lock`

The lock protects a fixed-size stock, but it is not currently a leaf-only metadata lock:

- `consume_stock()` can call `css_put()` before unlock (`mm/memcontrol.c:2167-2189`).
- `drain_stock()` calls `memcg_uncharge()` and `css_put()` (`:2204-2220`) while invoked under the local lock by `drain_local_memcg_stock()` (`:2237-2243`).
- `refill_stock()` can call `memcg_uncharge()`, `drain_stock()`, `css_get()`, and then publish a slot before unlock (`:2281-2322`).

Therefore a mechanical type replacement with a raw lock is not justified.  A detach-under-lock/process-after-unlock design would need to preserve reference ownership, stock limits, and accounting conservation across concurrent consume/refill/drain operations.

### 3.2 `obj_stock.lock`

The hot lookup is a fixed `NR_OBJ_STOCK == 5` scan, but drain/accounting paths call into broader subsystems while locked.  In `v7.4-rc5`, `drain_obj_stock_slot()` can uncharge memcg state, flush per-node statistics, and call `obj_cgroup_put()` (`mm/memcontrol.c:3450-3491`).  `drain_local_obj_stock()` invokes the full drain under `obj_stock.lock` (`:2253-2259`).

The `94fa741f681` series' deferred object-cgroup release is relevant evidence, not a proof that every remaining operation is raw/NMI-safe.  Detaching slot contents before those calls is promising, but must be checked against lifetime and accounting invariants.

## 4. Engineering verdict and proof obligations

Option (e)—a non-`rtmutex` per-CPU trylock plus carefully constrained barn/stock handling—remains promising because it removes the known task/softirq RT-mutex dependency without global lock-tracking overhead.  The current evidence supports only this narrower conclusion.

Before a kernel patch is defensible, the following are required:

1. specify exact admitted contexts (task, softirq, hardirq, NMI) per call site;
2. preserve try-and-return behavior for barn contention on no-lock paths;
3. audit or move outside the raw critical section every KASAN, RCU, irq-work, memcg, css, and objcg operation;
4. prove ownership/accounting conservation for detach-and-process transformations;
5. run PREEMPT_RT lockdep, KASAN/KCSAN, NMI stress, and CPU-hotplug tests;
6. measure the sheaf hit/success rate on named workloads.  “~99%” is currently an experimental hypothesis, not a verified result.  *2026-12-06, [`e1/results-20261206/`](e1/results-20261206/README.md):* measured across 12 `v7.4-rc5` `PREEMPT_RT` boots (3 each of `hrtimer`, `sched-switch`, `perf-offcpu`, `sched-waking`; 50.0 M marked `kmalloc_nolock()` attempts, 0 hangs) in refusal mode.  Even as an ambient-availability upper bound (refused calls do not drain sheaves or trigger marked frees), main-sheaf availability drops to 85.1% on `sched-waking` and 97.6% on `perf-offcpu` (100.0% on `hrtimer` and `sched-switch`), and `perf-offcpu` needs both `obj_stock` (88.1%) and `memcg_stock` page stock (11.8%).  This drops the blanket “~99%” hypothesis and defers E2.
7. show that the section's accesses stay between the flag stores in the generated code of the relevant compilers and architectures, or put compiler barriers there.  This applies to the `!RT` `local_trylock_t` of `v7.4-rc5` as it is, not only to a raw variant.  *2026-12-05 & 2026-12-06, [`codegen/`](codegen/README.md):* `mm/slub.o` and `mm/memcontrol.o` of `v7.4-rc5` were checked across **20 builds**: 12 non-LTO builds (x86-64 and arm64, GCC 13/14, Clang 18/19/20, defconfig and Ubuntu distro, with and without `-g`), 4 x86-64 Clang 18 LTO builds (`ThinLTO` and `FullLTO` on defconfig and distro, across up to 689 cross-TU SLUB and 288 memcontrol functions in `results-20261206-b1/`), and 4 x86-64 sanitizer builds (GCC 13 KASAN inline, Clang 18 KASAN inline/outline, Clang 18 KCSAN).  In none of these 20 builds does a section access lie between a preempt-count update and the flag store next to it; the only non-lock accesses there are to the task's own stack (and sanitizer calls on the `acquired` flag accesses themselves in `memcontrol.o`).  Every flag store found by line was also found by per-CPU address, and every other per-CPU byte store was audited.  Because C still permits moving plain accesses across `WRITE_ONCE()`, adding `barrier()` in `include/linux/local_lock_internal.h` remains a defensive hardening option rather than an observed bug fix.

The bounded `RawLocalTrylock.tla` result establishes same-CPU Task/HardIRQ/NMI mutual exclusion for its abstract acquired-flag protocol, and for the `v7.4-rc5` read-then-write protocol under `local_trylock()` as long as the section stays between the flag stores.  The P6 `SlubNolock.tla` model adds bounded object-token conservation and barn/deferred interleavings.  Neither model discharges the source-level obligations above.
