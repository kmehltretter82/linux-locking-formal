#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Give an object built without debug info the source lines of the same
object built with it, so that flag_window.py can check the code without
debug info too.  Clang on arm64 schedules some instructions differently
with -g, so the two are not always the same code.

  transfer_lines.py DEBUG.dis NODEBUG.dis > NODEBUG.lines.dis

DEBUG.dis is objdump -d -l -r --no-show-raw-insn of the -g object, NODEBUG.dis
objdump -d -r --no-show-raw-insn of the other.  Functions are paired by
section and name (in order for repeated names).  Within a function the
instruction sequences are aligned with difflib, comparing mnemonic and
operands with branch targets left out.  An instruction in an equal stretch
takes the line of its counterpart.  Outside them it takes the line its text
has in the -g function outside equal stretches, if that is one line (a swap
of two instructions is a deletion and an insertion to difflib); otherwise,
and for a function without a counterpart, it gets /unknown:0, which
flag_window.py reports as an unexpected access if it lies in a window.

Writes the listing to stdout and a summary to stderr.  Exit status 0, or 1
if a byte store of 0 or 1 got no line (it could be a flag store that
flag_window.py would then not see).
"""
import difflib
import re
import sys

SECTION = re.compile(r"^Disassembly of section (\S+):$")
FUNC = re.compile(r"^[0-9a-f]+ <(.+)>:$")
INSN = re.compile(r"^\s*([0-9a-f]+):\t(\S+)\s*(.*)$")
RELOC = re.compile(r"^\s*([0-9a-f]+): (R_\S+)\s+(\S+)$")
SRC = re.compile(r"^(/.*|\S*\.[chS]):(\d+)(?: \(discriminator \d+\))?$")
TARGET = re.compile(r"\b[0-9a-f]+ <[^>]*>")
UNKNOWN = "/unknown:0"
COMMENT = re.compile(r"\s+(#\s+[0-9a-f]+ <[^>]*>|//.*)$")


def parse(path):
    """[(section, name, [insn])]; insn = {"text", "key", "loc", "relocs"}."""
    funcs, cur, loc, section = [], None, None, ""
    for line in open(path).read().splitlines():
        m = SECTION.match(line)
        if m:
            section = m.group(1)
            continue
        m = FUNC.match(line)
        if m:
            cur = (section, m.group(1), line, [])
            funcs.append(cur)
            loc = None
            continue
        if SRC.match(line):
            loc = line
            continue
        if cur is None:
            continue
        m = RELOC.match(line)
        if m and cur[3]:
            cur[3][-1]["relocs"].append(line)
            cur[3][-1]["rkey"].append(m.group(2) + " " + m.group(3))
            continue
        m = INSN.match(line)
        if m:
            # drop objdump's comments: x86 "# 521b <f+0x25b>", arm64 "// #1"
            ops = COMMENT.sub("", m.group(3))
            cur[3].append({"text": line, "mn": m.group(2), "ops": m.group(3),
                           "key": m.group(2) + " " + TARGET.sub("T", ops).strip(),
                           "loc": loc, "relocs": [], "rkey": []})
    return funcs


def keyof(i):
    return i["key"] + " | " + " ".join(i["rkey"])


def main():
    dbg, nod = parse(sys.argv[1]), parse(sys.argv[2])
    by_name = {}
    for f in dbg:
        by_name.setdefault((f[0], f[1]), []).append(f)
    stats = {"equal": 0, "moved": 0, "unknown": 0, "functions_without_counterpart": 0,
             "functions_differing": 0}
    unknown_stores = []
    out, section = [], None
    for sec, name, header, ins in nod:
        if sec != section:
            out += ["", f"Disassembly of section {sec}:"]
            section = sec
        out += ["", header]
        cands = by_name.get((sec, name), [])
        d = cands.pop(0) if cands else None
        if d is None:
            stats["functions_without_counterpart"] += 1
            for i in ins:
                i["loc2"] = UNKNOWN
        else:
            dins = d[3]
            sm = difflib.SequenceMatcher(None, [keyof(i) for i in dins], [keyof(i) for i in ins],
                                         autojunk=False)
            ops = sm.get_opcodes()
            # lines of the -g instructions outside equal stretches, by text
            spare = {}
            for tag, a1, a2, b1, b2 in ops:
                if tag != "equal":
                    for x in range(a1, a2):
                        spare.setdefault(keyof(dins[x]), set()).add(dins[x]["loc"])
            differs = False
            for tag, a1, a2, b1, b2 in ops:
                if tag == "equal":
                    for x, y in zip(range(a1, a2), range(b1, b2)):
                        ins[y]["loc2"] = dins[x]["loc"] or UNKNOWN
                        stats["equal"] += 1
                    continue
                differs = True
                for y in range(b1, b2):
                    locs = spare.get(keyof(ins[y]), set())
                    if len(locs) == 1 and None not in locs:
                        ins[y]["loc2"] = next(iter(locs))
                        stats["moved"] += 1
                    else:
                        ins[y]["loc2"] = UNKNOWN
            stats["functions_differing"] += differs
        last = None
        for i in ins:
            if i["loc2"] == UNKNOWN:
                stats["unknown"] += 1
                if i["mn"] in ("movb", "strb") and re.match(r"^(\$0x[01],|wzr,|w\d+,)", i["ops"]):
                    unknown_stores.append(f"{name}: {i['text'].strip()}")
            if i["loc2"] != last:
                out.append(i["loc2"])
                last = i["loc2"]
            out.append(i["text"])
            out += i["relocs"]
    print("\n".join(out))
    print(f"transfer: {stats}", file=sys.stderr)
    for u in unknown_stores:
        print(f"transfer: byte store without a line: {u}", file=sys.stderr)
    sys.exit(1 if unknown_stores else 0)


if __name__ == "__main__":
    main()
