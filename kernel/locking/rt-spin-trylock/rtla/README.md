# Empirical `rtla timerlat` & `rtla osnoise` Bare-VM Profiling (`P9.2`)

This directory contains the bare-VM GRUB profiling driver ([p92_prepare_and_step.sh](p92_prepare_and_step.sh)), offline SHA-256 & histogram verifier ([verify_rtla_results.py](verify_rtla_results.py)), and archived `rtla` histograms ([results-20261207/](results-20261207/)) comparing unpatched `v7.4-rc5` `PREEMPT_RT` (`rt-base`) against the P3.6 marked kernel (`rt-mark`, Option (e) refusal mark).

## Methodology & Host Environment

- **Host:** GCP `n2-standard-16` (16 vCPUs, Intel Cascade Lake Xeon, 64 GiB RAM, Ubuntu 24.04 host fallback `7.0.0-1021-gcp`; full `lscpu` in [results-20261207/vm-env.txt](results-20261207/vm-env.txt)).
- **Tool:** `rtla version 7.4.0-rc5` built from `v7.4-rc5` `tools/tracing/rtla` ([results-20261207/rtla-version.txt](results-20261207/rtla-version.txt)).
- **Kernels:** Both derived from identical `localmodconfig` + `CONFIG_PREEMPT_RT=y` + `CONFIG_TIMERLAT_TRACER=y` + `CONFIG_OSNOISE_TRACER=y` ([config-host-rt-base](results-20261207/config-host-rt-base), [config-host-rt-mark](results-20261207/config-host-rt-mark)), with verified distinct kernel image digests ([sha256-host-rt-base.txt](results-20261207/sha256-host-rt-base.txt), [sha256-host-rt-mark.txt](results-20261207/sha256-host-rt-mark.txt)).
- **Interleaved 4-Boot Schedule:** `1-rt-base` -> `1-rt-mark` -> `2-rt-base` -> `2-rt-mark` ([steps.log](results-20261207/steps.log)), settling 20 s after multi-user boot before running:
  1. `rtla timerlat hist -d 30s -k` (kernel timerlat threads across all 16 CPUs, 1 ms period -> ~480,000 samples/boot)
  2. `rtla osnoise hist -d 30s` (OS noise histogram across all 16 CPUs -> ~1.05M samples/boot)

## Observed Results (`results-20261207/`)

| Boot | Kernel (`SMP PREEMPT_RT`) | `timerlat` Samples | `timerlat` IRQ Avg / Obs. Max (µs) | `timerlat` Thr Avg / Obs. Max (µs) | `osnoise` Mean Per-CPU Avg (µs) | `osnoise` Obs. Max (µs) |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: |
| `1-rt-base` | `7.4.0-rc5-p92-rt-base` | 480,000 | 12 / 3,478 | 19 / 3,496 | 5.74 | 4,817 |
| `2-rt-base` | `7.4.0-rc5-p92-rt-base` | 479,995 | 11 / 3,390 | 18 / 3,404 | 6.66 | 3,659 |
| `1-rt-mark` | `7.4.0-rc5-p92-rt-mark` | 479,996 | 11 / 4,806 | 18 / 4,819 | 5.44 | 4,891 |
| `2-rt-mark` | `7.4.0-rc5-p92-rt-mark` | 479,996 | 11 / 2,268 | 17 / 2,275 | 5.39 | 3,543 |

## Epistemic Boundary (`docs/PLAN.md` §0 Rule 3)

- **Observed averages:** Across 1.92M `timerlat` samples and ~4.2M `osnoise` samples, `rt-mark` exhibits no measurable average-latency penalty relative to `rt-base` (`timerlat` IRQ avg `11 µs` vs `11–12 µs`, Thread avg `17–18 µs` vs `18–19 µs`, `osnoise` avg `5.39–5.44 µs` vs `5.74–6.66 µs`), consistent with the P3.6 bare-VM noise baseline.
- **Observed maxima are NOT formal WCET bounds:** Single-sample maxima (`2,268–4,891 µs` across both `rt-base` and `rt-mark`) reflect GCP cloud hypervisor vCPU scheduling jitter rather than kernel critical-section bounds. Formal conditional latency bounds `A[] (CriticalSection => clock <= B)` are established separately under explicit interference assumptions in the UPPAAL/TChecker timed-automata models ([../uppaal/README.md](../uppaal/README.md), `P9.1`).

## Offline Verification

```bash
python3 kernel/locking/rt-spin-trylock/rtla/verify_rtla_results.py
```

Verifies all 30 SHA-256 digests in [results-20261207/SHA256SUMS](results-20261207/SHA256SUMS), distinct base/mark kernel images, `SMP PREEMPT_RT` boot tags, and all four `timerlat`/`osnoise` histograms. Registered in `scripts/run_checks.py`.
