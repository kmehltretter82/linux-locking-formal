#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Machine-readable classification of the P3.2.2 Cfg10 hang captures.

Uses classify_hangs.py for the per-CPU reading of each boot-NN.gdb.txt and
adds, for every UNLOCK_ABBA/TRYLOCK_ABBA match, whether the rq lock the
holder spins on in rt_mutex_setprio() is the BPF vCPU's own rq lock
(<rq0> + cpu * <stride>, runqueues being per-CPU at a fixed stride in these
nokaslr guests), and the SLUB function whose unlock the BPF vCPU is in.

usage: cfg10_hang_table.py --pi-off OFF --rq0 ADDR [--stride 0x80000] DIR...
Prints TSV on stdout.
"""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import classify_hangs as ch  # noqa: E402

SLUB = ("barn_replace_empty_sheaf", "get_from_partial_node", "alloc_from_new_slab",
        "__refill_objects", "refill_objects", "get_partial_node", "__pcs_replace_empty_main",
        "alloc_single_from_partial", "free_to_partial_list", "__slab_free")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--pi-off", type=lambda x: int(x, 0), required=True)
    ap.add_argument("--rq0", type=lambda x: int(x, 0), required=True)
    ap.add_argument("--stride", type=lambda x: int(x, 0), default=0x80000)
    ap.add_argument("dirs", nargs="+")
    o = ap.parse_args()
    print("capture\tpattern\tbpf_cpu\tbpf_kind\tbpf_wants_wait_lock\tslub_function\t"
          "holder_cpu\tholder_kind\tholder_holds_wait_lock\tholder_wants\tholder_wants_addr\t"
          "bpf_cpu_rq_lock\twants_bpf_cpu_rq_lock\tother_cpus")
    for d in o.dirs:
        for f in sorted(Path(d).rglob("*.gdb.txt")):
            text = f.read_text(errors="replace")
            tags, info = ch.classify(text, o.pi_off, 0x48)
            frames = {c: [n for n, _ in v["frames"]] for c, v in ch.parse(text).items()}
            name = f"{f.parent.name}/{f.name}"
            if tags == ["OTHER"]:
                print(f"{name}\tOTHER" + "\t-" * 12)
                continue
            for t in tags:
                pat = t.split("(")[0]
                bpf = int(t.split("bpf=CPU#")[1].split(",")[0])
                hol = t.split("CPU#")[2].split(":")[0] if "holder=CPU#" in t else "-"
                b = info[bpf]
                slub = next((n for n in frames[bpf] if n in SLUB), "?")
                row = [name, pat, str(bpf), b["kind"], hex(b["wants"][1]), slub]
                if hol != "-":
                    h = info[int(hol)]
                    hw = dict(h["holds"]).get("wait_lock")
                    rq = o.rq0 + bpf * o.stride
                    row += [hol, h["kind"], hex(hw) if hw else "-", h["wants"][0], hex(h["wants"][1]),
                            hex(rq), "yes" if h["wants"] == ("rq_lock", rq) else "no"]
                else:
                    row += ["-"] * 7
                others = [f"CPU#{c}:{info[c]['kind']}" for c in sorted(info)
                          if c not in (bpf, int(hol) if hol != "-" else -1)]
                row.append(",".join(others))
                print("\t".join(row))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
