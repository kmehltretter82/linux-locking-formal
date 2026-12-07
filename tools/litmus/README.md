# Multi-Level Weak-Memory Verification (`P7.2`, `P7.3`, `P7.4`)

Cross-validates three core Linux kernel concurrency primitives (plus broken-barrier negative controls) across the full weak-memory stack from LKMM (`v7.4-rc5` `fe6ff8d5d675c01793b9f051d16055dd4aa75244`) to real ARM64 silicon:

1. **`raw_local_trylock`** (`kernel/locking/raw-local-trylock/{litmus,dat3m}/`)
2. **`deferred_free`** (`llist_add` + `irq_work_claim` vs `irq_work_single` clear-before-drain, `kernel/mm/deferred-free/{litmus,dat3m}/`)
3. **`rtmutex_owner`** (`rt_mutex` owner acquire/release handoff, `kernel/locking/rtmutex/{litmus,dat3m}/`)

## Verification Matrix (`results-20261207/`, SHA-256 verified)

| Primitive (Safe / Broken) | `herd7` `7.58+1` (LKMM `v7.4-rc5`) | `GenMC` `v0.10.3` (RC11 & IMM) | `Dat3M` `4.4.1` (x86 TSO) | `Dat3M` `4.4.1` (C11, IMM, ARM8, RISC-V, POWER) | Real ARM64 Neoverse-N1 (`klitmus7`, 10M runs each) |
| --- | --- | --- | --- | --- | --- |
| `deferred_free` safe | `Never` (0/3) | PASS | PASS | PASS (5/5) | `Never` (0 / 10,000,000) |
| `deferred_free` broken | `Sometimes` (1/3) | FAIL | **FAIL** | FAIL (5/5) | **`Sometimes` (6,794,603 / 10,000,000)** |
| `raw_local_trylock` safe | `Never` (0/4) | PASS | PASS | PASS (5/5) | `Never` (0 / 10,000,000) |
| `raw_local_trylock` broken | `Sometimes` (4/6) | FAIL | PASS *(masked by TSO)* | FAIL (5/5) | **`Sometimes` (836,297 / 10,000,000)** |
| `rtmutex_owner` safe | `Never` (0/2) | PASS | PASS | PASS (5/5) | `Never` (0 / 10,000,000) |
| `rtmutex_owner` broken | `Sometimes` (1/2) | FAIL | PASS *(masked by TSO)* | FAIL (5/5) | **`Sometimes` (1,747,597 / 10,000,000)** |

Key architecture finding: `x86-64` TSO silently masks missing acquire/release barriers on `raw_local_trylock` and `rtmutex_owner`, whereas `ARM64`, `RISC-V`, and `POWER` immediately expose them — confirmed both symbolically in `Dat3M` and empirically via **836k–1.75M hardware violations** per 10M executions on a 4-core GCP `t2a-standard-4` ARM Neoverse-N1 host (`Linux 7.0.0-1021-gcp`).
