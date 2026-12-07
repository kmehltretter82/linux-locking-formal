# TLA+ model of rt_spin_trylock() under raw spinlocks

Tree: v7.4-rc5 (fe6ff8d5d675). The module header lists what changed
from the first prototype, [`docs/SOURCE-CORRESPONDENCE.md`](../../../../docs/SOURCE-CORRESPONDENCE.md)
section 1 has the file:line mapping.

## Files

| File | What it is |
|---|---|
| `RtSpinTrylockDeadlock.tla` | the model |
| `Cfg<N>_<what>.cfg` | TLC configurations, the first line says what to expect |
| `check.sh`, `check-all.sh` | run one or all configurations with TLC, logs land in `logs/` |
| `apalache.sh`, `apalache_inductive.sh` | run Apalache 0.63 bounded checking and unbounded inductive invariant proofs (`apalache/RtSpinTrylockIndInv.tla`) |
| `RESULTS.txt`, `apalache/RESULTS.txt`, `apalache/INDUCTIVE_RESULTS.txt` | TLC and Apalache 0.63 summaries across all 11 configurations |
| `traces/`, `apalache/traces/` | TLC and Apalache counterexamples for every configuration that expects one |

## Switches

| Constant | Meaning |
|---|---|
| `OuterLock` | the raw lock T1 holds when it calls kmalloc_nolock(): `pi_T2` (sched_waking), `rq1`, its own CPU's rq lock (sched_switch), `hrtimer_lock`, `arena_lock` |
| `OuterHoldsRq` | T1 also holds its own CPU's rq lock outside `OuterLock`, as on tp_btf/hrtimer_start from hrtick_start() or start_dl_timer() |
| `GuardMode` | the check in can_spin_trylock(): `v74rc5_hardirq_nmi` (v7.4-rc5), `option_c_pi_rq` (also refuse under pi_lock and rq locks), `no_rtmutex_under_raw` (refuse under any raw lock) |
| `EnableHrtimerWake` | try_to_wake_up() may call hrtimer_start() |
| `EnableT3` | the scheduler path on a third CPU: T2's pi_lock, T2's rq lock, hrtimer lock |
| `EnableSlowTrylock` | rt_mutex_slowtrylock() when there is no owner but RT_MUTEX_HAS_WAITERS is set |
| `T1Class`, `T2Class`, `T1BasePrio`, `T2BasePrio`, `T1Deadline`, `T2Deadline` | scheduling class and priority of T1 and T2 |
| `RequireContendedT1` | T1 only tries the lock while T2 waits, to isolate rt_mutex_steal() |

There is one rq lock per CPU, `rq0` to `rq3`. A wakeup of T2 takes T2's.
rt_mutex_setprio() takes the task's rq lock for a PI boost or deboost unless
nothing changes (`SetprioTakesRq`), as in v7.4-rc5.

## Properties

