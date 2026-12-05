# Scheduler

Models of kernel/sched/core.c and kernel/sched/fair.c.

| Model | What it models | Status |
|---|---|---|
| [`hotplug-push/`](hotplug-push/) | the push stoppers __balance_push_cpu_stop() and sched_non_preferred_cpu_push_stop() against CPU hot-unplug, lockless migrate_disable() and load balancing, and where to call __select_fallback_rq() | queued in tip sched/urgent; fix proposed |
