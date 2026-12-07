# `nolock_context` In-Kernel Linux RV Monitor (`P10.2b`)

This directory contains the deterministic automaton (`.dot`), `v7.4-rc5` `rvgen`-generated Linux Runtime Verification (`CONFIG_RV=y`) kernel monitor, full kernel patch against `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`), and archived real QEMU KVM `SMP PREEMPT_RT` execution logs.

## Formal Equivalence (`proofs/lean/RvMonitorEquiv.lean`)

1. [nolock_context.dot](nolock_context.dot) defines the per-CPU 2-state, 3-event deterministic automaton:
   - States: `safe_ctx` (initial, final), `unsafe_raw_ctx`.
   - Events: `nolock_raw_enter`, `nolock_raw_exit`, `nolock_rt_alloc`.
   - Legal transitions:
     - `safe_ctx --nolock_raw_enter--> unsafe_raw_ctx`
     - `unsafe_raw_ctx --nolock_raw_exit--> safe_ctx`
     - `safe_ctx --nolock_rt_alloc--> safe_ctx`
   - Forbidden transitions (`INVALID_STATE`): `nolock_rt_alloc` in `unsafe_raw_ctx`, unbalanced `nolock_raw_exit` in `safe_ctx`, re-entered `nolock_raw_enter` in `unsafe_raw_ctx`.
2. Running real `v7.4-rc5` `tools/verification/rvgen monitor -c da -s nolock_context.dot -t per_cpu` emits [results-20261207/nolock_context/nolock_context.h](results-20261207/nolock_context/nolock_context.h).
3. [proofs/lean/RvMonitorEquiv.lean](../../../../proofs/lean/RvMonitorEquiv.lean) proves cell-for-cell equivalence (`rvgen_matches_dot_spec`), full trace refinement against `ContextCalculus` (`rv_accepts_iff_context_safe`), and that any `kmalloc_nolock()` reaching the `rt_spin_trylock` path inside an unsafe raw-lock section is rejected (`rv_catches_rt_alloc_in_unsafe_raw`).

## Real QEMU KVM `v7.4-rc5` `SMP PREEMPT_RT` Verification (`results-20261207/`)

Built `v7.4-rc5` `x86_64` with `CONFIG_PREEMPT_RT=y`, `CONFIG_RV=y`, `CONFIG_RV_MON_NOLOCK_CONTEXT=y`, `CONFIG_RV_REACT_PRINTK=y`, `CONFIG_FTRACE=y`, `CONFIG_PROVE_LOCKING=y`, `CONFIG_BPF_SYSCALL=y` ([config-rt-rv-p10](results-20261207/config-rt-rv-p10), full diff [nolock_context_rv_v74rc5.patch](results-20261207/nolock_context_rv_v74rc5.patch)) and booted three QEMU KVM (`-smp 4`) runs:

| Boot Mode | Boot Parameter | Workload | Live `event_nolock_context` | Live `error_nolock_context` | Live `rv:` `printk` Alerts | Result |
| :--- | :--- | :--- | ---: | ---: | ---: | :--- |
| [qemu_clean_boot.log](results-20261207/qemu_clean_boot.log) | `nolock_mark_refuse=1` | Clean scheduler boot | 22,664 | **0** | **0** | Clean (`P10_GUEST_DONE`) |
| [qemu_marked_sched_switch.log](results-20261207/qemu_marked_sched_switch.log) | `nolock_mark_refuse=1` | BPF `sched_switch` repro (`282,974` alloc attempts, all refused) | 43,522 | **0** | **0** | Clean (`P10_GUEST_DONE`) |
| [qemu_unmarked_p322_trigger.log](results-20261207/qemu_unmarked_p322_trigger.log) | `nolock_mark_refuse=0` | BPF `sched_switch` repro (Option (e) refusal disabled) | Captured | **Triggered** (`error_nolock_context`) | **Triggered** (`rv: monitor nolock_context does not allow event nolock_rt_alloc on state unsafe_raw_ctx`) | **Violation Caught Live** |

All three raw `ftrace` captures are additionally parsed into [tools/trace-validator/traces-20261207/](../../../../tools/trace-validator/traces-20261207/) and cross-checked offline by [tools/trace-validator/validate_trace.py](../../../../tools/trace-validator/validate_trace.py) (`P10.1b`).

## Offline Verification

```bash
python3 kernel/locking/rt-spin-trylock/rv/verify_rv_qemu_results.py
```

Checks `results-20261207/SHA256SUMS`, exact `rvgen` table identity, and all three QEMU KVM outcomes. Registered in `scripts/run_checks.py`.
