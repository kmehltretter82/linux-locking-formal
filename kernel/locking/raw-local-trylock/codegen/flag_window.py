#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Find memory accesses that a compiler placed between the preempt count and
the acquired flag of a !PREEMPT_RT local_trylock_t (v7.4-rc5).

    __local_trylock():  preempt_disable(); READ_ONCE(acquired); WRITE_ONCE(acquired, 1)
    __local_lock():     preempt_disable(); WRITE_ONCE(acquired, 1)
    __local_unlock():   WRITE_ONCE(acquired, 0); preempt_enable()

preempt_disable() and preempt_enable() contain barrier(), the flag stores
are volatile, and nothing else in between is a compiler barrier when
CONFIG_DEBUG_LOCK_ALLOC=n.  So a plain access of the critical section may be
emitted between the preempt-count increment and WRITE_ONCE(acquired, 1)
(window A), or between WRITE_ONCE(acquired, 0) and the decrement (window B).
An interrupt that arrives there finds the flag clear while the section is
in progress.

Windows follow control flow, not address order: window A is every
instruction on a path from a preempt-count increment to a lock's flag store,
window B every instruction on a path from an unlock's flag store to a
preempt-count decrement, without passing another preempt-count update or
flag store.  A jump with a relocation leaves the function and ends a path.

