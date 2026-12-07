#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""KLEE symbolic verification runner for unmodified v7.4-rc5 range_tree.c + lib/rbtree.c (P2.5).

Verifies the UNMODIFIED kernel/bpf/range_tree.c, UNMODIFIED tagged-pointer
lib/rbtree.c, and kernel rbtree headers (with zero tree shims) against:
  - bitmap equivalence and maximal coalescing,
  - red-black tree invariants (root black, no red-red, equal black-height,
    parent links, BST order, __rn_subtree_last augmentation, rb_leftmost),
  - best-fit range_tree_find() oracle + zero-alloc find-then-clear,
  - nondeterministic -ENOMEM rollback and range_tree_destroy() leak freedom,
  - memory safety (bounds, pointer dereference, div-by-zero, overshift).

Supports unpartitioned symbolic execution (default for UNIVERSE=5) or parallel
mask-partitioned symbolic execution (--partition-masks --workers N, for UNIVERSE=8),
plus four mandatory negative controls (--negative-controls).
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

MODEL = Path(__file__).resolve().parents[1]
HARNESS = MODEL / "klee/kernel_range_tree_klee.c"
INCLUDES = [
    MODEL / "kernel_v74rc5/include",
    MODEL / "shim",
    MODEL / "kernel_v74rc5/kernel/bpf",
]
COMMON_INPUT_DIRS = [
    MODEL / "kernel_v74rc5/include",
    MODEL / "kernel_v74rc5/kernel/bpf",
    MODEL / "shim",
]

RE_INSTRS = re.compile(r"KLEE: done: total instructions = (\d+)")
RE_COMPLETED = re.compile(r"KLEE: done: completed paths = (\d+)")
RE_PARTIAL = re.compile(r"KLEE: done: partially completed paths = (\d+)")
RE_TESTS = re.compile(r"KLEE: done: generated tests = (\d+)")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def verification_inputs() -> list[Path]:
    inputs = [Path(__file__), HARNESS, MODEL / "kernel_v74rc5/lib/rbtree.c"]
    for d in COMMON_INPUT_DIRS:
        inputs.extend(sorted(p for p in d.rglob("*") if p.is_file()))
    return inputs


def compile_bc(clang: str, klee_inc: str, bc_path: Path, defines: list[str]) -> None:
    cmd = [
        clang,
        "-I",
        klee_inc,
        "-emit-llvm",
        "-c",
        "-g",
        "-O0",
        "-Xclang",
        "-disable-O0-optnone",
    ]
    for inc in INCLUDES:
        cmd.extend(["-I", str(inc)])
    for d in defines:
        cmd.append(f"-D{d}")
    cmd.extend([str(HARNESS), "-o", str(bc_path)])
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"clang failed for {defines}:\n{res.stderr}")


