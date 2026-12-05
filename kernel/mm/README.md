# Memory management

Models of mm/slub.c and of the deferred frees the no-lock paths use.

| Model | What it models | Status |
|---|---|---|
| [`slub-nolock/`](slub-nolock/) | who owns each object between the per-CPU sheaves, the barn and the deferred list, with NMIs on two CPUs | mainline at v7.4-rc5, abstracted |
| [`deferred-free/`](deferred-free/) | llist_add() and irq_work_queue() producers against an irq_work callback that clears PENDING first | mainline at v7.4-rc5 |
