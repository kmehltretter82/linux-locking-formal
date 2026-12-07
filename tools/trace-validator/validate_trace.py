#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Kernel Trace Simulation Conformance Validator with Partial-Observation Semantics (P10.1a + P10.1b).

Checks concrete JSON kernel lock/allocator execution traces — both synthetic
forward-simulation traces AND real captured Linux `v7.4-rc5` `PREEMPT_RT`
`ftrace` traces (`traces-20261207/`) — against the abstract next-state relation:
    K ---> K'   ==>   alpha(K) --->^*_M alpha(K')

Three-way partial-observation verdict semantics (P10.1b, aligned with
`kmehltretter82/linux-rv-lean` `ReplayContract.lean`):
  - `VALID`: Complete observation (0 dropped events / ring-buffer overflows)
    and every event simulates legally under the abstract model.
  - `INCONCLUSIVE_PARTIAL_OBS`: A `ringbuf_overflow` / `dropped_events` or
    `uninstrumented_gap` occurred and either (a) a subsequent state-sync anomaly
    is explainable by unobserved legal transitions during the gap, or (b) the
    trace contains unobserved gaps without any provably unexplainable violation.
  - `REJECTED_VIOLATION`: A provable safety violation occurred that CANNOT be
    explained by dropped events or bounded per-CPU clock skew (e.g.,
    `RAW_SELF_DEADLOCK`, `ILLEGAL_LATERAL_STEAL`, `RT_ALLOC_UNDER_UNSAFE_RAW`,
    or an unbalanced unlock with zero unobserved gaps).

