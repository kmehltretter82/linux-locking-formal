# Timed-Automata Latency-Budget Models (`P9.1`)

Models worst-case critical-section durations for raw-spinlock hold times, allocation critical sections, bounded IRQ/NMI interference, 2-hop PI chains, and `llist`/`irq_work` deferred freeing under explicit interference assumptions:

- `C_ALLOC_FAST = 2` µs (per-CPU sheaf fast path)
- `C_RAW_HOLD = 3` µs (O(1) raw spinlock / barn hold)
- `C_IRQ_INTERF = 5` µs (at most 1 bounded hardirq/NMI interference per critical section)
- `C_DEFER_ENQ = 1` µs (`llist_add` + `irq_work_queue`)
- `C_PI_HOP = 4` µs × 2 hops (`<= 8` µs)

## Artifacts & Toolchain Note

Because official UPPAAL `verifyta` distribution is behind a web registration gate, we provide BOTH:
1. Standard UPPAAL XML/CTL models ([nolock_latency_budget.xml](nolock_latency_budget.xml), [nolock_latency_safe.q](nolock_latency_safe.q), [nolock_latency_tight_fail.q](nolock_latency_tight_fail.q)), cross-checked by our Z3 real-valued timed-automata verifier ([verify_timed_automata.py](verify_timed_automata.py)).
2. Semantically identical open-source **TChecker** (MIT license) DBM zone-graph models ([nolock_latency_safe.tck](nolock_latency_safe.tck), [nolock_latency_tight_fail.tck](nolock_latency_tight_fail.tck)), verified directly via `tck-reach -a covreach` with archived logs and SHA-256 manifests under [results-20261207/](results-20261207/).

## Results

| Model / Budget | Z3 Timed SMT | TChecker `tck-reach -a covreach` | Outcome |
| --- | --- | --- | --- |
| Safe budget `B = 10` µs (CS + raw + 1 IRQ), defer `<= 3` µs, 2-hop PI `<= 8` µs | `UNSAT` to exceed | `REACHABLE false` (54 symbolic zone states, 127 transitions, 0.41 ms) | **PASS** |
| Tight negative control `B = 8` µs | `SAT` (`x = 10 > 8`) | `REACHABLE true` (`Idle -> CriticalSection -> RawLockHold -> IrqPreempted -> Violated`, zone `8<x<=10`) | **EXPECTED VIOLATION** |

*Epistemic boundary (`docs/PLAN.md` §0 rule 3):* These timed-automata bounds are conditional mathematical proofs under the stated per-phase constants `C_*` and `irq_count <= 1`; empirical host measurements are reported separately in `../rtla/` (`P9.2`).
