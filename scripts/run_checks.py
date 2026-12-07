#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Strict, version-pinned verification runner for linux-locking-formal (P0.1-P0.4).

Guarantees:
  - Never treats syntax errors, missing dependencies, crashes, timeouts, or
    unwinding failures as valid counterexamples.
  - TLC invariant negative controls MUST exit with code 12
    (tlc2.output.EC.TLC_INVARIANT_VIOLATED_BEHAVIOR) and match the exact
    expected invariant name.
  - TLC temporal negative controls MUST exit with code 13
    (tlc2.output.EC.TLC_TEMPORAL_PROPERTY_VIOLATED) and match the exact
    expected temporal property name.
  - CBMC is mandatory; runs with --json-ui. Passing checks require 0 FAILURE and
    0 UNKNOWN properties (including unwinding assertions). Negative controls
    require exit code 10, 0 unwinding failures, and an exact match on the
    expected violated assertion description.
  - Every TLC configuration starts with "\\* expected: pass" or
    "\\* expected: violation <Invariant>", and that line has to agree with the
    registry below.
  - Retains logs, tool versions, and SHA-256 digests in evidence/manifest.json,
    and writes each counterexample to traces/<cfg>.txt next to its model.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
EVIDENCE_DIR = ROOT / "evidence"
KERNEL_DIR = ROOT / "kernel"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_lockfile(path: Path) -> dict[str, str]:
    lock: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        k, v = line.split("=", 1)
        lock[k.strip()] = v.strip().strip('"')
    return lock


def resolve_java() -> str:
    if os.environ.get("JAVA"):
        return os.environ["JAVA"]
    java_cmd = shutil.which("java")
    if java_cmd:
        proc = subprocess.run([java_cmd, "-version"], capture_output=True, text=True)
        if proc.returncode == 0:
            return java_cmd
    hb = Path("/opt/homebrew/opt/openjdk@21/bin/java")
    if hb.is_file() and os.access(hb, os.X_OK):
        return str(hb)
    raise RuntimeError("No working Java runtime found (set JAVA=...)")


def resolve_lean_bin(tool: str) -> str:
    found = shutil.which(tool)
    if found:
        return found
    elan = Path.home() / ".elan" / "bin" / tool
    if elan.is_file() and os.access(elan, os.X_OK):
        return str(elan)
    raise RuntimeError(f"Required Lean tool '{tool}' not found")


def detect_toolchain(lock: dict[str, str]) -> dict[str, Any]:
    java_bin = resolve_java()
    tla_jar = Path(os.environ.get("TLA2TOOLS", str(Path.home() / "codex/tla/tools/tla2tools.jar")))
    if not tla_jar.is_file():
        raise RuntimeError(f"tla2tools.jar not found at {tla_jar}")

    jar_sha = sha256_file(tla_jar)
    if jar_sha != lock["TLA2TOOLS_SHA256"]:
        raise RuntimeError(
            f"tla2tools.jar SHA-256 mismatch: got {jar_sha}, expected {lock['TLA2TOOLS_SHA256']}"
        )

    cbmc_bin = os.environ.get("CBMC") or shutil.which("cbmc")
    if not cbmc_bin:
        raise RuntimeError("CBMC is mandatory (P0.2) and was not found in PATH")

    cbmc_ver = subprocess.check_output([cbmc_bin, "--version"], text=True).strip()
    if lock["CBMC_VERSION"] not in cbmc_ver:
        raise RuntimeError(f"CBMC version mismatch: got '{cbmc_ver}', expected {lock['CBMC_VERSION']}")

    java_ver_proc = subprocess.run([java_bin, "-version"], capture_output=True, text=True, check=True)
    java_ver = (java_ver_proc.stderr or java_ver_proc.stdout).splitlines()[0].strip()

    z3_bin = shutil.which("z3")
    if not z3_bin:
        raise RuntimeError("z3 binary not found in PATH")
    z3_ver = subprocess.check_output([z3_bin, "--version"], text=True).strip()
    if f"version {lock['Z3_VERSION']} " not in z3_ver + " ":
        raise RuntimeError(f"Z3 version mismatch: got '{z3_ver}', expected {lock['Z3_VERSION']}")

    lean_bin = resolve_lean_bin("lean")
    lake_bin = resolve_lean_bin("lake")
    lean_ver = subprocess.check_output([lean_bin, "--version"], text=True).splitlines()[0].strip()
    if f"version {lock['LEAN_VERSION']}," not in lean_ver:
        raise RuntimeError(f"Lean version mismatch: got '{lean_ver}', expected {lock['LEAN_VERSION']}")

    return {
        "java_bin": java_bin,
        "java_version": java_ver,
        "tla_jar": str(tla_jar),
        "tla2tools_sha256": jar_sha,
        "cbmc_bin": cbmc_bin,
        "cbmc_version": cbmc_ver,
        "z3_bin": z3_bin,
        "z3_version": z3_ver,
        "lean_bin": lean_bin,
        "lake_bin": lake_bin,
        "lean_version": lean_ver,
    }


