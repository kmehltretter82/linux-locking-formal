# Per-CPU Pages (`mm/page_alloc.c`) — P6.3 & P6.8

Bounded TLA+ protocol and API-linearization model of Linux `v7.4-rc5` (`fe6ff8d5d67`) per-CPU pagesets (`struct per_cpu_pages`), `alloc_pages_nolock()` / `free_pages_nolock()` (`FPI_NOLOCK`), and bulk draining to `zone->lock`.

## Assume–Guarantee Contract ($M_{\text{pcp}} \models A_{\text{pcp}} \Rightarrow G_{\text{pcp}}$)

- **Assumptions ($A_{\text{pcp}}$):**
  1. `pcp_trylock_prepare()` enforces per-CPU single-owner mutual exclusion on `pcp[c]` across Task/IRQ contexts.
  2. Callers only invoke `free_pages_nolock()` on live pages they uniquely own.
  3. Safe Task-context refill/drain paths hold `zone->lock` without violating lock hierarchy.
- **Guarantees ($G_{\text{pcp}}$):**
  1. `PageOwnershipConservation`: Every page token is in exactly one pool (`pcp[c]`, `zoneBuddy`, `deferQ`, or `livePages`); zero page loss or double-free.
  2. `NoZoneLockInNolock`: `FPI_NOLOCK` / `alloc_pages_nolock` never touches `zone->lock` on contention or overflow, deferring cleanly to `deferQ`.
  3. `Linearizable`: Every `alloc_pages_nolock` / `free_pages_nolock` transition linearizes atomically against the abstract live-page set.
- **Progress class:** *Try-and-return* on the `nolock` fast path; *fairness-dependent* background reclamation for `deferQ` (not globally lock-free or wait-free).
- **Refinement gap to C (`mm/page_alloc.c`):** Omits high-order compound splitting/merging, MIGRATE_TYPE lists, NUMA zone watermarks, and weak-memory ordering (handled separately in P7). Fixed $N=2$ CPUs / $M=3$ pages in TLC; parameterized $N$-CPU / $M$-object conservation is discharged in [ParameterizedAllocator.lean](../../../proofs/lean/ParameterizedAllocator.lean).

## Configurations (`tla/`)

- `Cfg_PerCpuPagesSafe.cfg` (`pass`) — full `Safety` (`PageOwnershipConservation /\ NoZoneLockInNolock /\ Linearizable`)
- `Cfg_PerCpuPagesBrokenDoubleFree.cfg` (`violation PageOwnershipConservation`) — skips live-set removal on free
- `Cfg_PerCpuPagesBrokenZoneEscape.cfg` (`violation NoZoneLockInNolock`) — `FPI_NOLOCK` escapes to `zone->lock`
