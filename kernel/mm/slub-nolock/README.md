# Object ownership in SLUB's no-lock sheaf path

Status: mainline at v7.4-rc5, abstracted. The model follows who owns
each object between the per-CPU sheaves, the barn and the deferred list,
not mm/slub.c line by line.

Two CPUs, each with a task that an NMI can interrupt, one per-CPU sheaf
behind a trylock, a shared barn behind its own lock, and three object
tokens. Allocation and free go through the sheaf, a full or empty sheaf
is exchanged with the barn in three steps so that other CPUs and NMIs
interleave while both locks are held, and a free that fails the trylock
goes to the deferred list. `UseTrylock = FALSE` lets an NMI into the
section the interrupted task holds.

Tree: v7.4-rc5 (fe6ff8d5d675).
[`docs/SOURCE-CORRESPONDENCE.md`](../../../docs/SOURCE-CORRESPONDENCE.md)
section 5 maps the actions to mm/slub.c.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `SlubNolock` (P6.1a), 2 configurations |
| TLA+ (TLC) | [`refinement/tla/`](refinement/tla/SlubNolockRefined.tla) | `SlubNolockRefined` (P6.1b + P6.8): spare/RCU sheaves, capacity bounds, hotplug drain, linearization, 3 configurations |
| Lean 4 | [`ParameterizedAllocator.lean`](../../../proofs/lean/ParameterizedAllocator.lean) | Parameterized $N$-CPU / $M$-object conservation, mutex, and linearization (P6.8) |

## Assume–Guarantee Contract ($M_{\text{slub}} \models A_{\text{slub}} \Rightarrow G_{\text{slub}}$)

- **Assumptions ($A_{\text{slub}}$):** Per-CPU `raw_local_trylock_t` (Option e) enforces single-context mutual exclusion across Task/NMI; `barn->lock` is O(1) raw; RCU grace period (`P6.7`) completes before freeing retired RCU sheaves; CPU hotplug (`P6.7`) drains offline CPUs' main and spare sheaves.
- **Guarantees ($G_{\text{slub}}$):** `TokenConservation`, `SheafMutualExclusion`, `SheafCapacityBound`, `HotplugDrained`, and `Linearizable` (every alloc/free linearizes atomically against `liveObjs`).
- **Progress class:** *Try-and-return* on the per-CPU fast path; *fairness-dependent* background drain for `deferredQ` and `rcuSheaf`.

## Findings

| Finding | Shown by |
|---|---|
| Every object is in exactly one place, and one context at a time is inside a sheaf | `Cfg_SlubNolockSafe` |
| Without the trylock an NMI enters the sheaf section of the task it interrupted | `Cfg_SlubBrokenReentry` |
| Spare/RCU sheaves + capacity + hotplug drain + linearization hold jointly | `Cfg_SlubRefinedSafe` |
| Unbounded free overflows `SheafCap` | `Cfg_SlubRefinedBrokenOverflow` |
| Returning an already-live object breaks API linearization | `Cfg_SlubRefinedBrokenLinearization` |

## Not modelled

KASAN hooks, partial slab lists, memcg accounting (modelled separately in `kernel/mm/memcg/`), weak memory (modelled in P7), and object contents after allocation. Note: E2 remains deferred based on E1 + P3.6, so `SlubNolockRefined` serves as a standalone formal model and benchmark rather than an upstream kernel patch.
