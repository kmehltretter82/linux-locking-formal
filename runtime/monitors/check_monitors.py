#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""
Deterministic Linux Runtime Verification (RV) Safety Monitors (P10.2).

Defines and validates 4 deterministic finite-state safety automata (compatible
with Linux kernel `rvgen` / `kmehltretter82/linux-rv-lean` table compilation):
  1. `nolock_rt_context`   : Forbids `rt_mutex` trylock/unlock while holding
                             scheduler raw locks or inside hardirq/NMI.
  2. `raw_local_owner`     : Enforces single-context per-CPU ownership of
                             `raw_local_trylock_t` across Task/HardIRQ/NMI.
  3. `deferred_free_claim` : Enforces `claim_clear` BEFORE `llist_del_all` in
                             `irq_work` deferred-free consumers.
  4. `sched_push_rqlock`   : Enforces that `select_fallback_rq` in scheduler
                             push stoppers runs under `rq->lock` (catching the
                             pre-rq_lock `migrate_disable` ABA bug!).
"""

from __future__ import annotations

from dataclasses import dataclass
import sys


@dataclass(frozen=True)
class DeterministicAutomaton:
    name: str
    states: frozenset[str]
    alphabet: frozenset[str]
    initial: str
    transitions: dict[tuple[str, str], str]

    def verify_well_formed(self) -> None:
        assert self.initial in self.states, f"{self.name}: initial state not in states"
        for (st, ev), dst in self.transitions.items():
            assert st in self.states, f"{self.name}: unknown source state {st}"
            assert ev in self.alphabet, f"{self.name}: unknown event {ev}"
            assert dst in self.states, f"{self.name}: unknown target state {dst}"

    def run(self, trace: list[str]) -> tuple[bool, str | None]:
        cur = self.initial
        for idx, ev in enumerate(trace):
            if ev not in self.alphabet:
                raise ValueError(f"{self.name}: unknown alphabet symbol '{ev}'")
            nxt = self.transitions.get((cur, ev))
            if nxt is None:
                return False, f"step {idx}: illegal event '{ev}' in state '{cur}'"
            cur = nxt
        return True, None


def build_monitors() -> dict[str, DeterministicAutomaton]:
    # 1. nolock_rt_context: safe vs holding non-leaf raw lock / irq
    m_nolock = DeterministicAutomaton(
        name="nolock_rt_context",
        states=frozenset({"safe_ctx", "unsafe_raw_or_irq"}),
        alphabet=frozenset({"enter_sched_raw_or_irq", "exit_sched_raw_or_irq", "enter_leaf_raw", "exit_leaf_raw", "rt_spin_trylock", "raw_local_trylock"}),
        initial="safe_ctx",
        transitions={
            ("safe_ctx", "enter_leaf_raw"): "safe_ctx",
            ("safe_ctx", "exit_leaf_raw"): "safe_ctx",
            ("safe_ctx", "rt_spin_trylock"): "safe_ctx",
            ("safe_ctx", "raw_local_trylock"): "safe_ctx",
            ("safe_ctx", "enter_sched_raw_or_irq"): "unsafe_raw_or_irq",
            ("unsafe_raw_or_irq", "raw_local_trylock"): "unsafe_raw_or_irq",  # Option (e) allowed!
            ("unsafe_raw_or_irq", "exit_sched_raw_or_irq"): "safe_ctx",
            # Note: ("unsafe_raw_or_irq", "rt_spin_trylock") is UNDEFINED -> RV panic/warn!
        },
    )

    # 2. raw_local_owner: single-owner per-CPU sheaf critical section across Task/IRQ/NMI
    m_raw_local = DeterministicAutomaton(
        name="raw_local_owner",
        states=frozenset({"free", "owned"}),
        alphabet=frozenset({"trylock_ok", "trylock_fail", "cs_enter", "cs_exit_unlock"}),
        initial="free",
        transitions={
            ("free", "trylock_ok"): "owned",
            ("free", "trylock_fail"): "free",
            ("owned", "cs_enter"): "owned",
            ("owned", "trylock_fail"): "owned",  # Preempting NMI sees acquired==1 and backs off!
            ("owned", "cs_exit_unlock"): "free",
            # Note: ("owned", "trylock_ok") and ("free", "cs_enter") are UNDEFINED -> catches reentrancy!
        },
    )

    # 3. deferred_free_claim: irq_work must clear claimed bit BEFORE llist_del_all
    m_deferred = DeterministicAutomaton(
        name="deferred_free_claim",
        states=frozenset({"idle", "claimed_cleared", "drained"}),
        alphabet=frozenset({"enqueue_and_wake", "claim_clear", "llist_del_all", "reclaim_done"}),
        initial="idle",
        transitions={
            ("idle", "enqueue_and_wake"): "idle",
            ("idle", "claim_clear"): "claimed_cleared",
            ("claimed_cleared", "enqueue_and_wake"): "claimed_cleared",
            ("claimed_cleared", "llist_del_all"): "drained",
            ("drained", "enqueue_and_wake"): "drained",
            ("drained", "reclaim_done"): "idle",
            # Note: ("idle", "llist_del_all") is UNDEFINED -> catches broken drain-before-clear!
        },
    )

    # 4. sched_push_rqlock: __select_fallback_rq must execute inside pi_lock + rq_lock
    m_sched_push = DeterministicAutomaton(
        name="sched_push_rqlock",
        states=frozenset({"idle", "pi_held", "pi_and_rq_held", "selected_under_rq"}),
        alphabet=frozenset({"pi_lock", "rq_lock", "select_fallback_rq", "move_queued_task", "rq_unlock", "pi_unlock"}),
        initial="idle",
        transitions={
            ("idle", "pi_lock"): "pi_held",
            ("pi_held", "rq_lock"): "pi_and_rq_held",
            ("pi_and_rq_held", "select_fallback_rq"): "selected_under_rq",
            ("pi_and_rq_held", "rq_unlock"): "pi_held",  # Task migrated away -> bail out
            ("selected_under_rq", "move_queued_task"): "pi_and_rq_held",
            ("pi_held", "pi_unlock"): "idle",
            # Note: ("pi_held", "select_fallback_rq") is UNDEFINED -> catches pre-rq_lock ABA window!
        },
    )

    return {m.name: m for m in (m_nolock, m_raw_local, m_deferred, m_sched_push)}


def main() -> int:
    monitors = build_monitors()
    for m in monitors.values():
        m.verify_well_formed()

    safe_tests = [
        ("nolock_rt_context", ["enter_leaf_raw", "rt_spin_trylock", "exit_leaf_raw", "enter_sched_raw_or_irq", "raw_local_trylock", "exit_sched_raw_or_irq"]),
        ("raw_local_owner", ["trylock_ok", "cs_enter", "trylock_fail", "cs_exit_unlock"]),
        ("deferred_free_claim", ["enqueue_and_wake", "claim_clear", "llist_del_all", "enqueue_and_wake", "reclaim_done"]),
        ("sched_push_rqlock", ["pi_lock", "rq_lock", "select_fallback_rq", "move_queued_task", "rq_unlock", "pi_unlock"]),
    ]

    bug_tests = [
        ("nolock_rt_context", ["enter_sched_raw_or_irq", "rt_spin_trylock"]),
        ("raw_local_owner", ["trylock_ok", "cs_enter", "trylock_ok"]),
        ("deferred_free_claim", ["enqueue_and_wake", "llist_del_all"]),
        ("sched_push_rqlock", ["pi_lock", "select_fallback_rq", "rq_lock", "move_queued_task"]),
    ]

    for mname, trace in safe_tests:
        ok, err = monitors[mname].run(trace)
        if not ok:
            print(f"FAIL: safe trace rejected by {mname}: {err}", file=sys.stderr)
            return 1
        print(f"[RV OK] {mname:24s} accepted safe trace ({len(trace)} events)")

    for mname, trace in bug_tests:
        ok, err = monitors[mname].run(trace)
        if ok:
            print(f"FAIL: bug trace accepted by {mname}!", file=sys.stderr)
            return 1
        print(f"[RV OK] {mname:24s} rejected bug trace  ({err})")

    print(f"RV_MONITORS_OK ({len(monitors)} deterministic RV safety automata verified)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
