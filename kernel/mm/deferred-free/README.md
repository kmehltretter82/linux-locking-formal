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
| TLA+ (TLC) | [`tla/`](tla/README.md) | `DeferredFree`, 2 configurations |

## Findings

| Finding | Shown by |
|---|---|
| Clearing PENDING before the callback: every item is freed at most once, none is lost, and none is left on the list without work queued for it | `Cfg_DeferredFreeSafe` |
| Clearing it after llist_del_all(): a producer sees the old PENDING bit in between and its item stays on the list with no work queued | `Cfg_DeferredFreeBrokenWake` |

## Not modelled

That the work eventually runs: there is no fairness, no CPU hotplug and
no memory ordering in the model, so it shows safety, not reclamation.
