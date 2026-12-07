#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""B1: keep the functions of an objdump -d -l -r listing that have code from
one source file.  Under LTO the code of mm/slub.c and mm/memcontrol.c is
generated at the vmlinux.o link and may be inlined into functions of other
files, so the flag-store check runs on every function with a line of the
file, whatever file the function itself comes from.

usage: select_functions.py <listing> <source, e.g. mm/slub.c> > <listing of those functions>
Prints to stderr how many functions it kept, and those not named in the
file's own symbol list (inlined elsewhere) are listed by name.
"""
import re
import sys

FUNC = re.compile(r"^[0-9a-f]+ <(.+)>:$")


def main():
    path, source = sys.argv[1], sys.argv[2]
    hit = re.compile(r"(^|/)" + re.escape(source) + r":\d+")
    out, block, keep, kept, section = [], [], False, [], ""

    def flush():
        if block and keep:
            out.extend(block)

    with open(path) as f:
        for line in f:
            if line.startswith("Disassembly of section "):
                flush()
                block, keep = [], False
                section = line
                out.append(line)
                continue
            m = FUNC.match(line.rstrip("\n"))
            if m:
                flush()
                block, keep = [line], False
                name = m.group(1)
                continue
            if block:
                block.append(line)
                if not keep and hit.search(line):
                    keep = True
                    kept.append(name)
    flush()
    sys.stdout.writelines(out)
    print(f"{source}: {len(kept)} functions with its code", file=sys.stderr)
    for n in kept:
        print(f"  {n}", file=sys.stderr)


if __name__ == "__main__":
    main()
