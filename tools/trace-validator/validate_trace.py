#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Kernel Trace Simulation Conformance Validator (P10.1).

Checks concrete JSON kernel lock/allocator execution traces against the abstract
next-state relation of our TLA+ models via forward simulation:
    K ---> K'   ==>   alpha(K) --->^*_M alpha(K')

Validates both:
  1. Positive conformance traces (must simulate cleanly with 0 invariant errors):
       - Valid arena->spinlock + rt_spin_trylock fast path
       - Valid contended T0 -> T2 rt_mutex_slowunlock handoff
       - Valid FIFO equal-priority lateral-steal rejection (Cfg6)
  2. Negative traces (must be rejected with exact violation code):
       - Illegal lateral steal by equal-priority FIFO task (violates CanSteal!)
       - Raw-spinlock self-deadlock on pi_T2 (Cfg1 trace)
       - Unbalanced raw_spin_unlock without ownership
"""

from __future__ import annotations

from dataclasses import dataclass, field
import json
import sys
from typing import Any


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
    rt_waiters: dict[str, tuple[str, int]] = field(default_factory=dict)  # task -> (class, prio)


class TraceViolation(Exception):
    def __init__(self, code: str, msg: str) -> None:
        super().__init__(f"{code}: {msg}")
        self.code = code


def validate_trace_events(events: list[dict[str, Any]]) -> None:
    st = SimState()

    for idx, ev in enumerate(events):
        op = ev["op"]
        task = ev["task"]

        if op == "raw_lock_acquire":
            lock = ev["lock"]
            cur = st.raw_owner.get(lock)
            if cur is not None:
                if cur == task:
                    raise TraceViolation("RAW_SELF_DEADLOCK", f"step {idx}: {task} self-deadlocks on {lock}")
                raise TraceViolation("RAW_CONTENDED_SPIN", f"step {idx}: {lock} already held by {cur}")
            st.raw_owner[lock] = task

        elif op == "raw_lock_release":
            lock = ev["lock"]
            if st.raw_owner.get(lock) != task:
                raise TraceViolation("UNBALANCED_RAW_UNLOCK", f"step {idx}: {task} does not own {lock}")
            st.raw_owner[lock] = None

        elif op == "rt_lock_fast":
            if st.rt_owner is not None or st.has_waiters_bit:
                raise TraceViolation("INVALID_FAST_LOCK", f"step {idx}: fast lock requires unowned & !has_waiters")
            st.rt_owner = task

        elif op == "rt_enqueue_waiter":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                raise TraceViolation("MISSING_WAIT_OR_PI_LOCK", f"step {idx}: enqueue requires wait_lock + pi_{task}")
            st.has_waiters_bit = True
            st.rt_waiters[task] = (ev.get("sched_class", "NORMAL"), int(ev.get("prio", 120)))

        elif op == "rt_mark_wakeup_next_waiter":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                raise TraceViolation("MISSING_WAIT_OR_PI_LOCK", f"step {idx}: mark_wakeup requires wait_lock + pi_{task}")
            if not st.rt_waiters:
                raise TraceViolation("MARK_EMPTY_WAITERS", f"step {idx}: no waiters queued")
            st.rt_owner = None
            st.has_waiters_bit = True

        elif op == "rt_trylock_steal":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                raise TraceViolation("MISSING_WAIT_OR_PI_LOCK", f"step {idx}: steal requires wait_lock + pi_{task}")
            if st.rt_owner is not None:
                raise TraceViolation("STEAL_WHILE_OWNED", f"step {idx}: rt_mutex already owned by {st.rt_owner}")
            t_cls = ev.get("sched_class", "NORMAL")
            t_prio = int(ev.get("prio", 120))
            if st.rt_waiters:
                # Top waiter has smallest numeric prio
                top_w, (w_cls, w_prio) = min(st.rt_waiters.items(), key=lambda kv: kv[1][1])
                if not can_steal(t_cls, t_prio, w_cls, w_prio):
                    raise TraceViolation(
                        "ILLEGAL_LATERAL_STEAL",
                        f"step {idx}: {task}({t_cls}:{t_prio}) cannot steal from {top_w}({w_cls}:{w_prio})",
                    )
            st.rt_owner = task
            st.has_waiters_bit = bool(st.rt_waiters)

        elif op == "rt_trylock_fail_cannot_steal":
            if st.raw_owner.get("wait_lock") != task:
                raise TraceViolation("MISSING_WAIT_LOCK", f"step {idx}: slowtrylock requires wait_lock")
            t_cls = ev.get("sched_class", "NORMAL")
            t_prio = int(ev.get("prio", 120))
            top_w, (w_cls, w_prio) = min(st.rt_waiters.items(), key=lambda kv: kv[1][1])
            if can_steal(t_cls, t_prio, w_cls, w_prio):
                raise TraceViolation("SPURIOUS_STEAL_REJECT", f"step {idx}: steal was actually allowed")

        elif op == "rt_woken_take":
            if st.raw_owner.get("wait_lock") != task or st.raw_owner.get(f"pi_{task}") != task:
                raise TraceViolation("MISSING_WAIT_OR_PI_LOCK", f"step {idx}: woken take requires wait_lock + pi_{task}")
            if st.rt_owner is not None or task not in st.rt_waiters:
                raise TraceViolation("INVALID_WOKEN_TAKE", f"step {idx}: invalid woken take")
            del st.rt_waiters[task]
            st.rt_owner = task
            st.has_waiters_bit = bool(st.rt_waiters)

        elif op == "rt_unlock_fast":
            if st.rt_owner != task or st.has_waiters_bit:
                raise TraceViolation("INVALID_FAST_UNLOCK", f"step {idx}: fast unlock invalid")
            st.rt_owner = None

        else:
            raise TraceViolation("UNKNOWN_EVENT", f"step {idx}: unknown op {op}")


def build_test_corpus() -> tuple[list[tuple[str, list[dict[str, Any]]]], list[tuple[str, str, list[dict[str, Any]]]]]:
    valid_traces = [
        (
            "valid_arena_fast_path",
            [
                {"op": "raw_lock_acquire", "task": "T1", "lock": "arena_lock"},
                {"op": "rt_lock_fast", "task": "T1"},
                {"op": "rt_unlock_fast", "task": "T1"},
                {"op": "raw_lock_release", "task": "T1", "lock": "arena_lock"},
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
                # T0 unlocks via mark_wakeup_next_waiter
                {"op": "raw_lock_acquire", "task": "T0", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T0", "lock": "pi_T0"},
                {"op": "rt_mark_wakeup_next_waiter", "task": "T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "pi_T0"},
                {"op": "raw_lock_release", "task": "T0", "lock": "wait_lock"},
                # Equal-priority FIFO:50 T1 attempts slowtrylock -> rejected by rt_mutex_steal!
                {"op": "raw_lock_acquire", "task": "T1", "lock": "hrtimer_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "wait_lock"},
                {"op": "rt_trylock_fail_cannot_steal", "task": "T1", "sched_class": "FIFO", "prio": 50},
                {"op": "raw_lock_release", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_release", "task": "T1", "lock": "hrtimer_lock"},
                # Woken T2 takes lock and finishes
                {"op": "raw_lock_acquire", "task": "T2", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T2", "lock": "pi_T2"},
                {"op": "rt_woken_take", "task": "T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "pi_T2"},
                {"op": "raw_lock_release", "task": "T2", "lock": "wait_lock"},
                {"op": "rt_unlock_fast", "task": "T2"},
            ],
        ),
    ]

    invalid_traces = [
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
                # T1 holds pi_T2 (sched_waking), steals rt_mutex, unlocks -> tries pi_T2!
                {"op": "raw_lock_acquire", "task": "T1", "lock": "pi_T2"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "pi_T1"},
                {"op": "rt_trylock_steal", "task": "T1", "sched_class": "NORMAL", "prio": 120},
                {"op": "raw_lock_release", "task": "T1", "lock": "pi_T1"},
                {"op": "raw_lock_release", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "pi_T1"},
                {"op": "rt_mark_wakeup_next_waiter", "task": "T1"},
                {"op": "raw_lock_release", "task": "T1", "lock": "pi_T1"},
                {"op": "raw_lock_release", "task": "T1", "lock": "wait_lock"},
                {"op": "raw_lock_acquire", "task": "T1", "lock": "pi_T2"},
            ],
        ),
        (
            "neg_illegal_rt_equal_prio_steal",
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
            "neg_unbalanced_raw_unlock",
            "UNBALANCED_RAW_UNLOCK",
            [
                {"op": "raw_lock_release", "task": "T1", "lock": "rq_lock"},
            ],
        ),
    ]
    return valid_traces, invalid_traces


def main() -> int:
    valid_traces, invalid_traces = build_test_corpus()

    for name, trace in valid_traces:
        # Round-trip through JSON to validate schema serialization
        events = json.loads(json.dumps(trace))
        validate_trace_events(events)
        print(f"[TRACE OK] {name:48s} -> CONFORMANT ({len(events)} events)")

    for name, expected_code, trace in invalid_traces:
        events = json.loads(json.dumps(trace))
        try:
            validate_trace_events(events)
            print(f"FAIL: {name} unexpectedly passed!", file=sys.stderr)
            return 1
        except TraceViolation as exc:
            if exc.code != expected_code:
                print(
                    f"FAIL: {name} raised {exc.code}, expected {expected_code}",
                    file=sys.stderr,
                )
                return 1
            print(f"[TRACE OK] {name:48s} -> REJECTED ({exc.code})")

    print(
        f"TRACE_VALIDATOR_SUITE_OK ({len(valid_traces)} positive + {len(invalid_traces)} negative traces verified)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
