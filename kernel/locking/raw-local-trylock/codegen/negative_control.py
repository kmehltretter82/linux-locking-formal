#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Negative controls for flag_window.py on a real disassembly (objdump -d -l -r
--no-show-raw-insn): move one access of a critical section across a flag store
and check that flag_window.py reports it.

  hoist: the first memory access after a lock's WRITE_ONCE(acquired, 1) that
         is attributed to another source line, is not a flag store, a stack
         or preempt count access and writes no register the store uses
         moves in front of the store and takes the store's address, so
         that a branch to the store reaches it too (the store moves to an
         address no branch targets);
  sink:  the last such access before an unlock's WRITE_ONCE(acquired, 0)
         moves behind the store.

  line0: one flag-set and one flag-clear store get line 0, as merged code
         can; flag_window.py must list each among the per-CPU byte stores
         not found by line (REVIEW).

Flag stores are found as flag_window.py finds them.  The moved line keeps its
source line.  Exits 0 if flag_window.py exits 0 on the
original listing and 1 (UNEXPECTED, naming the moved access) on each moved
one, and if it lists each line-0 store for review.
"""
import argparse
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import flag_window as fw  # noqa: E402

INSN = re.compile(r"^\s*([0-9a-f]+):\t(\S+)\s*(.*)$")


def entries(lines, isa, srcroot):
    out, loc, section = [], None, ""
    for n, l in enumerate(lines):
        if l.startswith("Disassembly of section "):
            section = l.split()[-1].rstrip(":")
        elif fw.SRC.match(l):
            m = fw.SRC.match(l)
            loc = (l, fw.norm(m.group(1), srcroot), int(m.group(2)))
        elif fw.FUNC.match(l):
            loc = None
        else:
            m = INSN.match(l)
            if m:
                out.append({"n": n, "loc": loc, "section": section, "addr": int(m.group(1), 16),
                            "mn": m.group(2), "ops": m.group(3).split(isa.comment)[0].strip()})
    return out


def mutate(lines, ent, mode, flags, isa, byaddr):
    kind = "lock" if mode == "hoist" else "unlock"
    for k, e in enumerate(ent):
        if (e["section"], e["addr"]) not in flags[kind] or not e["loc"]:
            continue
        rng = range(k + 1, min(k + 12, len(ent))) if mode == "hoist" else range(k - 1, max(k - 12, -1), -1)
        for j in rng:
            o = ent[j]
            i = byaddr[(o["section"], o["addr"])]
            store_regs = {fw.regnum(r) for r in re.findall(r"\b[wx]\d+\b", e["ops"])}
            if (isa.flow(i) != "next" or not isa.mem(i) or isa.stack(i, True) or "%rip" in o["ops"]
                    or isa.preempt_access(i)
                    or (o["section"], o["addr"]) in flags["lock"] | flags["unlock"]
                    or (isa is fw.Arm64 and store_regs & fw.arm64_writes(i))
                    or not o["loc"] or o["loc"][1:] == e["loc"][1:]
                    or fw.EXPECTED_HEADERS.match(o["loc"][1])):
                continue
            moved = [o["loc"][0], lines[o["n"]]]
            new = list(lines)
            if mode == "hoist":
                # the moved access takes the store's address, so that a
                # branch to the store reaches it first; the store gets
                # address + 1, which no branch targets (arm64: unaligned;
                # x86: inside the store's own encoding)
                sa, ma = f"{e['addr']:x}:", f"{o['addr']:x}:"
                moved[1] = moved[1].replace(ma, sa, 1)
                new[e["n"]] = new[e["n"]].replace(sa, f"{e['addr'] + 1:x}:", 1)
            new = [l for n, l in enumerate(new) if n != o["n"]]
            at = e["n"] - (1 if j < k else 0) + (0 if mode == "hoist" else 1)
            # the lines after the moved one keep their own source line
            new[at:at] = moved + [e["loc"][0] if mode == "hoist" else ent[k + 1]["loc"][0]
                                  if k + 1 < len(ent) and ent[k + 1]["loc"] else moved[0]]
            desc = (f"{mode}: moved '{o['mn']} {o['ops']}' ({o['loc'][1]}:{o['loc'][2]}) across "
                    f"'{e['mn']} {e['ops']}' at {e['section']}+{hex(e['addr'])} ({e['loc'][1]}:{e['loc'][2]})")
            return new, desc, hex(e["addr"] if mode == "hoist" else o["addr"])
    return None, f"{mode}: no candidate found", None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("disasm")
    ap.add_argument("--arch", choices=["x86_64", "arm64"], required=True)
    ap.add_argument("--srcroot", required=True)
    ap.add_argument("--source", required=True)
    ap.add_argument("--workdir", required=True, help="where the mutated listings go")
    ap.add_argument("--jumps", help="objdump -r -j __jump_table output, passed on to flag_window.py")
    a = ap.parse_args()
    isa = fw.X86 if a.arch == "x86_64" else fw.Arm64
    calls = fw.call_lines(a.srcroot, a.source)
    text = open(a.disasm).read()
    lines = text.splitlines()

    # flag stores, as flag_window.py identifies them
    funcs = fw.disassemble(None, None, a.srcroot, isa.comment, text)
    if a.jumps:
        fw.apply_jumps(funcs, open(a.jumps).read())
    if isa is fw.Arm64:
        fw.track_consts(funcs)
    flags = {"lock": set(), "unlock": set()}
    for f in funcs:
        for i in f["insns"]:
            for kind, v in (("lock", 1), ("unlock", 0)):
                if isa.flag_store(i, v) and i["loc"][0] == a.source and i["loc"][1] in calls[kind]:
                    flags[kind].add((f["section"], i["addr"]))
    ent = entries(lines, isa, a.srcroot)
    byaddr = {(f["section"], i["addr"]): i for f in funcs for i in f["insns"]}

    base = [sys.executable, fw.__file__, "unused", "--arch", a.arch, "--srcroot", a.srcroot,
            "--source", a.source] + (["--jumps", a.jumps] if a.jumps else [])
    rc0 = subprocess.run(base + ["--disasm", a.disasm], capture_output=True).returncode
    print(f"original: flag_window exit {rc0}")
    ok = rc0 == 0
    os.makedirs(a.workdir, exist_ok=True)
    for mode in ("hoist", "sink"):
        new, what, addr = mutate(lines, ent, mode, flags, isa, byaddr)
        print(what)
        if new is None:
            ok = False
            continue
        path = os.path.join(a.workdir, f"{os.path.basename(a.disasm)}.{mode}")
        with open(path, "w") as f:
            f.write("\n".join(new) + "\n")
        r = subprocess.run(base + ["--disasm", path], capture_output=True, text=True)
        hits = [l for l in r.stdout.splitlines() if "\tUNEXPECTED\t" in l]
        named = [h for h in hits if addr in h.split("\t")[8].split()]
        print(f"  mutated: flag_window exit {r.returncode}, UNEXPECTED windows {len(hits)}, "
              f"naming the moved access {len(named)}")
        for h in hits:
            print("   ", h.split("\t")[0], h.split("\t")[8][:300])
        for h in r.stdout.splitlines():
            if "\tNO_WINDOW\t" in h or "UNCOVERED" in h:
                print("    not clean:", h[:300])
        good = r.returncode == 1 and len(named) >= 1
        ok &= good
        if good:
            os.remove(path)
        else:
            print(f"    kept {path}")
    for kind in ("lock", "unlock"):
        # a flag store that the line table puts on line 0 must be listed for review
        e = next((e for e in ent if (e["section"], e["addr"]) in flags[kind] and e["loc"]), None)
        if e is None:
            print(f"line0-{kind}: no flag store found")
            ok = False
            continue
        zero = re.sub(r":\d+( \(discriminator \d+\))?$", ":0", e["loc"][0])
        new = list(lines)
        new[e["n"]:e["n"] + 1] = [zero, lines[e["n"]], e["loc"][0]]
        path = os.path.join(a.workdir, f"{os.path.basename(a.disasm)}.line0-{kind}")
        with open(path, "w") as f:
            f.write("\n".join(new) + "\n")
        r = subprocess.run(base + ["--disasm", path], capture_output=True, text=True)
        listed = [l for l in r.stdout.splitlines()
                  if l.startswith("#   REVIEW ") and f" {hex(e['addr'])} " in l]
        print(f"line0-{kind}: '{e['mn']} {e['ops']}' at {e['section']}+{hex(e['addr'])} "
              f"({e['loc'][1]}:{e['loc'][2]}) put on line 0: flag_window exit {r.returncode}, "
              f"listed for review {len(listed)}")
        good = len(listed) == 1
        ok &= good
        if good:
            os.remove(path)
        else:
            print(f"    kept {path}")
    print("negative controls:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
