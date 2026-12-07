#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""E1: tables from the /proc/e1_nolock dumps in the boot logs.

Each boot log holds one dump between === E1_BEGIN === and === E1_END ===,
lines "E1_COUNT <marked|unmarked> <item> <n>" (make_count_patch.py).  The
workload is the name of the directory the log is in.  A boot without a
dump (it hung, or it is no E1 kernel) is listed and not counted.

usage: e1_table.py <boot logs...>
"""
import collections
import re
import sys
from pathlib import Path

LINE = re.compile(r"^E1_COUNT (marked|unmarked) (\w+) (\d+)\s*$")


def pct(a, b):
    return f"{100.0 * a / b:5.1f}%" if b else "    -"


def main():
    per = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    boots = collections.defaultdict(list)
    for p in map(Path, sys.argv[1:]):
        text = p.read_text(errors="replace")
        w = p.parent.name
        if "=== E1_BEGIN ===" not in text or "=== E1_END ===" not in text:
            boots[w].append((p.name, "no dump"))
            continue
        body = text.split("=== E1_BEGIN ===", 1)[1].split("=== E1_END ===", 1)[0]
        n = 0
        for ln in body.splitlines():
            m = LINE.match(ln.strip())
            if m:
                per[w][m.group(1)][m.group(2)] += int(m.group(3))
                n += 1
        boots[w].append((p.name, f"{n} counts, {'done' if '=== GUEST_DONE ===' in text else 'no GUEST_DONE'}"))
    for w in sorted(boots):
        print(f"== {w}: {len(boots[w])} boots")
        for b, s in sorted(boots[w]):
            print(f"   {b}: {s}")
        for m in ("marked", "unmarked"):
            c = per[w][m]
            a, f = c["alloc"], c["free"]
            sheaf = c["alloc_main_has"] + c["alloc_main_empty"]
            charged = c["alloc_obj_stock"] + c["alloc_page_stock"] + c["alloc_no_stock"]
            fs = c["free_main_room"] + c["free_main_full"]
            print(f"   {m:8} alloc {a:9d}: main sheaf has an object {c['alloc_main_has']:9d} ({pct(c['alloc_main_has'], sheaf)} of {sheaf} with sheaves)"
                  f"; no sheaves {c['alloc_no_sheaves']}")
            print(f"   {'':8} charged {charged:7d}: obj stock {c['alloc_obj_stock']} ({pct(c['alloc_obj_stock'], charged)}),"
                  f" page stock only {c['alloc_page_stock']} ({pct(c['alloc_page_stock'], charged)}),"
                  f" neither {c['alloc_no_stock']} ({pct(c['alloc_no_stock'], charged)}); not charged {c['alloc_not_charged']}")
            print(f"   {'':8} alloc_from_pcs() for calls that went on: served {c['alloc_pcs_served']}, missed {c['alloc_pcs_missed']}")
            print(f"   {m:8} free  {f:9d}: main sheaf has room {c['free_main_room']:9d} ({pct(c['free_main_room'], fs)} of {fs} to sheaves)"
                  f"; not to sheaves {c['free_not_pcs']}, no sheaves {c['free_no_sheaves']}")


if __name__ == "__main__":
    main()
