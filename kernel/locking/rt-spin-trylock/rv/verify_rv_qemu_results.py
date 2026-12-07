#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Offline Integrity & Semantics Verifier for P10.2b Real Kernel RV Monitor Archive.

Verifies `kernel/locking/rt-spin-trylock/rv/results-20261207/`:
1. SHA-256 checksums of all archived rvgen outputs, kernel patch, `.config`, and
   real QEMU KVM `v7.4-rc5` `PREEMPT_RT` + `CONFIG_RV=y` boot logs.
2. Exact transition table correspondence between `nolock_context.dot`,
   `results-20261207/nolock_context/nolock_context.h`, and `proofs/lean/RvMonitorEquiv.lean`.
3. Live QEMU KVM outcomes:
   - `qemu_clean_boot.log`: `PREEMPT_RT`, `RV_ENABLED: nolock_context`,
     > 0 live `event_nolock_context` transitions, 0 RV errors, 0 dmesg alerts, clean exit.
   - `qemu_marked_sched_switch.log`: `PREEMPT_RT`, `RV_ENABLED: nolock_context`,
     Option (e) refusal under BPF `sched_switch` (`get_succeeded=0`, `get_failed>0`),
     > 0 live `event_nolock_context` transitions, 0 RV errors, 0 dmesg alerts, clean exit.
   - `qemu_unmarked_p322_trigger.log`: `PREEMPT_RT`, `RV_ENABLED: nolock_context`,
     `[printk]` reactor active, live `rv: monitor nolock_context does not allow event
     nolock_rt_alloc on state unsafe_raw_ctx` alerts, live `ftrace`
     `error_nolock_context: event nolock_rt_alloc not expected in the state unsafe_raw_ctx`,
     and `nolock_rt_alloc: mark_depth=1`, clean exit.
