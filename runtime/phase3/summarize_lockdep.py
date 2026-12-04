#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""One line per lockdep 'circular locking dependency' report in boot logs:
the task, the lock it tries to take, the lock it holds, lockdep's
'Chain exists of' line (absent for a two-lock cycle), and the caller frame
below the BPF tracepoint site (try_to_wake_up or hrtimer_start_range_ns*)."""
import re
import sys
from pathlib import Path

TS = re.compile(r"^\[ *\d+\.\d+\] ?")


def lines(path):
    return [TS.sub("", l) for l in path.read_text(errors="replace").splitlines()]


def summarize(path):
    L = lines(path)
    out = []
    for i, l in enumerate(L):
        if "WARNING: possible circular locking dependency detected" not in l:
            continue
        rec = {"task": "?", "acq": "?", "held": "?", "chain": "two-lock", "below": "?"}
        for j in range(i, min(i + 200, len(L))):
            s = L[j].strip()
            if s.endswith("is trying to acquire lock:"):
                rec["task"] = s.split(" is trying")[0]
                rec["acq"] = re.sub(r"^[0-9a-f]+ ", "", L[j + 1].strip())
            elif s == "but task is already holding lock:":
                rec["held"] = re.sub(r"^[0-9a-f]+ ", "", L[j + 1].strip())
            elif s == "Chain exists of:":
                rec["chain"] = L[j + 1].strip()
            elif s.startswith("-> #0"):
                site = ("hrtimer_start_range_ns", "try_to_wake_up+")
                for k in range(j, min(j + 60, len(L))):
                    if L[k].strip().startswith(site):
                        while k + 1 < len(L) and L[k + 1].strip().startswith(site):
                            k += 1      # hrtimer_start_range_ns_{common,user}
                        rec["below"] = L[k + 1].strip()
                        break
            elif s.startswith("*** DEADLOCK ***"):
                break
        if rec["acq"] != "?":       # skip the one-line copy in the dmesg dump
            out.append(rec)
    return out


def main():
    for d in sys.argv[1:]:
        for f in sorted(Path(d).rglob("boot-*.log")):
            for r in summarize(f):
                print(f"{f}: task={r['task']} | acquires {r['acq']} | holds {r['held']}"
                      f" | chain: {r['chain']} | caller: {r['below']}")


if __name__ == "__main__":
    main()
