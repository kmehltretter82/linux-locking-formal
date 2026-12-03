# Kernel Source Correspondence (`v7.4-rc5`, `fe6ff8d5d67`)

Every formal model transition and C verification harness assumption in `linux-locking-formal` is anchored to exact file and line ranges in **Linux `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`)** (and compared against `slab/for-7.5/kmalloc_nolock` `94fa741f681` where relevant).

---

## 1. `PREEMPT_RT` `rt_spin_trylock` / `rt_spin_unlock` / `rtlock_slowlock` (`tla/RtSpinTrylockDeadlock.tla`)

### 1.1 Scheduler Raw-Spinlock Hierarchy (`kernel/sched/core.c`)

| Kernel symbol / comment | `v7.4-rc5` location | Locks held on entry -> acquired | Model action(s) |
|---|---|---|---|
| Lock ordering rule | `kernel/sched/core.c:597-602` | `p->pi_lock` -> `rq->lock` -> `hrtimer_cpu_base->lock` | `T1_WakeAcquire*`, `T3_Acquire*` |
| `try_to_wake_up()` | `kernel/sched/core.c` (`ttwu_state_match` `4207-4230`) | Acquires `p->pi_lock`, then `rq->lock`, optionally `hrtimer_cpu_base->lock` (bandwidth timer `hrtimer_start()`) | `T1_WakeAcquirePi`, `T1_WakeAcquireRq`, `T1_WakeAcquireHrtimer` |

### 1.2 `can_spin_trylock()` Guard (`mm/internal.h`)

| Kernel function | `v7.4-rc5` location | Branch condition | Model mapping |
|---|---|---|---|
| `can_spin_trylock()` | `mm/internal.h:1669-1694` | `v7.4-rc5`: rejects `in_nmi() \|\| in_hardirq()` only (allows task/softirq even under raw spinlocks) | `GuardMode = "v74rc5_hardirq_nmi"` (`GuardAllows` checks `irqCtx = "task"`) |
| Option (c) candidate guard | (proposed) | Rejects `in_nmi() \|\| in_hardirq()` AND scheduler locks `{p->pi_lock, rq->lock}` | `GuardMode = "option_c_pi_rq"` |
| Strict no-rtmutex-under-raw | (reference bound) | Rejects any `rt_mutex` op while holding any raw spinlock | `GuardMode = "no_rtmutex_under_raw"` |

### 1.3 `rt_spin_trylock()` and `rt_spin_unlock()` (`kernel/locking/spinlock_rt.c`)

| Kernel function | `v7.4-rc5` location | Locks held / acquired | Model action(s) |
|---|---|---|---|
| `__rt_spin_trylock()` | `kernel/locking/spinlock_rt.c:112-125` | Fast path: `rt_mutex_cmpxchg_acquire(&lock->lock, NULL, current)` (succeeds iff `rtOwner = NONE /\ ~hasWaitersBit`). Slow path: `rt_mutex_slowtrylock()`. On success: `migrate_disable()`, `rcu_read_lock()`. | `T1_TrylockFast`, `T1_TrylockFailOwned`, `T1_TrylockSlowEnter` |
| `rt_spin_unlock()` | `kernel/locking/spinlock_rt.c:78-100` | `migrate_enable()`. Fast path: `rt_mutex_cmpxchg_release(&lock->lock, current, NULL)` (succeeds iff `rtOwner = current /\ ~hasWaitersBit`). Slow path: `rt_mutex_slowunlock()`. | `T1_UnlockFast`, `T1_UnlockSlowLockWait`, `T2_UnlockFast`, `T2_UnlockSlowLockWait`, `T0_Unlock*` |

### 1.4 `rtmutex.c` Slow Paths, `pi_lock` Acquisitions, `HAS_WAITERS`, and Stealing