Input: an object built with debug info, disassembled with GNU objdump -d -l -r.
Each instruction gets the innermost source line of the line table.  A flag
store is a byte store of 1 (0) whose line is a local_lock()/local_trylock()
(local_unlock()) call in the object's source file: the macros expand there.
When the compiler merges two call sites, the line table names one of them;
a call line without a store of its own is checked to lie only in functions
that do have flag stores of that kind.
A window's memory access is expected if its line is that call line or lies
in the preempt/percpu/rwonce/compiler headers, or if it accesses the preempt
count (x86: a __preempt_count relocation; arm64: [xB, #off] with xB holding
current on every path and off the count's offset).  The last matters where
the compiler shares one preempt_enable() between the unlock and a failed
trylock, and the line table gives it the trylock's line.  Accesses to the stack frame
(%rsp; sp or the frame pointer x29) are listed apart: an interrupt runs on its
own stack and does not see the task's locals.  (%rbp) and [x29] count as
stack only in a function that sets up a frame pointer.  Any other access is reported.

Output (stdout, tab separated): one row per window and per flag store that no
window reaches, then comment lines: the call lines without a flag store of
their own (the compiler may merge identical unlock tails, and the line table
names one of the merged lines) and every other byte store of 0 or 1 through a
register, for review.  Exit status 0 if every window is clean and every flag
store is in a window, 1 if a window has an unexpected access, 2 if a flag
store is in no window or a function on a call line has no flag store of that
kind.
"""
import argparse
import os
import re
import subprocess
import sys

EXPECTED_HEADERS = re.compile(
    r"^(arch/[a-z0-9]+/include/asm/(preempt|percpu|current|thread_info|rwonce)\.h"
    r"|include/linux/(preempt|percpu|percpu-defs|compiler|compiler_types|local_lock_internal|local_lock)\.h"
    r"|include/asm-generic/(percpu|rwonce|preempt)\.h)$")

CALL_RE = {
    "lock": re.compile(r"\blocal_(try)?lock\(&"),
    "unlock": re.compile(r"\blocal_unlock\(&"),
}

FUNC = re.compile(r"^[0-9a-f]+ <(.+)>:$")
INSN = re.compile(r"^\s*([0-9a-f]+):\t(\S+)\s*(.*)$")
RELOC = re.compile(r"^\s*([0-9a-f]+): (R_\S+)\s+(\S+)$")
SRC = re.compile(r"^(/.*|\S*\.[chS]):(\d+)(?: \(discriminator \d+\))?$")


def norm(path, srcroot):
    p = os.path.normpath(path)
    r = os.path.normpath(srcroot) + "/"
    return p[len(r):] if p.startswith(r) else p


def call_lines(srcroot, relsrc):
    lines = {"lock": set(), "unlock": set()}
    with open(os.path.join(srcroot, relsrc)) as f:
        for n, text in enumerate(f, 1):
            code = text.split("//")[0]
            if code.lstrip().startswith("*"):
                continue
            for kind, rx in CALL_RE.items():
                if rx.search(code):
                    lines[kind].add(n)
    return lines


def disassemble(objdump, obj, srcroot, comment, text=None):
    out = text if text is not None else subprocess.run(
        [objdump, "-d", "-l", "-r", "--no-show-raw-insn", obj],
        check=True, capture_output=True, text=True).stdout
    funcs, cur, loc, section = [], None, ("?", 0), ""
    for line in out.splitlines():
        if line.startswith("Disassembly of section "):
            section = line.split()[-1].rstrip(":")
            continue
        m = FUNC.match(line)
        if m:
            cur = {"name": m.group(1), "section": section, "insns": []}
            funcs.append(cur)
            loc = ("?", 0)
            continue
        m = SRC.match(line)
        if m:
            loc = (norm(m.group(1), srcroot), int(m.group(2)))
            continue
        m = RELOC.match(line)
        if m and cur and cur["insns"]:
            cur["insns"][-1]["relocs"].append(m.group(3))
            continue
        m = INSN.match(line)
        if m and cur is not None:
            cur["insns"].append({"addr": int(m.group(1), 16), "mn": m.group(2),
                                 "ops": m.group(3).split(comment)[0].strip(),
                                 "loc": loc, "relocs": []})
    return funcs


class X86:
    comment = "#"

    @staticmethod
    def flow(i):
        """'stop', 'jump' (unconditional), 'cond', 'call' or 'next'."""
        mn = i["mn"]
        if mn.startswith(("ret", "ud2", "int3", "hlt")) or (mn.startswith("jmp") and "*" in i["ops"]):
            return "stop"
        if mn.startswith("jmp"):
            return "jump"
        if mn.startswith("j"):
            return "cond"
        if mn.startswith("call"):
            return "call"
        return "next"

    @staticmethod
    def mem(i):
        if i["mn"].startswith(("lea", "nop", "prefetch", "j", "call", "endbr")):
            return False
        return "(" in i["ops"] or "%gs:" in i["ops"]

    @staticmethod
    def has_fp(ins):
        return any(i["mn"].startswith("mov") and i["ops"] == "%rsp,%rbp" for i in ins)

    @staticmethod
    def stack(i, fp):
        return "(%rsp" in i["ops"] or (fp and "(%rbp)" in i["ops"])

    @staticmethod
    def preempt_access(i):
        return any("__preempt_count" in r for r in i["relocs"])

    @staticmethod
    def flag_store(i, value):
        return i["mn"] == "movb" and i["ops"].startswith(f"$0x{value},") and X86.mem(i)

    @staticmethod
    def preempt(i, inc, insns, k):
        if not any("__preempt_count" in r for r in i["relocs"]):
            return False
        mn = i["mn"]
        if inc:
            return mn.startswith("inc") or (mn.startswith("add") and i["ops"].startswith("$0x1,"))
        return mn.startswith("dec") or (mn.startswith("sub") and i["ops"].startswith("$0x1,"))


def target(i):
    # branch target address: the last hex number before "<"
    m = re.findall(r"\b([0-9a-f]+) <", i["ops"])
    return int(m[-1], 16) if m else None


class Arm64:
    comment = "//"

    @staticmethod
    def flow(i):
        mn = i["mn"]
        if mn in ("ret", "br", "brk", "udf", "eret"):
            return "stop"
        if mn == "b":
            return "jump"
        if mn.startswith(("b.", "cbz", "cbnz", "tbz", "tbnz")):
            return "cond"
        if mn in ("bl", "blr"):
            return "call"
        return "next"

    @staticmethod
    def mem(i):
        return "[" in i["ops"] and not i["mn"].startswith("prfm")

    @staticmethod
    def has_fp(ins):
        return any((i["mn"] == "mov" and i["ops"] == "x29, sp")
                   or (i["mn"] == "add" and i["ops"].startswith("x29, sp,")) for i in ins)

    @staticmethod
    def stack(i, fp):
        return "[sp" in i["ops"] or (fp and "[x29" in i["ops"])

    @staticmethod
    def preempt_access(i):
        # [xB, #off] with xB holding current and off the preempt count's offset
        for o in split_ops(i["ops"]):
            m = re.match(r"^\[x(\d+), #(0x[0-9a-f]+|\d+)\]$", o)
            if m and i.get("facts", {}).get(int(m.group(1))) == "current" \
                    and int(m.group(2), 0) in Arm64.preempt_offsets:
                return True
        return False

    # offsets of thread_info.preempt.count, learnt from stores the line table
    # attributes to asm/preempt.h (set by track_consts)
    preempt_offsets = set()

    @staticmethod
    def flag_store(i, value):
        if i["mn"] != "strb":
            return False
        reg = split_ops(i["ops"])[0]
        if value == 0:
            return reg == "wzr"
        return i.get("facts", {}).get(regnum(reg)) == ("const", 1)

    @staticmethod
    def count_store(i, inc, insns, k):
        """str wN, [xB, #off] whose wN was last written by add/sub wN, wM, #1.
        Returns (base register, offset) or None."""
        if i["mn"] != "str":
            return None
        ops = split_ops(i["ops"])
        if len(ops) != 2 or not ops[0].startswith("w"):
            return None
        m = re.match(r"^\[x(\d+), #(0x[0-9a-f]+|\d+)\]$", ops[1])
        if not m:
            return None
        n = regnum(ops[0])
        for j in range(k - 1, max(k - 5, -1), -1):
            p = insns[j]
            if n in arm64_writes(p):
                pops = split_ops(p["ops"])
                if p["mn"] == ("add" if inc else "sub") and pops[-1] in ("#0x1", "#1"):
                    return int(m.group(1)), int(m.group(2), 0)
                return None
            if Arm64.flow(p) != "next":
                return None
        return None

    @staticmethod
    def preempt(i, inc, insns, k):
        # __preempt_count_add/sub(1): ldr wN, [cur, #off]; add/sub wN, wN, #1; str wN, [cur, #off]
        # The str is the update.  Accepted if the line table puts it in
        # asm/preempt.h, or if its base register holds current (sp_el0) on
        # every path and off is the preempt count's offset: Clang may give
        # the inlined code the line of the local_unlock() call instead.
        cs = Arm64.count_store(i, inc, insns, k)
        if cs is None:
            return False
        base, off = cs
        if i["loc"][0].endswith("asm/preempt.h"):
            return True
        return i.get("facts", {}).get(base) == "current" and off in Arm64.preempt_offsets


def split_ops(ops):
    """Split an operand list at top-level commas ([x1, x2] stays one operand)."""
    out, depth, cur = [], 0, ""
    for ch in ops:
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def regnum(op):
    m = re.match(r"^[wx](\d+)$", op.strip())
    return int(m.group(1)) if m else None


NO_WRITE = ("cmp", "cmn", "tst", "ccmp", "ccmn", "fcmp", "fccmp", "msr", "prfm", "nop", "dmb", "dsb",
            "isb", "hint", "paciasp", "autiasp", "pacibsp", "autibsp", "bti", "yield", "wfe", "wfi",
            "sev", "sevl", "csdb", "esb", "dc", "ic", "tlbi", "at", "sb", "clrex", "brk", "udf")
LSE_LD = ("ldadd", "ldclr", "ldeor", "ldset", "ldsmax", "ldsmin", "ldumax", "ldumin", "swp")
EXCL_ST = ("stxr", "stlxr", "stxp", "stlxp")
CALL_CLOBBER = set(range(19)) | {30}


def arm64_writes(i):
    """General registers (by number) an arm64 instruction may write."""
    mn, ops = i["mn"], split_ops(i["ops"])
    if mn in ("bl", "blr"):
        return CALL_CLOBBER
    if Arm64.flow(i) != "next" or mn in NO_WRITE or not ops:
        return set()
    w = set()
    for o in ops:  # pre/post-index writeback writes the base
        m = re.match(r"^\[x(\d+)(, [^\]]*)?\](!)?$", o)
        if m and (m.group(3) or (o is ops[-2] if len(ops) > 2 else False)):
            w.add(int(m.group(1)))
    if mn.startswith("st") and not mn.startswith(EXCL_ST):
        return w
    if mn.startswith(LSE_LD):
        dst = [ops[1]] if len(ops) > 1 else []
    elif mn.startswith(("ldp", "ldnp", "ldxp", "ldaxp", "casp")):
        dst = ops[:2]
    else:
        dst = ops[:1]
    return w | {r for r in map(regnum, dst) if r is not None}


def track_consts(funcs):
    """arm64 must-dataflow over each function's control flow: i["facts"] maps
    a register number to ("const", value) or "current" (sp_el0) if it holds
    that on every path to the instruction.  Also learns Arm64.preempt_offsets."""
    for f in funcs:
        ins = f["insns"]
        if not ins:
            continue
        index = {i["addr"]: k for k, i in enumerate(ins)}
        state = [None] * len(ins)
        state[0] = {}
        work = [0]
        while work:
            k = work.pop()
            i, facts = ins[k], dict(state[k])
            ops = split_ops(i["ops"])
            for r in arm64_writes(i):
                facts.pop(r, None)
            d = regnum(ops[0]) if ops else None
            if i["mn"] in ("mov", "movz") and len(ops) == 2 and d is not None:
                if ops[1].startswith("#"):
                    try:
                        facts[d] = ("const", int(ops[1][1:], 0))
                    except ValueError:
                        pass
                elif ops[1] in ("wzr", "xzr"):
                    facts[d] = ("const", 0)
                elif regnum(ops[1]) is not None and regnum(ops[1]) in state[k]:
                    facts[d] = state[k][regnum(ops[1])]
            elif i["mn"] == "mrs" and len(ops) == 2 and ops[1] == "sp_el0" and d is not None:
                facts[d] = "current"
            for n in successors(Arm64, ins, k, index):
                old = state[n]
                new = dict(facts) if old is None else {r: v for r, v in old.items() if facts.get(r) == v}
                if new != old:
                    state[n] = new
                    work.append(n)
        for k, i in enumerate(ins):
            i["facts"] = state[k] or {}
    for f in funcs:
        for k, i in enumerate(f["insns"]):
            if i["loc"][0].endswith("asm/preempt.h"):
                for inc in (True, False):
                    cs = Arm64.count_store(i, inc, f["insns"], k)
                    if cs:
                        Arm64.preempt_offsets.add(cs[1])


def successors(isa, ins, k, index):
    i, kind = ins[k], isa.flow(ins[k])
    nxt = [k + 1] if k + 1 < len(ins) else []
    if kind == "stop":
        return []
    if kind in ("jump", "cond"):
        t = None if i["relocs"] else index.get(target(i))
        out = ([t] if t is not None else [])
        return out + (nxt if kind == "cond" else [])
    return nxt


def window(isa, ins, index, start, is_target, is_stop, limit):
    """Instructions on a path from start to a target, and the targets reached."""
    seen, stack = {start}, [start]
    while stack:
        k = stack.pop()
        if k != start and (is_target(k) or is_stop(k)):
            continue
        for n in successors(isa, ins, k, index):
            if n not in seen and len(seen) < limit:
                seen.add(n)
                stack.append(n)
    targets = {k for k in seen if k != start and is_target(k)}
    preds = {}
    for k in seen:
        if k != start and (is_target(k) or is_stop(k)):
            continue
        for n in successors(isa, ins, k, index):
            if n in seen:
                preds.setdefault(n, set()).add(k)
    back, stack = set(targets), list(targets)
    while stack:
        k = stack.pop()
        for p in preds.get(k, ()):
            if p not in back:
                back.add(p)
                stack.append(p)
    return sorted(back - targets - {start}), sorted(targets)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("obj")
    ap.add_argument("--arch", choices=["x86_64", "arm64"], required=True)
    ap.add_argument("--srcroot", required=True)
    ap.add_argument("--source", required=True, help="source file of the object, e.g. mm/slub.c")
    ap.add_argument("--objdump", default="objdump")
    ap.add_argument("--limit", type=int, default=400, help="most instructions in one window")
    ap.add_argument("--disasm", help="read this objdump -d -l -r --no-show-raw-insn output instead")
    a = ap.parse_args()

    isa = X86 if a.arch == "x86_64" else Arm64
    text = open(a.disasm).read() if a.disasm else None
    funcs = disassemble(a.objdump, a.obj, a.srcroot, isa.comment, text)
    if isa is Arm64:
        track_consts(funcs)
    calls = call_lines(a.srcroot, a.source)

    def flag(i, kind):
        return (isa.flag_store(i, 1 if kind == "lock" else 0)
                and i["loc"][0] == a.source and i["loc"][1] in calls[kind])

    rows, found, others = [], {"lock": set(), "unlock": set()}, []
    bad = unreached = 0
    per_func = {}  # function -> {"lock": n, "unlock": n, "lines": set of source lines}
    for f in funcs:
        ins = f["insns"]
        pf = per_func.setdefault((f["section"], f["name"]), {"lock": 0, "unlock": 0, "lines": set()})
        pf["lines"].update(i["loc"][1] for i in ins if i["loc"][0] == a.source)
        index = {i["addr"]: k for k, i in enumerate(ins)}
        fp = isa.has_fp(ins)
        inc = {k for k in range(len(ins)) if isa.preempt(ins[k], True, ins, k)}
        dec = {k for k in range(len(ins)) if isa.preempt(ins[k], False, ins, k)}
        sets = {k for k in range(len(ins)) if flag(ins[k], "lock")}
        clears = {k for k in range(len(ins)) if flag(ins[k], "unlock")}
        for k, i in enumerate(ins):
            for v in (0, 1):
                if isa.flag_store(i, v) and k not in sets | clears and re.search(r"(^|,)\s*\(%\w+\)$|\[x\d+\]$", i["ops"]):
                    others.append(f"{f['name']} {hex(i['addr'])} {i['mn']} {i['ops']} @{i['loc'][0]}:{i['loc'][1]}")
        pf["lock"] += len(sets)
        pf["unlock"] += len(clears)
        for kind in ("lock", "unlock"):
            for k in sets if kind == "lock" else clears:
                found[kind].add(ins[k]["loc"][1])
        flags = sets | clears
        reached = set()
        jobs = [("lock", s, lambda k: k in sets, lambda k: k in inc | dec | clears) for s in sorted(inc)]
        jobs += [("unlock", c, lambda k: k in dec, lambda k: k in inc | flags) for c in sorted(clears)]
        for kind, start, is_target, is_stop in jobs:
            body, targets = window(isa, ins, index, start, is_target, is_stop, a.limit)
            if not targets:
                continue
            fs = targets if kind == "lock" else [start]
            reached.update(fs)
            line = ins[fs[0]]["loc"][1]
            lines = {ins[t]["loc"][1] for t in fs}
            unexpected, stack = [], []
            for k in body:
                w = ins[k]
                if not isa.mem(w):
                    continue
                path, ln = w["loc"]
                if (path == a.source and ln in lines) or EXPECTED_HEADERS.match(path) \
                        or isa.preempt_access(w):
                    continue
                desc = f"{hex(w['addr'])} {w['mn']} {w['ops']} @{path}:{ln}"
                (stack if isa.stack(w, fp) else unexpected).append(desc)
            ncall = sum(isa.flow(ins[k]) == "call" for k in body)
            if unexpected:
                bad += 1
            rows.append((f["name"], f["section"], " ".join(hex(ins[t]["addr"]) for t in fs), kind,
                         " ".join(f"{a.source}:{ln}" for ln in sorted(lines)),
                         "UNEXPECTED" if unexpected else "clean",
                         str(sum(isa.mem(ins[k]) for k in body)), str(ncall), " | ".join(unexpected),
                         " | ".join(stack)))
        for k in sorted(flags - reached):
            unreached += 1
            rows.append((f["name"], f["section"], hex(ins[k]["addr"]),
                         "lock" if k in sets else "unlock", f"{a.source}:{ins[k]['loc'][1]}",
                         "NO_WINDOW", "", "", "", ""))

    print("function\tsection\tflag_store\tkind\tcall_lines\tverdict\tmem_accesses\tcalls\tunexpected\tstack_other_line")
    for r in rows:
        print("\t".join(r))
    missing = {k: sorted(calls[k] - found[k]) for k in calls}
    print(f"# windows: {sum(r[5] != 'NO_WINDOW' for r in rows)} "
          f"(lock {sum(r[3] == 'lock' and r[5] != 'NO_WINDOW' for r in rows)}, "
          f"unlock {sum(r[3] == 'unlock' and r[5] != 'NO_WINDOW' for r in rows)}); "
          f"unexpected: {bad}; flag stores in no window: {unreached}; "
          f"windows with stack accesses of other lines: {sum(bool(r[9]) for r in rows)}")
    print(f"# call lines in {a.source}: lock {sorted(calls['lock'])}, unlock {sorted(calls['unlock'])}")
    print(f"# call lines without a flag store of their own: lock {missing['lock']}, unlock {missing['unlock']}")
    uncovered = 0
    for kind in ("lock", "unlock"):
        for ln in missing[kind]:
            fs = [(name, pf[kind]) for (sec, name), pf in per_func.items() if ln in pf["lines"]]
            zero = [n for n, c in fs if c == 0]
            uncovered += len(zero)
            print(f"#   {kind} {a.source}:{ln}: in " + (", ".join(f"{n} ({c} {kind} flag stores)" for n, c in fs)
                                                     or "no function (inlined nowhere or merged)")
                  + (" UNCOVERED" if zero else ""))
    if isa is Arm64:
        print(f"# arm64 preempt count offsets learnt from asm/preempt.h lines: {sorted(Arm64.preempt_offsets)}")
    print(f"# other byte stores of 0 or 1 through a register: {len(others)}")
    for o in others:
        print(f"#   {o}")
    if bad:
        sys.exit(1)
    if unreached or uncovered:
        sys.exit(2)


if __name__ == "__main__":
    main()
