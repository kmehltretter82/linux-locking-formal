# Design Space & Maintainer Review Timeline (`PREEMPT_RT` + No-Lock Allocators)

This document summarizes the verified public kernel history and mailing list feedback that bound all research in this repository.

## 1. Upstream Commit Timeline (`v6.15` -> `v7.5`)

| Commit | Date | Author | Summary & Relevance |
|---|---|---|---|
| `8c57b687e833` | 2025 | Alexei Starovoitov | Introduced `free_pages_nolock()` (initially `FPI_TRYLOCK`, later `FPI_NOLOCK`). |
| `af92793e52c3` | 2025 | Alexei Starovoitov | Introduced `kmalloc_nolock()` and `kfree_nolock()`. |
| `99a3e3a1cfc9` | 2026-01-13 | Swaraj Gaikwad | Added `!preemptible()` check in `kmalloc_nolock()` on `PREEMPT_RT` because old SLUB cpu-slab path called sleeping `local_lock_irqsave()`. |
| `073d5f156292` | 2026-01-23 (`v7.0-rc1`) | Vlastimil Babka (`Acked-by: Alexei`) | Removed cpu-slab usage from `kmalloc_nolock()` and intentionally relaxed RT context check back to `in_nmi() \|\| in_hardirq()`. |
| `2a8bb29ec9b2` | 2026-07-29 | Harry Yoo | Enabled `kfree_rcu_sheaf()` on `PREEMPT_RT` assuming `local_trylock()` is safe outside NMI/hardirq. |
| `5541d8975841` | 2026-08-31 | Vlastimil Babka (`Reviewed-by: Sebastian, Harry`) | Partially reverted `2a8bb29ec9b2` after syzbot hit `set_cpus_allowed_force()` (`task_struct::pi_lock`) -> `kvfree_call_rcu()` -> `kfree_rcu_sheaf()` -> `local_trylock()` (`rt_mutex->wait_lock`). |
| `3941710a504a`, `b51b058999e0` | 2026-09-23 | Yuan Chen (`Signed-off-by: Alexei`) | Fixed `range_tree_clear()` and `range_tree_set()` tree corruption on `kmalloc_nolock()` `-ENOMEM`. |
| `94fa741f681` (`slab/for-7.5/kmalloc_nolock`) | 2026-11-19 | Harry Yoo (7 patches, merged by Vlastimil) | Deferred `obj_cgroup_release()` to `irq_work`, fixed `memcg_alloc_abort_single()` deadlock, handled `SLAB_FREE_NOLOCK` + `init_on_free` in `slab_free_hook()`, serialized `deferred_work_barrier()`. |

## 2. Public Maintainer Discussions (Sep–Dec 2026)

- **Sep 19 & Sep 25, 2026 (RFC v1 — `!preemptible()` in `can_spin_trylock()`):**
  - Alexei Starovoitov (`DLJHZEZMLW0F.27OPPS218CX9Q@gmail.com`, `DLO3RV3IQUOV.21BNLF4QS9T4W@gmail.com`): Rejected `!preemptible()` (breaks BPF arena and ordinary `raw_spinlock_t` callers); rejected restoring `bpf_mem_alloc` in local storage alone (`bpf_arena_alloc_pages()`, `bpf_stream_vprintk()`, `bpf_task_work_schedule_*()` also call `kmalloc_nolock()`); preferred MM detecting scheduler-lock contexts (`pi_lock`, `rq->lock`) and returning `NULL`.
  - Vlastimil Babka (`c2f8eb01-7a10-4ccb-92f1-eece29c06cd4@kernel.org`): Questioned how to implement scheduler-lock detection cleanly and proposed `raw_local_trylock_t`.
  - Harry Yoo (`arZVV6Vq-ZJuCyun@thinkstation`): Supported `raw_local_trylock_t` (`+1`).
  - Sebastian Andrzej Siewior (`20260925143157._HIZ9lrl@linutronix.de`): Suggested consolidating existing `local_lock` variants first.
- **Oct 5–20, 2026 (RFC v2 — `RT_MUTEX_OWNER_ATOMIC`):**
  - Harry Yoo (`asZ8jmWNoGk5tYce@thinkpad`): Objected to skipping discussion and submitting intrusive locking/mm code without RT locking buy-in.
  - Oct 9 (`asi6Kj3TcCd6HAM5@gmail.com`): Tracking `{pi_lock, wait_lock, rq}` exposed lockdep cycle `hrtimer_bases.lock -> wait_lock -> pi_lock -> rq->__lock -> hrtimer_bases.lock`.
  - Sebastian Andrzej Siewior (`20261020152708.3atPlnSl@linutronix.de`): Rejected hardirq-atomic waiters/owners in `rtmutex` and questioned why a no-lock allocator still hits `rtmutex`-backed locks.
- **Nov 24–26, 2026 (Emil Tsalapatis `bpf: Add call for selecting kmalloc or kmalloc_nolock at call time`):**
  - Harry Yoo (`awWRZ9xCzWLnj_R6@thinkstation`, `awbvek-HS3OJYJGF@thinkstation`): Noted lock-tracking adds global overhead and `pi_lock` + `spin_trylock`/`local_trylock` remains unsolved.
  - Peter Zijlstra (`20261125140902.GE2668804`, `20261125160409.GF2668804`, `20261126094403.GA49833`): Objected sharply to `!RT` vs `RT` locking divergence and suggested explicit classes of tracepoints/contexts where allocation is permitted.
  - David Hildenbrand (`aecebb39-47c9-4b0f-a076-ac0ddc7724d9@kernel.org`): Described `kmalloc_nolock()` as too complicated and shaky; on Nov 29–Dec 1 fixed/handed off a `mems_allowed_seq` seqlock deadlock in `kmalloc_nolock()` (Gregory Price volunteered to blanket-ignore `mempolicy` when spinning is disallowed).
- **Dec 2, 2026 (RFC v3 — arena prealloc + `!preemptible()`):**
  - `bot+bpf-ci` (`512e79b4496e5fce49ead171f27601bf869950e7ae54704276e47ff50a2963e2@mail.kernel.org`) & Alexei (`DN9YC72FH4X6.2K5BIJGDYC6HB@gmail.com`, `pw-bot: cr`): Rejected Patch 1 (new `!RT` failures under `memory.max` when `uaddr == 0`) and Patch 2 (returning to already-rejected `!preemptible()`). Series withdrawn (`aw-1ou1al3d9BiSG@gmail.com`).
