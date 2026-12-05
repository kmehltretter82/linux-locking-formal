#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""One TSV row per P3.5 boot (perf_tools/run_x86_qemu.py output directories).

Columns: the run, whether and when it hung, the first lockdep
circular-dependency report (the lock taken, the lock held, lockdep's
"Chain exists of" line, the BPF program and the tracepoint function in the
#0 stack of that report), the guest's last heartbeat, and perf's own
summary lines (PERF_OFFCPU: off-CPU samples and the distinct tasks they
name, each of which had task storage created; PERF_KWORK: lines of the
kwork top report).

usage: p3_5_table.py DIR...
"""
import json
import re
import sys
from pathlib import Path

TS = re.compile(r"^\[ *\d+\.\d+\] ?")


def first_report(path):
    L = [TS.sub("", l).strip() for l in path.read_text(errors="replace").splitlines()]
    for i, l in enumerate(L):
        if "WARNING: possible circular locking dependency detected" not in l:
            continue
        rec = {"acq": "-", "held": "-", "chain": "two-lock", "prog": "-", "tp": "-"}
        in0 = False
        for j in range(i, min(i + 250, len(L))):
            s = L[j]
            if s.endswith("is trying to acquire lock:"):
                rec["acq"] = re.sub(r"^[0-9a-f]+ ", "", L[j + 1])
            elif s == "but task is already holding lock:":
                rec["held"] = re.sub(r"^[0-9a-f]+ ", "", L[j + 1])
            elif s == "Chain exists of:":
                rec["chain"] = L[j + 1]
            elif s.startswith("-> #0"):
                in0 = True
            elif in0 and s.startswith("bpf_prog_") and rec["prog"] == "-":
                rec["prog"] = s.split("+")[0]
            elif in0 and s.startswith("__bpf_trace_") and rec["tp"] == "-":
                rec["tp"] = s.split("+")[0]
            elif s.startswith("other info that might help"):
                in0 = False
            elif s.startswith("*** DEADLOCK ***"):
                break
        if rec["acq"] != "-":
            return rec
    return None


def main() -> int:
    cols = ["dir", "run", "hung", "elapsed_s", "lockdep_circular", "acquires", "holds",
            "chain", "bpf_prog", "tracepoint", "last_heartbeat", "perf"]
    print("\t".join(cols))
    for d in map(Path, sys.argv[1:]):
        for r in json.loads((d / "summary.json").read_text()):
            rep = first_report(d / r["log"])
            row = [d.name, f"{r['run']:02d}", r["hung_reason"] or "no", str(r["elapsed_sec"]),
                   "yes" if r["has_circular_lockdep"] else "no"]
            row += [rep[k] for k in ("acq", "held", "chain", "prog", "tp")] if rep else ["-"] * 5
            # A console message can follow a marker on the same line.
            perf = [re.sub(r"^(=== .*? ===).*$", r"\1", l) for l in r.get("perf_lines", [])]
            row += [r["last_heartbeat"] or "-", " | ".join(perf) or "-"]
            print("\t".join(row))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
