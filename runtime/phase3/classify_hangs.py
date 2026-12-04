#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Classify P3 hang captures (boot-NN.gdb.txt from run_x86_qemu.py).

For every CPU the first backtrace gives the raw spinlock it spins on and the
function that takes it.  The rt_mutex and scheduler functions in the table
below say which other locks that CPU holds at that point.  The BPF program's
own caller is not visible (GDB stops at the JIT frame); --bpf-holds names
what that caller holds by construction of the harness.

Patterns, matched on lock addresses across CPUs:
  TRYLOCK_ABBA  a CPU in BPF-driven kmalloc_nolock() spins in
                rt_mutex_slowtrylock() on a wait_lock that another CPU holds
                while that CPU spins on a pi_lock or an rq lock.
  UNLOCK_ABBA   the same, but the BPF CPU took the rtmutex with a trylock and
                spins in rt_mutex_slowunlock() on its wait_lock.
  UNLOCK_WAKE   the BPF CPU's rt_spin_unlock() wakes the top waiter and spins
                in try_to_wake_up() on that task's pi_lock (rc3 boot-09).
  OTHER         none of these.
"""
import argparse
import re
from pathlib import Path

HDR = re.compile(r"Thread (\d+) \(Thread 1\.\d+ \(CPU#(\d+) \[(\w+) *\]\)\):")
FRAME = re.compile(r"#(\d+)\s+(?:0x[0-9a-f]+ in )?(\S+) \((.*)")
ARG = re.compile(r"(\w+)=(?:\w+@entry=)?(0x[0-9a-f]+)")
WRAPPERS = {
    "virt_spin_lock", "queued_spin_lock_slowpath", "queued_spin_lock",
    "do_raw_spin_lock", "__raw_spin_lock_irqsave", "_raw_spin_lock_irqsave",
    "__raw_spin_lock", "_raw_spin_lock", "_raw_spin_lock_nested",
    "__raw_spin_lock_irq", "_raw_spin_lock_irq", "raw_spin_rq_lock_nested",
    "raw_spin_rq_lock", "class_raw_spinlock_irqsave_constructor",
    "native_pause", "cpu_relax", "arch_atomic_read", "raw_atomic_read",
    "atomic_read",
}
BPF = {"bpf_task_storage_get", "____bpf_task_storage_get",
       "bpf_local_storage_update", "bpf_map_kmalloc_nolock"}


def parse(text):
    cpus, cur = {}, None
    for line in text.splitlines():
        m = HDR.match(line)
        if m:
            cur = int(m.group(2))
            if cur in cpus:          # later commands repeat the headers
                cur = None
            else:
                cpus[cur] = {"state": m.group(3), "frames": []}
            continue
        m = FRAME.match(line)
        if m and cur is not None:
            args = dict(ARG.findall(m.group(3).split(") at ")[0]))
            cpus[cur]["frames"].append((m.group(2), {k: int(v, 16) for k, v in args.items()}))
    return cpus


def describe(fr, pi_off, rq_off):
    """Return (wants, holds, kind) for one CPU's frames."""
    names = [f for f, _ in fr]
    if not fr:
        return None, [], "empty"
    if names[0] in ("pv_native_safe_halt", "default_idle", "arch_safe_halt"):
        return None, [], "idle"
    if "csd_lock_wait" in names[:2]:
        return None, [], "csd_lock_wait"
    spin = next((a["lock"] for f, a in fr[:8]
                 if f in ("virt_spin_lock", "queued_spin_lock_slowpath") and "lock" in a), None)
    if spin is None:
        return None, [], "running"
    i = next((k for k, (f, _) in enumerate(fr) if f not in WRAPPERS), len(fr))
    acq, a = fr[i] if i < len(fr) else ("?", {})
    rest = {f: args for f, args in fr[i:i + 6]}
    holds = []
    if acq in ("rt_mutex_slowtrylock", "rtlock_slowlock", "rt_mutex_slowunlock"):
        kind = {"rt_mutex_slowtrylock": "trylock", "rtlock_slowlock": "lock",
                "rt_mutex_slowunlock": "unlock"}[acq]
        if acq == "rt_mutex_slowunlock":
            holds.append(("owns", a.get("lock")))
        return ("wait_lock", spin), holds, kind
    if acq == "try_to_take_rt_mutex":
        holds.append(("wait_lock", a.get("lock")))
        return ("pi_lock", spin), holds, "take"
    if acq == "task_blocks_on_rt_mutex":
        holds.append(("wait_lock", a.get("lock")))
        return ("pi_lock", spin), holds, "block"
    if acq == "___task_rq_lock" and "rt_mutex_setprio" in rest:
        p = rest["rt_mutex_setprio"].get("p")
        L = rest.get("rt_mutex_adjust_prio", {}).get("lock")
        holds += [("wait_lock", L), ("pi_lock", p + pi_off if p else None)]
        return ("rq_lock", spin), holds, "setprio"
    if acq == "try_to_wake_up":
        p = a.get("p")
        kind = "unlock_wake" if "rt_mutex_wake_up_q" in names[i:i + 4] else "wake"
        ok = p is not None and spin == p + pi_off
        return ("pi_lock" if ok else "lock?", spin), [("wakee", p)], kind
    return ("lock?", spin), [], acq


