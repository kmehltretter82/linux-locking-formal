#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Context-sensitive guarded lock-closure analyzer (P4.2 / P8.1) using Z3.

Models the Linux v7.4-rc5 (fe6ff8d5d67) PREEMPT_RT guarded raw-lock dependency
graph G = (V, E, phi), where each directed edge u --phi(u,v)--> v is annotated
with an exact SMT guard formula over kernel execution predicates:
  - rt            : CONFIG_PREEMPT_RT
  - has_waiters   : RT_MUTEX_HAS_WAITERS bit set on SLUB/memcg rt_mutex
  - can_steal     : rt_mutex_steal() permits lateral/higher-prio steal
  - bw_hrtimer    : try_to_wake_up() invokes bandwidth hrtimer_start()
  - in_irq_nmi    : in_hardirq() || in_nmi()
  - policy        : guard policy (v74rc5 | option_c_pi_rq | no_rt_under_raw | option_e_raw_local)

Checks exact cycle satisfiability with Z3, cross-validating:
  1. Lean 4 `LockClosure.acyclic_union_product_iff`
  2. TLC `kernel/locking/rt-spin-trylock/tla/RtSpinTrylockDeadlock.tla` (Cfg1-Cfg7)
  3. Option (e) `raw_local_trylock_t` (zero rt_mutex->wait_lock edges)
