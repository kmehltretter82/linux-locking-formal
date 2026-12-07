#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Tables for P3.6 from bench/<round>-<kernel>/times.tsv (bench.sh).

Counted runs are rounds 1-10 of each boot; round 0 is the warm-up.
  runs.tsv     every counted run
  summary.tsv  per kernel and workload: runs, median, quartiles, min, max,
               and the median of each boot (the boot-to-boot noise)
  compare.tsv  per preemption model and workload: the change of the median
               from base to mark, in percent of base, positive = slower;
               next to it the largest difference between the boot medians
               of one kernel (base or mark), in percent of its median.
usage: p3_6_table.py <bench dir> <out dir>
"""
import statistics as st
import sys
from pathlib import Path

SLOWER_IS_HIGHER = {"pipe": True, "hackbench": True, "lockpi": False}
METRICS = {"pipe": "usecs_per_op", "hackbench": "sec", "lockpi": "ops_per_sec"}
KERNELS = ["nrt-base", "nrt-mark", "rt-base", "rt-mark"]


def quart(v):
    q = st.quantiles(v, n=4, method="inclusive")
    return q[0], q[2]


def main():
    bench, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    runs = []  # (kernel, round, iter, workload, metric, value)
    expected_dirs = {f"{rnd}-{kernel}" for rnd in range(1, 4) for kernel in KERNELS}
    actual_dirs = {d.name for d in bench.iterdir() if d.is_dir()}
    if actual_dirs != expected_dirs:
        raise RuntimeError(
            f"boot directories differ: missing={sorted(expected_dirs - actual_dirs)}, "
            f"extra={sorted(actual_dirs - expected_dirs)}"
        )
    for d in sorted(bench.iterdir()):
        rnd, kernel = d.name.split("-", 1)
        lines = (d / "times.tsv").read_text().splitlines()
        if lines[0] != "round\tworkload\tmetric\tvalue":
            raise RuntimeError(f"bad header: {d / 'times.tsv'}")
        seen = set()
        for line in lines[1:]:
            i, w, m, v = line.split("\t")
            key = (int(i), w)
            if key in seen or int(i) not in range(11) or w not in METRICS or m != METRICS[w]:
                raise RuntimeError(f"bad or duplicate row in {d / 'times.tsv'}: {line}")
            seen.add(key)
            value = float(v)
            if int(i) == 0:
                continue
            runs.append((kernel, int(rnd), int(i), w, m, value))
        expected_rows = {(i, w) for i in range(11) for w in METRICS}
        if seen != expected_rows:
            raise RuntimeError(f"missing rows in {d / 'times.tsv'}: {sorted(expected_rows - seen)}")
    if len(runs) != 360:
        raise RuntimeError(f"expected 360 counted runs, got {len(runs)}")
    with open(out / "runs.tsv", "w") as f:
        f.write("kernel\tboot_round\trun\tworkload\tmetric\tvalue\n")
        for r in runs:
            f.write("\t".join(map(str, r)) + "\n")

    med, bootspread = {}, {}
    with open(out / "summary.tsv", "w") as f:
        f.write("kernel\tworkload\tmetric\truns\tmedian\tq1\tq3\tmin\tmax\tboot_medians\tboot_spread_pct\n")
        for w in SLOWER_IS_HIGHER:
            for k in KERNELS:
                v = [r[5] for r in runs if r[0] == k and r[3] == w]
                if not v:
                    continue
                metric = next(r[4] for r in runs if r[0] == k and r[3] == w)
                boots = sorted({r[1] for r in runs if r[0] == k and r[3] == w})
                bm = [st.median([r[5] for r in runs if r[0] == k and r[3] == w and r[1] == b]) for b in boots]
                m = st.median(v)
                q1, q3 = quart(v)
                spread = 100 * (max(bm) - min(bm)) / m
                med[(k, w)], bootspread[(k, w)] = m, spread
                f.write(f"{k}\t{w}\t{metric}\t{len(v)}\t{m:.4g}\t{q1:.4g}\t{q3:.4g}\t{min(v):.4g}\t{max(v):.4g}\t"
                        + ",".join(f"{x:.4g}" for x in bm) + f"\t{spread:.2f}\n")
    with open(out / "compare.tsv", "w") as f:
        f.write("model\tworkload\tbase_median\tmark_median\tmark_slower_pct\tboot_spread_base_pct\tboot_spread_mark_pct\n")
        for model in ("nrt", "rt"):
            for w, higher in SLOWER_IS_HIGHER.items():
                b, m = med.get((f"{model}-base", w)), med.get((f"{model}-mark", w))
                if b is None or m is None:
                    continue
                d = 100 * (m - b) / b * (1 if higher else -1)
                f.write(f"{model}\t{w}\t{b:.4g}\t{m:.4g}\t{d:+.2f}\t{bootspread[(f'{model}-base', w)]:.2f}\t"
                        f"{bootspread[(f'{model}-mark', w)]:.2f}\n")
    print((out / "summary.tsv").read_text())
    print((out / "compare.tsv").read_text())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
