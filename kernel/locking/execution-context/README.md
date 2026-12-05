# Execution contexts on PREEMPT_RT

Status: proposed. The passing configuration lets kmalloc_nolock() use
the raw per-CPU trylock of [`raw-local-trylock/`](../raw-local-trylock/),
the failing one is v7.4-rc5, where it reaches an rt_mutex under a raw
spinlock.

A state machine of the context one CPU runs in: task, softirq, hardirq
or NMI, interrupts off or on, the preemption, migrate-disable and RCU
nesting depths, the raw spinlocks held (in rank order) and whether a
sleeping spinlock_t is held. Every operation has the precondition the
kernel enforces or relies on: raw_spin_lock_irqsave(), spin_lock() as an
rt_mutex, preempt_disable(), rcu_read_lock(), kmalloc(GFP_KERNEL), which
needs a context that may sleep, and kmalloc_nolock(), which may run
anywhere. `AllowRtUnderRaw = TRUE` is v7.4-rc5's rt_spin_trylock() under
a raw lock.

Tree: v7.4-rc5 (fe6ff8d5d675).

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `ExecutionContext`, 2 configurations |

## Findings

| Finding | Shown by |
|---|---|
| With kmalloc_nolock() on a raw per-CPU trylock nothing sleeps in atomic context and no rt_mutex is taken under a raw lock | `Cfg_ExecutionContextSafe` |
| With v7.4-rc5's trylock an rt_mutex is taken under a raw lock | `Cfg_ExecutionContextBrokenRtUnderRaw` |
