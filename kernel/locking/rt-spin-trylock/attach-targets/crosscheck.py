#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""P3.8 cross-check: every function that ran with a lock of the set held in
the recorded evidence must be on the list of attach_closure.py.

Evidence, all from v7.4-rc5 PREEMPT_RT kernels built with GCC (the list is
for the Clang build of the same source, so a function GCC kept out of line
may be inlined there; such frames are counted apart):

  lockdep  every "possible circular locking dependency" report in the boot
           logs given.  (1) The held-lock list names, for each held lock,
           the function that took it ("at: f+0x.."); if f is on the
           report's backtrace, every frame inside f ran with that lock
           held.  (2) In the dependency chain, trace #k (k >= 1) took the
           lock of #k while the lock of #(k-1) was held, and trace #0 took
           the new lock while the held one was; the lock primitive called
           and the function that called it ran with that lock held.
  gdb      every GDB capture given.  GDB cannot unwind through a JIT-compiled
           BPF program, so a BPF CPU's stack ends in a helper followed by
           "??".  The programs of these runs are on tp_btf/sched_switch (rq
           lock), sched_waking (pi_lock) and hrtimer_start (hrtimer base
           lock), so every frame up to the helper ran under a lock of the
           set.  In a thread with rt_mutex_setprio(), that function and every
           frame inside it ran under wait_lock and pi_lock (its callers
           hold both, rtmutex.c).