def run_klee_one(
    clang: str,
    klee: str,
    klee_inc: str,
    workdir: Path,
    tag: str,
    defines: list[str],
    expect_error_substr: str | None = None,
    timeout: int = 1800,
) -> dict:
    bc_path = workdir / f"{tag}.bc"
    out_dir = workdir / f"klee-{tag}"
    if out_dir.exists():
        shutil.rmtree(out_dir)

    t0 = time.monotonic()
    compile_bc(clang, klee_inc, bc_path, defines)
    cmd = [
        klee,
        f"--output-dir={out_dir}",
        "--only-output-states-covering-new",
        "--check-div-zero",
        "--check-overshift",
        "--exit-on-error",
        str(bc_path),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    elapsed = round(time.monotonic() - t0, 2)
    combined = (res.stdout or "") + "\n" + (res.stderr or "")

    err_files = sorted(out_dir.glob("*.err")) if out_dir.exists() else []
    err_texts = [p.read_text(errors="replace") for p in err_files]

    m_in = RE_INSTRS.search(combined)
    m_cp = RE_COMPLETED.search(combined)
    m_pa = RE_PARTIAL.search(combined)
    m_te = RE_TESTS.search(combined)
    instrs = int(m_in.group(1)) if m_in else 0
    completed = int(m_cp.group(1)) if m_cp else 0
    partial = int(m_pa.group(1)) if m_pa else -1
    tests = int(m_te.group(1)) if m_te else 0

    if expect_error_substr is not None:
        matched = any(expect_error_substr in t for t in err_texts) or (
            expect_error_substr in combined
        )
        if not err_files or not matched:
            raise RuntimeError(
                f"negative control {tag} failed to trigger {expect_error_substr!r}: "
                f"rc={res.returncode} err_files={[p.name for p in err_files]}\n"
                f"{combined[-800:]}"
            )
        return {
            "tag": tag,
            "defines": defines,
            "expected_error": expect_error_substr,
            "error_files": [p.name for p in err_files],
            "error_excerpt": err_texts[0].splitlines()[:4] if err_texts else [],
            "elapsed_sec": elapsed,
            "status": "EXPECTED_VIOLATION_CAUGHT",
        }

    if res.returncode != 0 or err_files or partial != 0 or completed == 0:
        raise RuntimeError(
            f"{tag} failed: rc={res.returncode}, errs={[p.name for p in err_files]}, "
            f"completed={completed}, partial={partial}\n{combined[-800:]}"
        )

    # Clean up bitcode & test dir to keep temp disk tidy on large matrices
    shutil.rmtree(out_dir, ignore_errors=True)
    bc_path.unlink(missing_ok=True)
    return {
        "tag": tag,
        "defines": defines,
        "instructions": instrs,
        "completed_paths": completed,
        "partially_completed_paths": partial,
        "generated_tests": tests,
        "elapsed_sec": elapsed,
        "status": "PASS",
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--universe", type=int, default=5)
    ap.add_argument("--partition-masks", action="store_true")
    ap.add_argument("--workers", type=int, default=1)
    ap.add_argument("--negative-controls", action="store_true")
    ap.add_argument("--timeout", type=int, default=1800)
    ap.add_argument("--klee-include", default="/klee/include")
    ap.add_argument("--out-json", type=Path, default=None)
    args = ap.parse_args()

    clang = shutil.which("clang")
    klee = shutil.which("klee")
    if not clang or not klee:
        raise RuntimeError("clang and klee must be in PATH")

    klee_ver = subprocess.check_output([klee, "--version"], text=True).strip()
    clang_ver = subprocess.check_output([clang, "--version"], text=True).splitlines()[0]
    inputs = verification_inputs()
    input_digests = {str(p.relative_to(MODEL.parents[2])): sha256_file(p) for p in inputs}

    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="klee-rt-") as td:
        workdir = Path(td)
        results: list[dict] = []

        if args.partition_masks:
            n_masks = 1 << args.universe
            jobs = [
                (f"u{args.universe}_m{m:03d}", [f"UNIVERSE={args.universe}", f"INIT_MASK={m}"])
                for m in range(n_masks)
            ]
            with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
                futs = {
                    pool.submit(
                        run_klee_one, clang, klee, args.klee_include, workdir, tag, defs, None, args.timeout
                    ): tag
                    for tag, defs in jobs
                }
                done = 0
                for fut in concurrent.futures.as_completed(futs):
                    r = fut.result()
                    results.append(r)
                    done += 1
                    if done % 32 == 0 or done == len(jobs):
                        print(
                            f"KLEE_PROGRESS universe={args.universe} done={done}/{len(jobs)} "
                            f"elapsed={int(time.monotonic() - started)}s",
                            flush=True,
                        )
            results.sort(key=lambda x: x["tag"])
        else:
            r = run_klee_one(
                clang,
                klee,
                args.klee_include,
                workdir,
                f"u{args.universe}_all",
                [f"UNIVERSE={args.universe}"],
                None,
                args.timeout,
            )
            results.append(r)

        neg_results: list[dict] = []
        if args.negative_controls:
            negs = [
                ("neg_broken_find", ["UNIVERSE=5", "TEST_OP=2", "TEST_BROKEN_FIND=1"], "kernel_best_fit_oracle"),
                ("neg_u32_wrap", ["UNIVERSE=5", "TEST_U32_WRAPAROUND=1"], "u32_wraparound_corruption"),
                ("neg_v3_prealloc", ["UNIVERSE=5", "TEST_OP=2", "TEST_V3_PREALLOC_BUG=1"], "kmalloc_calls == 0"),
                ("neg_broken_rollback", ["UNIVERSE=5", "TEST_OP=0", "TEST_BROKEN_ROLLBACK=1"], "covered[p] == ref[p]"),
            ]
            for tag, defs, substr in negs:
                neg_results.append(
                    run_klee_one(clang, klee, args.klee_include, workdir, tag, defs, substr, 300)
                )

    total_elapsed = round(time.monotonic() - started, 2)
    summary = {
        "tool": "klee",
        "klee_version": klee_ver,
        "clang_version": clang_ver,
        "universe": args.universe,
        "initial_masks": 1 << args.universe,
        "partitioned_by_mask": args.partition_masks,
        "workers": args.workers,
        "cases_verified": len(results),
        "total_completed_paths": sum(r["completed_paths"] for r in results),
        "total_partially_completed_paths": sum(r["partially_completed_paths"] for r in results),
        "total_instructions": sum(r["instructions"] for r in results),
        "wall_time_sec": total_elapsed,
        "max_case_sec": max(r["elapsed_sec"] for r in results),
        "negative_controls": neg_results,
        "inputs": input_digests,
        "scope": "unmodified v7.4-rc5 kernel/bpf/range_tree.c and unmodified tagged-pointer lib/rbtree.c + kernel rbtree headers (no tree shim)",
    }
    if args.out_json:
        args.out_json.parent.mkdir(parents=True, exist_ok=True)
        args.out_json.write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    print(json.dumps(summary, indent=2, sort_keys=True))
    print(
        f"KLEE_RANGE_TREE_OK universe={args.universe} masks={1 << args.universe} "
        f"paths={summary['total_completed_paths']} partial={summary['total_partially_completed_paths']} "
        f"instrs={summary['total_instructions']} neg_controls={len(neg_results)} wall={total_elapsed}s"
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"KLEE_RANGE_TREE_FAILED: {exc}", file=sys.stderr)
        sys.exit(1)