| Kernel function | `v7.4-rc5` location | Locks held on entry -> acquired | Exact semantics modeled |
|---|---|---|---|
| `rt_mutex_steal()` | `kernel/locking/rtmutex.c:436-451` | `wait_lock` held | Returns `true` iff `waiter` has strictly higher priority (or earlier DL deadline) than `top_waiter`; under `RT_MUTEX_BUILD_SPINLOCKS`, `NORMAL` tasks may also steal laterally at equal priority, whereas `FIFO`/`RR`/`DL` tasks are **excluded from equal-priority lateral steals** (`CanSteal(task, topWaiter)`). |
| `try_to_take_rt_mutex()` | `kernel/locking/rtmutex.c:1095-1203` | `wait_lock` held -> acquires `task->pi_lock` (`:1184-1193`) when stealing or dequeuing a waiter | Unconditionally sets `RT_MUTEX_HAS_WAITERS` (`mark_rt_mutex_waiters()`, `:1118`) even if `rtWaiters = {}`. Fails if `rtOwner != NONE`. If `waiter == NULL` (trylock) and `rtWaiters != {}`, checks `rt_mutex_steal()`; if allowed, acquires `task->pi_lock`, updates PI waiters, sets `rtOwner = task` (preserving `hasWaitersBit` iff `rtWaiters != {}`). |
| `fixup_rt_mutex_waiters()` | `kernel/locking/rtmutex.c:133-214`, `:1379`, `:1903` | `wait_lock` held | Clears `hasWaitersBit` iff `rtWaiters = {}` and `hasWaitersBit` is set. Models the transient window where `hasWaitersBit = TRUE` while `rtWaiters = {}`. |
| `__rt_mutex_slowtrylock()` / `rt_mutex_slowtrylock()` | `kernel/locking/rtmutex.c:1370-1411` | None -> if `rt_mutex_owner(lock) != NULL`, returns `0` without `wait_lock` (`:1397`); else takes `wait_lock` (`irqsave`), calls `try_to_take_rt_mutex(lock, current, NULL)` + `fixup_rt_mutex_waiters(lock, true)`, drops `wait_lock`. | `T1_TrylockFailOwned`, `T1_TrylockSlowEnter`, `T1_TrylockSlowPiLock`, `T1_TrylockSlowFinish` |
| `task_blocks_on_rt_mutex()` | `kernel/locking/rtmutex.c:1212-1304` | `wait_lock` held -> acquires `task->pi_lock` (`:1242-1255`) to enqueue waiter, then if `owner != NULL`, acquires `owner->pi_lock` (`:1276-1290`) to boost `owner`'s effective priority. | `T2_SlowLockAcquireWait`, `T2_SlowLockAcquireTaskPi`, `T2_SlowLockAcquireOwnerPi`, `T2_SlowLockRelWait` |
| `mark_wakeup_next_waiter()` | `kernel/locking/rtmutex.c:1323-1368` | `wait_lock` held -> acquires `current->pi_lock` (`:1331-1367`), deboosts `current`, sets `lock->owner = RT_MUTEX_HAS_WAITERS` (`rtOwner = NONE, hasWaitersBit = TRUE`, `:1353`), calls `preempt_disable()`, queues top waiter to `wqh`, releases `current->pi_lock`. | `T1_UnlockMarkPi`, `T1_UnlockMarkDropWait`, `T0_UnlockMarkPi`, `T0_UnlockMarkDropWait`, `T2_UnlockMarkPi`, `T2_UnlockMarkDropWait` |
| `rt_mutex_slowunlock()` | `kernel/locking/rtmutex.c:1424-1484` | None -> takes `wait_lock` (`irqsave`); if `rtWaiters = {}`, clears `hasWaitersBit` & `rtOwner = NONE` and drops `wait_lock`; else calls `mark_wakeup_next_waiter()`, drops `wait_lock`, then `rt_mutex_wake_up_q()` (`:571-584` -> `try_to_wake_up(w)` -> `preempt_enable()`). | `T1_UnlockSlow*`, `T1_Wake*`, `T0_UnlockSlow*`, `T0_Wake*` |
| `rtlock_slowlock_locked()` | `kernel/locking/rtmutex.c:1856-1914` | `wait_lock` held; saves task state (`TASK_RTLOCK_WAIT`), calls `task_blocks_on_rt_mutex()`, loops on `try_to_take_rt_mutex(lock, current, &waiter)` / `schedule_rtlock()`, restores saved state, calls `fixup_rt_mutex_waiters(lock, true)`. | `T2_SlowLock*`, `T2_Woken*` |

