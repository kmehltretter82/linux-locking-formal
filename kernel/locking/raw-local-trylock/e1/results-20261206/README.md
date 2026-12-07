# E1 Results: Per-CPU Fast-Path Availability Under Marked `kmalloc_nolock()` (2026-12-06)

Discharges [`AUDIT.md`](../../AUDIT.md) obligation 6 and tests the experimental hypothesis that Option (e)'s per-CPU fast path (main SLUB sheaf + per-CPU memcg stocks) could serve "~99%" of `kmalloc_nolock()` calls from raw-lock contexts on `PREEMPT_RT`.

## 1. Setup

- **Kernel:** Linux `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`) `PREEMPT_RT` production build (`v74rc5e1-prod`) carrying the P3.8 unsafe-lock mark (`make_mark_patch.py --all-classes`, refusing `kmalloc_nolock()`/`kfree_nolock()` while a lock of the P3.2.2 set is held) plus the measurement-only counting patch [`../make_count_patch.py`](../make_count_patch.py) (diffs recorded in [`e1-tree-mm.diff`](e1-tree-mm.diff) and [`e1-tree.diff`](e1-tree.diff)).
- **Environment:** Nested x86-64 KVM guests (`-smp 4`, 4 vCPUs) running on GCP Spot VM `p37-20261206` (`n2-standard-16`, Ubuntu 24.04).
- **Workloads:** All 4 P3.2/P3.5 workloads (`hrtimer`, `perf-offcpu`, `sched-switch`, `sched-waking`), 3 boots per workload (**12 boots total**, 60 s each, 0 hangs, 0 circular lockdep warnings).
- **Raw aggregation:** [`e1-table.txt`](e1-table.txt), per-boot logs under `hrtimer/`, `perf-offcpu/`, `sched-switch/`, `sched-waking/`.

## 2. Measurements (3 Boots Per Workload, Summed Over All 4 CPUs)

| Workload | Boots (pass/total) | Marked `kmalloc_nolock()` calls | Main sheaf non-empty | Memcg obj stock covers charge | Page stock only | Neither stock | Marked `kfree_nolock()` calls |
|---|---:|---:|---:|---:|---:|---:|---:|
| `hrtimer` (`tp_btf/hrtimer_start` + P3.2 churn) | 3/3 | 10,627,438 | 10,627,310 (**100.0%**) | 10,382,003 (97.7%) | 244,055 (2.3%) | 1,380 (0.0%) | 0 |
| `sched-switch` (`tp_btf/sched_switch` + P3.2 churn) | 3/3 | 14,952,853 | 14,951,999 (**100.0%**) | 14,605,465 (97.7%) | 345,264 (2.3%) | 2,124 (0.0%) | 0 |
| `perf-offcpu` (`perf record --off-cpu -a` + fork/churn) | 3/3 | 9,356,998 | 9,132,547 (**97.6%**) | 8,245,497 (88.1%) | 1,106,653 (11.8%) | 4,848 (0.1%) | 0 |
| `sched-waking` (`tp_btf/sched_waking` + P3.2 churn) | 3/3 | 15,093,276 | 12,845,593 (**85.1%**) | 14,745,457 (97.7%) | 345,366 (2.3%) | 2,453 (0.0%) | 0 |
| **Total (12 boots)** | **12/12** | **50,030,565** | **47,557,449 (95.1%)** | **47,978,422 (95.9%)** | **2,041,338 (4.1%)** | **10,805 (0.02%)** | **0** |

In `sched-waking`, 22 unmarked `kmalloc_nolock()` calls were also observed (18/22 = 81.8% main sheaf non-empty, 22/22 = 100.0% obj stock).

## 3. Epistemic Caveat: Upper-Bound Refusal-Mode Measurement

Per [`docs/PLAN.md`](../../../../../docs/PLAN.md) §0 rule 6, these numbers measure **ambient fast-path availability under heavy P3.2 SLUB churn**, **not** live steady-state Option (e) hit rates:

1. **No consumption by refused calls:** Because the P3.8 mark refuses marked `kmalloc_nolock()` calls immediately after peeking, the refused calls do not pop objects from the main sheaf or drain per-CPU memcg stocks. Under a live Option (e) implementation that actually serves allocations from the main sheaf, repeated bursts on the same CPU would deplete the main sheaf (`PCS_BATCH_MAX = 32` objects) faster than observed here.
2. **Retry amplification in `perf-offcpu`:** Because `bpf_task_storage_get(BPF_LOCAL_STORAGE_GET_F_CREATE)` fails when refused, `perf record --off-cpu` retries on every subsequent switch of the same task (yielding 9.36 M calls across 3 boots instead of ~170 new tasks/s).
3. **Zero marked `kfree_nolock()` calls:** Because marked allocations were refused, no task-storage entries were created and later freed in marked context (`marked free = 0`). Main-sheaf room on `kfree_nolock()` is therefore not measured by this campaign.
4. **Unlocked peek:** The counter inspects per-CPU sheaf and stock fields under `preempt_disable()` without taking the `PREEMPT_RT` local lock; a preempted holder can leave a single sample transient, though not materially across 50 M samples.

## 4. Verdict on Option (e) and E2

These measurements **drop the blanket "~99%" hypothesis** and **do not favor pursuing E2 ahead of the detection mark**:

1. **Even the upper bound drops to 85.1% on `sched-waking`** (14.9% main-sheaf empty under SLUB churn) and **97.6% on `perf-offcpu`**, while **`perf-offcpu` needs both `obj_stock` (88.1%) and `memcg_stock` (11.8%)** — meaning a fast path limited to `obj_stock` alone would miss 11.9% of `perf-offcpu` charges, and covering both stocks requires auditing and detaching `memcg_stock.lock` (`consume_stock()`/`css_put()`, `drain_stock()`, `refill_stock()`) as well as `obj_stock.lock` (`AUDIT.md` §3).
2. **Option (e) does not remove the need for the P3.6/P3.7 detection mark.** On every miss (at least 0.01%–14.9% of calls, plus any depleted burst once calls actually consume objects), the slow path (`n->list_lock`, `zone->lock`, barn contention, memcg charge) still enters `rt_mutex` and requires the mark to refuse safely. Meanwhile, P3.6 showed that the detection mark's runtime cost is below bare-VM measurement noise (-0.06% to +0.46% vs 0.55%–9.65% boot-to-boot spread).
3. **E2 scope stays deferred:** Implementing Option (e) requires all five remaining `AUDIT.md` obligations (context admission per site, try-and-return on barn contention, KASAN/RCU/irq-work/memcg/css/objcg audit/detachment, ownership & accounting conservation proofs, and RT lockdep/KASAN/KCSAN/NMI/hotplug stress) purely to recover partial best-effort `perf --off-cpu` / `perf kwork` success in marked contexts. Unless upstream BPF maintainers explicitly prioritize partial best-effort `perf` task-storage creation under `rq->lock` on `PREEMPT_RT` over moving those tools off allocating in `sched_switch`, **E2 is deferred (not pursued)**.
