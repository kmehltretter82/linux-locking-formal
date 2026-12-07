#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
P9.2 Empirical `rtla timerlat` / `rtla osnoise` Bare-VM Profiling Verifier.

Verifies SHA-256 integrity of archived bare-VM `rtla` histograms, configs,
kernel hashes, and host environment under `results-20261207/`, confirms that
`rt-base` and `rt-mark` are distinct `v7.4-rc5` `SMP PREEMPT_RT` builds,
parses per-boot `timerlat` (ALL IRQ/Thr count, avg, max in us) and `osnoise`
(mean per-CPU avg and observed max in us), and explicitly preserves the
epistemic boundary separating observed empirical maxima from formal WCET
bounds (docs/PLAN.md §0 rule 3).
"""

from __future__ import annotations

import hashlib
from pathlib import Path
import re
import sys

RES_DIR = Path(__file__).resolve().parent / "results-20261207"
EXPECTED_RUNS = ["1-rt-base", "2-rt-base", "1-rt-mark", "2-rt-mark"]


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_timerlat_all(text: str) -> dict[str, tuple[int, int]]:
    """Parse `ALL: IRQ Thr` summary block at end of `rtla timerlat hist`."""
    idx = text.rfind("ALL:")
    assert idx != -1, "Missing ALL: summary block in timerlat_hist.txt"
    tail = text[idx:]
    out: dict[str, tuple[int, int]] = {}
    for key in ("count", "min", "avg", "max"):
        m = re.search(rf"^{key}:\s+(\d+)\s+(\d+)", tail, re.M)
        assert m, f"Missing '{key}:' row in timerlat ALL summary"
        out[key] = (int(m.group(1)), int(m.group(2)))
    return out


def parse_osnoise_summary(text: str) -> tuple[float, int, int]:
    """Parse per-CPU `count:`, `avg:`, `max:` rows from `rtla osnoise hist`."""
    counts: list[int] = []
    avgs: list[float] = []
    maxes: list[int] = []
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("count:"):
            counts = [int(x) for x in re.findall(r"\b(\d+)\b", s)]
        elif s.startswith("avg:"):
            avgs = [float(x) for x in re.findall(r"\b(\d+(?:\.\d+)?)\b", s)]
        elif s.startswith("max:"):
            maxes = [int(x) for x in re.findall(r"\b(\d+)\b", s)]
    assert counts and avgs and maxes, "Missing count/avg/max rows in osnoise_hist.txt"
    return (sum(avgs) / len(avgs), max(maxes), sum(counts))


def main() -> int:
    sums = RES_DIR / "SHA256SUMS"
    assert sums.is_file(), f"Missing {sums}"
    checked = 0
    for line in sums.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        expected, rel = line.split(None, 1)
        p = RES_DIR / rel.lstrip("*")
        assert p.is_file(), f"Missing archived rtla file: {rel}"
        assert sha256_file(p) == expected, f"SHA-256 mismatch for {rel}"
        checked += 1

    # Confirm base and mark kernels are distinct builds and both enable PREEMPT_RT + tracers
    base_sha = (RES_DIR / "sha256-host-rt-base.txt").read_text(encoding="utf-8")
    mark_sha = (RES_DIR / "sha256-host-rt-mark.txt").read_text(encoding="utf-8")
    assert base_sha.split()[0] != mark_sha.split()[0], "rt-base and rt-mark bzImage hashes must differ!"
    for cfg_name in ("config-host-rt-base", "config-host-rt-mark"):
        cfg = (RES_DIR / cfg_name).read_text(encoding="utf-8")
        for opt in ("CONFIG_PREEMPT_RT=y", "CONFIG_TIMERLAT_TRACER=y", "CONFIG_OSNOISE_TRACER=y"):
            assert opt in cfg, f"Missing {opt} in {cfg_name}"

    for run in EXPECTED_RUNS:
        rdir = RES_DIR / "runs" / run
        uname = (rdir / "uname.txt").read_text(encoding="utf-8").strip()
        assert "SMP PREEMPT_RT" in uname, f"Run {run} not SMP PREEMPT_RT: {uname}"
        expected_rel = (RES_DIR / f"release-{run.split('-', 1)[1]}.txt").read_text(encoding="utf-8").strip()
        assert expected_rel in uname, f"Run {run} release mismatch: want {expected_rel} in {uname}"

        tl = parse_timerlat_all((rdir / "timerlat_hist.txt").read_text(encoding="utf-8"))
        os_avg, os_max, os_cnt = parse_osnoise_summary((rdir / "osnoise_hist.txt").read_text(encoding="utf-8"))
        assert tl["count"][0] >= 400000, f"Unexpectedly few timerlat samples in {run}: {tl['count']}"
        assert os_cnt >= 500000, f"Unexpectedly few osnoise samples in {run}: {os_cnt}"

        print(
            f"[RTLA OK] {run:10s} | {expected_rel} | "
            f"timerlat(n={tl['count'][0]}, irq avg/max={tl['avg'][0]}/{tl['max'][0]} us, "
            f"thr avg/max={tl['avg'][1]}/{tl['max'][1]} us) | "
            f"osnoise(avg={os_avg:.2f} us, obs_max={os_max} us)"
        )

    print(
        f"RTLA_P92_ARCHIVE_OK ({checked} SHA-256 files, {len(EXPECTED_RUNS)} bare-VM PREEMPT_RT boots; "
        f"observed empirical maxima only, NOT formal WCET bounds)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
