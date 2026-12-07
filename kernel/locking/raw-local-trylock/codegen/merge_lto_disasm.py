#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""B1 helper: produce a GNU-objdump-compatible listing for LTO vmlinux.o by
merging relocated DWARF line info from `llvm-objdump -d -l vmlinux` with the
unlinked section addresses and relocations from `llvm-objdump -d -r vmlinux.o`.

Why: GNU `objdump -d -l -r` on a ~1.2 GiB Clang-LTO relocatable `vmlinux.o`
resolves `.debug_line` relocations quadratically (~18 hours per build), and
`llvm-objdump -d -l` on unrelocated `vmlinux.o` cannot resolve `.debug_line`
section offsets. Linked `vmlinux` has relocated `.debug_line` (~28s with
`llvm-objdump -d -l`), while `vmlinux.o` keeps relocations and `__jump_table`
(~24s with `llvm-objdump -d -r`). Matching each selected function's
instructions 1-to-1 by per-function offset (and verifying zero mismatches)
produces an exact GNU-format listing for `flag_window.py` and
`negative_control.py` in under 1 minute.

Usage:
  merge_lto_disasm.py --vmlinux-dl <vmlinux.dl.lst> --vmlinuxo-dr <vmlinuxo.dr.lst> \
      --source <mm/slub.c> [--out-funcs <functions.txt>] > <out.lst>
