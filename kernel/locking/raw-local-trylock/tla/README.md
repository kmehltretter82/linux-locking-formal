# TLA+ model of a raw per-CPU trylock

One CPU with the contexts Task, HardIRQ and NMI. HardIRQ interrupts Task
when interrupts are on, NMI interrupts Task or HardIRQ at any time.

| Property | Says |
|---|---|
| `MutualExclusion` | at most one context is inside the critical section |
| `Safety` | `MutualExclusion`, no rt_mutex is touched, the flag is set while a context is inside, and the task has interrupts on again once it is idle |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a violation.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg_BrokenNoAcquiredFlag`](Cfg_BrokenNoAcquiredFlag.cfg) | `UseAcquiredFlag = FALSE` | violation of `MutualExclusion` ([trace](traces/Cfg_BrokenNoAcquiredFlag.txt)) | 18 |
| [`Cfg_RawLocalSafe`](Cfg_RawLocalSafe.cfg) | `UseAcquiredFlag = TRUE` | pass | 33 |

## Not modelled

The operations inside the critical sections (see [`../AUDIT.md`](../AUDIT.md)),
other CPUs, and memory ordering (see [`../litmus/`](../litmus/)).
