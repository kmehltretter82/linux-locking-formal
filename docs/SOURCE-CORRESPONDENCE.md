# Kernel Source Correspondence (`v7.4-rc5`, `fe6ff8d5d67`)

Every formal model transition and C verification harness assumption in `linux-locking-formal` is anchored to exact file and line ranges in **Linux `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`)** (and compared against `slab/for-7.5/kmalloc_nolock` `94fa741f681` where relevant).

---

## 1. `PREEMPT_RT` `rt_spin_trylock` / `rt_spin_unlock` / `rtlock_slowlock` (`kernel/locking/rt-spin-trylock/tla/RtSpinTrylockDeadlock.tla`)

### 1.1 Scheduler Raw-Spinlock Hierarchy (`kernel/sched/core.c`)

| Kernel symbol / comment | `v7.4-rc5` location | Locks held on entry -> acquired | Model action(s) |
|---|---|---|---|
| Lock ordering rule | `kernel/sched/core.c:597-602` | `p->pi_lock` -> `rq->lock` -> `hrtimer_cpu_base->lock` | `T1_WakeAcquire*`, `T3_Acquire*` |
| `try_to_wake_up()` | `kernel/sched/core.c` (`ttwu_state_match` `4207-4230`) | Acquires `p->pi_lock`, then `rq->lock`, optionally `hrtimer_cpu_base->lock` (bandwidth timer `hrtimer_start()`) | `T1_WakeAcquirePi`, `T1_WakeAcquireRq`, `T1_WakeAcquireHrtimer` |
| `rq->__lock` per CPU | `kernel/sched/sched.h` | One lock per CPU: `rq0`..`rq3`, `RqOf(t)` is the CPU thread `t` runs on. The wakee T2 is woken on its own CPU (`rq2`), the abstraction of `select_task_rq()`. | `RqLocks`, `RqOf` |
| `hrtick_start()`, `start_dl_timer()` | `kernel/sched/core.c`, `kernel/sched/deadline.c` | Call `hrtimer_start()` with the CPU's `rq->__lock` held, so a BPF program on `tp_btf/hrtimer_start` runs under that rq lock and `hrtimer_cpu_base->lock` (P3.2) | `OuterHoldsRq = TRUE`: `T1_EnterRq`, `T1_EnterOuterUnderRq`, `T1_ReleaseRq` |
| `__schedule()` -> `trace_sched_switch()` | `kernel/sched/core.c:7434` | Fires with the CPU's `rq->__lock` held, before `context_switch()` unlocks it. `perf record --off-cpu` creates its task storage there (`tools/perf/util/bpf_skel/off_cpu.bpf.c:271-272`) | `OuterLock = "rq1"` (Cfg10) |

### 1.2 `can_spin_trylock()` Guard (`mm/internal.h`)

