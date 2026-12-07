# Deferred frees through llist and irq_work

Status: mainline at v7.4-rc5, as modelled.

Producers put an item on a lockless list with llist_add() and then call
irq_work_queue(), which only queues the work if IRQ_WORK_PENDING was
clear. The callback takes the whole list with llist_del_all() and frees
what it got. irq_work_single() clears PENDING before it calls the
callback, so a producer that comes after the clear queues a new run.
Each of two items has its own producer, so two producers can interleave
between llist_add() and irq_work_queue(). `ClearBeforeCallback = FALSE`
clears PENDING after llist_del_all() instead.

Tree: v7.4-rc5 (fe6ff8d5d675), kernel/irq_work.c and SLUB's
deferred_percpu_work_fn().
[`docs/SOURCE-CORRESPONDENCE.md`](../../../docs/SOURCE-CORRESPONDENCE.md)
section 6 has the mapping.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `DeferredFree` (P6.2a + P6.2b), 4 configurations (2 safety + 2 temporal liveness) |

## Assume–Guarantee Contract ($M_{\text{deferred}} \models A_{\text{deferred}} \Rightarrow G_{\text{deferred}}$)

- **Assumptions ($A_{\text{deferred}}$):** `llist_add()` is atomic; `irq_work_single()` clears `IRQ_WORK_PENDING` before invoking the callback (`ClearBeforeCallback = TRUE`); CPU hotplug teardown flushes queued work; consumer worker is weakly fairly scheduled (`WorkerAlive = TRUE` for liveness).
- **Guarantees ($G_{\text{deferred}}$):** `OwnershipPartition` (at-most-once reclamation, zero loss), `NoStrandedWake` (safety), and `EventualReclaim` (`<>(reclaimed = Items)` under `SpecFair`).
- **Progress class:** *Fairness-dependent* liveness for reclamation (NOT globally wait-free or lock-free).

## Findings

| Finding | Shown by |
|---|---|
| Clearing PENDING before the callback: every item is freed at most once, none is lost, and none is left on the list without work queued for it | `Cfg_DeferredFreeSafe` |
| Clearing it after llist_del_all(): a producer sees the old PENDING bit in between and its item stays on the list with no work queued | `Cfg_DeferredFreeBrokenWake` |
| Under weak fairness (`SpecFair`) and live worker (`WorkerAlive = TRUE`), every item is eventually reclaimed (`<>(reclaimed = Items)`) | `Cfg_DeferredFreeLivenessSafe` |
| Dropping worker liveness (`WorkerAlive = FALSE`) violates `EventualReclaim` (TLC exit 13) | `Cfg_DeferredFreeLivenessBrokenNoWorker` |

## Not modelled

Weak-memory visibility of `llist_add()` vs `irq_work_claim()` (verified separately in P7 `litmus/` and `dat3m/`).
