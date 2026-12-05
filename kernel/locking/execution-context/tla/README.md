# TLA+ model of execution contexts

| Property | Says |
|---|---|
| `NoRtLockUnderRawLock` | no rt_mutex operation while a raw spinlock is held |
| `Safety` | `NoRtLockUnderRawLock`, nothing sleeps in atomic context, holding a raw lock implies a non-preemptible RCU read-side section, and a task that holds no lock has interrupts on and every nesting depth at zero |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a violation.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg_ExecutionContextBrokenRtUnderRaw`](Cfg_ExecutionContextBrokenRtUnderRaw.cfg) | `AllowRtUnderRaw = TRUE` | violation of `NoRtLockUnderRawLock` ([trace](traces/Cfg_ExecutionContextBrokenRtUnderRaw.txt)) | 13 |
| [`Cfg_ExecutionContextSafe`](Cfg_ExecutionContextSafe.cfg) | `AllowRtUnderRaw = FALSE` | pass | 120 |

## Not modelled

Other CPUs, lock contention, and the code that runs in each context: the
model has the rules, not a call graph.
