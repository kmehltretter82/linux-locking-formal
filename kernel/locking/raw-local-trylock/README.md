# A raw per-CPU trylock across task, hardirq and NMI

Status: proposed. raw_local_trylock_t came up in the discussion of the
first kmalloc_nolock() RFC (Vlastimil Babka, Harry Yoo, September 2026)
and is not code in any tree. The model is of that protocol, not of the
PREEMPT_RT local_trylock_t of v7.4-rc5.

On PREEMPT_RT, local_trylock_t is a spinlock_t, so SLUB's sheaves and
memcg's stocks reach an rt_mutex from kmalloc_nolock() (see
[`rt-spin-trylock/`](../rt-spin-trylock/)). The alternative ("Option
(e)") keeps a per-CPU `acquired` flag as on !PREEMPT_RT: task and hardirq
context disable interrupts and then set the flag with a cmpxchg, NMI only
uses the cmpxchg, and a failed trylock returns at once. The model is one
CPU on which hardirq interrupts the task and NMI interrupts either, even
with interrupts disabled. `UseAcquiredFlag = FALSE` relies on
local_irq_save() alone.

Tree: v7.4-rc5 (fe6ff8d5d675) for the !PREEMPT_RT local_lock code the
protocol copies.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `RawLocalTrylock`, 2 configurations |
| LKMM litmus | [`litmus/`](litmus/) | the acquire/release ordering of the flag against a same-CPU NMI; not run yet, herd7 is not installed where everything else ran (P4.4 in [`docs/PLAN.md`](../../../docs/PLAN.md)) |

[`AUDIT.md`](AUDIT.md) goes through every critical section of
s->cpu_sheaves->lock, barn->lock, memcg_stock.lock and obj_stock.lock in
v7.4-rc5. The model covers the flag and the interrupt bookkeeping only,
the audit lists what the critical sections themselves would have to
guarantee.

## Findings

| Finding | Shown by |
|---|---|
| With the flag, at most one context is inside the critical section, nothing touches an rt_mutex, and the task has interrupts on again once it is idle | `Cfg_RawLocalSafe` |
| Without it, an NMI enters the section the interrupted task is in | `Cfg_BrokenNoAcquiredFlag` |