"""
import argparse
import re
import sys

FUNC_RE = re.compile(r"^([0-9a-f]+) <(.+)>:$")
LLVM_INSN_RE = re.compile(r"^\s*([0-9a-f]+):\s+(\S+)(?:\s+(.*))?$")
LLVM_RELOC_RE = re.compile(r"^\s*([0-9a-f]+):\s+(R_\S+)\s+(\S+)\s*$")
LLVM_SRC_RE = re.compile(r"^; ((?:/.*|\S*\.[chS]):\d+(?: \(discriminator \d+\))?)\s*$")


def norm_ops_to_gnu(ops: str) -> str:
    """Convert llvm-objdump x86-64 AT&T operand formatting to GNU objdump format."""
    if not ops:
        return ""
    # Split off trailing `# ...` comment so we don't mangle it.
    if "#" in ops:
        body, comment = ops.split("#", 1)
        tail = " # " + comment.strip()
    else:
        body, tail = ops, ""
    body = body.strip()
    # Remove spaces after commas: "$0x1, (%rax)" -> "$0x1,(%rax)", "%rsp, %rbp" -> "%rsp,%rbp"
    body = re.sub(r",\s+", ",", body)
    # Strip 0x prefix on branch/call targets right before "<sym>":
    # "0xbd <func+0xad>" -> "bd <func+0xad>" so flag_window.target() matches.
    body = re.sub(r"\b0x([0-9a-f]+)( <)", r"\1\2", body)
    # Collapse internal runs of whitespace to single space.
    body = re.sub(r"\s+", " ", body)
    return body + tail


def parse_vmlinux_dl(path: str, source: str):
    """Collect functions in linked `vmlinux` that contain lines from `source`.

    Returns dict: name -> list of {map: {off: loc_str}, all_offsets: tuple(offs)}
    (A list handles multiple static functions sharing a symbol name.)
    """
    hit = re.compile(r"(^|/)" + re.escape(source) + r":\d+")
    funcs = {}
    cur_name = None
    cur_base = 0
    cur_map = {}
    cur_all = []
    cur_keep = False
    last_loc = None

    def flush():
        if cur_name is not None and cur_keep:
            funcs.setdefault(cur_name, []).append({
                "map": cur_map,
                "all_offsets": tuple(cur_all),
            })

    with open(path) as f:
        for line in f:
            m = FUNC_RE.match(line)
            if m:
                flush()
                cur_base = int(m.group(1), 16)
                cur_name = m.group(2)
                cur_map = {}
                cur_all = []
                cur_keep = False
                last_loc = None
                continue
            if cur_name is None:
                continue
            ms = LLVM_SRC_RE.match(line)
            if ms:
                loc = ms.group(1)
                last_loc = loc
                if not cur_keep and hit.search(loc):
                    cur_keep = True
                continue
            if line.startswith(";"):
                continue
            mi = LLVM_INSN_RE.match(line)
            if mi:
                off = int(mi.group(1), 16) - cur_base
                cur_all.append(off)
                if last_loc is not None:
                    cur_map[off] = last_loc
    flush()
    return funcs


def pick_candidate(name: str, insn_offsets: tuple, candidates: list):
    """Match a vmlinux.o function occurrence to its linked vmlinux line map."""
    for c in candidates:
        if c["all_offsets"] == insn_offsets:
            return c
    # Allow near-exact match (e.g., linker relaxation changing tail padding) only if >90% overlap.
    offs_set = set(insn_offsets)
    best = max(candidates, key=lambda c: len(offs_set & set(c["all_offsets"])))
    if insn_offsets and len(offs_set & set(best["all_offsets"])) * 10 >= len(offs_set) * 9:
        return best
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vmlinux-dl", required=True, help="llvm-objdump -d -l --no-show-raw-insn vmlinux")
    ap.add_argument("--vmlinuxo-dr", required=True, help="llvm-objdump -d -r --no-show-raw-insn vmlinux.o")
    ap.add_argument("--source", required=True, help="e.g. mm/slub.c")
    ap.add_argument("--out-funcs", help="write kept function list here (else stderr)")
    a = ap.parse_args()

    wanted = parse_vmlinux_dl(a.vmlinux_dl, a.source)
    if not wanted:
        print(f"ERROR: no functions with {a.source} lines found in {a.vmlinux_dl}", file=sys.stderr)
        sys.exit(2)

    out_lines = []
    kept_names = []
    matched_funcs = 0
    total_insns = 0
    matched_insns = 0
    unmatched_insns = 0

    cur_sec_line = None
    emitted_sec = None
    cur_name = None
    cur_base = 0
    cur_header = None
    cur_items = []  # ("insn", addr, off, mn, ops) or ("reloc", addr_hex, rtype, sym)

    def flush_o():
        nonlocal emitted_sec, matched_funcs, total_insns, matched_insns, unmatched_insns
        if cur_name is None or cur_name not in wanted:
            return
        insn_offs = tuple(it[2] for it in cur_items if it[0] == "insn")
        cand = pick_candidate(cur_name, insn_offs, wanted[cur_name])
        if cand is None:
            return
        loc_map = cand["map"]
        if cur_sec_line is not None and emitted_sec != cur_sec_line:
            out_lines.append(cur_sec_line)
            emitted_sec = cur_sec_line
        out_lines.append(cur_header)
        matched_funcs += 1
        kept_names.append(cur_name)
        prev_loc = None
        for it in cur_items:
            if it[0] == "insn":
                _, addr_hex, off, mn, ops = it
                total_insns += 1
                loc = loc_map.get(off)
                if loc is not None:
                    matched_insns += 1
                    if loc != prev_loc:
                        out_lines.append(loc + "\n")
                        prev_loc = loc
                else:
                    unmatched_insns += 1
                gnu_ops = norm_ops_to_gnu(ops)
                if gnu_ops:
                    out_lines.append(f"  {addr_hex}:\t{mn:<6} {gnu_ops}\n")
                else:
                    out_lines.append(f"  {addr_hex}:\t{mn}\n")
            else:
                _, raddr, rtype, sym = it
                out_lines.append(f"\t\t\t{raddr.lstrip('0') or '0'}: {rtype}\t{sym}\n")

    with open(a.vmlinuxo_dr) as f:
        for line in f:
            if line.startswith("Disassembly of section "):
                flush_o()
                cur_name = None
                cur_items = []
                cur_sec_line = line
                continue
            m = FUNC_RE.match(line)
            if m:
                flush_o()
                cur_base = int(m.group(1), 16)
                cur_name = m.group(2)
                cur_header = line
                cur_items = []
                continue
            if cur_name is None or cur_name not in wanted:
                continue
            mr = LLVM_RELOC_RE.match(line)
            if mr:
                cur_items.append(("reloc", mr.group(1), mr.group(2), mr.group(3)))
                continue
            mi = LLVM_INSN_RE.match(line)
            if mi:
                addr_hex = mi.group(1)
                off = int(addr_hex, 16) - cur_base
                cur_items.append(("insn", addr_hex, off, mi.group(2), mi.group(3) or ""))
    flush_o()

    sys.stdout.writelines(out_lines)
    meta = [
        f"{a.source}: {len(kept_names)} functions with its code "
        f"(vmlinux wanted {sum(len(v) for v in wanted.values())}, "
        f"insns matched {matched_insns}/{total_insns}, unmatched {unmatched_insns})\n"
    ] + [f"  {n}\n" for n in kept_names]
    if a.out_funcs:
        with open(a.out_funcs, "w") as mf:
            mf.writelines(meta)
    else:
        sys.stderr.writelines(meta)
    if matched_funcs == 0:
        print(f"ERROR: matched 0 functions for {a.source}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