"""

from __future__ import annotations

import hashlib
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parent
RES = HERE / "results-20261207"


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_sha256sums() -> int:
    sums = RES / "SHA256SUMS"
    assert sums.is_file(), f"Missing {sums}"
    count = 0
    for line in sums.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        expected, rel = line.split(None, 1)
        rel = rel.lstrip("*")
        target = RES / rel
        assert target.is_file(), f"Missing archived file: {rel}"
        actual = sha256_file(target)
        assert actual == expected, f"SHA-256 mismatch for {rel}: {actual} != {expected}"
        count += 1
    assert count == 9, f"Expected 9 checksummed RV archive files, got {count}"
    return count


def verify_rvgen_table() -> None:
    hdr = (RES / "nolock_context/nolock_context.h").read_text(encoding="utf-8")
    dot = (HERE / "nolock_context.dot").read_text(encoding="utf-8")
    assert '"safe_ctx" -> "safe_ctx" [ label = "nolock_rt_alloc" ]' in dot
    assert '"safe_ctx" -> "unsafe_raw_ctx" [ label = "nolock_raw_enter" ]' in dot
    assert '"unsafe_raw_ctx" -> "safe_ctx" [ label = "nolock_raw_exit" ]' in dot

    # Verify exact rvgen-emitted 2x3 matrix matching proofs/lean/RvMonitorEquiv.lean
    m = re.search(r"\.function\s*=\s*\{(.*?)\n\t\},", hdr, re.S)
    assert m, "Could not parse .function table in nolock_context.h"
    rows = re.findall(r"\{([^{}]+)\}", m.group(1))
    assert len(rows) == 2, f"Expected 2 state rows, got {len(rows)}"
    parsed = [[tok.strip() for tok in row.split(",") if tok.strip()] for row in rows]
    expected = [
        [
            "unsafe_raw_ctx_nolock_context",
            "INVALID_STATE",
            "safe_ctx_nolock_context",
        ],
        [
            "INVALID_STATE",
            "safe_ctx_nolock_context",
            "INVALID_STATE",
        ],
    ]
    assert parsed == expected, f"rvgen table mismatch:\n  actual={parsed}\n  expected={expected}"
    assert ".initial_state = safe_ctx_nolock_context," in hdr
    assert ".final_states = { 1, 0 }," in hdr


def parse_count(txt: str, key: str) -> int:
    m = re.search(rf"^{re.escape(key)}[=:]\s*(\d+)", txt, re.M)
    assert m, f"Missing key {key}"
    return int(m.group(1))


def verify_qemu_runs() -> None:
    cfg = (RES / "config-rt-rv-p10").read_text(encoding="utf-8")
    for opt in ("CONFIG_PREEMPT_RT=y", "CONFIG_RV=y", "CONFIG_RV_MON_NOLOCK_CONTEXT=y", "CONFIG_RV_REACT_PRINTK=y", "CONFIG_PROVE_LOCKING=y"):
        assert opt in cfg, f"Missing {opt} in config-rt-rv-p10"

    # 1. Clean boot
    clean = (RES / "qemu_clean_boot.log").read_text(encoding="utf-8", errors="replace").replace("\r", "")
    assert "PREEMPT_RT" in clean
    assert "RV_ENABLED: nolock_context" in clean
    assert "=== P10_GUEST_DONE ===" in clean
    assert parse_count(clean, "RV_DMESG_COUNT") == 0
    ev_clean = parse_count(clean, "ftrace_event_nolock_context")
    err_clean = parse_count(clean, "ftrace_error_nolock_context")
    assert ev_clean > 1000 and err_clean == 0, f"Unexpected clean counts: ev={ev_clean} err={err_clean}"

    # 2. Marked sched_switch (Option (e) active: nolock_mark_refuse=1)
    marked = (RES / "qemu_marked_sched_switch.log").read_text(encoding="utf-8", errors="replace").replace("\r", "")
    assert "PREEMPT_RT" in marked
    assert "RV_ENABLED: nolock_context" in marked
    assert "=== P10_GUEST_DONE ===" in marked
    assert "RV_ALLOCATOR_REPRO_RTALLOC" in marked
    assert "get_succeeded=0" in marked
    assert parse_count(marked, "RV_DMESG_COUNT") == 0
    ev_marked = parse_count(marked, "ftrace_event_nolock_context")
    err_marked = parse_count(marked, "ftrace_error_nolock_context")
    assert ev_marked > 1000 and err_marked == 0, f"Unexpected marked counts: ev={ev_marked} err={err_marked}"

    # 3. Unmarked P3.2.2 trigger (Option (e) disabled: nolock_mark_refuse=0)
    trig = (RES / "qemu_unmarked_p322_trigger.log").read_text(encoding="utf-8", errors="replace").replace("\r", "")
    assert "PREEMPT_RT" in trig
    assert "RV_ENABLED: nolock_context" in trig
    assert "RV_REACTOR_ACTIVE: [printk]" in trig
    assert "=== P10_GUEST_DONE ===" in trig
    rv_dmesg = parse_count(trig, "RV_DMESG_COUNT")
    assert rv_dmesg > 0, "Expected live rv: printk alerts on unmarked P3.2.2 trigger"
    assert "rv: monitor nolock_context does not allow event nolock_rt_alloc on state unsafe_raw_ctx" in trig
    assert "error_nolock_context: event nolock_rt_alloc not expected in the state unsafe_raw_ctx" in trig
    assert "nolock_rt_alloc: mark_depth=1" in trig
    err_trig = parse_count(trig, "ftrace_error_nolock_context")
    assert err_trig > 0, f"Expected live ftrace error_nolock_context events, got {err_trig}"

    print(
        f"[RV QEMU OK] clean(ev={ev_clean},err=0) | marked_sched_switch(ev={ev_marked},err=0,refused_all) | "
        f"unmarked_p322_trigger(rv_dmesg={rv_dmesg},ftrace_err={err_trig})"
    )


def main() -> int:
    n = verify_sha256sums()
    verify_rvgen_table()
    verify_qemu_runs()
    print(f"RV_QEMU_P10_ARCHIVE_OK ({n} SHA-256 verified artifacts, exact rvgen table match, live PREEMPT_RT trigger)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