def classify(text, pi_off, rq_off):
    cpus = parse(text)
    info = {}
    for c, d in cpus.items():
        wants, holds, kind = describe(d["frames"], pi_off, rq_off)
        bpf = any(f in BPF for f, _ in d["frames"])
        info[c] = {"wants": wants, "holds": holds, "kind": kind, "bpf": bpf}
    held = {}
    for c, d in info.items():
        for what, addr in d["holds"]:
            if what in ("wait_lock", "pi_lock") and addr:
                held.setdefault(addr, []).append(c)
    tags = []
    for c, d in info.items():
        if not d["bpf"] or not d["wants"]:
            continue
        what, addr = d["wants"]
        if what == "wait_lock" and d["kind"] in ("trylock", "unlock"):
            for y in held.get(addr, []):
                if y != c and info[y]["wants"] and info[y]["wants"][0] in ("pi_lock", "rq_lock"):
                    tags.append(f"{'TRYLOCK' if d['kind'] == 'trylock' else 'UNLOCK'}_ABBA"
                                f"(bpf=CPU#{c},holder=CPU#{y}:{info[y]['kind']}->{info[y]['wants'][0]})")
        if d["kind"] == "unlock_wake" and what == "pi_lock":
            others = [y for y in held.get(addr, []) if y != c]
            tags.append(f"UNLOCK_WAKE(bpf=CPU#{c},pi_lock_holder="
                        f"{'CPU#%d' % others[0] if others else 'not on any other stack'})")
    return tags or ["OTHER"], info


def fmt(d):
    w = d["wants"]
    s = d["kind"] + (" [bpf]" if d["bpf"] else "")
    if w:
        s += f" wants {w[0]} {w[1]:#x}"
    if d["holds"]:
        s += " holds " + ", ".join(f"{k} {v:#x}" if v else k for k, v in d["holds"])
    return s


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pi-off", type=lambda x: int(x, 0), required=True,
                    help="offsetof(struct task_struct, pi_lock) for this kernel")
    ap.add_argument("--rq-off", type=lambda x: int(x, 0), default=0x48)
    ap.add_argument("--bpf-holds", default="",
                    help="what the BPF program's caller holds, for the report")
    ap.add_argument("-v", action="store_true", help="print every CPU")
    ap.add_argument("dirs", nargs="+")
    o = ap.parse_args()
    for d in o.dirs:
        for f in sorted(Path(d).rglob("*.gdb.txt")):
            tags, info = classify(f.read_text(errors="replace"), o.pi_off, o.rq_off)
            print(f"{f}: {' '.join(tags)}")
            if o.v or tags == ["OTHER"]:
                for c in sorted(info):
                    print(f"    CPU#{c}: {fmt(info[c])}")
    if o.bpf_holds:
        print(f"(BPF caller holds, by construction: {o.bpf_holds})")


if __name__ == "__main__":
    main()