| Kernel function | `v7.4-rc5` location | Branch condition | Model mapping |
|---|---|---|---|
| `can_spin_trylock()` | `mm/internal.h:1669-1694` | `v7.4-rc5`: rejects `in_nmi() \|\| in_hardirq()` only (allows task/softirq even under raw spinlocks) | `GuardMode = "v74rc5_hardirq_nmi"` (`GuardAllows` is `TRUE`; T1 runs in task context) |
| Option (c) candidate guard | (proposed) | Rejects `in_nmi() \|\| in_hardirq()` AND scheduler locks `{p->pi_lock, rq->lock}` | `GuardMode = "option_c_pi_rq"` (refuses if `OuterLock` is a `pi_lock` or rq lock, or `OuterHoldsRq`) |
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
| `__rt_mutex_slowtrylock()` / `rt_mutex_slowtrylock()` | `kernel/locking/rtmutex.c:1370-1411` | None -> if `rt_mutex_owner(lock) != NULL`, returns `0` without `wait_lock` (`:1397`); else takes `wait_lock` (`irqsave`), calls `try_to_take_rt_mutex(lock, current, NULL)` + `fixup_rt_mutex_waiters(lock, true)`, drops `wait_lock`. | `T1_TrylockFailOwned`, `T1_TrylockSlowEnter`, `T1_TrylockSlowTakeNoWaiters`, `T1_TrylockSlowStealAcquirePi`, `T1_TrylockSlowStealRelPi`, `T1_TrylockSlowStealDropWait`, `T1_TrylockSlowFail` |
| `task_blocks_on_rt_mutex()` | `kernel/locking/rtmutex.c:1212-1304` | `wait_lock` held -> acquires `task->pi_lock` (`:1242-1255`) to enqueue waiter, then if `owner != NULL`, acquires `owner->pi_lock` (`:1276-1290`) and boosts `owner` through `rt_mutex_adjust_prio()` (`:1281`), which takes the owner's rq lock (row below). | `T2_SlowLockAcquireWait`, `T2_SlowLockAcquireTaskPi`, `T2_SlowLockRelTaskPi`, `T2_SlowLockAcquireOwnerPi`, `T2_SlowLockBoostAcquireRq`, `T2_SlowLockBoostRelRq`, `T2_SlowLockBoostRelOwnerPi`, `T2_SlowLockRelWait` |
| `rt_mutex_adjust_prio()` -> `rt_mutex_setprio()` | `kernel/locking/rtmutex.c:535-548`, `kernel/sched/core.c:7804-7821` | `wait_lock` and `p->pi_lock` held. Returns early if `p->pi_top_task` and the priority stay the same and `p` is not SCHED_DEADLINE (`:7818`), otherwise takes `__task_rq_lock(p)` (`:7821`). A steal in `try_to_take_rt_mutex()` only enqueues the top waiter on the new owner and does not set `pi_top_task`. | `SetprioTakesRq(p, newTop)`, `piTop`; boost `T2_SlowLockBoost*Rq`, deboost `T0_UnlockDeboost*Rq`, `T1_UnlockDeboost*Rq` |
| `mark_wakeup_next_waiter()` | `kernel/locking/rtmutex.c:1323-1368` | `wait_lock` held -> acquires `current->pi_lock` (`:1331-1367`), deboosts `current` (`rt_mutex_adjust_prio()`, `:1343`), sets `lock->owner = RT_MUTEX_HAS_WAITERS` (`rtOwner = NONE, hasWaitersBit = TRUE`, `:1353`), calls `preempt_disable()`, queues top waiter to `wqh`, releases `current->pi_lock`. | `T1_UnlockMarkAcquirePi`, `T1_UnlockDeboostAcquireRq`, `T1_UnlockDeboostRelRq`, `T1_UnlockMarkRelPi`, `T1_UnlockDropWait`, and the same for `T0` |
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
- What `rt_mutex_setprio()` does under the rq lock besides taking it: the dequeue and enqueue, a class change, and any `hrtimer_start()` from there. The model takes and releases the rq lock around the priority change only.
- Until 2026-12-05 the model also left out that rq lock (P3.2.1). With it, the P3.2 hang is `Cfg8_V74rc5_RqHrtimerPiBoost` and Option (c) refuses it (`Cfg9_OptionC_RqHrtimerRefused`). Cfg1-Cfg7 keep their results.

---

## 2. `range_tree` Interval Allocator (`kernel/bpf/arena-range-tree/cbmc/range_tree_harness.c` & the kernel's `kernel/bpf/range_tree.c`)

| Kernel function | `v7.4-rc5` location | Preconditions / notes | Harness correspondence |
|---|---|---|---|
| `rn_size()` | `kernel/bpf/range_tree.c:49-52` | `rn_last - rn_start + 1`; overflows `u32` if `rn_start == 0 && rn_last == UINT32_MAX` | Verified in `cbmc/range_tree_harness.c` of `kernel/bpf/arena-range-tree/` (`P2.3`) |
| `__find_range()` / `range_tree_find()` | `kernel/bpf/range_tree.c:55-82` | Best-fit over `range_size_root` (smallest interval with `size >= len`), returns `s64` (`rn_start` or `-ENOENT`) | Exact best-fit oracle + `-DTEST_BROKEN_FIND` negative control (`P2.1`–`P2.2`) |
| `range_tree_clear()` | `kernel/bpf/range_tree.c:136-183` | Splits only when `rn_start < start && rn_last > last`; pre-allocates `new_rn` before mutating tree (`3941710a504a`). When `start == range_tree_find(rt, len)`, `rn_start == start`, so 0 allocations. | Verified in the abstract harness and in the partitioned CBMC matrix that imports unmodified `range_tree.c` over semantic tree shims (`P2.4`–`P2.5`) |
| `range_tree_set()` | `kernel/bpf/range_tree.c:199-254` | **Unguarded `u32` wraparound at `:212-213`:** `range_it_iter_first(rt, start - 1, start - 1)` and `last + 1`. Safe in `arena.c` only because `arena.c:302-304` enforces `max_entries * PAGE_SIZE <= SZ_4G` (`max_entries <= 2^20 < UINT32_MAX`). Pre-allocates `new_rn` before `range_tree_clear()` (`b51b058999e0`). | Explicitly tested via `-DTEST_U32_WRAPAROUND` (CBMC and KLEE), the unmodified-`range_tree.c` semantic-tree CBMC matrix (`P2.5`), and KLEE 3.1 on unmodified `range_tree.c` + tagged-pointer `lib/rbtree.c` (`klee/results-20261206/`) |

