# Historical Linux Kernel Bug & Mutation Benchmark Corpus (`P10.3`)

Reproducible pre-fix (caught) / post-fix (clean) benchmark suite scoring detection recall, false-positive rate, and runtime across TLC, Apalache 0.63, CBMC 6.10, KLEE 3.1, `herd7`, `GenMC`, `Dat3M`, real ARM64 `klitmus7`, Lean 4, KUnit, and kernel RV monitors.

Run via `python3 benchmarks/run_benchmarks.py` (registered in `scripts/check_all.sh`). Output scorecard archived at [results-20261207/benchmark_scorecard.json](results-20261207/benchmark_scorecard.json).

## Curated Benchmark Matrix (`9/9` pre-fix caught, `9/9` post-fix clean)

| ID | Kernel Commit / Source | Bug Class | Pre-Fix Caught By | Post-Fix Clean In |
| --- | --- | --- | --- | --- |
| **B01** | `3941710a504a` | `range_tree_clear()` missing node split / `-ENOMEM` rollback | TLC (`BpfArenaLifecycle`), KLEE 3.1 (`neg_broken_rollback`), KUnit | TLC, KLEE (`U=5`/`U=8`), KUnit |
| **B02** | `b51b058999e0` | `range_tree_find()` best-fit search corruption | CBMC (`-DTEST_BROKEN_FIND`), KLEE 3.1 (`neg_broken_find`), KUnit | CBMC, KLEE, KUnit |
| **B03** | `5541d897584` | `kmalloc_nolock`/`kfree_rcu_sheaf` `rt_mutex` lock under `pi_lock`/`rq->lock` on `PREEMPT_RT` | TLC (`Cfg1`/`Cfg10`), Apalache 0.63, Z3 lockclosure, QEMU RV (`nolock_context`) | TLC (`Cfg4`/`Cfg9`), Apalache unbounded inductive proof, QEMU P3.6 marked |
| **B04** | `94fa741f681` | `memcg_alloc_abort_single` charge leak & sync `obj_cgroup_release` in nolock | TLC (`MemcgAccounting`), CBMC (`memcg_accounting_cbmc.c`) | TLC, CBMC (`189` properties, `0` failures) |
| **B05** | `FPI_NOLOCK` / `mems_allowed_seq` | Nolock page allocator escaping to `zone->lock` | TLC (`PerCpuPages` `Cfg_PerCpuPagesBrokenZoneEscape`) | TLC (`Cfg_PerCpuPagesSafe`), Lean 4 (`ParameterizedAllocator`) |
| **B06** | v3 Patch 1 `!RT` regression | Spare-node prealloc exhaustion (`spare < 0`) in `range_tree_clear()` | CBMC (`-DTEST_V3_PREALLOC_BUG`), KLEE 3.1 (`neg_v3_prealloc`) | CBMC, KLEE, `arena_memcg` selftest |
| **B07** | `sched_non_preferred_cpu_push_stop()` | Lockless `migrate_disable` ABA stranding task on dying CPU | TLC (`Cfg2`/`Cfg6`/`Cfg17`), Lean 4 (`FieldStabilization`), RV (`sched_push_rqlock`), QEMU (`5/5` hangs) | TLC (`Cfg3`/`Cfg18`), Lean 4, QEMU (`3/3` clean) |
| **B08** | `v7.4-rc5` `kernel/sched/rt.c:1694` | `pick_task_rt()` `BUG()` via `DEQUEUE_SAVE`/`ENQUEUE_RESTORE` on throttled child `rt_rq` (P3.7) | TLC (`SchedulerWakeup` `Cfg_SchedWakeup_V74rc5_RtGroupBug`), QEMU P3.7 (`4/6` `rtg` boots) | TLC (`Cfg_SchedWakeupSafe`) |
| **B09** | P7 Weak-memory mutants | Missing acquire/release/Dekker barriers on `raw_local_trylock`, `deferred_free`, `rtmutex_owner` | `herd7` LKMM, `GenMC` (RC11/IMM), `Dat3M` (ARM8/RISCV/POWER), ARM64 Neoverse-N1 `klitmus7` (836k–6.79M hardware witnesses) | All 4 tools + ARM64 hardware (`0/10M` each) |