Also handles bounded per-CPU clock skew (`max_skew_ns` tolerance on non-monotonic
cross-CPU timestamps; same-CPU backward timestamps beyond skew are rejected).
"""

from __future__ import annotations

from dataclasses import dataclass, field
import hashlib
import json
from pathlib import Path
import sys
from typing import Any


VERDICT_VALID = "VALID"
VERDICT_INCONCLUSIVE = "INCONCLUSIVE_PARTIAL_OBS"
VERDICT_REJECTED = "REJECTED_VIOLATION"

DEFAULT_MAX_SKEW_NS = 50_000  # 50 us bounded cross-CPU clock-skew tolerance


def is_rt_or_dl(sched_class: str) -> bool:
    return sched_class in ("FIFO", "RR", "DL")


def can_steal(
    task_class: str, task_prio: int, top_class: str, top_prio: int
) -> bool:
    tp = task_prio if is_rt_or_dl(task_class) else 120
    wp = top_prio if is_rt_or_dl(top_class) else 120
    if tp < wp:
        return True
    if is_rt_or_dl(task_class):
        return False
    return tp == wp


@dataclass
class SimState:
    raw_owner: dict[str, str | None] = field(default_factory=dict)
    rt_owner: str | None = None
    has_waiters_bit: bool = False
    rt_waiters: dict[str, tuple[str, int]] = field(default_factory=dict)
    # Per-CPU unsafe raw-lock depth for real ftrace `nolock_rv:*` / `lock:*` streams
    cpu_unsafe_raw_depth: dict[int, int] = field(default_factory=dict)
    cpu_last_ts_ns: dict[int, int] = field(default_factory=dict)
    global_max_ts_ns: int | None = None
    saw_partial_obs_gap: bool = False
    gap_resynced_cpus: set[int] = field(default_factory=set)


@dataclass
class ValidationResult:
    verdict: str
    code: str
    detail: str
    events_checked: int
    dropped_events: int = 0


def validate_trace_events(
    events: list[dict[str, Any]],
    max_skew_ns: int = DEFAULT_MAX_SKEW_NS,
) -> ValidationResult:
    """Validate a trace under partial-observation & bounded-skew semantics."""
    st = SimState()
    total_dropped = 0

    for idx, ev in enumerate(events):
        op = ev["op"]
        cpu = int(ev.get("cpu", 0))
        task = str(ev.get("task", f"cpu{cpu}"))

        # 1. Timestamp / bounded per-CPU clock-skew check (when timestamps present)
        if "ts_ns" in ev:
            ts = int(ev["ts_ns"])
            prev_cpu_ts = st.cpu_last_ts_ns.get(cpu)
            if prev_cpu_ts is not None and ts < prev_cpu_ts:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "SAME_CPU_TIME_REVERSAL",
                    f"step {idx}: cpu {cpu} timestamp went backward ({ts} < {prev_cpu_ts})",
                    idx + 1,
                    total_dropped,
                )
            st.cpu_last_ts_ns[cpu] = ts
            if st.global_max_ts_ns is not None and (st.global_max_ts_ns - ts) > max_skew_ns:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "EXCESSIVE_CLOCK_SKEW",
                    f"step {idx}: cross-CPU skew {st.global_max_ts_ns - ts}ns > {max_skew_ns}ns",
                    idx + 1,
                    total_dropped,
                )
            if st.global_max_ts_ns is None or ts > st.global_max_ts_ns:
                st.global_max_ts_ns = ts

        # 2. Partial-observation gap markers (ftrace ring-buffer overflow / uninstrumented gap)
        if op in ("ringbuf_overflow", "dropped_events", "uninstrumented_gap"):
            dropped = int(ev.get("dropped", 1))
            total_dropped += max(dropped, 1)
            st.saw_partial_obs_gap = True
            # After a gap, per-CPU lock state is unknown until resynchronized!
            st.gap_resynced_cpus.clear()
            continue

        # 3. Real kernel ftrace `nolock_rv:*` and `rv:*` tracepoint events (P10.1b / P10.2b)
        if op == "nolock_raw_enter":
            st.cpu_unsafe_raw_depth[cpu] = st.cpu_unsafe_raw_depth.get(cpu, 0) + 1
            st.gap_resynced_cpus.add(cpu)
            continue

        if op == "nolock_raw_exit":
            cur_d = st.cpu_unsafe_raw_depth.get(cpu, 0)
            if cur_d <= 0:
                if st.saw_partial_obs_gap and cpu not in st.gap_resynced_cpus:
                    # Explainable by a missed `nolock_raw_enter` during the dropped-event gap!
                    st.cpu_unsafe_raw_depth[cpu] = 0
                    st.gap_resynced_cpus.add(cpu)
                    continue
                return ValidationResult(
                    VERDICT_REJECTED,
                    "UNBALANCED_RAW_EXIT",
                    f"step {idx}: cpu {cpu} exited unsafe raw lock with depth=0 and no gap",
                    idx + 1,
                    total_dropped,
                )
            st.cpu_unsafe_raw_depth[cpu] = cur_d - 1
            continue

        if op == "nolock_rt_alloc":
            # Direct runtime mark_depth from kernel tracepoint (or tracked depth)
            mark_depth = int(ev.get("mark_depth", st.cpu_unsafe_raw_depth.get(cpu, 0)))
            tracked_depth = st.cpu_unsafe_raw_depth.get(cpu, 0)
            if mark_depth > 0 or tracked_depth > 0:
                # Provable safety violation: rt_mutex-backed allocation executed while
                # holding a wait_lock-closure raw lock! Cannot be excused by gaps!
                return ValidationResult(
                    VERDICT_REJECTED,
                    "RT_ALLOC_UNDER_UNSAFE_RAW",
                    f"step {idx}: cpu {cpu} task {task} called kmalloc_nolock rt_mutex path with mark_depth={mark_depth}",
                    idx + 1,
                    total_dropped,
                )
            continue

        if op == "rv_error":
            return ValidationResult(
                VERDICT_REJECTED,
                "RT_ALLOC_UNDER_UNSAFE_RAW",
                f"step {idx}: kernel RV monitor reported error: {ev.get('detail', '')}",
                idx + 1,
                total_dropped,
            )

        if op in ("lock_acquire", "lock_release", "rv_event"):
            # Observed lockdep/RV tracepoint recorded in ftrace; structurally valid
            continue

        # 4. Abstract lock / rt_mutex forward-simulation events (P10.1a)
        if op == "raw_lock_acquire":
            lock = ev["lock"]
            cur = st.raw_owner.get(lock)
            if cur is not None:
                if cur == task:
                    return ValidationResult(
                        VERDICT_REJECTED,
                        "RAW_SELF_DEADLOCK",
                        f"step {idx}: {task} self-deadlocks on {lock}",
                        idx + 1,
                        total_dropped,
                    )
                if st.saw_partial_obs_gap:
                    st.raw_owner[lock] = task
                    continue
                return ValidationResult(
                    VERDICT_REJECTED,
                    "RAW_CONTENDED_SPIN",
                    f"step {idx}: {lock} already held by {cur}",
                    idx + 1,
                    total_dropped,
                )
            st.raw_owner[lock] = task

        elif op == "raw_lock_release":
            lock = ev["lock"]
            if st.raw_owner.get(lock) != task:
                if st.saw_partial_obs_gap:
                    # Missing acquire could have happened in the dropped-event gap
                    st.raw_owner[lock] = None
                    continue
                return ValidationResult(
                    VERDICT_REJECTED,
                    "UNBALANCED_RAW_UNLOCK",
                    f"step {idx}: {task} does not own {lock}",
                    idx + 1,
                    total_dropped,
                )
            st.raw_owner[lock] = None

        elif op == "rt_lock_fast":
            if st.rt_owner is not None or st.has_waiters_bit:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "INVALID_FAST_LOCK",
                    f"step {idx}: fast lock requires unowned & !has_waiters",
                    idx + 1,
                    total_dropped,
                )
            st.rt_owner = task

        elif op == "rt_enqueue_waiter":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "MISSING_WAIT_OR_PI_LOCK",
                    f"step {idx}: enqueue requires wait_lock + pi_{task}",
                    idx + 1,
                    total_dropped,
                )
            st.has_waiters_bit = True
            st.rt_waiters[task] = (ev.get("sched_class", "NORMAL"), int(ev.get("prio", 120)))

        elif op == "rt_mark_wakeup_next_waiter":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "MISSING_WAIT_OR_PI_LOCK",
                    f"step {idx}: mark_wakeup requires wait_lock + pi_{task}",
                    idx + 1,
                    total_dropped,
                )
            if not st.rt_waiters:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "MARK_EMPTY_WAITERS",
                    f"step {idx}: no waiters queued",
                    idx + 1,
                    total_dropped,
                )
            st.rt_owner = None
            st.has_waiters_bit = True

        elif op == "rt_trylock_steal":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "MISSING_WAIT_OR_PI_LOCK",
                    f"step {idx}: steal requires wait_lock + pi_{task}",
                    idx + 1,
                    total_dropped,
                )
            if st.rt_owner is not None:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "STEAL_WHILE_OWNED",
                    f"step {idx}: rt_mutex already owned by {st.rt_owner}",
                    idx + 1,
                    total_dropped,
                )
            t_cls = ev.get("sched_class", "NORMAL")
            t_prio = int(ev.get("prio", 120))
            if st.rt_waiters:
                top_w, (w_cls, w_prio) = min(st.rt_waiters.items(), key=lambda kv: kv[1][1])
                if not can_steal(t_cls, t_prio, w_cls, w_prio):
                    return ValidationResult(
                        VERDICT_REJECTED,
                        "ILLEGAL_LATERAL_STEAL",
                        f"step {idx}: {task}({t_cls}:{t_prio}) cannot steal from {top_w}({w_cls}:{w_prio})",
                        idx + 1,
                        total_dropped,
                    )
            st.rt_owner = task
            st.has_waiters_bit = bool(st.rt_waiters)

        elif op == "rt_trylock_fail_cannot_steal":
            if st.raw_owner.get("wait_lock") != task:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "MISSING_WAIT_LOCK",
                    f"step {idx}: slowtrylock requires wait_lock",
                    idx + 1,
                    total_dropped,
                )
            t_cls = ev.get("sched_class", "NORMAL")
            t_prio = int(ev.get("prio", 120))
            top_w, (w_cls, w_prio) = min(st.rt_waiters.items(), key=lambda kv: kv[1][1])
            if can_steal(t_cls, t_prio, w_cls, w_prio):
                return ValidationResult(
                    VERDICT_REJECTED,
                    "SPURIOUS_STEAL_REJECT",
                    f"step {idx}: steal was actually allowed",
                    idx + 1,
                    total_dropped,
                )

        elif op == "rt_woken_take":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "MISSING_WAIT_OR_PI_LOCK",
                    f"step {idx}: woken take requires wait_lock + pi_{task}",
                    idx + 1,
                    total_dropped,
                )
            if st.rt_owner is not None or task not in st.rt_waiters:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "INVALID_WOKEN_TAKE",
                    f"step {idx}: invalid woken take",
                    idx + 1,
                    total_dropped,
                )
            del st.rt_waiters[task]
            st.rt_owner = task
            st.has_waiters_bit = bool(st.rt_waiters)

        elif op == "rt_unlock_fast":
            if st.rt_owner != task or st.has_waiters_bit:
                return ValidationResult(
                    VERDICT_REJECTED,
                    "INVALID_FAST_UNLOCK",
                    f"step {idx}: fast unlock invalid",
                    idx + 1,
                    total_dropped,
                )
            st.rt_owner = None

        else:
            return ValidationResult(
                VERDICT_REJECTED,
                "UNKNOWN_EVENT",
                f"step {idx}: unknown op {op}",
                idx + 1,
                total_dropped,
            )

    if st.saw_partial_obs_gap:
        return ValidationResult(
            VERDICT_INCONCLUSIVE,
            "PARTIAL_OBSERVATION_GAP",
            f"{total_dropped} dropped/uninstrumented event(s); no provable safety violation observed",
            len(events),
            total_dropped,
        )

    return ValidationResult(
        VERDICT_VALID,
        "CONFORMANT",
        f"all {len(events)} events simulated cleanly with complete observation",
        len(events),
        0,
    )


def build_synthetic_corpus() -> tuple[
    list[tuple[str, list[dict[str, Any]]]],
    list[tuple[str, list[dict[str, Any]]]],
    list[tuple[str, str, list[dict[str, Any]]]],
]:
    valid_traces = [
        (
            "valid_arena_fast_path_with_bounded_skew",
            [
                {"op": "raw_lock_acquire", "cpu": 0, "ts_ns": 1000, "task": "T1", "lock": "arena_lock"},
                {"op": "rt_lock_fast", "cpu": 0, "ts_ns": 2000, "task": "T1"},
                {"op": "rt_unlock_fast", "cpu": 0, "ts_ns": 3000, "task": "T1"},
                {"op": "raw_lock_release", "cpu": 0, "ts_ns": 4000, "task": "T1", "lock": "arena_lock"},
                # Cross-CPU event within 50us clock skew tolerance (3500 vs global 4000 -> 500ns skew)
                {"op": "nolock_rt_alloc", "cpu": 1, "ts_ns": 3500, "task": "T2", "mark_depth": 0},
            ],
        ),
        (
            "valid_contended_handoff_and_fifo_no_lateral_steal",
            [
                {"op": "rt_lock_fast", "task": "T0"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
                {"op": "rt_enqueue_waiter", "task": "T2", "sched_class": "FIFO", "prio": 50},
                {"op": "raw_lock_release", "task": "T2", "lock": "pi_T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "pi_T0"},
                {"op": "rt_mark_wakeup_next_waiter", "task": "T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "pi_T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "hrtimer_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "wait_lock"},
                {"op": "rt_trylock_fail_cannot_steal", "task": "T1", "sched_class": "FIFO", "prio": 50},
                {"op": "raw_lock_release", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_release", "task": "T1", "lock": "hrtimer_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
                {"op": "rt_woken_take", "task": "T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "pi_T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "wait_lock"},
                {"op": "rt_unlock_fast", "task": "T2"},
            ],
        ),
    ]

    inconclusive_traces = [
        (
            "neg_dropped_events_ringbuf_overflow_inconclusive",
            [
                {"op": "nolock_raw_enter", "cpu": 0, "ts_ns": 1000, "task": "kworker"},
                {"op": "nolock_raw_exit", "cpu": 0, "ts_ns": 2000, "task": "kworker"},
                {"op": "ringbuf_overflow", "cpu": 0, "dropped": 17},
                # Exit without visible enter AFTER overflow -> explainable via legal gap completion!
                {"op": "nolock_raw_exit", "cpu": 0, "ts_ns": 9000, "task": "kworker"},
                {"op": "nolock_rt_alloc", "cpu": 0, "ts_ns": 10000, "task": "kworker", "mark_depth": 0},
            ],
        ),
        (
            "neg_uninstrumented_gap_inconclusive",
            [
                {"op": "uninstrumented_gap", "cpu": 1, "dropped": 3},
                {"op": "raw_lock_release", "cpu": 1, "task": "T1", "lock": "pi_T1"},
            ],
        ),
    ]

    rejected_traces = [
        (
            "neg_cfg1_pi_lock_self_deadlock",
            "RAW_SELF_DEADLOCK",
            [
                {"op": "rt_lock_fast", "task": "T0"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
                {"op": "rt_enqueue_waiter", "task": "T2", "sched_class": "NORMAL", "prio": 120},
                {"op": "raw_lock_release", "task": "T2", "lock": "pi_T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "pi_T0"},
                {"op": "rt_mark_wakeup_next_waiter", "task": "T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "pi_T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
            ],
        ),
        (
            "neg_illegal_fifo_equal_prio_lateral_steal",
            "ILLEGAL_LATERAL_STEAL",
            [
                {"op": "rt_lock_fast", "task": "T0"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
                {"op": "rt_enqueue_waiter", "task": "T2", "sched_class": "FIFO", "prio": 50},
                {"op": "raw_lock_release", "task": "T2", "lock": "pi_T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "pi_T0"},
                {"op": "rt_mark_wakeup_next_waiter", "task": "T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "pi_T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "pi_T1"},
                {"op": "rt_trylock_steal", "task": "T1", "sched_class": "FIFO", "prio": 50},
            ],
        ),
        (
            "neg_forged_unbalanced_unlock_without_gap",
            "UNBALANCED_RAW_UNLOCK",
            [
                {"op": "raw_lock_acquire", "task": "T1", "lock": "arena_lock"},
                {"op": "raw_lock_release", "task": "T2", "lock": "arena_lock"},
            ],
        ),
        (
            "neg_forged_rt_alloc_under_raw_even_after_overflow",
            "RT_ALLOC_UNDER_UNSAFE_RAW",
            [
                {"op": "ringbuf_overflow", "cpu": 0, "dropped": 5},
                {"op": "nolock_raw_enter", "cpu": 0, "ts_ns": 5000, "task": "repro"},
                {"op": "nolock_rt_alloc", "cpu": 0, "ts_ns": 5100, "task": "repro", "mark_depth": 1},
            ],
        ),
    ]

    return valid_traces, inconclusive_traces, rejected_traces


def verify_captured_kernel_traces(traces_dir: Path) -> int:
    """Verify real captured QEMU ftrace JSON traces (P10.1b) when archived."""
    manifest_path = traces_dir / "manifest.json"
    if not manifest_path.is_file():
        return 0

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    checked = 0
    for entry in manifest["traces"]:
        tpath = traces_dir / entry["file"]
        assert tpath.is_file(), f"Missing captured kernel trace: {tpath}"
        h = hashlib.sha256(tpath.read_bytes()).hexdigest()
        assert h == entry["sha256"], f"SHA-256 mismatch on {entry['file']}"
        payload = json.loads(tpath.read_text(encoding="utf-8"))
        res = validate_trace_events(payload["events"])
        want = entry["expected_verdict"]
        assert res.verdict == want, (
            f"Captured trace {entry['name']}: expected {want}, got {res.verdict} ({res.code}: {res.detail})"
        )
        if "expected_code" in entry:
            assert res.code == entry["expected_code"], (
                f"Captured trace {entry['name']}: expected code {entry['expected_code']}, got {res.code}"
            )
        print(
            f"[KERNEL TRACE OK] {entry['name']:36s} -> {res.verdict:24s} "
            f"({res.events_checked} real ftrace events, {res.code})"
        )
        checked += 1
    assert checked >= 3, f"Expected >= 3 captured kernel traces (P10.1b), found {checked}"
    return checked


def main() -> int:
    valid_traces, inconclusive_traces, rejected_traces = build_synthetic_corpus()

    for name, trace in valid_traces:
        res = validate_trace_events(trace)
        if res.verdict != VERDICT_VALID:
            print(f"FAIL: valid trace '{name}' got {res.verdict} ({res.code}: {res.detail})", file=sys.stderr)
            return 1
        print(f"[TRACE OK] {name:46s} -> {res.verdict} ({res.events_checked} events)")

    for name, trace in inconclusive_traces:
        res = validate_trace_events(trace)
        if res.verdict != VERDICT_INCONCLUSIVE:
            print(f"FAIL: partial-obs trace '{name}' expected {VERDICT_INCONCLUSIVE}, got {res.verdict}", file=sys.stderr)
            return 1
        print(f"[TRACE OK] {name:46s} -> {res.verdict} (dropped={res.dropped_events})")

    for name, expected_code, trace in rejected_traces:
        res = validate_trace_events(trace)
        if res.verdict != VERDICT_REJECTED or res.code != expected_code:
            print(
                f"FAIL: negative trace '{name}' expected {VERDICT_REJECTED}/{expected_code}, "
                f"got {res.verdict}/{res.code} ({res.detail})",
                file=sys.stderr,
            )
            return 1
        print(f"[TRACE OK] {name:46s} -> {res.verdict} ({res.code})")

    captured = verify_captured_kernel_traces(Path(__file__).resolve().parent / "traces-20261207")
    print(
        f"TRACE_VALIDATOR_SUITE_OK ({len(valid_traces)} valid, {len(inconclusive_traces)} inconclusive partial-obs, "
        f"{len(rejected_traces)} rejected, {captured} real captured QEMU ftrace traces)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