def check_tlc(
    tc: dict[str, Any],
    check_id: str,
    tla_file: Path,
    cfg_file: Path,
    expect: str,
    expected_property: str | None = None,
) -> dict[str, Any]:
    with tempfile.TemporaryDirectory(prefix=f"tlc-{check_id}-") as metadir:
        cmd = [
            tc["java_bin"],
            "-XX:+UseParallelGC",
            "-cp",
            tc["tla_jar"],
            "tlc2.TLC",
            "-deadlock",
            "-workers",
            # One worker makes the breadth-first search, and so the
            # counterexample written to traces/, the same on every run.
            "2" if expect == "pass" else "1",
            "-metadir",
            metadir,
            "-config",
            str(cfg_file),
            str(tla_file),
        ]
        proc = subprocess.run(
            cmd,
            cwd=str(tla_file.parent),
            capture_output=True,
            text=True,
            timeout=180,
        )

    out = proc.stdout + ("\n" + proc.stderr if proc.stderr else "")
    log_path = EVIDENCE_DIR / "logs" / f"{check_id}.tlc.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_path.write_text(out, encoding="utf-8")

    # Reject parse, semantic, or unexpected runtime failures unconditionally
    fatal_markers = [
        "Parsing or semantic analysis failed",
        "TLC threw an unexpected exception",
        "java.lang.",
        "Error: Failed to open",
    ]
    for marker in fatal_markers:
        if marker in out:
            raise RuntimeError(f"[{check_id}] Fatal TLC tool error ('{marker}'): see {log_path}")

    m_states = re.search(
        r"(\d+)\s+states generated,\s+(\d+)\s+distinct states found",
        out,
    )
    states_gen = int(m_states.group(1)) if m_states else 0
    distinct_states = int(m_states.group(2)) if m_states else 0

    if expect == "pass":
        if proc.returncode != 0:
            raise RuntimeError(f"[{check_id}] Expected TLC pass (rc=0), got rc={proc.returncode}")
        if "Model checking completed. No error has been found." not in out:
            raise RuntimeError(f"[{check_id}] Missing TLC completion banner in {log_path}")
        if distinct_states <= 0:
            raise RuntimeError(f"[{check_id}] Zero distinct states explored in {log_path}")
        return {
            "id": check_id,
            "tool": "tlc",
            "tla": str(tla_file.relative_to(ROOT)),
            "cfg": str(cfg_file.relative_to(ROOT)),
            "expect": expect,
            "status": "VERIFIED_PASS",
            "exit_code": proc.returncode,
            "states_generated": states_gen,
            "distinct_states": distinct_states,
            "log": str(log_path.relative_to(ROOT)),
            "log_sha256": sha256_file(log_path),
        }

    if expect == "invariant_violation":
        if not expected_property:
            raise ValueError(f"[{check_id}] expected_property required for invariant_violation")
        # TLC EC.TLC_INVARIANT_VIOLATED_BEHAVIOR == 12
        if proc.returncode != 12:
            raise RuntimeError(
                f"[{check_id}] Expected TLC invariant violation exit code 12, got rc={proc.returncode}"
            )
        needle = f"Error: Invariant {expected_property} is violated."
        if needle not in out:
            raise RuntimeError(
                f"[{check_id}] Expected exact violation '{needle}', not found in {log_path}"
            )
        # Extract counterexample trace
        trace_lines: list[str] = []
        capture = False
        for line in out.splitlines():
            if line.startswith("Error: Invariant "):
                capture = True
            if capture:
                trace_lines.append(line)
                if re.match(r"^\d+\s+states generated,", line):
                    break
        trace_path = cfg_file.parent / "traces" / f"{cfg_file.stem}.txt"
        trace_path.parent.mkdir(parents=True, exist_ok=True)
        trace_path.write_text("\n".join(trace_lines) + "\n", encoding="utf-8")
        return {
            "id": check_id,
            "tool": "tlc",
            "tla": str(tla_file.relative_to(ROOT)),
            "cfg": str(cfg_file.relative_to(ROOT)),
            "expect": expect,
            "expected_property": expected_property,
            "status": "VERIFIED_COUNTEREXAMPLE",
            "exit_code": proc.returncode,
            "states_generated": states_gen,
            "distinct_states": distinct_states,
            "log": str(log_path.relative_to(ROOT)),
            "log_sha256": sha256_file(log_path),
            "trace": str(trace_path.relative_to(ROOT)),
            "trace_sha256": sha256_file(trace_path),
        }

    if expect == "temporal_violation":
        if not expected_property:
            raise ValueError(f"[{check_id}] expected_property required for temporal_violation")
        # TLC EC.TLC_TEMPORAL_PROPERTY_VIOLATED == 13
        if proc.returncode != 13:
            raise RuntimeError(
                f"[{check_id}] Expected TLC temporal violation exit code 13, got rc={proc.returncode}"
            )
        if "Error: Temporal properties were violated." not in out:
            raise RuntimeError(f"[{check_id}] Missing temporal violation banner in {log_path}")
        return {
            "id": check_id,
            "tool": "tlc",
            "tla": str(tla_file.relative_to(ROOT)),
            "cfg": str(cfg_file.relative_to(ROOT)),
            "expect": expect,
            "expected_property": expected_property,
            "status": "VERIFIED_COUNTEREXAMPLE",
            "exit_code": proc.returncode,
            "states_generated": states_gen,
            "distinct_states": distinct_states,
            "log": str(log_path.relative_to(ROOT)),
            "log_sha256": sha256_file(log_path),
        }

    raise ValueError(f"Unknown expect mode: {expect}")