The P2.5 verification combines two bounded symbolic proofs plus concrete differential testing against unmodified `v7.4-rc5` sources:
1. **CBMC 6.10.0 (`cbmc/run_kernel_cbmc_matrix.py`, semantic tree shims):** partitions the 5-slot obligation across all 32 initial bitmaps and 1,152 valid one-step arguments (809,050 properties, 346 unwinding assertions, 0 failures) with nondeterministic `-ENOMEM`. Direct CBMC (and ESBMC 8.8.0) verification of unmodified `lib/rbtree.c` passes 199 single-interval cases (`mask=0..4`, 235,356 properties) before exhausting 64+ GiB RSS on the first two-interval tree (`mask=5`) because pointer analysis loses constant-offset field sensitivity across `__rb_parent_color`'s integer-cast bitmasking (`((unsigned long)p | color) & ~3`).
2. **KLEE 3.1 (`klee/kernel_range_tree_klee.c`, `klee/results-20261206/` — zero tree shim):** compiles unmodified `v7.4-rc5` `kernel/bpf/range_tree.c`, unmodified tagged-pointer `lib/rbtree.c`, and the unmodified kernel `rbtree*.h` / `interval_tree_generic.h` headers directly to LLVM bitcode. KLEE resolves aligned concrete pointer tagging natively, verifying all 32 five-slot bitmaps unpartitioned (1,054 completed paths, 0 partially completed paths, 4/4 negative controls caught) and all 256 eight-slot bitmaps partitioned across 24 workers (up to 5-node RB-trees, 18,559 completed paths, 0 partially completed paths, 61.0M LLVM instructions, 0 errors), including full RB-tree structural invariants (root black, no red-red, equal black-height, `rb_parent()`, `__rn_subtree_last`, `rb_leftmost`), best-fit oracle, and `-ENOMEM` rollback.
3. **Clang ASan/UBSan differential harness (`differential/`):** exhaustively checks 38,912 concrete `UNIVERSE=8` cases on unmodified `range_tree.c` + `lib/rbtree.c` with 0 leaks.

---

## 3. Scheduler Push Stoppers & CPU Hotplug Migration (`kernel/sched/hotplug-push/tla/SchedHotplugPush.tla`)

Base `v7.4-rc5` plus `peterz/queue.git sched/urgent` at `22bdf9cf90ec`. Line numbers are `v7.4-rc5`.