### 1.5 `arena->spinlock` Leaf-Lock Audit (`kernel/bpf/arena.c`, P1.5)

Audited across all 10 call sites in `kernel/bpf/arena.c` (`v7.4-rc5`, `fe6ff8d5d67`):

- **Type:** `rqspinlock_t spinlock;` (`kernel/bpf/arena.c:60`, initialized at `:339` via `raw_res_spin_lock_init()`).
- **Acquisitions:** `arena_alloc_pages()` (`:523`), `arena_free_pages()` (`:820`), `arena_vm_fault()` (`:952`), `arena_map_free()` (`:1000`), `arena_free_pages_work()` (`:1071`).
- **Leaf status:** `arena->spinlock` is **never** acquired by the scheduler (`try_to_wake_up`, `rq->lock`, `p->pi_lock`), `hrtimer_start()`, `rtmutex.c`, or SLUB/page-allocator internals. Under `arena->spinlock`, the only lock-acquiring calls are `range_tree_clear()` / `range_tree_set()` -> `kmalloc_nolock()` / `kfree_nolock()`.
- **Caveat:** A BPF program attached to a scheduler or hrtimer tracepoint (`sched_waking`, `hrtimer_start`) *could* call `bpf_arena_alloc_pages()` / `bpf_arena_free_pages()`, creating `pi_lock -> arena->spinlock` or `hrtimer_lock -> arena->spinlock`. Even then, because `rt_spin_unlock()` -> `try_to_wake_up()` never acquires `arena->spinlock`, `arena->spinlock` cannot close a raw-lock cycle on its own (any cycle in that nested case comes from the outer `pi_lock`/`hrtimer_lock`, not `arena->spinlock`). Therefore `Cfg5_OptionC_ArenaLockSafe.cfg`'s leaf assumption holds for `v7.4-rc5` subject to the invariant that no kernel core path beneath `rt_mutex->wait_lock` or `try_to_wake_up()` ever acquires `arena->spinlock`.

### 1.6 Intentionally Omitted Behavior in `RtSpinTrylockDeadlock.tla`

- Multi-lock transitive PI chain walking (`rt_mutex_adjust_prio_chain()`, `rtmutex.c:710-1080`) — single `rt_mutex` modeled here; transitive chains are deferred to `P6` (`PriorityInheritance.tla`).
- `rtmutex_spin_on_owner()` adaptive spinning optimization (`rtmutex.c:1495-1545`) — only affects performance/contention timing, not raw-lock acquisition order.
- Weak-memory reordering of lockless `rt_mutex_cmpxchg_*` fast paths — deferred to `P7` (`herd7` / Dartagnan).
- `CONFIG_DEBUG_RT_MUTEXES` deadlock-detection chainwalk and `ww_mutex` backoff paths (`rtmutex.c:1257-1270`).

---

## 2. `range_tree` Interval Allocator (`cbmc/range_tree_harness.c` & `kernel/bpf/range_tree.c`)

| Kernel function | `v7.4-rc5` location | Preconditions / notes | Harness correspondence |
|---|---|---|---|
| `rn_size()` | `kernel/bpf/range_tree.c:49-52` | `rn_last - rn_start + 1`; overflows `u32` if `rn_start == 0 && rn_last == UINT32_MAX` | Verified in `cbmc/range_tree_harness.c` (`P2.3`) |
| `__find_range()` / `range_tree_find()` | `kernel/bpf/range_tree.c:55-82` | Best-fit over `range_size_root` (smallest interval with `size >= len`), returns `s64` (`rn_start` or `-ENOENT`) | Exact best-fit oracle + `-DTEST_BROKEN_FIND` negative control (`P2.1`–`P2.2`) |
| `range_tree_clear()` | `kernel/bpf/range_tree.c:136-183` | Splits only when `rn_start < start && rn_last > last`; pre-allocates `new_rn` before mutating tree (`3941710a504a`). When `start == range_tree_find(rt, len)`, `rn_start == start`, so 0 allocations. | Verified in both abstract and actual kernel-source CBMC harnesses (`P2.4`–`P2.5`) |
| `range_tree_set()` | `kernel/bpf/range_tree.c:199-254` | **Unguarded `u32` wraparound at `:212-213`:** `range_it_iter_first(rt, start - 1, start - 1)` and `last + 1`. Safe in `arena.c` only because `arena.c:302-304` enforces `max_entries * PAGE_SIZE <= SZ_4G` (`max_entries <= 2^20 < UINT32_MAX`). Pre-allocates `new_rn` before `range_tree_clear()` (`b51b058999e0`). | Explicitly tested via `-DTEST_U32_WRAPAROUND` negative control (`P2.3`) and actual kernel `range_tree.c` verification (`P2.5`) |

