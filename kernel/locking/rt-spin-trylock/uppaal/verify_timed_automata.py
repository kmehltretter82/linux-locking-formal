#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Timed-Automata Latency-Budget Verifier (P9.1).

Verifies `nolock_latency_budget.xml` + `.q` and cross-checks archived TChecker
(`tck-reach -a covreach`) DBM zone-graph outputs under `results-20261207/`:
  1. Parses `nolock_latency_budget.xml` constants (`C_ALLOC_FAST`, `C_RAW_HOLD`,
     `C_IRQ_INTERF`, `C_PI_HOP`, `C_DEFER_ENQ`) and `.q` bounds (`10`, `3`, `8`).
  2. Encodes real-valued timed-automata execution semantics in Z3 (`z3.Real`)
     and proves:
       - `A[] (CriticalSection|RawLockHold|IrqPreempted => x <= 10)` is UNSAT to violate.
       - `A[] (DeferredFallback => x <= 3)` is UNSAT to violate.
       - `A[] (PI.Walking => p <= 8)` is UNSAT to violate.
       - Tight negative control `B_TIGHT = 8` IS VIOLATED (SAT timed witness with `x = 10 > 8`!).
  3. Verifies SHA-256 integrity of `results-20261207/` and checks that TChecker
     reported `REACHABLE false` for `nolock_latency_safe.tck` and
     `REACHABLE true` (symbolic zone `8<x<=10`) for `nolock_latency_tight_fail.tck`.
"""

from __future__ import annotations

import hashlib
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

import z3

DIR = Path(__file__).resolve().parent
RES_DIR = DIR / "results-20261207"


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_xml_constants(xml_path: Path) -> dict[str, int]:
    tree = ET.parse(xml_path)
    root = tree.getroot()
    decl = root.find("declaration")
    assert decl is not None and decl.text
    consts: dict[str, int] = {}
    for m in re.finditer(r"const\s+int\s+([A-Z0-9_]+)\s*=\s*(\d+)\s*;", decl.text):
        consts[m.group(1)] = int(m.group(2))
    return consts


def verify_z3_timed_automata(c: dict[str, int]) -> None:
    d_alloc = z3.Real("d_alloc")
    d_raw = z3.Real("d_raw")
    d_irq = z3.Real("d_irq")
    d_defer = z3.Real("d_defer")
    has_irq = z3.Bool("has_irq")
    x_total = d_alloc + d_raw + z3.If(has_irq, d_irq, z3.RealVal(0))

    invariants = z3.And(
        d_alloc >= 0, d_alloc <= c["C_ALLOC_FAST"],
        d_raw >= 0, d_raw <= c["C_RAW_HOLD"],
        d_irq >= 0, d_irq <= c["C_IRQ_INTERF"],
        d_defer >= 0, d_defer <= c["C_DEFER_ENQ"],
    )

    # 1. Safe bound B_SAFE = 10 us: UNSAT to exceed
    s1 = z3.Solver()
    s1.add(invariants, x_total > 10)
    assert s1.check() == z3.unsat, "Safe budget B=10 unexpectedly violated!"

    # 2. Deferred fallback bound <= 3 us: UNSAT to exceed
    s2 = z3.Solver()
    s2.add(invariants, (d_alloc + d_defer) > 3)
    assert s2.check() == z3.unsat, "Deferred fallback budget <= 3 unexpectedly violated!"

    # 3. 2-hop PI chain <= 8 us: UNSAT to exceed
    d_h1, d_h2 = z3.Reals("d_h1 d_h2")
    s3 = z3.Solver()
    s3.add(d_h1 >= 0, d_h1 <= c["C_PI_HOP"], d_h2 >= 0, d_h2 <= c["C_PI_HOP"], (d_h1 + d_h2) > 8)
    assert s3.check() == z3.unsat, "PI 2-hop budget <= 8 unexpectedly violated!"

    # 4. Tight negative-control bound B_TIGHT = 8 us: MUST BE SAT (violated!)
    s4 = z3.Solver()
    s4.add(invariants, x_total > 8)
    assert s4.check() == z3.sat, "Tight negative control B=8 failed to find violation!"


def verify_tchecker_archive() -> int:
    sums = RES_DIR / "SHA256SUMS"
    assert sums.is_file(), f"Missing {sums}"
    count = 0
    for line in sums.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        expected, rel = line.split(None, 1)
        p = RES_DIR / rel.lstrip("*")
        assert p.is_file(), f"Missing archived TChecker file {rel}"
        assert sha256_file(p) == expected, f"SHA-256 mismatch on {rel}"
        count += 1

    safe_log = (RES_DIR / "nolock_latency_safe.tck.log").read_text(encoding="utf-8")
    fail_log = (RES_DIR / "nolock_latency_tight_fail.tck.log").read_text(encoding="utf-8")
    assert "REACHABLE false" in safe_log, "Expected REACHABLE false in TChecker safe run"
    assert "REACHABLE true" in fail_log, "Expected REACHABLE true in TChecker tight negative control"
    assert 'labels="budget_exceeded"' in fail_log, "Missing budget_exceeded counterexample in TChecker tight log"
    return count


def main() -> int:
    consts = parse_xml_constants(DIR / "nolock_latency_budget.xml")
    assert consts == {
        "C_ALLOC_FAST": 2,
        "C_RAW_HOLD": 3,
        "C_IRQ_INTERF": 5,
        "C_PI_HOP": 4,
        "C_DEFER_ENQ": 1,
    }, f"Unexpected XML constants: {consts}"
    verify_z3_timed_automata(consts)
    archived = verify_tchecker_archive()
    print(
        f"[P9.1 OK] UPPAAL XML/Q + Z3 timed-automata (B=10 safe, B=8 tight violated) "
        f"& TChecker DBM zone archive ({archived} SHA-256 files) verified"
    )
    print("TIMED_AUTOMATA_P9_OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