| Kernel function | Location | Locks held / concurrency semantics | Model action(s) |
|---|---|---|---|
| `__migrate_disable()` / `__migrate_enable()` | `include/linux/sched.h:2444-2497` | Fast paths change `p->migration_disabled` with no lock when `p->cpus_ptr == &p->cpus_mask`. Otherwise `___migrate_enable()` takes `p->pi_lock`. | `Task_MigrateDisable`, `Task_MigrateEnable` |
| `is_cpu_allowed()` | `kernel/sched/core.c:2567-2598` | `task_allowed_on_cpu()`, then **`if (is_migration_disabled(p)) return cpu_online(cpu)` (`:2574-2575`)**, skipping `cpu_active()` and `cpu_dying()`. | `IsCpuAllowed(cpu)` |
| `select_fallback_rq()` | `kernel/sched/core.c:3626` | Returns the first allowed CPU of the node mask, then `p->cpus_ptr`. In `22bdf9cf90ec` it is a wrapper that takes `__task_rq_lock(p)` around `__select_fallback_rq()`. | `Stopper_SelectFallbackPreRqLock` (under `rq->lock` in `Cfg3`) |
| `__balance_push_cpu_stop()` | `kernel/sched/core.c:8450-8475` | `p->pi_lock`, `select_fallback_rq()`, then `rq_lock()`. `rc5`: `__migrate_task()` rechecks; `22bdf9cf90ec`: direct `move_queued_task()`. `rq->cpu` is `!cpu_active`, and `cpus_write_lock` serializes hotplug. | `PushKind = "balance"` (`Cfg5`) |
| `_cpu_down()` / `_cpu_up()` -> `cpus_write_lock()` -> `percpu_down_write()` -> `rcu_sync_enter()` | `kernel/cpu.c:1415, 1622`, `kernel/locking/percpu-rwsem.c:235`, `kernel/rcu/sync.c:105-142` | `synchronize_rcu()` if `cpu_hotplug_lock`'s rcu_sync is idle; no wait in `GP_EXIT`/`GP_REPLAY`. Only CPU hotplug takes the write lock. | `Hp_WriteLockStart`, `Hp_WriteLockGpEnd`, `PrevHotplugRecent` (`Cfg7` = FALSE) |
| `rcu_sync_exit()` -> `call_rcu_hurry()` -> `rcu_sync_func()`; Tree RCU starts one grace period at a time | `kernel/rcu/sync.c`, `kernel/rcu/tree.c` | G1 (the preceding writer's grace period) keeps rcu_sync in `GP_EXIT`; `sched_cpu_deactivate()`'s `synchronize_rcu()` gets the next grace period G2 | `hpStage` suffix `_g1`, `G1_End`, `Hp_GpStart`, `G1WaitsPasses` (`Cfg8` = TRUE) |
| `sched_non_preferred_cpu_push_stop()` | `kernel/sched/core.c:11351-11395` | `p->pi_lock`, `select_fallback_rq()` *before* `rq_lock(rq)`, then `task_rq/queued/!migration_disabled` check. `rc5`: `__migrate_task()` rechecks `is_cpu_allowed()` (`Cfg4`). `22bdf9cf90ec`: direct `move_queued_task()` (`Cfg2`, `Cfg6`). | `PushKind = "npc"` (`Cfg1`-`Cfg4`, `Cfg6`-`Cfg8`), `Stopper_*` |
| `sched_balance_rq()` | `kernel/sched/fair.c:13770` | `env->cpus = span & cpu_preferred_mask`, computed once per pass. A pass that began while A was preferred can still pull from A. Rq locks only, never `p->pi_lock`. | `LoadBalance_PullAtoD`, `LoadBalance_PullDtoB` |
| `sched_balance_domains()` | `kernel/sched/fair.c:14256-14316` | Whole pass under `rcu_read_lock()`. Softirq, non-preemptible on `!PREEMPT_RT`. Blocks `synchronize_rcu()` if it began before the grace period. | `rcuMustWaitB`, `rcuMustWaitD` |
| active balance queueing | `kernel/sched/fair.c:13940-13985` | Not queued if `busiest->curr` is dequeued (`:13972`). The stop work cannot run before a non-preemptible pass on the target returns. | `albBtoAQueued`, `bLoadBalanceActive` |
| `__active_load_balance_cpu_stop()` | `kernel/sched/fair.c:14087-14160` | Checks `cpu_active()` of both CPUs only. Detaches under the busiest rq lock, attaches under the target rq lock, never `p->pi_lock`. | `ActiveLB_StopperMoveBtoA`, `ActiveLB_StopperCompleteNoMove` |
| `sched_cpu_deactivate()` | `kernel/sched/core.c:8749-8790` | `!preferred`, `!active`, `balance_push_set()`, `synchronize_rcu()`, then `sched_set_rq_offline()`. `cpu_online()` stays true. | `Hp_Deactivate`, `Hp_FinishSyncRcuAndOfflineRq` |
| `balance_push()` | `kernel/sched/core.c:8486` | A task that runs on the outgoing CPU is handed to `__balance_push_cpu_stop()` there, which needs `p->pi_lock`. Ineffective once `multi_cpu_stop` runs on that CPU. | `BalancePush_EvictFromHotplugCpu` |
| `sched_cpu_wait_empty()`, `takedown_cpu()`, `sched_cpu_dying()` | `kernel/sched/core.c:8841`, `kernel/cpu.c:1302-1316`, `kernel/sched/core.c:8884-8900` | `stop_machine()` queues `multi_cpu_stop` on every online CPU behind already queued stop work. `sched_cpu_dying()` warns "Dying CPU not properly vacated!". | `Hp_WaitEmpty`, `Hp_QueueStopMachine`, `Hp_TakeCpuDownAndDyingCheck` |
| `cpu_stopper_thread()` | `kernel/stop_machine.c:485-515` | Callbacks run one at a time with preemption disabled. | `Stopper_*` atomicity, stop work ordering |
| steal governor | `drivers/virt/steal_governor.c` | Changes `cpu_preferred_mask` under `cpus_read_lock()`, every `interval_ms` (default 1000, minimum 100). | `Governor_TogglePreferredB` (over-approximated: not blocked during hotplug) |

---

## 4. Local Trylock Context Protocol (`kernel/locking/raw-local-trylock/tla/RawLocalTrylock.tla`)

| Kernel/proposed operation | `v7.4-rc5` location | Model correspondence and boundary |
|---|---|---|
| `!RT` acquired byte | `include/linux/local_lock_internal.h:145-177, 182-217` | `Task_TryAcquire`, `Irq_TryAcquire`, `Nmi_TryAcquire`, and `*_UnlockFlag` abstract the explicit acquired flag and balanced context restore (`FlagOps = "atomic"`, the proposed cmpxchg protocol). |
| `__local_trylock()`, `__local_trylock_irqsave()`: `READ_ONCE(acquired)`, then `WRITE_ONCE(acquired, 1)` | `include/linux/local_lock_internal.h:145-160, 162-177` | `FlagRead(c)`, `FlagWrite(c)` with `FlagOps = "read_then_write"`. With `TaskVariant = "preempt"`, `Task_IrqSave` and `Task_IrqRestore` are `preempt_disable()` and `preempt_enable()` and leave interrupts on. |
| `__local_lock_release()`: `WRITE_ONCE(acquired, 0)` | `include/linux/local_lock_internal.h:182-196` | `*_UnlockFlag`; with `SectionOutsideFlag`, `FlagClear(c)` and then `LeaveSection(c)`. |
| `local_trylock_acquire()`, `local_lock_release()` without `CONFIG_DEBUG_LOCK_ALLOC` | `include/linux/local_lock_internal.h:72-74` | Empty, so no compiler barrier lies between the flag stores and the section. `SectionOutsideFlag = TRUE` is the negative control for an access the compiler places outside them. |
| SLUB sheaf and memcg stock callers | `mm/slub.c` (`s->cpu_sheaves->lock`: 10 `local_trylock()`, 5 `local_lock()`), `mm/memcontrol.c` (`memcg_stock.lock`, `obj_stock.lock`: 3 `local_trylock()`, 2 `local_lock()`) | None uses the irqsave form: `TaskVariant = "preempt"`. |
| PREEMPT_RT context rejection | `include/linux/local_lock_internal.h:290-310` | Existing code returns false in hardirq/NMI at `:294-295`; the model instead studies a **proposed** raw acquired-flag protocol that admits those contexts. This is not a correspondence claim about current RT code. |
| RT `spin_trylock()` | `include/linux/local_lock_internal.h:297-300` | `NoRtMutexTouched` describes the proposed raw primitive only. Current task/softirq RT code can touch the RT-mutex implementation. |

The model covers one CPU's nesting and flag/IRQ bookkeeping. It does not model the emitted instruction order, only the case of an access outside the flag stores. The emitted order is checked separately across 20 builds of `mm/slub.c` and `mm/memcontrol.c` (12 non-LTO x86-64/arm64 builds plus 4 x86-64 Clang 18 Thin/Full LTO and 4 KASAN/KCSAN builds) in `kernel/locking/raw-local-trylock/codegen/`. It omits every operation inside the protected SLUB/memcg critical sections; those obligations are catalogued in `kernel/locking/raw-local-trylock/AUDIT.md` (with obligation 6 discharged by `e1/results-20261206/`).

---

## 5. Bounded SLUB Ownership Protocol (`kernel/mm/slub-nolock/tla/SlubNolock.tla`)

| Kernel operation | `v7.4-rc5` location | Model action(s) / abstraction |
|---|---|---|
| Per-CPU sheaf trylock | `mm/slub.c:4881`, `:6140`, `:6244`, `:6424` | `SheafTryAcquire`; `UseTrylock = FALSE` is a same-CPU NMI mutual-exclusion negative control, not historical kernel code. |
| Object pop/push | `alloc_from_pcs():4892-4909`; `free_to_pcs():6152-6154` | `AllocFromSheaf`, `FreeToSheaf` transfer one abstract object token and release the sheaf lock. |
| Barn replacement | `barn_replace_empty_sheaf():3261-3288`; `barn_replace_full_sheaf():3294-3326` | `AllocBarnAcquire` -> `AllocBarnMove` -> `AllocBarnRelease` splits the nested barn operation so other CPUs and NMIs can interleave. |
| No-lock fallback/defer | SLUB no-lock callers return/fallback when trylocks fail; deferred RCU sheaves use `llist_add()` + `irq_work_queue()` at `mm/slub.c:6333-6339` | `FreeDeferContended`, followed by `DrainBarn*`, is an ownership abstraction; it is not a line-by-line model of the RCU-sheaf callback. |

Omitted behavior is listed in the module header: spare/RCU sheaves, capacity, hooks, partial lists, memcg, hotplug, weak memory, and post-allocation use. `TokenConservation` and `SheafMutualExclusion` therefore apply only to the bounded abstract pools.

---

## 6. `irq_work` Deferred-Free Ordering (`kernel/mm/deferred-free/tla/DeferredFree.tla`)

| Kernel operation | `v7.4-rc5` location | Model action(s) / abstraction |
|---|---|---|
| Producer enqueues and claims work | `mm/slub.c:6597-6618`; `kernel/irq_work.c:57-69, 116-127` | `ProdEnqueue` abstracts SLUB's `llist_add()`; `ProdQueueWork` abstracts `irq_work_claim()`/queueing and permits independent producers to interleave. |
| Clear before callback | `irq_work_single():201-222` clears `IRQ_WORK_PENDING` at `:206-218` before `work->func(work)` at `:221` | `ConsBeginSafe` clears `irqPending`; `ConsDelAllSafe` is the callback's abstract list snapshot. |
| SLUB list snapshot | `deferred_percpu_work_fn()` at `mm/slub.c:6549-6595`, with `llist_del_all()` at `:6561`, `:6584`, and `:6592` | `ConsDelAllSafe`/`ConsDelAllBroken` atomically move one abstract pending list to `draining`. The negative control's late clear is intentionally not kernel behavior. |
| Reclaim | `deferred_percpu_work_fn():6562-6594` | `ConsReclaimOne` is an ownership-only abstraction of the three callback loops; it does not model `__slab_free()`, `kvfree_call_rcu()`, or `call_rcu()` internals. |

`OwnershipPartition` is a bounded safety invariant. Eventual reclamation is deliberately unclaimed because the model has no weak fairness, CPU-hotplug, worker-liveness, or memory-order semantics.

---

## 7. No-Lock Page-Free Escape Paths (`P3.4`)

This section records the source-level basis and review state of
`[PATCH v2] mm/page_alloc: fix shuffling and reporting for no-lock frees`
(`<20261022062523.97082-1-kmehltretter@gmail.com>`). It is a correspondence
and merge-status audit, not a running-kernel proof.

### 7.1 `v7.4-rc5` execution paths

| Step | `v7.4-rc5` location | Context / consequence |
|---|---|---|
| In-tree BPF caller | `kernel/bpf/arena.c:523-530` | `arena_vm_fault()` may fail `raw_res_spin_lock_irqsave(&arena->spinlock, flags)` and free its preallocated page through `free_pages_nolock()`. Other rollback frees occur at `:602` and `:625`; the API itself also permits IRQ/NMI callers. |
| No-lock flag propagation | `mm/page_alloc.c:5645-5652` | `free_pages_nolock()` calls `___free_pages(..., FPI_NOLOCK)`. For PCP-eligible pages, `__free_frozen_pages()` uses try/defer handling at `:2958-3003`; a successful path to the zone free still propagates `FPI_NOLOCK`. |
| Unconditional shuffle escape | `mm/page_alloc.c:1011-1018` | After buddy merging, `__free_one_page()` calls `shuffle_pick_tail()` for shuffle orders without testing `FPI_NOLOCK`. |
| RT-mutex-backed randomness | `mm/shuffle.c:162-180`; `drivers/char/random.c:488-542` | Exhausting the static 64-bit shuffle cache calls `get_random_u64()`. Once the CRNG is ready, the generated batched-entropy function takes `batched_entropy_u64.lock` with `local_lock_irqsave()` (`random.c:520`). On `PREEMPT_RT`, this is not valid beneath an unrelated raw spinlock. |
| Unconditional reporting escape | `mm/page_alloc.c:1020-1022`; `mm/page_reporting.h:24-45` | A qualifying free calls `__page_reporting_notify()` unless only `FPI_SKIP_REPORT_NOTIFY` is set; `FPI_NOLOCK` is not considered. |
| Workqueue transition | `mm/page_reporting.c:64-110` | Notification can reach `queue_delayed_work(system_freezable_wq, ...)` at `:67`, which is not an NMI-safe operation. |

The same relevant code and line numbers are present at the requested upstream
comparison point `94fa741f6811adb21ed611c31ba5d1fe24435eca`.

### 7.2 v2 change and preserved behavior

The v2 patch keeps ordinary frees on the existing cached
`get_random_u64()` path, but passes `allow_spin = false` for `FPI_NOLOCK` and
uses a boot-seeded per-CPU `prandom_u32_state()` there. It also excludes
`FPI_NOLOCK` from page-reporting notification. Thus ordinary shuffling and
reporting remain enabled, while no-lock frees avoid these two operations.
The patch's reported QEMU checks exercised forced refill under a raw spinlock;
they did not inject an NMI, prove every caller context, or establish a general
progress bound.

### 7.3 Review and merge status (checked 2026-12-03)

- The archived v2 thread has one observed direct review reply:
  `Acked-by: Zi Yan <ziy@nvidia.com>`
  (`<DMBFY2ZGL367.LVBHVXCR4GPO@nvidia.com>`). The reply suggested sharing a
  helper with the similar slab initialization pattern, but otherwise said the
  change looked good.
- The patch was **not observed merged** in either current official tip checked:
  mainline `d06ce6f1eb5eeffd4ebcfde345dc34a98131d106` (2026-12-02) or
  `slab/for-next` `d59573a33dcc187bf1db9fa2a254c501ffb227e5`
  (2026-12-02). Both still call `shuffle_pick_tail()` without an `allow_spin`
  argument and call `page_reporting_notify_free()` without an `FPI_NOLOCK`
  guard. This is a point-in-time reachability check, not a statement about
  maintainer intent or future merge state.

---

## 8. Second-Generation Models (`P5`–`P10`, `v7.4-rc5` `fe6ff8d5d67`)

### 8.1 Execution-Context Calculus (`proofs/lean/ContextCalculus/`, `kernel/locking/execution-context/`)

| Kernel primitive / context predicate | `v7.4-rc5` location | Formalization |
|---|---|---|
| `in_nmi()`, `in_hardirq()`, `in_serving_softirq()`, `preempt_count()` | `include/linux/preempt.h` | `ExecLevel` (`Task`, `SoftIrq`, `HardIrq`, `NMI`), `ContextState.preemptCount` |
| `raw_spin_lock()` / `raw_spin_unlock()` | `include/linux/spinlock.h` | `KernelOp.rawSpinLock` / `rawSpinUnlock`, `rawLockDepth`, `heldLocks` |
| `spin_trylock()` / `rt_spin_trylock()` (`!RT` vs `PREEMPT_RT`) | `include/linux/spinlock_rt.c:112-125`, `mm/internal.h:1669-1694` | Relational `KernelConfig` (`NonRT` vs `PreemptRT`), `rtLockOp_diverges_on_raw_held` |
| `local_trylock()` / `raw_local_trylock()` | `include/linux/local_lock_internal.h:145-310` | `KernelOp.localTrylock` vs `KernelOp.rawLocalTrylock` (Option (e)) |
| `migrate_disable()` / `is_migration_disabled()` | `include/linux/sched.h:2444-2497`, `kernel/sched/core.c:2574-2575` | `KernelOp.readMigrationDisabled` (requires `rqLock` held) |

### 8.2 Modular Allocator, Memcg, PI, Wakeup & RCU Models (`P6.1b`–`P6.8`)

| Model | `v7.4-rc5` (or `slab/for-7.5` `94fa741f681`) location | Anchored behavior & negative controls |
|---|---|---|
| `SlubNolockRefined.tla` (`kernel/mm/slub-nolock/refinement/tla/`) | `mm/slub.c:3261-3326` (`barn_replace_*`), `:4881-4909` (`alloc_from_pcs`), `:6140-6154` (`free_to_pcs`), `:6333-6339` (`kfree_rcu_sheaf`) | Main + spare + RCU sheaves, `SHEAF_CAP`, hotplug drain, invocation/response linearization history (`Cfg_SlubRefinedBrokenOverflow`, `Cfg_SlubRefinedBrokenLinearization`). Unbounded $N$-CPU / $M$-object conservation proved in `proofs/lean/ParameterizedAllocator.lean`. |
| `DeferredFree.tla` liveness (`kernel/mm/deferred-free/tla/`) | `mm/slub.c:6549-6618`, `kernel/irq_work.c:57-222` | Adds `WorkerAlive`, `CpuHotplugOffline`, weak fairness (`SpecFair`), and temporal `EventualReclaim` (`<>` reclaimed) plus `Cfg_DeferredFreeLivenessBrokenNoWorker` (TLC exit 13). |
| `PerCpuPages.tla` (`kernel/mm/page-allocator/tla/`) | `mm/page_alloc.c:2958-3003` (`__free_frozen_pages` `FPI_NOLOCK` try/defer), `:5645-5652` (`free_pages_nolock`), `:1011-1022` | PCP ownership conservation, `FPI_NOLOCK` try/defer avoiding `zone->lock`, CPU drain & cross-CPU migration (`Cfg_PerCpuPagesBrokenDoubleFree`, `Cfg_PerCpuPagesBrokenZoneEscape`). |
| `MemcgAccounting.tla` + `memcg_accounting_cbmc.c` (`kernel/mm/memcg/`) | `mm/memcontrol.c` (`__memcg_slab_post_alloc_hook`, `memcg_alloc_abort_single`, `obj_cgroup_release`), benchmarked against `slab/for-7.5/kmalloc_nolock` `94fa741f681` | Exact charge conservation $C_{\mathrm{recorded}} = C_{\mathrm{live}} + C_{\mathrm{reserved}} + C_{\mathrm{pending}}$ and deferred `obj_cgroup_release` in nolock context; pre-`94fa741f681` abort-leak and sync-release mutants caught by both TLC and CBMC. |
| `PriorityInheritance.tla` (`kernel/locking/rtmutex/pi/tla/`) | `kernel/locking/rtmutex.c:710-1080` (`rt_mutex_adjust_prio_chain`) | Multi-lock transitive PI chain walk ($T_{\mathrm{hi}} \to L_2 \to T_{\mathrm{mid}} \to L_1 \to T_{\mathrm{lo}}$) and priority deboost upon release (`Cfg_PiChainBrokenNoTransitiveBoost`). |
| `SchedulerWakeup.tla` (`kernel/locking/rtmutex/wakeup/tla/`) | `kernel/locking/rtmutex.c:1856-1914` (`TASK_RTLOCK_WAIT` / `saved_state`); `kernel/sched/rt.c:1344-1362` (`enqueue_task_rt` `ENQUEUE_RESTORE` on throttled `rt_rq`) and `kernel/sched/rt.c:1694` (`pick_task_rt()` `BUG()`) | Models both `TASK_RTLOCK_WAIT` saved-state wakeup preservation and the real `v7.4-rc5` `pick_task_rt()` `BUG()` reproduced in P3.7 (`Cfg_SchedWakeup_V74rc5_RtGroupBug`, `Cfg_SchedWakeup_BrokenSavedState`). |
| `RcuObjectLifetime.tla` & `CpuHotplug.tla` (`kernel/rcu/`) | `kernel/rcu/tree.c` (`call_rcu`/`synchronize_rcu`), `kernel/cpu.c` (`cpus_read_lock`/`_cpu_down`) | Grace-period UAF prevention (`Cfg_RcuObjectLifetimeBrokenNoGracePeriod`) and per-CPU teardown synchronization (`Cfg_CpuHotplugBrokenNoReadLock`). |

### 8.3 Source-Extracted Lock Graph, Lockdep Soundness & Kernel RV Monitor (`P8`–`P10`)

| Artifact | `v7.4-rc5` location | Correspondence notes |
|---|---|---|
| `tools/lockclosure/extract_lockgraph.py` & `extracted_v74rc5_graph.json` | 17 `v7.4-rc5` kernel files (`kernel/sched/{core,fair,rt,deadline,psi,swait,completion}.c`, `kernel/time/{hrtimer,timer,posix-cpu-timers}.c`, `kernel/locking/{rtmutex,spinlock_rt}.c`, `kernel/workqueue.c`, `kernel/rcu/tree.c`, `kernel/bpf/{arena,local_storage}.c`, `mm/slub.c`) | Automated C extractor recognizing `raw_spin_lock*`, `guard(raw_spinlock)`, `scoped_guard`, `CLASS`, and `rq_lock*`; reproduces all 17 P3.7 `/proc/lockdep` closure classes (including `&mm->mm_cid.lock` via `guard(raw_spinlock)(&mc->lock)` at `kernel/sched/core.c:10908`) and all 8 recorded P3.2–P3.7 lockdep chains while cleanly excluding `&arena->spinlock`. |
| `LockdepSemantics.tla` + `proofs/lean/LockdepSoundness.lean` | `kernel/locking/lockdep.c` (`check_prev_add`, `check_noncircular`) | Proves lock-class over-approximation (`instance_cycle_implies_class_cycle`) and exhibits class-level false positives (`P3.2b` style) vs true per-instance deadlocks. |
| `nolock_context` RV monitor (`kernel/locking/rt-spin-trylock/rv/`) | `tools/verification/rvgen`, `kernel/trace/rv/monitors/nolock_context/`, `mm/slub.c` (`can_spin_trylock()`), `include/linux/nolock_mark.h` | `rvgen`-generated per-CPU deterministic automaton verified equivalent to `ContextCalculus` in `proofs/lean/RvMonitorEquiv.lean`, compiled into `v7.4-rc5` `PREEMPT_RT` + `CONFIG_RV=y` and boot-tested in QEMU KVM (`results-20261207/`). |
