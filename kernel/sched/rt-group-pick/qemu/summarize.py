#!/usr/bin/env python3
"""Re-derive every boot verdict from its log and print per-cell tables.

    summarize.py <results-dir> [--markdown | --text]

Reads <results-dir>/<kernel>/<mode>/boot-*.log; summary.tsv is not used,
so a verdict rule changed after a run still applies to every log.
Verdicts, first match wins:
  BUG    "kernel BUG at" in the log
  WARN   a line starting with "WARNING:"
  PASS   "RESULT: no crash ..."
  STUCK  "RESULT: STUCK"
  HANG   none of these and no power-down line (the 300 s timeout)
  OTHER  anything else
"""
import collections
import pathlib
import re
import sys

RESULT = re.compile(r"^RESULT: no crash after \d+ s: (\d+) triggers, (\d+) with", re.M)
PROBE = re.compile(r"rtg-probe: .*count (\d+)")
WHERE = re.compile(r"^(kernel BUG at \S+|WARNING: \S+)", re.M)


def verdict(text):
    if "kernel BUG at" in text:
        return "BUG"
    if re.search(r"^WARNING:", text, re.M):
        return "WARN"
    if re.search(r"^RESULT: no crash", text, re.M):
        return "PASS"
    if "RESULT: STUCK" in text:
        return "STUCK"
    if "reboot: Power down" not in text and "Kernel panic" not in text:
        return "HANG"
    return "OTHER"


def boots(res):
    for log in sorted(res.glob("*/*/boot-*.log"),
                      key=lambda p: (p.parts[-3], p.parts[-2], int(re.sub(r"\D", "", p.stem)))):
        text = log.read_text(errors="replace")
        m = RESULT.search(text)
        probes = [int(x) for x in PROBE.findall(text)]
        where = sorted({w.rstrip("!") for w in WHERE.findall(text)})
        yield {
            "kernel": log.parts[-3], "mode": log.parts[-2], "log": log,
            "verdict": verdict(text),
            "triggers": int(m.group(1)) if m else None,
            "probe": max(probes) if probes else None,
            "where": where,
        }


def main():
    res = pathlib.Path(sys.argv[1])
    md = "--text" not in sys.argv
    cells = collections.OrderedDict()
    for b in boots(res):
        cells.setdefault((b["kernel"], b["mode"]), []).append(b)
    if md:
        print("| Kernel | Trigger | Boots | Verdicts | Triggers per PASS boot | Probe count | Site |")
        print("| --- | --- | ---: | --- | --- | --- | --- |")
    else:
        print(f"  {'kernel':22} {'trigger':9} {'result':22} triggers per 10 s")
    for (k, m), bs in cells.items():
        v = collections.Counter(b["verdict"] for b in bs)
        vs = ", ".join(f"{n} {x}" for x, n in sorted(v.items(), key=lambda i: -i[1]))
        t = [b["triggers"] for b in bs if b["triggers"] is not None and b["verdict"] == "PASS"]
        tr = f"{min(t):,}–{max(t):,}" if t else "–"
        p = [b["probe"] for b in bs if b["probe"] is not None]
        pr = f"≥{min(p):,}" if p else "–"
        sites = sorted({w for b in bs for w in b["where"]})
        site = "; ".join(f"`{s}`" for s in sites) if sites else "–"
        if md:
            print(f"| `{k}` | `{m}` | {len(bs)} | {vs} | {tr} | {pr} | {site} |")
        else:
            print(f"  {k:22} {m:9} {vs:22} {tr}")


if __name__ == "__main__":
    main()