---

## 3. Scheduler Push Stoppers & CPU Hotplug Migration (`models/scheduler/SchedHotplugPush.tla`)

| Kernel function | `v7.4-rc5` location | Locks held / concurrency semantics | Model action(s) |
|---|---|---|---|
| `is_cpu_allowed()` | `kernel/sched/core.c:2565-2595` | Checks `task_allowed_on_cpu(p, cpu)` (`p->cpus_mask`, under `p->pi_lock`), then **`if (is_migration_disabled(p)) return cpu_online(cpu)` (`:2574-2575`)** bypassing `cpu_active()` and `cpu_dying()`, then `task_can_migrate_to_preferred()` and `cpu_active(cpu)`. | `IsCpuAllowed(cpu)` |
| `select_fallback_rq()` | `kernel/sched/core.c:3626-3670` | Iterates `cpumask_of_node(nid)` (then `p->cpus_ptr`) — **not** `cpu_active_mask` — returning the first CPU with `is_cpu_allowed(p, dest_cpu)`. | `Stopper_SelectFallbackPreRqLock` (and under `rq->lock` in `Cfg3`) |
| `__balance_push_cpu_stop()` | `kernel/sched/core.c:8455-8475` | Holds `raw_spin_lock_irq(&p->pi_lock)` across `select_fallback_rq()` and `rq_lock(rq)` -> `__migrate_task()` (proposed: direct `move_queued_task()`). `rq->cpu` is already `!cpu_active`, and `cpus_write_lock` serializes hotplug. | `PushKind = "balance"` (`Cfg5`) |
| `sched_non_preferred_cpu_push_stop()` | `kernel/sched/core.c:11355-11395` | Holds `raw_spin_lock_irq(&p->pi_lock)`, calls `select_fallback_rq()` *before* `rq_lock(rq)` (comment `:11367` notes fallback may take `rq->lock`). `rq->cpu` is still `cpu_active`, so an in-flight `__active_load_balance_cpu_stop()` on `migration/B` (`kernel/sched/fair.c`, checking `cpu_active(target_cpu)` without `cpu_preferred(target_cpu)` or `p->pi_lock`) can move `p` back onto `rqA` after `p` ran lockless `migrate_disable()`/`migrate_enable()` on `B`. | `PushKind = "npc"` (`Cfg1`–`Cfg4`) |
| `sched_cpu_deactivate()` | `kernel/sched/core.c` | Sets `cpu_dying`, `!cpu_preferred`, `!cpu_active`, `balance_push`, waits `synchronize_rcu()` (blocked by `raw_spin_lock_irq(&p->pi_lock)`), then `sched_set_rq_offline()` (`rq->online = 0`) while `cpu_online()` stays true through `sched_cpu_wait_empty()`. | `Hp_Deactivate`, `Hp_FinishSyncRcuAndOfflineRq`, `Hp_TakeCpuDown` |

---

## 4. Local Trylock Context Protocol (`models/raw-local-trylock/RawLocalTrylock.tla`)