"""

from __future__ import annotations

import sys
import z3


LOCKS = ["wait_lock", "pi_lock", "rq_lock", "hrtimer_lock", "arena_lock", "raw_local_lock"]


def check_cycle_sat(
    policy: str,
    outer_lock: str,
    force_rt: bool = True,
    force_can_steal: bool | None = None,
    force_bw_hrtimer: bool | None = None,
) -> tuple[bool, list[str]]:
    """Return (has_feasible_cycle, cycle_edges_if_sat)."""
    s = z3.Solver()

    rt = z3.Bool("CONFIG_PREEMPT_RT")
    has_waiters = z3.Bool("HAS_WAITERS")
    can_steal = z3.Bool("CAN_STEAL")
    bw_hrtimer = z3.Bool("BANDWIDTH_HRTIMER")
    in_irq_nmi = z3.Bool("IN_HARDIRQ_OR_NMI")

    s.add(rt == force_rt)
    if force_can_steal is not None:
        s.add(can_steal == force_can_steal)
    if force_bw_hrtimer is not None:
        s.add(bw_hrtimer == force_bw_hrtimer)

    # Guard policy deciding whether kmalloc_nolock() calls rt_spin_trylock()
    # (acquiring rt_mutex->wait_lock / waking waiters) when holding outer_lock.
    if policy == "v74rc5":
        calls_rtmutex = z3.And(rt, z3.Not(in_irq_nmi))
    elif policy == "option_c_pi_rq":
        blocked = outer_lock in ("pi_lock", "rq_lock")
        calls_rtmutex = z3.And(rt, z3.Not(in_irq_nmi), z3.BoolVal(not blocked))
    elif policy == "no_rt_under_raw":
        calls_rtmutex = z3.BoolVal(False)
    elif policy == "option_e_raw_local":
        # Option (e): per-CPU raw_local_trylock_t fast path never touches rt_mutex!
        calls_rtmutex = z3.BoolVal(False)
    else:
        raise ValueError(f"Unknown policy: {policy}")

    # Guarded dependency edges (u, v, guard, label)
    edges: list[tuple[str, str, z3.BoolRef, str]] = [
        # Core scheduler + rtmutex hierarchy (kernel/sched/core.c:597-602, rtmutex.c)
        ("wait_lock", "pi_lock", rt, "rtmutex.c:1184/1242/1276/1331 wait_lock->pi_lock"),
        ("pi_lock", "rq_lock", z3.BoolVal(True), "core.c:599 pi_lock->rq_lock"),
        ("rq_lock", "hrtimer_lock", bw_hrtimer, "core.c:601 rq_lock->hrtimer_lock"),
        # Caller holding outer_lock invokes kmalloc_nolock() -> rt_spin_trylock/unlock:
        # 1. rt_mutex_slowtrylock() takes wait_lock BEFORE rt_mutex_steal() (rtmutex.c:1404)
        (outer_lock, "wait_lock", z3.And(calls_rtmutex, has_waiters),
         f"{outer_lock}->wait_lock (rt_mutex_slowtrylock / slowunlock)"),
        # 2. If steal succeeds (or uncontended + waiter joins), rt_spin_unlock() calls
        #    rt_mutex_wake_up_q() -> try_to_wake_up() -> pi_lock (rtmutex.c:575, 1483)
        (outer_lock, "pi_lock", z3.And(calls_rtmutex, has_waiters, can_steal),
         f"{outer_lock}->pi_lock (rt_spin_unlock->try_to_wake_up)"),
    ]
    if policy == "option_e_raw_local":
        # Option (e) acquires only leaf raw_local_lock (atomic cmpxchg/trylock, no inner locks)
        edges.append((outer_lock, "raw_local_lock", z3.BoolVal(True),
                      f"{outer_lock}->raw_local_lock (leaf trylock)"))

    # Encode cycle existence via standard subgraph selection:
    # Choose a non-empty subset of active edges where every vertex has in-deg == out-deg
    # and at least one edge is selected (exact iff for directed cycle existence in finite graph).
    # Note: we allow self-loops (u == v) as 1-edge cycles!
    edge_vars = [z3.Bool(f"e_{i}") for i in range(len(edges))]
    for i, (u, v, guard, _) in enumerate(edges):
        s.add(z3.Implies(edge_vars[i], guard))

    s.add(z3.Or(edge_vars))

    # Each vertex's selected in-degree == out-degree (and <= 1 for elementary cycle)
    for lock in LOCKS:
        in_e = [edge_vars[i] for i, (_, v, _, _) in enumerate(edges) if v == lock]
        out_e = [edge_vars[i] for i, (u, _, _, _) in enumerate(edges) if u == lock]
        in_sum = z3.Sum([z3.If(b, 1, 0) for b in in_e]) if in_e else 0
        out_sum = z3.Sum([z3.If(b, 1, 0) for b in out_e]) if out_e else 0
        s.add(in_sum == out_sum)
        s.add(out_sum <= 1)

    if s.check() == z3.sat:
        m = s.model()
        chosen = [edges[i][3] for i, b in enumerate(edge_vars) if z3.is_true(m.eval(b))]
        return True, chosen
    return False, []


def main() -> int:
    # Expected matrix cross-checking Lean 4 LockClosure & TLC RtSpinTrylockDeadlock
    cases = [
        # (policy, outer_lock, force_rt, force_can_steal, force_bw_hrtimer, expect_cycle)
        ("v74rc5", "pi_lock", True, None, None, True),
        ("v74rc5", "rq_lock", True, None, None, True),
        ("v74rc5", "hrtimer_lock", True, None, None, True),
        ("v74rc5", "arena_lock", True, None, None, False),
        # Option (c): blocks {pi_lock, rq_lock}, still leaves hrtimer_lock exposed
        ("option_c_pi_rq", "pi_lock", True, None, None, False),
        ("option_c_pi_rq", "rq_lock", True, None, None, False),
        ("option_c_pi_rq", "hrtimer_lock", True, True, True, True),
        ("option_c_pi_rq", "hrtimer_lock", True, True, False, False),
        # P1 Cfg6 insight: under pi_lock, even CAN_STEAL=False still cycles on pi_lock<->wait_lock!
        ("v74rc5", "pi_lock", True, False, False, True),
        ("option_c_pi_rq", "arena_lock", True, None, None, False),
        # No rt_mutex under raw: all outer locks cycle-free
        ("no_rt_under_raw", "hrtimer_lock", True, None, None, False),
        # Option (e): raw_local_trylock_t fast path is cycle-free under ALL outer locks
        ("option_e_raw_local", "pi_lock", True, None, None, False),
        ("option_e_raw_local", "rq_lock", True, None, None, False),
        ("option_e_raw_local", "hrtimer_lock", True, None, None, False),
        ("option_e_raw_local", "arena_lock", True, None, None, False),
        # Non-RT (!CONFIG_PREEMPT_RT): no rt_mutex involvement -> cycle-free
        ("v74rc5", "pi_lock", False, None, None, False),
    ]

    for policy, outer, is_rt, can_steal, bw_hr, expect in cases:
        sat, witness = check_cycle_sat(policy, outer, is_rt, can_steal, bw_hr)
        if sat != expect:
            print(
                f"FAIL: policy={policy} outer={outer} rt={is_rt} steal={can_steal} bw={bw_hr}: "
                f"expected cycle={expect}, got cycle={sat} witness={witness}",
                file=sys.stderr,
            )
            return 1
        tag = f"CYCLE({len(witness)} edges)" if sat else "ACYCLIC"
        print(f"[Z3 OK] {policy:20s} outer={outer:13s} rt={str(is_rt):5s} -> {tag}")

    print(f"LOCKCLOSURE_ANALYSIS_OK ({len(cases)} context-sensitive Z3 guarded-graph checks verified)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
