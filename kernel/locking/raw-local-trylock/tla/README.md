# TLA+ model of a raw per-CPU trylock

One CPU with the contexts Task, HardIRQ and NMI. HardIRQ interrupts Task
when interrupts are on, NMI interrupts Task or HardIRQ at any time. An
interrupting context runs to its end before the one it interrupted goes on.

| Property | Says |
|---|---|
| `MutualExclusion` | at most one context is inside the critical section |
| `Safety` | `MutualExclusion`, no rt_mutex is touched, the flag is set while a context is inside, and the task has interrupts on again once it is idle |
| `ProbeNoNestedAcquire` | a probe, expected to fail: no other context is inside while the task has read `acquired == 0` and not yet written 1 |

## Switches

| Constant | Values |
|---|---|
| `UseAcquiredFlag` | `TRUE`; `FALSE` relies on local_irq_save() alone (negative control) |
| `TaskVariant` | `"irqsave"`: the task uses local_trylock_irqsave(); `"preempt"`: local_trylock(), which leaves interrupts on. Every SLUB sheaf and memcg stock site in v7.4-rc5 uses local_trylock() or local_lock(). |
| `FlagOps` | `"atomic"`: test and set in one step, as with a cmpxchg; `"read_then_write"`: `READ_ONCE(acquired)`, then `WRITE_ONCE(acquired, 1)` in a step of its own, as the !PREEMPT_RT local_trylock_t of v7.4-rc5 does (`include/linux/local_lock_internal.h:145-196`) |
| `SectionOutsideFlag` | `TRUE`: an access of the critical section lies before `WRITE_ONCE(acquired, 1)` or after `WRITE_ONCE(acquired, 0)` (negative control, see below) |
| `EnableNMI` | `FALSE` leaves NMIs out, so that a trace has to use a hardirq |

`SectionOutsideFlag` is what a compiler may make of v7.4-rc5. Without
CONFIG_DEBUG_LOCK_ALLOC, local_trylock_acquire() and local_lock_release()
are empty, and preempt_disable(), preempt_enable(), local_irq_save() and
local_irq_restore() lie outside the two flag stores. So nothing between a
flag store and the section is a compiler barrier, and C lets a compiler
move a plain access across a volatile one. The model does not say that a
compiler does this, only what follows if one does.

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a
violation. The first two configurations are the protocol proposed as
Option (e), the others v7.4-rc5.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg_BrokenNoAcquiredFlag`](Cfg_BrokenNoAcquiredFlag.cfg) | `UseAcquiredFlag = FALSE`, irqsave, atomic | violation of `MutualExclusion` ([trace](traces/Cfg_BrokenNoAcquiredFlag.txt)) | 18 |
| [`Cfg_RawLocalSafe`](Cfg_RawLocalSafe.cfg) | irqsave, atomic | pass | 33 |
| [`Cfg_V74rc5_LocalTrylock`](Cfg_V74rc5_LocalTrylock.cfg) | preempt, read_then_write | pass | 124 |
| [`Cfg_V74rc5_Probe_HardIrqBetweenReadAndWrite`](Cfg_V74rc5_Probe_HardIrqBetweenReadAndWrite.cfg) | as above, no NMI | violation of `ProbeNoNestedAcquire` ([trace](traces/Cfg_V74rc5_Probe_HardIrqBetweenReadAndWrite.txt)): a hardirq takes the lock between the task's read and write | 17 |
| [`Cfg_V74rc5_SectionOutsideFlag_HardIrq`](Cfg_V74rc5_SectionOutsideFlag_HardIrq.cfg) | preempt, read_then_write, `SectionOutsideFlag`, no NMI | violation of `MutualExclusion` ([trace](traces/Cfg_V74rc5_SectionOutsideFlag_HardIrq.txt)): the task has read 0 and done a section access, a hardirq reads 0 and enters too | 13 |
| [`Cfg_V74rc5_SectionOutsideFlag_Nmi`](Cfg_V74rc5_SectionOutsideFlag_Nmi.cfg) | irqsave, read_then_write, `SectionOutsideFlag` | violation of `MutualExclusion` ([trace](traces/Cfg_V74rc5_SectionOutsideFlag_Nmi.txt)): with interrupts off an NMI still enters, here in a hardirq | 18 |

The read and the write being two steps is safe: whoever interrupts between
them takes and releases the lock before the task writes 1, and the probe
shows that this interleaving is reached. What the exclusion does depend on
is the order of the section's accesses against the flag stores.

## Not modelled

The operations inside the critical sections (see [`../AUDIT.md`](../AUDIT.md)),
other CPUs, and memory ordering between CPUs (see [`../litmus/`](../litmus/)).
Whether a compiler moves an access across the flag stores in a real build
is a question about the generated code, not about the model. For 12
builds of v7.4-rc5 it is checked in [`../codegen/`](../codegen/README.md).