Frames inside the lock primitive (lockdep's own functions) and BPF
programs (bpf_prog_*) are not kernel functions of the list and are skipped.

usage: crosscheck.py <attach_closure outdir> --logs LOG... --gdb CAPTURE...
"""
import collections
import re
import sys
from pathlib import Path

SET = re.compile(r"^(_T->lock|.*wait_lock|&pi_futex_key|&p->pi_lock|&rq->__lock(/1)?|"
                 r"&cfs_rq->removed\.lock|hrtimer_bases\.lock|&mm->mm_cid\.lock|&cfs_b->lock|"
                 r"&dl_b->lock|&cp->lock|&rd->rto_lock|&____s->seqcount)$")
TS = re.compile(r"^\[ *\d+\.\d+\] ?")
FRAME = re.compile(r"^\s*(?:\? )?([A-Za-z_][\w.]*)\+0x[0-9a-f]+/0x[0-9a-f]+")
PRIM = re.compile(r"^(_raw_spin_(lock|trylock)\w*|lock_acquire|__lock_acquire)$")


def norm(f):
    return f.split("@")[0].split(".")[0]


def lockname(s):
    m = re.search(r"\(([^)]*)\)\{", s)
    return m.group(1) if m else None


def parse_reports(path):
    """Yield (kind, held lock, [frames]) items from one boot log."""
    L = [TS.sub("", l.rstrip("\r\n")) for l in open(path, errors="replace")]
    i = 0
    while i < len(L):
        if "WARNING: possible circular locking dependency detected" not in L[i]:
            i += 1
            continue
        j = i
        holding = None
        traces = {}   # k -> (lock, frames)
        held = []     # (lock, at function)
        back = []
        mode = None
        k = None
        while j < len(L) and j < i + 400:
            s = L[j]
            if s.startswith("but task is already holding lock:"):
                holding = lockname(L[j + 1])
            m = re.match(r"^-> #(\d+) \((.*)\)\{", s)
            if m:
                k = int(m.group(1))
                traces[k] = (m.group(2), [])
                mode = "trace"
            elif s.startswith("other info that might help"):
                mode = None
            elif re.match(r"^locks held by ", s):
                mode = "held"
            elif mode == "held" and re.match(r"^ #\d+: ", s):
                at = re.search(r"at: ([\w.]+)\+0x", s)
                held.append((lockname(s), at.group(1) if at else None))
            elif s.startswith("stack backtrace:"):
                mode = "back"
            elif mode in ("trace", "back"):
                f = FRAME.match(s)
                if f and not s.lstrip().startswith("?"):
                    (traces[k][1] if mode == "trace" else back).append(f.group(1))
                elif mode == "back" and (s.strip().startswith("</TASK>") or "---[ end trace" in s):
                    break
            j += 1
        n = max(traces) if traces else -1
        for kk, (lk, frames) in traces.items():
            hl = holding if kk == 0 else traces.get(kk - 1, (None,))[0]
            if hl and SET.match(hl):
                p = [x for x in range(len(frames)) if PRIM.match(frames[x])]
                if p:
                    q = max(p)
                    inner = frames[:q + 1]
                    caller = frames[q + 1] if q + 1 < len(frames) else None
                    yield ("lockdep-chain", hl, [f for f in inner if f.startswith("_raw_spin")] +
                           ([caller] if caller else []), frames[q + 2:])
        for (lk, at) in held:
            if lk and SET.match(lk) and at and at in back:
                p = [x for x in range(len(back)) if PRIM.match(back[x])]
                start = max(p) + 1 if p else 0
                inner = [f for f in back[start:back.index(at)] if not f.startswith("bpf_prog_")]
                pr = [f for f in back[:start] if f.startswith("_raw_spin")]
                yield ("lockdep-held", lk, pr + inner, back[back.index(at):])
        i = j + 1


def parse_gdb(path):
    threads = []
    cur = None
    for l in open(path, errors="replace"):
        if l.startswith("Thread "):
            cur = []
            threads.append(cur)
            continue
        m = re.match(r"^#\d+\s+(?:0x[0-9a-f]+ in )?([A-Za-z_][\w.]*|\?\?) \(", l)
        if m and cur is not None:
            cur.append(m.group(1))
    for t in threads:
        # GDB stops at the JIT code: the outermost known frame is the helper.
        k = len(t) - 1
        while k >= 0 and t[k] == "??":
            k -= 1
        if 0 <= k < len(t) - 1 and t[k].startswith("bpf_"):
            yield ("gdb-bpf", "set", t[:k + 1], [])
        if "rt_mutex_setprio" in t:
            yield ("gdb-setprio", "wait_lock", t[:t.index("rt_mutex_setprio") + 1],
                   t[t.index("rt_mutex_setprio") + 1:])


def main():
    out = Path(sys.argv[1])
    names = {l.strip() for l in open(out / "all-functions.txt")}
    args = sys.argv[2:]
    logs = args[args.index("--logs") + 1:args.index("--gdb")] if "--logs" in args else []
    gdbs = args[args.index("--gdb") + 1:] if "--gdb" in args else []
    under, core = set(), set()
    rows = [l.rstrip("\n").split("\t") for l in open(out / "functions.tsv")]
    col = {c: i for i, c in enumerate(rows[0])}
    for r in rows[1:]:
        if r[col["fentry_under_lock"]] == "yes":
            under.add(r[0])
        if r[col["core_tier"]] == "yes":
            core.add(r[0])
    holders = {l.split("\t")[0] for l in list(open(out / "holders.tsv"))[1:]}
    import gzip
    edges = set()
    with gzip.open(out / "call-edges.tsv.gz", "rt") as fe:
        next(fe)
        for l in fe:
            a, b, _ = l.rstrip("\n").split("\t")
            edges.add((norm(a), norm(b)))
    normnames = collections.defaultdict(set)
    for n in names:
        normnames[norm(n)].add(n)
    res = collections.Counter()
    miss = collections.defaultdict(set)
    absent = collections.defaultdict(set)
    seen = collections.defaultdict(set)
    miss_core = collections.defaultdict(set)
    other_edge = collections.defaultdict(set)
    items = 0
    for src in [(p, parse_reports) for p in logs] + [(p, parse_gdb) for p in gdbs]:
        path, fn = src
        for kind, lk, frames, context in fn(path):
            items += 1
            for i, f in enumerate(frames):
                # The function that called the lock primitive in a chain
                # trace ran with the lock held at that call: on the list,
                # or calling out with the count raised.
                is_caller = kind == "lockdep-chain" and i == len(frames) - 1
                cands = normnames.get(norm(f), set())
                if not cands:
                    absent[f].add(kind)
                    res["not a function in the Clang build"] += 1
                    continue
                # The next frame out that is a function in the Clang build:
                # if it does not call f there, the GCC call is inlined
                # differently and the Clang build never runs f from it.
                # (GDB repeats a name for an inlined frame inside its own
                # out-of-line copy: skip frames of the same name.)
                caller = next((c for c in frames[i + 1:] + context
                               if norm(c) in normnames and norm(c) != norm(f)), None)
                no_edge = caller is not None and (norm(caller), norm(f)) not in edges
                ok = any(c in under for c in cands) or (is_caller and any(c in holders for c in cands))
                okc = any(c in core for c in cands) or (is_caller and any(c in holders for c in cands))
                seen[f].add(kind)
                if not ok and no_edge:
                    res["not on the list, and its GCC caller does not call it in the Clang build"] += 1
                    other_edge[f].add(f"{caller}->{f}")
                    continue
                res["on the list" if ok else "MISSING"] += 1
                res["also in the core tier" if okc else "not in the core tier"] += 1
                if not okc:
                    miss_core[f].add(kind)
                if not ok:
                    miss[f].add(f"{kind}:{lk}:{Path(path).parent.name}/{Path(path).name}")
    with open(out / "crosscheck.txt", "w") as fo:
        fo.write(f"evidence items: {items}; frame checks: {dict(res)}\n")
        fo.write(f"distinct functions checked: {len(seen)}; not in the Clang build: {len(absent)}\n\n")
        fo.write("MISSING (ran with a lock of the set held, not on the list):\n")
        for f in sorted(miss):
            fo.write(f"  {f}  {sorted(miss[f])[:3]}\n")
        fo.write("\nNot on the list; the GCC call into it does not exist in the Clang build:\n")
        for f in sorted(other_edge):
            fo.write(f"  {f}  {sorted(other_edge[f])}\n")
        fo.write("\nOn the list but not in the core tier:\n")
        for f in sorted(miss_core):
            fo.write(f"  {f}  {sorted(miss_core[f])}\n")
        fo.write("\nNot a function in the Clang build (inlined or absent there):\n")
        for f in sorted(absent):
            fo.write(f"  {f}  {sorted(absent[f])}\n")
        fo.write("\nChecked and on the list:\n")
        for f in sorted(set(seen) - set(miss)):
            fo.write(f"  {f}  {sorted(seen[f])}\n")
    print((out / "crosscheck.txt").read_text()[:3000])
    return 1 if miss else 0


if __name__ == "__main__":
    raise SystemExit(main())
