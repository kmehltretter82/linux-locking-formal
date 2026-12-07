#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Exhaustive bounded CBMC matrix for the imported v7.4-rc5 range_tree.c.

CBMC's points-to set grows prohibitively when several possible tree topologies
are encoded in one invocation.  This runner partitions the same finite proof
obligation by initial bitmap and operation arguments.  Allocation failure stays
nondeterministic inside each case.  Every invocation checks pointer/bounds
safety, the reference oracles, and successful loop unwinding.

By default this check uses shim_cbmc's semantic (unbalanced) tree
implementation.  --real-rbtree instead compiles the unmodified tagged-pointer
lib/rbtree.c and the kernel's own rbtree headers.  That mode is much slower;
--checkpoint-dir makes a Spot/preempted run resumable.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any


MODEL = Path(__file__).resolve().parents[1]
ROOT = MODEL.parents[2]
HARNESS = MODEL / "cbmc/kernel_range_tree_cbmc.c"
UNIVERSE = 5
UNWIND = 10
MAX_WORKERS = 4

COMMON_INPUT_DIRS = [
    MODEL / "kernel_v74rc5/include",
    MODEL / "kernel_v74rc5/kernel/bpf",
    MODEL / "shim",
]
SEMANTIC_INCLUDES = [
    MODEL / "cbmc/shim_cbmc",
    MODEL / "kernel_v74rc5/include",
    MODEL / "shim",
    MODEL / "kernel_v74rc5/kernel/bpf",
]
REAL_INCLUDES = [
    MODEL / "kernel_v74rc5/include",
    MODEL / "shim",
    MODEL / "kernel_v74rc5/kernel/bpf",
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


def verification_inputs(real_rbtree: bool) -> list[Path]:
    inputs = [Path(__file__), HARNESS]
    for input_dir in COMMON_INPUT_DIRS:
        inputs.extend(sorted(path for path in input_dir.rglob("*") if path.is_file()))
    if real_rbtree:
        inputs.append(MODEL / "kernel_v74rc5/lib/rbtree.c")
    else:
        input_dir = MODEL / "cbmc/shim_cbmc"
        inputs.extend(sorted(path for path in input_dir.rglob("*") if path.is_file()))
    return inputs


def verify_case(
    cbmc: str, case: Case, real_rbtree: bool, timeout: int
) -> tuple[str, int, int]:
    cmd = [cbmc, str(HARNESS)]
    if real_rbtree:
        cmd.append("-DREAL_RBTREE")
    for include in REAL_INCLUDES if real_rbtree else SEMANTIC_INCLUDES:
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
        timeout=timeout,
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


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--real-rbtree",
        action="store_true",
        help="compile unmodified tagged-pointer lib/rbtree.c instead of shim_cbmc",
    )
    parser.add_argument(
        "--workers",
        type=int,
        default=int(os.environ.get("CBMC_WORKERS", MAX_WORKERS)),
        help=f"parallel CBMC processes (default: CBMC_WORKERS or {MAX_WORKERS})",
    )
    parser.add_argument(
        "--timeout",
        type=int,
        help="seconds per case (default: 3600 real, 60 semantic)",
    )
    parser.add_argument(
        "--checkpoint-dir",
        type=Path,
        help="save and reuse successful per-case summaries",
    )
    return parser.parse_args()


def checkpoint_name(case: Case) -> str:
    return case.identifier().replace("=", "-").replace(",", "_") + ".json"


