#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Exhaustive bounded CBMC matrix for the imported v7.4-rc5 range_tree.c.

CBMC's points-to set grows prohibitively when several possible tree topologies
are encoded in one invocation.  This runner partitions the same finite proof
obligation by initial bitmap and operation arguments.  Allocation failure stays
nondeterministic inside each case.  Every invocation checks pointer/bounds
safety, the reference oracles, and successful loop unwinding.

This check uses shim_cbmc's semantic (unbalanced) tree implementation.  It does
not replace the separate host differential test of the actual lib/rbtree.c.
"""

from __future__ import annotations

import concurrent.futures
import hashlib
import json
import os
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
HARNESS = ROOT / "models/bpf-arena/kernel_range_tree_cbmc.c"
UNIVERSE = 5
UNWIND = 10
MAX_WORKERS = 4

INPUTS = [Path(__file__), HARNESS]
for input_dir in (
    ROOT / "models/bpf-arena/kernel_v74rc5/include",
    ROOT / "models/bpf-arena/kernel_v74rc5/kernel/bpf",
    ROOT / "models/bpf-arena/shim",
    ROOT / "models/bpf-arena/shim_cbmc",
):
    INPUTS.extend(sorted(path for path in input_dir.rglob("*") if path.is_file()))

INCLUDES = [
    ROOT / "models/bpf-arena/shim_cbmc",
    ROOT / "models/bpf-arena/kernel_v74rc5/include",
    ROOT / "models/bpf-arena/shim",
    ROOT / "models/bpf-arena/kernel_v74rc5/kernel/bpf",
]


@dataclass(frozen=True)
class Case:
    mask: int
    op: int
    start: int | None = None
    length: int | None = None

    def identifier(self) -> str:
        parts = [f"mask={self.mask:02d}", f"op={self.op}"]
        if self.start is not None:
            parts.append(f"start={self.start}")
        if self.length is not None:
            parts.append(f"len={self.length}")
        return ",".join(parts)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_cases() -> list[Case]:
    cases: list[Case] = []
    for mask in range(1 << UNIVERSE):
        for op in (0, 1):
            for start in range(UNIVERSE):
                for length in range(1, UNIVERSE - start + 1):
                    cases.append(Case(mask, op, start, length))
        for length in range(1, UNIVERSE + 1):
            cases.append(Case(mask, 2, length=length))
        cases.append(Case(mask, 3))
    return cases


def properties(payload: list[Any]) -> list[dict[str, Any]]:
    result: list[dict[str, Any]] = []
    for entry in payload:
        if not isinstance(entry, dict):
            continue
        if "property" in entry and "status" in entry:
            result.append(entry)
        nested = entry.get("result")
        if isinstance(nested, list):
            result.extend(
                item
                for item in nested
                if isinstance(item, dict) and "property" in item and "status" in item
            )
    return result


def verify_case(cbmc: str, case: Case) -> tuple[str, int, int]:
    cmd = [cbmc, str(HARNESS)]
    for include in INCLUDES:
        cmd.extend(["-I", str(include)])
    cmd.extend([f"-DINIT_MASK={case.mask}", f"-DTEST_OP={case.op}"])
    if case.start is not None:
        cmd.append(f"-DTEST_START={case.start}")
    if case.length is not None:
        cmd.append(f"-DTEST_LEN={case.length}")
    cmd.extend(
        [
            "--bounds-check",
            "--pointer-check",
            "--unwind",
            str(UNWIND),
            "--unwinding-assertions",
            "--drop-unused-functions",
            "--slice-formula",
            "--verbosity",
            "4",
            "--json-ui",
        ]
    )

    proc = subprocess.run(
        cmd,
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=60,
    )
    try:
        payload = json.loads(proc.stdout)
    except Exception as exc:
        raise RuntimeError(
            f"{case.identifier()}: invalid CBMC JSON (rc={proc.returncode}): "
            f"{(proc.stderr or proc.stdout)[-500:]}"
        ) from exc

    statuses = [
        entry.get("cProverStatus")
        for entry in payload
        if isinstance(entry, dict) and "cProverStatus" in entry
    ]
    props = properties(payload)
    bad = [
        (item.get("property"), item.get("status"), item.get("description"))
        for item in props
        if str(item.get("status", "")).upper() != "SUCCESS"
    ]
    unwind_count = sum(".unwind." in str(item.get("property", "")) for item in props)

    if proc.returncode != 0 or statuses != ["success"] or not props or bad:
        raise RuntimeError(
            f"{case.identifier()}: verification failed: rc={proc.returncode}, "
            f"status={statuses}, properties={len(props)}, bad={bad[:5]}, "
            f"stderr={proc.stderr[-300:]}"
        )
    return case.identifier(), len(props), unwind_count


def main() -> int:
    cbmc = os.environ.get("CBMC") or shutil.which("cbmc")
    if not cbmc:
        raise RuntimeError("CBMC was not found in PATH and CBMC is not set")
    for path in INPUTS:
        if not path.is_file():
            raise RuntimeError(f"required verification input is missing: {path}")

    cases = build_cases()
    case_digest = hashlib.sha256(
        ("\n".join(case.identifier() for case in cases) + "\n").encode()
    ).hexdigest()
    input_digests = {str(path.relative_to(ROOT)): sha256_file(path) for path in INPUTS}

    total_properties = 0
    total_unwind = 0
    completed: list[str] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=MAX_WORKERS) as executor:
        futures = {executor.submit(verify_case, cbmc, case): case for case in cases}
        try:
            for future in concurrent.futures.as_completed(futures):
                identifier, prop_count, unwind_count = future.result()
                completed.append(identifier)
                total_properties += prop_count
                total_unwind += unwind_count
        except Exception:
            for future in futures:
                future.cancel()
            raise

    if len(completed) != len(cases):
        raise RuntimeError(f"matrix incomplete: completed {len(completed)} of {len(cases)}")
    if total_unwind == 0:
        raise RuntimeError("matrix emitted no unwinding properties")

    summary = {
        "cbmc_version": subprocess.check_output([cbmc, "--version"], text=True).strip(),
        "universe": UNIVERSE,
        "initial_masks": 1 << UNIVERSE,
        "cases": len(cases),
        "properties": total_properties,
        "unwinding_properties": total_unwind,
        "unwind_bound": UNWIND,
        "case_set_sha256": case_digest,
        "inputs": input_digests,
        "scope": "unmodified range_tree.c with shim_cbmc semantic trees; not lib/rbtree.c",
    }
    print(json.dumps(summary, sort_keys=True))
    print(
        "KERNEL_RANGE_TREE_CBMC_MATRIX_OK "
        f"cases={len(cases)} properties={total_properties} "
        f"unwinding={total_unwind} masks={1 << UNIVERSE}"
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"KERNEL_RANGE_TREE_CBMC_MATRIX_FAILED: {exc}", file=sys.stderr)
        sys.exit(1)