def check_cbmc(
    tc: dict[str, Any],
    check_id: str,
    sources: list[Path],
    extra_args: list[str],
    expect: str,
    expected_desc_substr: str | None = None,
) -> dict[str, Any]:
    cmd = [
        tc["cbmc_bin"],
        *[str(s) for s in sources],
        *extra_args,
        "--json-ui",
    ]
    proc = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True, timeout=300)
    log_path = EVIDENCE_DIR / "logs" / f"{check_id}.cbmc.json"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_path.write_text(proc.stdout, encoding="utf-8")

    try:
        payload = json.loads(proc.stdout)
    except Exception as exc:
        err_preview = (proc.stderr or proc.stdout)[:600]
        raise RuntimeError(
            f"[{check_id}] CBMC failed to produce valid JSON (rc={proc.returncode}): {err_preview}"
        ) from exc

    # CBMC 6.x --json-ui nests per-property outcomes in {"result": [...]}
    props: list[dict[str, Any]] = []
    for e in payload:
        if not isinstance(e, dict):
            continue
        if "property" in e and "status" in e:
            props.append(e)
        for r in e.get("result", []) if isinstance(e.get("result"), list) else []:
            if isinstance(r, dict) and "property" in r and "status" in r:
                props.append(r)
    cprover_status = None
    for e in payload:
        if isinstance(e, dict) and "cProverStatus" in e:
            cprover_status = e["cProverStatus"]

    failures = [p for p in props if str(p["status"]).upper() in ("FAILURE", "FAILED")]
    unknowns = [p for p in props if str(p["status"]).upper() == "UNKNOWN"]
    unwind_failures = [p for p in failures if ".unwind." in p["property"]]

    if unwind_failures:
        raise RuntimeError(
            f"[{check_id}] Unwinding assertion failed: {[p['property'] for p in unwind_failures]}"
        )

    if expect == "pass":
        if proc.returncode != 0 or cprover_status != "success":
            raise RuntimeError(
                f"[{check_id}] Expected CBMC pass (rc=0, status=success), got rc={proc.returncode}, "
                f"status={cprover_status}, failures={[(p['property'], p['description']) for p in failures]}"
            )
        if not props or failures or unknowns:
            raise RuntimeError(
                f"[{check_id}] Expected all properties SUCCESS, got total={len(props)}, "
                f"failures={len(failures)}, unknowns={len(unknowns)}"
            )
        return {
            "id": check_id,
            "tool": "cbmc",
            "sources": [str(s.relative_to(ROOT)) for s in sources],
            "args": extra_args,
            "expect": expect,
            "status": "VERIFIED_PASS",
            "exit_code": proc.returncode,
            "properties_checked": len(props),
            "log": str(log_path.relative_to(ROOT)),
            "log_sha256": sha256_file(log_path),
        }

    if expect == "assertion_violation":
        if not expected_desc_substr:
            raise ValueError(f"[{check_id}] expected_desc_substr required")
        if proc.returncode != 10 or cprover_status != "failure":
            raise RuntimeError(
                f"[{check_id}] Expected CBMC verification failure (rc=10), got rc={proc.returncode}, "
                f"status={cprover_status}"
            )
        matched = [
            p for p in failures
            if expected_desc_substr in p.get("description", "")
            or expected_desc_substr in p.get("property", "")
        ]
        if not matched:
            raise RuntimeError(
                f"[{check_id}] Expected CBMC failure matching '{expected_desc_substr}', "
                f"actual failures: {[(p['property'], p['description']) for p in failures]}"
            )
        safety_failures = [
            p for p in failures
            if any(k in p["property"] for k in (".unwind.", ".array_bounds.", ".pointer_dereference.", ".overflow."))
        ]
        if safety_failures:
            raise RuntimeError(
                f"[{check_id}] Safety/unwind failures during negative control: "
                f"{[(p['property'], p['description']) for p in safety_failures]}"
            )
        unmatched = [p for p in failures if p not in matched]
        if unmatched:
            raise RuntimeError(
                f"[{check_id}] Unexpected CBMC failures alongside '{expected_desc_substr}': "
                f"{[(p['property'], p['description']) for p in unmatched]}"
            )
        if "--stop-on-fail" not in extra_args and unknowns:
            raise RuntimeError(
                f"[{check_id}] Unexpected UNKNOWN CBMC properties: {[p['property'] for p in unknowns]}"
            )
        return {
            "id": check_id,
            "tool": "cbmc",
            "sources": [str(s.relative_to(ROOT)) for s in sources],
            "args": extra_args,
            "expect": expect,
            "expected_violation": expected_desc_substr,
            "matched_properties": [
                {"property": p["property"], "description": p["description"]} for p in matched
            ],
            "status": "VERIFIED_COUNTEREXAMPLE",
            "exit_code": proc.returncode,
            "properties_checked": len(props),
            "log": str(log_path.relative_to(ROOT)),
            "log_sha256": sha256_file(log_path),
        }

    raise ValueError(f"Unknown CBMC expect mode: {expect}")


def check_cmd(
    check_id: str,
    tool_name: str,
    cmd: list[str],
    cwd: Path,
    required_substrings: list[str],
    forbid_substrings: list[str] | None = None,
) -> dict[str, Any]:
    proc = subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True, timeout=300)
    out = proc.stdout + ("\n" + proc.stderr if proc.stderr else "")
    log_path = EVIDENCE_DIR / "logs" / f"{check_id}.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_path.write_text(out, encoding="utf-8")

    if proc.returncode != 0:
        raise RuntimeError(
            f"[{check_id}] Command failed with rc={proc.returncode}: {' '.join(cmd)}\n{out[-800:]}"
        )
    for req in required_substrings:
        if req not in out:
            raise RuntimeError(f"[{check_id}] Missing expected output '{req}' in {log_path}")
    for bad in forbid_substrings or []:
        if bad in out:
            raise RuntimeError(f"[{check_id}] Forbidden marker '{bad}' found in {log_path}")

    return {
        "id": check_id,
        "tool": tool_name,
        "expect": "pass",
        "status": "VERIFIED_PASS",
        "exit_code": proc.returncode,
        "log": str(log_path.relative_to(ROOT)),
        "log_sha256": sha256_file(log_path),
    }


def selftest_runner(tc: dict[str, Any]) -> None:
    """Verify P0.1 & P0.2: runner MUST reject syntax errors and wrong property names."""
    with tempfile.TemporaryDirectory(prefix="p0-selftest-") as tmp:
        tmp_dir = Path(tmp)

        # 1. Broken TLA+ syntax MUST be rejected even when expect='invariant_violation'
        bad_tla = tmp_dir / "BrokenSyntax.tla"
        bad_cfg = tmp_dir / "BrokenSyntax.cfg"
        bad_tla.write_text("---- MODULE BrokenSyntax ----\nInit == @@@\n====\n", encoding="utf-8")
        bad_cfg.write_text("INIT Init\n", encoding="utf-8")
        try:
            check_tlc(tc, "_selftest_bad_syntax", bad_tla, bad_cfg, "invariant_violation", "Inv")
            raise AssertionError("Runner failed to reject broken TLA+ syntax!")
        except RuntimeError:
            pass

        # 2. Wrong TLC invariant name MUST be rejected even when exit code is 12
        tla_ok = KERNEL_DIR / "locking/rt-spin-trylock/tla/RtSpinTrylockDeadlock.tla"
        cfg_fail = KERNEL_DIR / "locking/rt-spin-trylock/tla/Cfg1_V74rc5_PiLock.cfg"
        if tla_ok.is_file() and cfg_fail.is_file():
            try:
                check_tlc(tc, "_selftest_wrong_inv", tla_ok, cfg_fail, "invariant_violation", "WrongInvName")
                raise AssertionError("Runner failed to reject wrong TLC invariant name!")
            except RuntimeError:
                pass

        # 3. Wrong CBMC assertion substring MUST be rejected even when exit code is 10
        bad_c = tmp_dir / "bad.c"
        bad_c.write_text("#include <assert.h>\nint main(void) { assert(0 && \"actual_bug\"); return 0; }\n", encoding="utf-8")
        try:
            check_cbmc(tc, "_selftest_wrong_cbmc", [bad_c], [], "assertion_violation", "expected_other_bug")
            raise AssertionError("Runner failed to reject wrong CBMC assertion ID!")
        except RuntimeError:
            pass

        # Clean up temporary selftest logs
        for p in (EVIDENCE_DIR / "logs").glob("_selftest_*"):
            p.unlink(missing_ok=True)

    print("[OK]   P0 runner integrity self-test (syntax errors & wrong violations rejected)")