def main() -> int:
    args = parse_args()
    if args.workers < 1:
        raise RuntimeError("--workers must be positive")
    timeout = args.timeout or (3600 if args.real_rbtree else 60)
    if timeout < 1:
        raise RuntimeError("--timeout must be positive")
    cbmc = os.environ.get("CBMC") or shutil.which("cbmc")
    if not cbmc:
        raise RuntimeError("CBMC was not found in PATH and CBMC is not set")
    inputs = verification_inputs(args.real_rbtree)
    for path in inputs:
        if not path.is_file():
            raise RuntimeError(f"required verification input is missing: {path}")

    cases = build_cases()
    case_digest = hashlib.sha256(
        ("\n".join(case.identifier() for case in cases) + "\n").encode()
    ).hexdigest()
    input_digests = {str(path.relative_to(ROOT)): sha256_file(path) for path in inputs}
    run_identity = {
        "mode": "real-rbtree" if args.real_rbtree else "semantic-shim",
        "cbmc_version": subprocess.check_output([cbmc, "--version"], text=True).strip(),
        "universe": UNIVERSE,
        "unwind_bound": UNWIND,
        "case_set_sha256": case_digest,
        "inputs": input_digests,
    }

    checkpoint_dir = args.checkpoint_dir
    if checkpoint_dir:
        checkpoint_dir.mkdir(parents=True, exist_ok=True)
        identity_path = checkpoint_dir / "run.json"
        if identity_path.exists():
            if json.loads(identity_path.read_text()) != run_identity:
                raise RuntimeError(f"checkpoint identity mismatch: {identity_path}")
        else:
            identity_path.write_text(json.dumps(run_identity, sort_keys=True) + "\n")

    total_properties = 0
    total_unwind = 0
    completed: list[str] = []
    remaining: list[Case] = []
    for case in cases:
        saved = checkpoint_dir / checkpoint_name(case) if checkpoint_dir else None
        if saved and saved.exists():
            payload = json.loads(saved.read_text())
            if payload.get("identifier") != case.identifier():
                raise RuntimeError(f"bad checkpoint: {saved}")
            completed.append(payload["identifier"])
            total_properties += int(payload["properties"])
            total_unwind += int(payload["unwinding_properties"])
        else:
            remaining.append(case)

    started = time.monotonic()
    print(
        f"KERNEL_RANGE_TREE_CBMC_MATRIX_START mode={run_identity['mode']} "
        f"cases={len(cases)} resumed={len(completed)} workers={args.workers} "
        f"timeout={timeout}",
        flush=True,
    )
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as executor:
        futures = {
            executor.submit(verify_case, cbmc, case, args.real_rbtree, timeout): case
            for case in remaining
        }
        try:
            for future in concurrent.futures.as_completed(futures):
                identifier, prop_count, unwind_count = future.result()
                completed.append(identifier)
                total_properties += prop_count
                total_unwind += unwind_count
                if checkpoint_dir:
                    saved = checkpoint_dir / checkpoint_name(futures[future])
                    tmp = saved.with_suffix(".tmp")
                    tmp.write_text(
                        json.dumps(
                            {
                                "identifier": identifier,
                                "properties": prop_count,
                                "unwinding_properties": unwind_count,
                            },
                            sort_keys=True,
                        )
                        + "\n"
                    )
                    os.replace(tmp, saved)
                if len(completed) % 25 == 0 or len(completed) == len(cases):
                    elapsed = int(time.monotonic() - started)
                    print(
                        f"KERNEL_RANGE_TREE_CBMC_MATRIX_PROGRESS "
                        f"completed={len(completed)}/{len(cases)} elapsed={elapsed}s",
                        flush=True,
                    )
        except Exception:
            for future in futures:
                future.cancel()
            raise

    if len(completed) != len(cases):
        raise RuntimeError(f"matrix incomplete: completed {len(completed)} of {len(cases)}")
    if total_unwind == 0:
        raise RuntimeError("matrix emitted no unwinding properties")

    summary = {
        "cbmc_version": run_identity["cbmc_version"],
        "universe": UNIVERSE,
        "initial_masks": 1 << UNIVERSE,
        "cases": len(cases),
        "properties": total_properties,
        "unwinding_properties": total_unwind,
        "unwind_bound": UNWIND,
        "case_set_sha256": case_digest,
        "inputs": input_digests,
        "scope": (
            "unmodified range_tree.c and tagged-pointer lib/rbtree.c"
            if args.real_rbtree
            else "unmodified range_tree.c with shim_cbmc semantic trees; not lib/rbtree.c"
        ),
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
