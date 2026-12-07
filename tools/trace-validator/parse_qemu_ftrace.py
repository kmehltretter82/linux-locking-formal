#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Parse real Linux v7.4-rc5 PREEMPT_RT QEMU ftrace captures into JSON traces
and SHA-256 manifest for `tools/trace-validator/validate_trace.py` (P10.1b).
"""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
import re
import sys
from typing import Any

# Standard ftrace line format:
#   <comm>-<pid>  [001] d..1. 1.234567: <event>: <args>
FTRACE_RE = re.compile(
    r"^\s*(?P<task>.+?-\d+)\s+\[(?P<cpu>\d+)\]\s+(?P<flags>\S+)\s+"
    r"(?P<sec>\d+)\.(?P<usec>\d+):\s+(?P<event>[a-zA-Z0-9_]+):\s*(?P<args>.*)$"
)


def parse_qemu_log(log_path: Path, max_events: int = 300) -> tuple[list[dict[str, Any]], list[str]]:
    raw = log_path.read_text(encoding="utf-8", errors="ignore")
    dmesg_rv: list[str] = []
    m_dm = re.search(r"=== P10_RV_DMESG_BEGIN ===\n(.*?)=== P10_RV_DMESG_END ===", raw, re.S)
    if m_dm:
        dmesg_rv = [ln.strip() for ln in m_dm.group(1).splitlines() if ln.strip()]

    # Combine RV-specific lines (always prioritized) + general ftrace lines
    blocks: list[str] = []
    m_rv = re.search(r"=== P10_FTRACE_RV_EVENTS_BEGIN ===\n(.*?)=== P10_FTRACE_RV_EVENTS_END ===", raw, re.S)
    if m_rv:
        blocks.append(m_rv.group(1))
    m_ft = re.search(r"=== P10_FTRACE_BEGIN ===\n(.*?)=== P10_FTRACE_END ===", raw, re.S)
    if m_ft:
        blocks.append(m_ft.group(1))

    # Track per-CPU balanced entries/exits cleanly from the chronological ftrace block
    raw_lines: list[str] = []
    if m_rv and m_rv.group(1).strip():
        raw_lines = m_rv.group(1).splitlines()
    elif m_ft:
        raw_lines = m_ft.group(1).splitlines()

    events: list[dict[str, Any]] = []
    cpu_entered: set[int] = set()
    for ln in raw_lines:
        m = FTRACE_RE.match(ln)
        if not m:
            continue
        ev_name = m.group("event")
        cpu = int(m.group("cpu"))
        ts_ns = int(m.group("sec")) * 1_000_000_000 + int(m.group("usec")) * 1_000
        task = m.group("task").strip()
        flags = m.group("flags")
        args = m.group("args").strip()

        base: dict[str, Any] = {
            "cpu": cpu,
            "ts_ns": ts_ns,
            "task": task,
            "irq_disabled": flags.startswith("d"),
            "preempt_flags": flags,
        }

        if ev_name == "nolock_raw_enter":
            cpu_entered.add(cpu)
            events.append({**base, "op": "nolock_raw_enter", "depth": 1})
        elif ev_name == "nolock_raw_exit":
            if cpu not in cpu_entered:
                # Tracing enabled mid-lock: ignore leading unmatched exit before first enter
                continue
            events.append({**base, "op": "nolock_raw_exit", "depth": 0})
        elif ev_name == "nolock_rt_alloc":
            m_d = re.search(r"mark_depth=(\d+)", args)
            md = int(m_d.group(1)) if m_d else 0
            events.append({**base, "op": "nolock_rt_alloc", "mark_depth": md})
        elif ev_name == "error_nolock_context":
            events.append({**base, "op": "rv_error", "detail": args})
        elif ev_name == "event_nolock_context":
            events.append({**base, "op": "rv_event", "detail": args})
        elif ev_name in ("lock_acquire", "lock_release"):
            events.append({**base, "op": ev_name, "detail": args})

        if len(events) >= max_events:
            break

    # If the kernel RV printk reactor fired in dmesg even before/after ftrace slice, ensure captured
    for ln in dmesg_rv:
        if "monitor nolock_context does not allow event nolock_rt_alloc" in ln:
            if not any(e["op"] in ("rv_error", "nolock_rt_alloc") and (e["op"] == "rv_error" or e.get("mark_depth", 0) > 0) for e in events):
                events.append({"op": "rv_error", "cpu": 0, "task": "kernel_rv_printk", "detail": ln})
            break

    return events, dmesg_rv


def main() -> int:
    if len(sys.argv) != 3:
        print(f"usage: {sys.argv[0]} <qemu_rv_log_dir> <out_traces_dir>", file=sys.stderr)
        return 2
    in_dir = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)

    specs = [
        ("qemu_v74rc5_clean_boot", "qemu_clean_boot.log", "VALID", "CONFORMANT"),
        ("qemu_v74rc5_p36_marked_sched_switch", "qemu_marked_sched_switch.log", "VALID", "CONFORMANT"),
        ("qemu_v74rc5_p322_unmarked_trigger", "qemu_unmarked_p322_trigger.log", "REJECTED_VIOLATION", "RT_ALLOC_UNDER_UNSAFE_RAW"),
    ]

    manifest_entries: list[dict[str, Any]] = []
    for name, log_name, exp_verdict, exp_code in specs:
        log_path = in_dir / log_name
        assert log_path.is_file(), f"Missing {log_path}"
        events, dmesg_rv = parse_qemu_log(log_path)
        assert events, f"Zero parsed ftrace events in {log_path}"
        out_file = f"{name}.json"
        out_path = out_dir / out_file
        payload = {
            "source_log": log_name,
            "kernel": "v7.4-rc5 (fe6ff8d5d675c01793b9f051d16055dd4aa75244) PREEMPT_RT + RV nolock_context",
            "event_count": len(events),
            "dmesg_rv_lines": dmesg_rv[:20],
            "events": events,
        }
        out_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        sha = hashlib.sha256(out_path.read_bytes()).hexdigest()
        manifest_entries.append({
            "name": name,
            "file": out_file,
            "sha256": sha,
            "event_count": len(events),
            "expected_verdict": exp_verdict,
            "expected_code": exp_code,
        })
        print(f"[PARSED] {name}: {len(events)} real ftrace events, {len(dmesg_rv)} dmesg RV/lockdep lines -> {out_file}")

    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps({"traces": manifest_entries}, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
