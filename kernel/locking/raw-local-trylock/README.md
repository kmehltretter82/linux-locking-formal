# A raw per-CPU trylock across task, hardirq and NMI

Status: proposed. raw_local_trylock_t came up in the discussion of the
first kmalloc_nolock() RFC (Vlastimil Babka, Harry Yoo, September 2026)
and is not code in any tree. The model is of that protocol, not of the
PREEMPT_RT local_trylock_t of v7.4-rc5.

On PREEMPT_RT, local_trylock_t is a spinlock_t, so SLUB's sheaves and
memcg's stocks reach an rt_mutex from kmalloc_nolock() (see
[`rt-spin-trylock/`](../rt-spin-trylock/)). The alternative ("Option
(e)") keeps a per-CPU `acquired` flag as !PREEMPT_RT does, and a failed
trylock returns at once. As proposed and first modelled, task and hardirq
disable interrupts and set the flag with a cmpxchg, and NMI uses only the
cmpxchg. The !PREEMPT_RT code of v7.4-rc5 is different: local_trylock()
disables only preemption, and the flag is read with `READ_ONCE()` and set
with `WRITE_ONCE()` in two steps. The model has a switch for each
difference. It is one CPU on which hardirq interrupts the task and NMI
interrupts either, even with interrupts disabled. `UseAcquiredFlag =
FALSE` relies on local_irq_save() alone.

Tree: v7.4-rc5 (fe6ff8d5d675) for the !PREEMPT_RT local_lock code.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `RawLocalTrylock`, 6 configurations |
| Generated code | [`codegen/`](codegen/README.md) | every flag store in `mm/slub.o` and `mm/memcontrol.o` of v7.4-rc5 for 12 builds (x86-64 and arm64, GCC 13/14, Clang 18 to 20), checked for section accesses outside the flag stores |
| LKMM litmus | [`litmus/`](litmus/) | acquire/release ordering of a flag taken with a cmpxchg. Each process of a litmus test is a CPU of its own, so these tests are about a flag shared between two CPUs. LKMM has no interrupts and cannot express a same-CPU hardirq or NMI. Not run yet: P7 in [`docs/PLAN.md`](../../../docs/PLAN.md), formerly P4.4. |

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
| The v7.4-rc5 protocol excludes a same-CPU hardirq and NMI too, although read and write are two steps: whoever interrupts between them has released the lock before the task writes 1 | `Cfg_V74rc5_LocalTrylock`, and the probe `Cfg_V74rc5_Probe_HardIrqBetweenReadAndWrite` that this interleaving is reached |
| With local_trylock(), interrupts stay on inside the section, so the flag is all that keeps a same-CPU hardirq out. It does so only while every access of the section lies between the two flag stores. In a build without CONFIG_DEBUG_LOCK_ALLOC no compiler barrier keeps them there, so this rests on the order the compiler emits. With an access outside, a hardirq enters, and with interrupts off an NMI still does | `Cfg_V74rc5_SectionOutsideFlag_HardIrq`, `Cfg_V74rc5_SectionOutsideFlag_Nmi` |
| None of the 12 builds of [`codegen/`](codegen/README.md) has a section access outside the flag stores. Some put a stack local of the task there, which a hardirq does not see. This is evidence about these builds, not a guarantee: C still allows the move, and LTO and sanitizer builds were not checked | `codegen/results-20261205/`, with negative controls |