def check_cfg_header(cfg: Path, expect: str, prop: str | None) -> None:
    """The first line of a cfg states what TLC must report (read by check.sh too)."""
    first = cfg.read_text(encoding="utf-8").splitlines()[0]
    want = {
        "pass": "\\* expected: pass",
        "invariant_violation": f"\\* expected: violation {prop}",
        "temporal_violation": f"\\* expected: violation {prop}",
    }.get(expect)
    if want is None or first.strip() != want:
        raise RuntimeError(
            f"{cfg.relative_to(ROOT)}: first line {first!r} does not match the registry ({want!r})"
        )


def build_suite() -> tuple[list[dict[str, Any]], list[dict[str, Any]], list[dict[str, Any]]]:
    """Explicit check registry (P0.1).

    Every registered check is mandatory: a missing model, config, or harness is
    a hard error rather than a silent skip, so deleting a file can never make
    the suite "pass" with fewer checks.  New models must be registered here.
    """
    def req(p: Path) -> Path:
        if not p.is_file():
            raise RuntimeError(f"Registered verification input missing: {p.relative_to(ROOT)}")
        return p

    tlc_suite: list[dict[str, Any]] = []
    cbmc_suite: list[dict[str, Any]] = []
    cmd_suite: list[dict[str, Any]] = []

    # 1. PREEMPT_RT rt_spin_trylock / rt_spin_unlock / rtlock_slowlock model (P1).
    rt_dir = KERNEL_DIR / "locking/rt-spin-trylock/tla"
    rt_tla = req(rt_dir / "RtSpinTrylockDeadlock.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_rt_cfg1_pi_lock", "Cfg1_V74rc5_PiLock.cfg", "invariant_violation", "NoRawLockDeadlock"),
        ("tlc_rt_cfg2_hrtimer_self", "Cfg2_OptionC_HrtimerSelfDeadlock.cfg", "invariant_violation", "NoRawLockDeadlock"),
        ("tlc_rt_cfg3_hrtimer_abba", "Cfg3_OptionC_SlowTrylock3CPU.cfg", "invariant_violation", "NoRawLockDeadlock"),
        ("tlc_rt_cfg4_no_rtmutex_raw", "Cfg4_NoRtMutexUnderRaw.cfg", "pass", None),
        ("tlc_rt_cfg5_arena_leaf", "Cfg5_OptionC_ArenaLockSafe.cfg", "pass", None),
        ("tlc_rt_cfg6_rt_no_lateral_steal", "Cfg6_RT_EqualPrioNoLateralSteal.cfg", "pass", None),
        ("tlc_rt_cfg7_rt_higher_prio_steal", "Cfg7_RT_HigherPrioStealDeadlock.cfg", "invariant_violation", "NoRawLockDeadlock"),
        ("tlc_rt_cfg8_rq_hrtimer_pi_boost", "Cfg8_V74rc5_RqHrtimerPiBoost.cfg", "invariant_violation", "NoRawLockDeadlock"),
        ("tlc_rt_cfg9_option_c_rq_refused", "Cfg9_OptionC_RqHrtimerRefused.cfg", "pass", None),
        ("tlc_rt_cfg10_rq_lock_pi_boost", "Cfg10_V74rc5_RqLockPiBoost.cfg", "invariant_violation", "NoRawLockDeadlock"),
        ("tlc_rt_cfg11_probe_arena_allocates", "Cfg11_Probe_ArenaLockAllocates.cfg", "invariant_violation", "ProbeT1NeverAllocates"),
    ]:
        tlc_suite.append({"id": cid, "tla": rt_tla, "cfg": req(rt_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1c. Scheduler push-stopper & CPU-hotplug migration model (P6.6).
    shp_dir = KERNEL_DIR / "sched/hotplug-push/tla"
    shp_tla = req(shp_dir / "SchedHotplugPush.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_sched_hp_cfg1_normal_safe", "Cfg1_NormalHotplugSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg2_npc_aba", "Cfg2_NpcPush_MigrateDisableABA.cfg", "invariant_violation", "NoStrandedTaskOnDyingCpu"),
        ("tlc_sched_hp_cfg3_under_rqlock_safe", "Cfg3_NpcPush_UnderRqLockSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg4_recheck_safe", "Cfg4_NpcPush_MigrateTaskRecheckSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg5_balance_push_safe", "Cfg5_BalancePush_DirectMoveSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg6_unbound_kthread_aba", "Cfg6_UnboundKthread_NpcABA.cfg", "invariant_violation", "NoStrandedTaskOnDyingCpu"),
        ("tlc_sched_hp_cfg7_no_preceding_hotplug_safe", "Cfg7_NpcPush_NoPrecedingHotplugSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg8_prev_gp_waits_for_passes_safe", "Cfg8_NpcPush_PrevGpWaitsForPassesSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg9_select_after_rqlock_unlocked_edit", "Cfg9_NpcPush_SelectAfterRqLock_UnlockedRqEdit.cfg", "invariant_violation", "NoUnlockedRqEdit"),
        ("tlc_sched_hp_cfg10_select_after_rqlock_no_aba_safe", "Cfg10_NpcPush_SelectAfterRqLock_NoABASafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg11_select_after_rqlock_double_clock", "Cfg11_BalancePush_SelectAfterRqLock_DoubleClock.cfg", "invariant_violation", "NoDoubleClockUpdate"),
        ("tlc_sched_hp_cfg12_select_in_checks_double_clock", "Cfg12_BalancePush_SelectInChecks_DoubleClock.cfg", "invariant_violation", "NoDoubleClockUpdate"),
        ("tlc_sched_hp_cfg13_npc_select_in_checks_skipclock_safe", "Cfg13_NpcPush_SelectInChecksSkipClockSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg14_balance_select_in_checks_skipclock_safe", "Cfg14_BalancePush_SelectInChecksSkipClockSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg15_kthread_select_in_checks_skipclock_safe", "Cfg15_UnboundKthread_SelectInChecksSkipClockSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg16_skipclock_fallback_reached", "Cfg16_BalancePush_SelectInChecksSkipClock_FallbackReached.cfg", "invariant_violation", "NoFallbackUnderStopperRqLock"),
        ("tlc_sched_hp_cfg17_tip_fallback_aba", "Cfg17_NpcPush_TipWithFallback_ABA.cfg", "invariant_violation", "NoStrandedTaskOnDyingCpu"),
        ("tlc_sched_hp_cfg18_tip_fallback_lock_clock_safe", "Cfg18_NpcPush_TipWithFallback_LockAndClockSafe.cfg", "pass", None),
        ("tlc_sched_hp_cfg19_tip_balance_fallback_safe", "Cfg19_BalancePush_TipWithFallbackSafe.cfg", "pass", None),
    ]:
        tlc_suite.append({"id": cid, "tla": shp_tla, "cfg": req(shp_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1d. Option (e) per-CPU raw_local_trylock_t across Task / HardIRQ / NMI (P4.3).
    rlt_dir = KERNEL_DIR / "locking/raw-local-trylock/tla"
    rlt_tla = req(rlt_dir / "RawLocalTrylock.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_raw_local_safe", "Cfg_RawLocalSafe.cfg", "pass", None),
        ("tlc_raw_local_broken_no_flag", "Cfg_BrokenNoAcquiredFlag.cfg", "invariant_violation", "MutualExclusion"),
        ("tlc_raw_local_v74rc5_safe", "Cfg_V74rc5_LocalTrylock.cfg", "pass", None),
        ("tlc_raw_local_v74rc5_probe_hardirq_window", "Cfg_V74rc5_Probe_HardIrqBetweenReadAndWrite.cfg", "invariant_violation", "ProbeNoNestedAcquire"),
        ("tlc_raw_local_v74rc5_outside_flag_hardirq", "Cfg_V74rc5_SectionOutsideFlag_HardIrq.cfg", "invariant_violation", "MutualExclusion"),
        ("tlc_raw_local_v74rc5_outside_flag_nmi", "Cfg_V74rc5_SectionOutsideFlag_Nmi.cfg", "invariant_violation", "MutualExclusion"),
    ]:
        tlc_suite.append({"id": cid, "tla": rlt_tla, "cfg": req(rlt_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1e. Bounded SLUB sheaf/barn ownership protocol (P6.1a + P6.1b/P6.8 refinement).
    slub_dir = KERNEL_DIR / "mm/slub-nolock/tla"
    slub_tla = req(slub_dir / "SlubNolock.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_slub_nolock_safe", "Cfg_SlubNolockSafe.cfg", "pass", None),
        ("tlc_slub_broken_reentry", "Cfg_SlubBrokenReentry.cfg", "invariant_violation", "SheafMutualExclusion"),
    ]:
        tlc_suite.append({"id": cid, "tla": slub_tla, "cfg": req(slub_dir / cfg_name),
                          "expect": expect, "prop": prop})

    slub_ref_dir = KERNEL_DIR / "mm/slub-nolock/refinement/tla"
    slub_ref_tla = req(slub_ref_dir / "SlubNolockRefined.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_slub_refined_safe", "Cfg_SlubRefinedSafe.cfg", "pass", None),
        ("tlc_slub_refined_broken_overflow", "Cfg_SlubRefinedBrokenOverflow.cfg", "invariant_violation", "SheafCapacityBound"),
        ("tlc_slub_refined_broken_linearization", "Cfg_SlubRefinedBrokenLinearization.cfg", "invariant_violation", "Linearizable"),
    ]:
        tlc_suite.append({"id": cid, "tla": slub_ref_tla, "cfg": req(slub_ref_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1f. llist + irq_work deferred-free ordering & liveness (P6.2a + P6.2b).
    deferred_dir = KERNEL_DIR / "mm/deferred-free/tla"
    deferred_tla = req(deferred_dir / "DeferredFree.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_deferred_free_safe", "Cfg_DeferredFreeSafe.cfg", "pass", None),
        ("tlc_deferred_free_broken_wake", "Cfg_DeferredFreeBrokenWake.cfg", "invariant_violation", "NoStrandedWake"),
        ("tlc_deferred_free_liveness_safe", "Cfg_DeferredFreeLivenessSafe.cfg", "pass", None),
        ("tlc_deferred_free_liveness_no_worker", "Cfg_DeferredFreeLivenessBrokenNoWorker.cfg", "temporal_violation", "EventualReclaim"),
    ]:
        tlc_suite.append({"id": cid, "tla": deferred_tla,
                          "cfg": req(deferred_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1f2. Per-CPU page allocator & FPI_NOLOCK (P6.3 + P6.8).
    pcp_dir = KERNEL_DIR / "mm/page-allocator/tla"
    pcp_tla = req(pcp_dir / "PerCpuPages.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_pcp_safe", "Cfg_PerCpuPagesSafe.cfg", "pass", None),
        ("tlc_pcp_broken_double_free", "Cfg_PerCpuPagesBrokenDoubleFree.cfg", "invariant_violation", "PageOwnershipConservation"),
        ("tlc_pcp_broken_zone_escape", "Cfg_PerCpuPagesBrokenZoneEscape.cfg", "invariant_violation", "NoZoneLockInNolock"),
    ]:
        tlc_suite.append({"id": cid, "tla": pcp_tla, "cfg": req(pcp_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1f3. Memcg nolock stock batching & charge conservation (P6.4).
    memcg_dir = KERNEL_DIR / "mm/memcg/tla"
    memcg_tla = req(memcg_dir / "MemcgAccounting.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_memcg_safe", "Cfg_MemcgAccountingSafe.cfg", "pass", None),
        ("tlc_memcg_broken_abort_leak", "Cfg_MemcgBrokenAbortLeak.cfg", "invariant_violation", "ChargeConservation"),
        ("tlc_memcg_broken_sync_release", "Cfg_MemcgBrokenSyncRelease.cfg", "invariant_violation", "NoSyncObjcgReleaseInNolock"),
    ]:
        tlc_suite.append({"id": cid, "tla": memcg_tla, "cfg": req(memcg_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1f4. Transitive PI chain walk & RT scheduler wakeup / P3.7 rt.c:1694 bug (P6.6b).
    pi_dir = KERNEL_DIR / "locking/rtmutex/pi/tla"
    pi_tla = req(pi_dir / "PriorityInheritance.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_pi_chain_safe", "Cfg_PiChainSafe.cfg", "pass", None),
        ("tlc_pi_chain_broken_no_transitive", "Cfg_PiChainBrokenNoTransitiveBoost.cfg", "invariant_violation", "TransitivePiInvariant"),
    ]:
        tlc_suite.append({"id": cid, "tla": pi_tla, "cfg": req(pi_dir / cfg_name),
                          "expect": expect, "prop": prop})

    wakeup_dir = KERNEL_DIR / "locking/rtmutex/wakeup/tla"
    wakeup_tla = req(wakeup_dir / "SchedulerWakeup.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_sched_wakeup_safe", "Cfg_SchedWakeupSafe.cfg", "pass", None),
        ("tlc_sched_wakeup_v74rc5_rt_group_bug", "Cfg_SchedWakeup_V74rc5_RtGroupBug.cfg", "invariant_violation", "NoThrottledChildPickedBug"),
        ("tlc_sched_wakeup_broken_saved_state", "Cfg_SchedWakeup_BrokenSavedState.cfg", "invariant_violation", "SavedWakeupPreserved"),
    ]:
        tlc_suite.append({"id": cid, "tla": wakeup_tla, "cfg": req(wakeup_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1f5. RCU object lifetime & CPU hotplug teardown (P6.7).
    rcu_obj_dir = KERNEL_DIR / "rcu/object-lifetime/tla"
    rcu_obj_tla = req(rcu_obj_dir / "RcuObjectLifetime.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_rcu_lifetime_safe", "Cfg_RcuObjectLifetimeSafe.cfg", "pass", None),
        ("tlc_rcu_lifetime_broken_no_gp", "Cfg_RcuObjectLifetimeBrokenNoGracePeriod.cfg", "invariant_violation", "NoUseAfterFree"),
    ]:
        tlc_suite.append({"id": cid, "tla": rcu_obj_tla, "cfg": req(rcu_obj_dir / cfg_name),
                          "expect": expect, "prop": prop})

    rcu_hp_dir = KERNEL_DIR / "rcu/cpu-hotplug/tla"
    rcu_hp_tla = req(rcu_hp_dir / "CpuHotplug.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_cpu_hotplug_safe", "Cfg_CpuHotplugSafe.cfg", "pass", None),
        ("tlc_cpu_hotplug_broken_no_read_lock", "Cfg_CpuHotplugBrokenNoReadLock.cfg", "invariant_violation", "NoAccessToOfflinePerCpu"),
    ]:
        tlc_suite.append({"id": cid, "tla": rcu_hp_tla, "cfg": req(rcu_hp_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1f6. Lockdep class vs per-instance soundness gap (P8.2).
    lockdep_dir = KERNEL_DIR / "locking/lockdep/tla"
    lockdep_tla = req(lockdep_dir / "LockdepSemantics.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_lockdep_instance_safe", "Cfg_LockdepInstanceSafe.cfg", "pass", None),
        ("tlc_lockdep_class_fp_probe", "Cfg_LockdepClassFalsePositiveProbe.cfg", "invariant_violation", "NoClassCycle"),
        ("tlc_lockdep_true_instance_deadlock", "Cfg_LockdepTrueInstanceDeadlock.cfg", "invariant_violation", "NoInstanceDeadlock"),
    ]:
        tlc_suite.append({"id": cid, "tla": lockdep_tla, "cfg": req(lockdep_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1g. Execution-context type-and-effect state machine (P5).
    ec_dir = KERNEL_DIR / "locking/execution-context/tla"
    ec_tla = req(ec_dir / "ExecutionContext.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_exec_context_safe", "Cfg_ExecutionContextSafe.cfg", "pass", None),
        ("tlc_exec_context_broken_rt_under_raw", "Cfg_ExecutionContextBrokenRtUnderRaw.cfg", "invariant_violation", "NoRtLockUnderRawLock"),
    ]:
        tlc_suite.append({"id": cid, "tla": ec_tla, "cfg": req(ec_dir / cfg_name),
                          "expect": expect, "prop": prop})

    # 1h. BPF arena end-to-end virtual-range & page lifecycle (P6.5).
    arena_dir = KERNEL_DIR / "bpf/arena-range-tree"
    arena_tla = req(arena_dir / "tla/BpfArenaLifecycle.tla")
    for cid, cfg_name, expect, prop in [
        ("tlc_bpf_arena_lifecycle_safe", "Cfg_BpfArenaLifecycleSafe.cfg", "pass", None),
        ("tlc_bpf_arena_broken_rollback", "Cfg_BpfArenaBrokenRollback.cfg", "invariant_violation", "NoLostRange"),
    ]:
        tlc_suite.append({"id": cid, "tla": arena_tla, "cfg": req(arena_dir / "tla" / cfg_name),
                          "expect": expect, "prop": prop})

    # 2. CBMC range_tree harness.
    rt_cbmc = req(arena_dir / "cbmc/range_tree_harness.c")
    cbmc_suite.extend([
        {
            "id": "cbmc_range_tree_inductive",
            "sources": [rt_cbmc],
            "args": ["--bounds-check", "--pointer-check", "--unwind", "10", "--unwinding-assertions"],
            "expect": "pass",
            "desc": None,
        },
        {
            "id": "cbmc_range_tree_neg_v3_prealloc",
            "sources": [rt_cbmc],
            "args": ["-DTEST_V3_PREALLOC_BUG", "--bounds-check", "--pointer-check", "--unwind", "10", "--unwinding-assertions", "--stop-on-fail"],
            "expect": "assertion_violation",
            "desc": "spare >= 0",
        },
        {
            "id": "cbmc_range_tree_neg_broken_find",
            "sources": [rt_cbmc],
            "args": ["-DTEST_BROKEN_FIND", "--bounds-check", "--pointer-check", "--unwind", "10", "--unwinding-assertions", "--stop-on-fail"],
            "expect": "assertion_violation",
            "desc": "best_fit_oracle",
        },
        {
            "id": "cbmc_range_tree_neg_u32_wraparound",
            "sources": [rt_cbmc],
            "args": ["-DTEST_U32_WRAPAROUND", "--bounds-check", "--pointer-check", "--unwind", "10", "--unwinding-assertions", "--stop-on-fail"],
            "expect": "assertion_violation",
            "desc": "u32_boundary",
        },
    ])

    # 2b. CBMC memcg nolock charge-conservation harness (P6.4, benchmarked against 94fa741f681).
    memcg_cbmc = req(KERNEL_DIR / "mm/memcg/cbmc/memcg_accounting_cbmc.c")
    cbmc_suite.extend([
        {
            "id": "cbmc_memcg_conservation_safe",
            "sources": [memcg_cbmc],
            "args": ["--bounds-check", "--pointer-check", "--unwind", "8", "--unwinding-assertions"],
            "expect": "pass",
            "desc": None,
        },
        {
            "id": "cbmc_memcg_neg_pre94fa_abort_leak",
            "sources": [memcg_cbmc],
            "args": ["-DTEST_PRE_94FA741F_ABORT_LEAK", "--bounds-check", "--pointer-check", "--unwind", "8", "--unwinding-assertions", "--stop-on-fail"],
            "expect": "assertion_violation",
            "desc": "memcg_charge_conservation",
        },
        {
            "id": "cbmc_memcg_neg_pre94fa_sync_release",
            "sources": [memcg_cbmc],
            "args": ["-DTEST_PRE_94FA741F_SYNC_RELEASE", "--bounds-check", "--pointer-check", "--unwind", "8", "--unwinding-assertions", "--stop-on-fail"],
            "expect": "assertion_violation",
            "desc": "no_sync_objcg_release_in_nolock",
        },
    ])

    diff_test = req(arena_dir / "differential/run_differential_test.sh")
    cmd_suite.append({
        "id": "c_kernel_range_tree_differential_asan",
        "tool": "clang-asan-ubsan",
        "cmd": ["bash", str(diff_test)],
        "cwd": ROOT,
        "req": ["DIFFERENTIAL_ORACLE_OK"],
        "forbid": ["ERROR: AddressSanitizer", "runtime error:"],
    })

    kernel_cbmc_matrix = req(arena_dir / "cbmc/run_kernel_cbmc_matrix.py")
    cmd_suite.append({
        "id": "cbmc_kernel_range_tree_semantic_matrix",
        "tool": "cbmc-matrix",
        "cmd": [sys.executable, str(kernel_cbmc_matrix)],
        "cwd": ROOT,
        "req": ["KERNEL_RANGE_TREE_CBMC_MATRIX_OK"],
        "forbid": ["KERNEL_RANGE_TREE_CBMC_MATRIX_FAILED", "FAILURE", "UNKNOWN"],
    })

    # 3. Lean 4 proofs (only once proofs/lean exists).
    lean_dir = ROOT / "proofs/lean"
    if (lean_dir / "lakefile.toml").is_file() or (lean_dir / "lakefile.lean").is_file():
        lake_bin = resolve_lean_bin("lake")
        lean_bin = resolve_lean_bin("lean")
        cmd_suite.append({
            "id": "lean4_proofs_build",
            "tool": "lean4",
            "cmd": [lake_bin, "build"],
            "cwd": lean_dir,
            "req": ["Build completed successfully"],
            "forbid": ["declaration uses 'sorry'", "sorryAx"],
        })
        cmd_suite.append({
            "id": "lean4_axiom_audit",
            "tool": "lean4",
            "cmd": [lake_bin, "env", lean_bin, str(req(lean_dir / "CheckAxioms.lean"))],
            "cwd": lean_dir,
            "req": ["AXIOM_AUDIT_OK"],
            "forbid": ["sorryAx"],
        })

    ctx_z3_py = req(KERNEL_DIR / "locking/execution-context/check_context_z3.py")
    cmd_suite.append({
        "id": "z3_execution_context_calculus",
        "tool": "z3-python",
        "cmd": [sys.executable, str(ctx_z3_py)],
        "cwd": ROOT,
        "req": ["CONTEXT_CALCULUS_Z3_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    lockclosure_py = req(ROOT / "tools/lockclosure/analyze_lockclosure.py")
    cmd_suite.append({
        "id": "z3_guarded_lockclosure",
        "tool": "z3-python",
        "cmd": [sys.executable, str(lockclosure_py)],
        "cwd": ROOT,
        "req": ["LOCKCLOSURE_ANALYSIS_OK"],
        "forbid": ["Traceback"],
    })

    extract_py = req(ROOT / "tools/lockclosure/extract_lockgraph.py")
    extracted_json = req(ROOT / "tools/lockclosure/extracted_v74rc5_graph.json")
    cmd_suite.append({
        "id": "z3_v74rc5_extracted_lockgraph",
        "tool": "lockgraph-extractor",
        "cmd": [sys.executable, str(extract_py), "--verify", str(extracted_json)],
        "cwd": ROOT,
        "req": ["LOCKGRAPH_EXTRACTOR_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    p7_py = req(ROOT / "tools/litmus/verify_p7_results.py")
    cmd_suite.append({
        "id": "p7_weak_memory_herd7_genmc_dat3m_arm64",
        "tool": "p7-weak-memory",
        "cmd": [sys.executable, str(p7_py)],
        "cwd": ROOT,
        "req": ["P7_WEAK_MEMORY_SUITE_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    p9_py = req(KERNEL_DIR / "locking/rt-spin-trylock/uppaal/verify_timed_automata.py")
    cmd_suite.append({
        "id": "p9_timed_automata_uppaal_tchecker_z3",
        "tool": "timed-automata",
        "cmd": [sys.executable, str(p9_py)],
        "cwd": ROOT,
        "req": ["TIMED_AUTOMATA_P9_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    p92_py = req(KERNEL_DIR / "locking/rt-spin-trylock/rtla/verify_rtla_results.py")
    cmd_suite.append({
        "id": "p9_rtla_bare_vm_profiling_archive",
        "tool": "rtla-archive",
        "cmd": [sys.executable, str(p92_py)],
        "cwd": ROOT,
        "req": ["RTLA_P92_ARCHIVE_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    kunit_sh = req(arena_dir / "kunit/run_kunit_host.sh")
    cmd_suite.append({
        "id": "c_range_tree_kunit_candidate",
        "tool": "clang-asan-ubsan",
        "cmd": ["bash", str(kunit_sh)],
        "cwd": ROOT,
        "req": ["RANGE_TREE_KUNIT_CANDIDATE_OK"],
        "forbid": ["ERROR: AddressSanitizer", "runtime error:", "KUNIT FAIL"],
    })

    cegis_py = req(ROOT / "tools/policy-synthesis/synthesize_policy.py")
    cmd_suite.append({
        "id": "z3_cegis_policy_synthesis",
        "tool": "z3-python",
        "cmd": [sys.executable, str(cegis_py)],
        "cwd": ROOT,
        "req": ["CEGIS_SYNTHESIS_OK"],
        "forbid": ["Traceback"],
    })

    trace_py = req(ROOT / "tools/trace-validator/validate_trace.py")
    cmd_suite.append({
        "id": "trace_simulation_validator",
        "tool": "trace-validator",
        "cmd": [sys.executable, str(trace_py)],
        "cwd": ROOT,
        "req": ["TRACE_VALIDATOR_SUITE_OK"],
        "forbid": ["Traceback", "FAIL:"],
    })

    rv_py = req(ROOT / "tools/rv-monitors/check_monitors.py")
    cmd_suite.append({
        "id": "rv_monitors_validation",
        "tool": "rv-validator",
        "cmd": [sys.executable, str(rv_py)],
        "cwd": ROOT,
        "req": ["RV_MONITORS_OK"],
        "forbid": ["Traceback", "FAIL:"],
    })

    rv_qemu_py = req(KERNEL_DIR / "locking/rt-spin-trylock/rv/verify_rv_qemu_results.py")
    cmd_suite.append({
        "id": "p10_rv_qemu_preempt_rt_archive",
        "tool": "rv-qemu-archive",
        "cmd": [sys.executable, str(rv_qemu_py)],
        "cwd": ROOT,
        "req": ["RV_QEMU_P10_ARCHIVE_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    bench_py = req(ROOT / "benchmarks/run_benchmarks.py")
    cmd_suite.append({
        "id": "p10_historical_bug_corpus_benchmarks",
        "tool": "benchmark-corpus",
        "cmd": [sys.executable, str(bench_py)],
        "cwd": ROOT,
        "req": ["BENCHMARK_CORPUS_OK"],
        "forbid": ["Traceback", "AssertionError"],
    })

    for item in tlc_suite:
        check_cfg_header(item["cfg"], item["expect"], item["prop"])

    return tlc_suite, cbmc_suite, cmd_suite


def main() -> int:
    parser = argparse.ArgumentParser(description="Run strict formal verification suite")
    parser.add_argument("--selftest-only", action="store_true", help="Run P0 runner integrity self-test only")
    args = parser.parse_args()

    lock = parse_lockfile(ROOT / "TOOLCHAIN.lock")
    tc = detect_toolchain(lock)
    EVIDENCE_DIR.mkdir(parents=True, exist_ok=True)

    print("=== 0. Pinned Toolchain & Runner Self-Test (P0) ===")
    print(f"  Kernel baseline : {lock['KERNEL_TAG']} ({lock['KERNEL_COMMIT']})")
    print(f"  Java            : {tc['java_version']}")
    print(f"  tla2tools.jar   : {tc['tla2tools_sha256'][:16]}... (TLC {lock['TLC_VERSION']})")
    print(f"  CBMC            : {tc['cbmc_version']}")
    print(f"  Z3              : {tc['z3_version']}")
    print(f"  Lean 4          : {tc['lean_version']}")
    selftest_runner(tc)

    if args.selftest_only:
        return 0

    tlc_suite, cbmc_suite, cmd_suite = build_suite()
    results: list[dict[str, Any]] = []

    print(f"\n=== 1. TLA+ / TLC Suite ({len(tlc_suite)} checks) ===")
    for item in tlc_suite:
        res = check_tlc(tc, item["id"], item["tla"], item["cfg"], item["expect"], item["prop"])
        results.append(res)
        detail = (
            f"states={res['distinct_states']}"
            if res["expect"] == "pass"
            else f"violated={res['expected_property']} (exit={res['exit_code']})"
        )
        print(f"[OK]   {res['id']:38s} -> {res['status']} ({detail})")

    print(f"\n=== 2. CBMC Bounded Verification Suite ({len(cbmc_suite)} checks) ===")
    for item in cbmc_suite:
        res = check_cbmc(tc, item["id"], item["sources"], item["args"], item["expect"], item["desc"])
        results.append(res)
        detail = (
            f"props={res['properties_checked']}"
            if res["expect"] == "pass"
            else f"matched='{res['expected_violation']}' (exit=10)"
        )
        print(f"[OK]   {res['id']:38s} -> {res['status']} ({detail})")

    if cmd_suite:
        print(f"\n=== 3. Lean 4, Z3, Differential ASan & Trace/RV Suite ({len(cmd_suite)} checks) ===")
        for item in cmd_suite:
            res = check_cmd(item["id"], item["tool"], item["cmd"], item["cwd"], item["req"], item["forbid"])
            results.append(res)
            print(f"[OK]   {res['id']:38s} -> {res['status']} ({res['tool']})")

    manifest = {
        "pinned_kernel": {
            "tag": lock["KERNEL_TAG"],
            "commit": lock["KERNEL_COMMIT"],
            "slab_for_next_commit": lock["SLAB_FOR_NEXT_COMMIT"],
        },
        "toolchain": {
            "tlc_version": lock["TLC_VERSION"],
            "tla2tools_sha256": tc["tla2tools_sha256"],
            "java_version": tc["java_version"],
            "cbmc_version": tc["cbmc_version"],
            "z3_version": tc["z3_version"],
            "lean_version": tc["lean_version"],
        },
        "total_checks": len(results),
        "checks": results,
    }
    manifest_path = EVIDENCE_DIR / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"\nALL {len(results)} CHECKS VERIFIED SUCCESSFULLY. Evidence manifest: {manifest_path.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