| Property | Says |
|---|---|
| `NoRawLockDeadlock` | no thread waits for itself, and no cycle of two, three or four threads waits on raw locks |
| `Safety` | `NoRawLockDeadlock`, mutual exclusion on the rt_mutex, RT_MUTEX_HAS_WAITERS set while there are waiters, T2's task state, and no waiter left behind without an owner |
| `T1Progress`, `T2Unblocks` | under weak fairness (`SpecFair`), T1 finishes its allocation and a blocked T2 is woken |
| `ProbeT1NeverAllocates` | a probe: T1 never gets into its allocation. Cfg11 expects it to fail, which shows that T1 does allocate under `arena_lock` with the switches of Cfg5 |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a violation.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg1_V74rc5_PiLock`](Cfg1_V74rc5_PiLock.cfg) | `OuterLock = "pi_T2"`, `OuterHoldsRq = FALSE`, `GuardMode = "v74rc5_hardirq_nmi"`, `EnableHrtimerWake = FALSE`, `EnableT3 = FALSE`, `EnableSlowTrylock = TRUE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120` | violation of `NoRawLockDeadlock` ([trace](traces/Cfg1_V74rc5_PiLock.txt)) | 57 |
| [`Cfg2_OptionC_HrtimerSelfDeadlock`](Cfg2_OptionC_HrtimerSelfDeadlock.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = TRUE`, `EnableT3 = FALSE`, `EnableSlowTrylock = FALSE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120` | violation of `NoRawLockDeadlock` ([trace](traces/Cfg2_OptionC_HrtimerSelfDeadlock.txt)) | 182 |
| [`Cfg3_OptionC_SlowTrylock3CPU`](Cfg3_OptionC_SlowTrylock3CPU.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = FALSE`, `EnableT3 = TRUE`, `EnableSlowTrylock = TRUE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120` | violation of `NoRawLockDeadlock` ([trace](traces/Cfg3_OptionC_SlowTrylock3CPU.txt)) | 435 |
| [`Cfg4_NoRtMutexUnderRaw`](Cfg4_NoRtMutexUnderRaw.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "no_rtmutex_under_raw"`, `EnableHrtimerWake = TRUE`, `EnableT3 = TRUE`, `EnableSlowTrylock = TRUE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120`; `SpecFair` with `T1Progress`, `T2Unblocks` | pass | 976 |
| [`Cfg5_OptionC_ArenaLockSafe`](Cfg5_OptionC_ArenaLockSafe.cfg) | `OuterLock = "arena_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = TRUE`, `EnableT3 = TRUE`, `EnableSlowTrylock = TRUE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120`; `SpecFair` with `T1Progress`, `T2Unblocks` | pass | 6,988 |
| [`Cfg6_RT_EqualPrioNoLateralSteal`](Cfg6_RT_EqualPrioNoLateralSteal.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = TRUE`, `EnableT3 = FALSE`, `EnableSlowTrylock = TRUE`, `T1Class = "FIFO"`, `T1BasePrio = 50`, `T2BasePrio = 50`; `SpecFair` with `T1Progress`, `T2Unblocks` | pass | 128 |
| [`Cfg7_RT_HigherPrioStealDeadlock`](Cfg7_RT_HigherPrioStealDeadlock.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = TRUE`, `EnableT3 = FALSE`, `EnableSlowTrylock = TRUE`, `T1Class = "FIFO"`, `T1BasePrio = 40`, `T2BasePrio = 50` | violation of `NoRawLockDeadlock` ([trace](traces/Cfg7_RT_HigherPrioStealDeadlock.txt)) | 181 |
| [`Cfg8_V74rc5_RqHrtimerPiBoost`](Cfg8_V74rc5_RqHrtimerPiBoost.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = TRUE`, `GuardMode = "v74rc5_hardirq_nmi"`, `EnableHrtimerWake = FALSE`, `EnableT3 = FALSE`, `EnableSlowTrylock = FALSE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120` | violation of `NoRawLockDeadlock` ([trace](traces/Cfg8_V74rc5_RqHrtimerPiBoost.txt)) | 124 |
| [`Cfg9_OptionC_RqHrtimerRefused`](Cfg9_OptionC_RqHrtimerRefused.cfg) | `OuterLock = "hrtimer_lock"`, `OuterHoldsRq = TRUE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = TRUE`, `EnableT3 = TRUE`, `EnableSlowTrylock = TRUE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120`; `SpecFair` with `T1Progress`, `T2Unblocks` | pass | 1,512 |
| [`Cfg10_V74rc5_RqLockPiBoost`](Cfg10_V74rc5_RqLockPiBoost.cfg) | `OuterLock = "rq1"`, `OuterHoldsRq = FALSE`, `GuardMode = "v74rc5_hardirq_nmi"`, `EnableHrtimerWake = FALSE`, `EnableT3 = FALSE`, `EnableSlowTrylock = FALSE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120` | violation of `NoRawLockDeadlock` ([trace](traces/Cfg10_V74rc5_RqLockPiBoost.txt)) | 89 |
| [`Cfg11_Probe_ArenaLockAllocates`](Cfg11_Probe_ArenaLockAllocates.cfg) | `OuterLock = "arena_lock"`, `OuterHoldsRq = FALSE`, `GuardMode = "option_c_pi_rq"`, `EnableHrtimerWake = TRUE`, `EnableT3 = TRUE`, `EnableSlowTrylock = TRUE`, `T1Class = "NORMAL"`, `T1BasePrio = 120`, `T2BasePrio = 120` | violation of `ProbeT1NeverAllocates` ([trace](traces/Cfg11_Probe_ArenaLockAllocates.txt)) | 25 |

## Apalache 0.63 Symbolic Results (P4.2)

Recorded in [`apalache/RESULTS.txt`](apalache/RESULTS.txt) and
[`apalache/INDUCTIVE_RESULTS.txt`](apalache/INDUCTIVE_RESULTS.txt), cross-checking
every configuration of `RtSpinTrylockDeadlock.tla` with Apalache 0.63.0 (Z3 backend,
`--no-deadlock`, `search.invariant.mode=after`):

- **Exhaustive bounded symbolic checks (`apalache.sh`)** reproduce the exact TLC counterexamples on `Cfg1` (`@6`, 69 s), `Cfg3` (`@9`, 1,926 s), `Cfg8` (`@10`, 1,539 s), `Cfg10` (`@9`, 734 s), and `Cfg11` (`@3`, 20 s).
- **Constructive symbolic simulation (`apalache-mc simulate`)** produces valid `Init ->* ~NoSelfDeadlock` counterexamples on the two deeper self-deadlock configurations where full BFS/BMC hit 20-step / 28-step SMT scaling limits: `Cfg2` (`@25`, 29 s) and `Cfg7` (`@46`, 181 s). All 7 Apalache counterexample traces are archived in [`apalache/traces/`](apalache/traces/).
- **Unbounded inductive invariant proofs (`apalache_inductive.sh`, [`apalache/RtSpinTrylockIndInv.tla`](apalache/RtSpinTrylockIndInv.tla))** prove `Init => IndInv`, `IndInv /\ Next => IndInv'`, and `IndInv => Safety` for **all unbounded execution lengths** ($k \in \mathbb{N}$) on all four passing configurations (`Cfg4` 17 s, `Cfg5` 20 s, `Cfg6` 16 s, `Cfg9` 17 s) using a strict raw-lock rank order (`LockRank`), and reject all 6 unsafe deadlock configurations (`Cfg1`, `Cfg2`, `Cfg3`, `Cfg7`, `Cfg8`, `Cfg10`) on consecution as negative controls (18/18 obligations `ok`). Fairness/liveness (`T1Progress`, `T2Unblocks`) stays with TLC.
