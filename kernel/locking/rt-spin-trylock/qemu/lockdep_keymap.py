#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Map the class keys of a /proc/lockdep capture to vmlinux symbols.

A lockdep class is identified by its key address (class->key; subclass n of
a key K has key K + n).  Keys of static classes are `static struct
lock_class_key` objects, or the lock itself for statically initialized
locks.  In the ELF symbol table every local symbol follows the STT_FILE
entry of its translation unit, so a static `__key.N` can be attributed to
the .c file that contains it; global symbols get file "-".  Keys outside
every symbol (dynamic keys, per-CPU locks at their runtime address) are
listed as unresolved.

Needs a capture taken with no_hash_pointers and nokaslr.

usage: lockdep_keymap.py <vmlinux> <proc-lockdep.raw> <keymap.tsv>
"""
import bisect
import re
import subprocess
import sys
from pathlib import Path

SYM = re.compile(r"^\s*\d+:\s+([0-9a-f]+)\s+(\d+|0x[0-9a-f]+)\s+(\w+)\s+(\w+)\s+\w+\s+(\S+)\s+(\S+)")
KEY = re.compile(r"^([0-9a-f]{16})\s")
DEP = re.compile(r"^ -> \[([0-9a-f]{16})\] ")


def main() -> int:
    vmlinux, raw, out = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    text = subprocess.run(["readelf", "-sW", vmlinux], capture_output=True, text=True,
                          check=True).stdout
    syms = []
    cur_file = "-"
    in_symtab = False
    for ln in text.splitlines():
        if ln.startswith("Symbol table '"):
            in_symtab = ".symtab" in ln
            cur_file = "-"
            continue
        if not in_symtab:
            continue
        m = SYM.match(ln)
        if not m:
            continue
        value, size, typ, bind, ndx, name = m.groups()
        size = int(size, 0)
        if typ == "FILE":
            cur_file = name
            continue
        if bind == "GLOBAL" or bind == "WEAK":
            cur_file = "-"
        if typ not in ("OBJECT", "NOTYPE") or size == 0 or ndx in ("UND", "ABS"):
            continue
        syms.append((int(value, 16), size, name, cur_file if bind == "LOCAL" else "-"))
    syms.sort()
    starts = [s[0] for s in syms]

    keys = set()
    for ln in raw.read_text().splitlines():
        m = KEY.match(ln) or DEP.match(ln)
        if m:
            keys.add(m.group(1))
    rows = []
    for k in sorted(keys):
        a = int(k, 16)
        i = bisect.bisect_right(starts, a) - 1
        best = None
        # A few symbols can start below a; check the nearest ones.
        for j in range(i, max(i - 64, -1), -1):
            v, size, name, f = syms[j]
            if v <= a < v + size:
                cand = (size, name, v, f)
                if best is None or cand < best:
                    best = cand
        if best is None:
            rows.append(f"{k}\t-\t-\t-\t-")
        else:
            size, name, v, f = best
            rows.append(f"{k}\t{name}\t{a - v}\t{size}\t{f}")
    out.write_text("key\tsymbol\toffset\tsize\tfile\n" + "\n".join(rows) + "\n")
    unresolved = sum(1 for r in rows if "\t-\t-\t-\t-" in r)
    print(f"keys={len(rows)} resolved={len(rows) - unresolved} unresolved={unresolved}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