| Kernel/proposed operation | `v7.4-rc5` location | Model correspondence and boundary |
|---|---|---|
| `!RT` acquired byte | `include/linux/local_lock_internal.h:145-177, 182-217` | `Task_TryAcquire`, `Irq_TryAcquire`, `Nmi_TryAcquire`, and `*_UnlockFlag` abstract the explicit acquired flag and balanced context restore. |
| PREEMPT_RT context rejection | `include/linux/local_lock_internal.h:290-310` | Existing code returns false in hardirq/NMI at `:294-295`; the model instead studies a **proposed** raw acquired-flag protocol that admits those contexts. This is not a correspondence claim about current RT code. |
| RT `spin_trylock()` | `include/linux/local_lock_internal.h:297-300` | `NoRtMutexTouched` describes the proposed raw primitive only. Current task/softirq RT code can touch the RT-mutex implementation. |

The model covers one CPU's nesting and flag/IRQ bookkeeping. It omits every operation inside the protected SLUB/memcg critical sections; those obligations are catalogued in `docs/LOCAL-LOCK-AUDIT.md`.

---

## 5. Bounded SLUB Ownership Protocol (`models/slub/SlubNolock.tla`)

| Kernel operation | `v7.4-rc5` location | Model action(s) / abstraction |
|---|---|---|
| Per-CPU sheaf trylock | `mm/slub.c:4881`, `:6140`, `:6244`, `:6424` | `SheafTryAcquire`; `UseTrylock = FALSE` is a same-CPU NMI mutual-exclusion negative control, not historical kernel code. |
| Object pop/push | `alloc_from_pcs():4892-4909`; `free_to_pcs():6152-6154` | `AllocFromSheaf`, `FreeToSheaf` transfer one abstract object token and release the sheaf lock. |
| Barn replacement | `barn_replace_empty_sheaf():3261-3288`; `barn_replace_full_sheaf():3294-3326` | `AllocBarnAcquire` -> `AllocBarnMove` -> `AllocBarnRelease` splits the nested barn operation so other CPUs and NMIs can interleave. |
| No-lock fallback/defer | SLUB no-lock callers return/fallback when trylocks fail; deferred RCU sheaves use `llist_add()` + `irq_work_queue()` at `mm/slub.c:6333-6339` | `FreeDeferContended`, followed by `DrainBarn*`, is an ownership abstraction; it is not a line-by-line model of the RCU-sheaf callback. |

Omitted behavior is listed in the module header: spare/RCU sheaves, capacity, hooks, partial lists, memcg, hotplug, weak memory, and post-allocation use. `TokenConservation` and `SheafMutualExclusion` therefore apply only to the bounded abstract pools.

---

## 6. `irq_work` Deferred-Free Ordering (`models/deferred-free/DeferredFree.tla`)

| Kernel operation | `v7.4-rc5` location | Model action(s) / abstraction |
|---|---|---|
| Producer enqueues and claims work | `mm/slub.c:6597-6618`; `kernel/irq_work.c:57-69, 116-127` | `ProdEnqueue` abstracts SLUB's `llist_add()`; `ProdQueueWork` abstracts `irq_work_claim()`/queueing and permits independent producers to interleave. |
| Clear before callback | `irq_work_single():201-222` clears `IRQ_WORK_PENDING` at `:206-218` before `work->func(work)` at `:221` | `ConsBeginSafe` clears `irqPending`; `ConsDelAllSafe` is the callback's abstract list snapshot. |
| SLUB list snapshot | `deferred_percpu_work_fn()` at `mm/slub.c:6549-6595`, with `llist_del_all()` at `:6561`, `:6584`, and `:6592` | `ConsDelAllSafe`/`ConsDelAllBroken` atomically move one abstract pending list to `draining`. The negative control's late clear is intentionally not kernel behavior. |
| Reclaim | `deferred_percpu_work_fn():6562-6594` | `ConsReclaimOne` is an ownership-only abstraction of the three callback loops; it does not model `__slab_free()`, `kvfree_call_rcu()`, or `call_rcu()` internals. |

`OwnershipPartition` is a bounded safety invariant. Eventual reclamation is deliberately unclaimed because the model has no weak fairness, CPU-hotplug, worker-liveness, or memory-order semantics.
