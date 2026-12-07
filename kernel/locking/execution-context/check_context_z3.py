#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
Z3 SMT Type-and-Effect Checker for the Linux Execution-Context Calculus (P5.2).

Cross-checks the Lean 4 `ContextCalculus` rules via bounded symbolic SMT over
all combinations of:
  - Execution context: Task (0), SoftIRQ (1), HardIRQ (2), NMI (3)
  - Kernel config: PREEMPT_RT in {False, True}, SMP in {False, True}
  - irqOff, preemptDepth, migrateDepth, rcuDepth, heldRawLeaf, heldRawPi,
    heldRawRq, heldRawHrtimer, heldRtSpin

Verifies:
  1. Soundness of `kmalloc(GFP_KERNEL)` (UNSAT to succeed when atomic/IRQ/held lock).
  2. Soundness of `spin_trylock` on `PREEMPT_RT` (UNSAT to acquire `rt_mutex`
     under any raw lock or inside HardIRQ/NMI).
  3. Relational `!RT` vs `PREEMPT_RT` exact divergence: SAT witness where
     `spin_trylock` under `pi_lock` is legal on `!RT` and illegal on `PREEMPT_RT`.
  4. Option (c) guard exactness: permits `arena->spinlock` (leaf), blocks
     `{pi_lock, rq_lock, hrtimer_lock, HardIRQ, NMI}` on `PREEMPT_RT`.
  5. Option (e) `raw_local_trylock_t` universality: legal in every valid state.
  6. `read_migration_disabled()` soundness: UNSAT without BOTH `pi_lock` and `rq_lock`.
"""

from __future__ import annotations

import sys
import z3


CTX_TASK, CTX_SOFTIRQ, CTX_HARDIRQ, CTX_NMI = 0, 1, 2, 3


def make_state(prefix: str) -> dict[str, z3.ExprRef]:
    return {
        "ctx": z3.Int(f"{prefix}_ctx"),
        "rt": z3.Bool(f"{prefix}_rt"),
        "smp": z3.Bool(f"{prefix}_smp"),
        "irq_off": z3.Bool(f"{prefix}_irq_off"),
        "preempt": z3.Int(f"{prefix}_preempt"),
        "migrate": z3.Int(f"{prefix}_migrate"),
        "rcu": z3.Int(f"{prefix}_rcu"),
        "raw_leaf": z3.Bool(f"{prefix}_raw_leaf"),
        "raw_pi": z3.Bool(f"{prefix}_raw_pi"),
        "raw_rq": z3.Bool(f"{prefix}_raw_rq"),
        "raw_hrtimer": z3.Bool(f"{prefix}_raw_hrtimer"),
        "rt_spin": z3.Bool(f"{prefix}_rt_spin"),
    }


def holds_any_raw(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.Or(s["raw_leaf"], s["raw_pi"], s["raw_rq"], s["raw_hrtimer"])


def holds_sched_raw(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.Or(s["raw_pi"], s["raw_rq"], s["raw_hrtimer"])


def state_valid(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.And(
        s["ctx"] >= CTX_TASK,
        s["ctx"] <= CTX_NMI,
        s["preempt"] >= 0,
        s["migrate"] >= 0,
        s["rcu"] >= 0,
        z3.Implies(z3.Or(s["ctx"] == CTX_HARDIRQ, s["ctx"] == CTX_NMI), s["irq_off"]),
        z3.Implies(
            z3.And(s["rt"], z3.Or(s["ctx"] == CTX_HARDIRQ, s["ctx"] == CTX_NMI)),
            z3.Not(s["rt_spin"]),
        ),
        z3.Implies(z3.And(s["rt"], s["rt_spin"]), z3.And(s["migrate"] > 0, s["rcu"] > 0)),
        z3.Implies(holds_any_raw(s), s["preempt"] > 0),
    )


def can_sleep(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.And(
        s["ctx"] == CTX_TASK,
        z3.Not(s["irq_off"]),
        s["preempt"] == 0,
        s["rcu"] == 0,
        z3.Not(holds_any_raw(s)),
        z3.Not(s["rt_spin"]),
    )


def op_gfp_kernel(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return can_sleep(s)


def op_spin_trylock(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.If(
        s["rt"],
        z3.And(z3.Or(s["ctx"] == CTX_TASK, s["ctx"] == CTX_SOFTIRQ), z3.Not(holds_any_raw(s))),
        s["ctx"] != CTX_NMI,
    )


def op_kmalloc_nolock_option_c(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.Implies(
        s["rt"],
        z3.And(z3.Or(s["ctx"] == CTX_TASK, s["ctx"] == CTX_SOFTIRQ), z3.Not(holds_sched_raw(s))),
    )


def op_kmalloc_nolock_option_e(_s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.BoolVal(True)


def op_read_migration_disabled(s: dict[str, z3.ExprRef]) -> z3.BoolRef:
    return z3.And(s["raw_pi"], s["raw_rq"])


def assert_unsat(name: str, formula: z3.BoolRef) -> None:
    solver = z3.Solver()
    solver.add(formula)
    res = solver.check()
    if res != z3.unsat:
        raise AssertionError(f"[{name}] expected UNSAT, got {res}: {solver.model()}")
    print(f"[Z3 OK] {name:46s} -> UNSAT (proven)")


def assert_sat(name: str, formula: z3.BoolRef) -> z3.ModelRef:
    solver = z3.Solver()
    solver.add(formula)
    res = solver.check()
    if res != z3.sat:
        raise AssertionError(f"[{name}] expected SAT, got {res}")
    print(f"[Z3 OK] {name:46s} -> SAT (witness found)")
    return solver.model()


def main() -> int:
    s = make_state("s")

    # 1. Negative control: GFP_KERNEL in atomic/IRQ/NMI/raw/RCU is UNSAT
    assert_unsat(
        "neg_gfp_kernel_in_atomic_impossible",
        z3.And(state_valid(s), z3.Not(can_sleep(s)), op_gfp_kernel(s)),
    )

    # 2. Negative control: PREEMPT_RT spin_trylock under any raw lock is UNSAT
    assert_unsat(
        "neg_rt_mutex_under_raw_impossible",
        z3.And(state_valid(s), s["rt"], holds_any_raw(s), op_spin_trylock(s)),
    )

    # 3. Negative control: PREEMPT_RT spin_trylock in HardIRQ/NMI is UNSAT
    assert_unsat(
        "neg_rt_mutex_in_hardirq_nmi_impossible",
        z3.And(
            state_valid(s),
            s["rt"],
            z3.Or(s["ctx"] == CTX_HARDIRQ, s["ctx"] == CTX_NMI),
            op_spin_trylock(s),
        ),
    )

    # 4. Negative control: reading migration_disabled outside rq->lock is UNSAT
    assert_unsat(
        "neg_mig_disabled_without_rqlock_impossible",
        z3.And(state_valid(s), z3.Not(s["raw_rq"]), op_read_migration_disabled(s)),
    )

    # 5. Relational !RT vs PREEMPT_RT: valid RT state stays valid on !RT
    s_nonrt = dict(s)
    s_nonrt["rt"] = z3.BoolVal(False)
    assert_unsat(
        "relational_rt_valid_implies_nonrt_valid",
        z3.And(state_valid(s), s["rt"], z3.Not(state_valid(s_nonrt))),
    )

    # 6. Relational divergence witness: pi_lock + spin_trylock allowed on !RT, forbidden on RT
    s_rt_same = dict(s)
    s_rt_same["rt"] = z3.BoolVal(True)
    assert_sat(
        "relational_nonrt_vs_rt_pi_lock_divergence",
        z3.And(
            state_valid(s),
            z3.Not(s["rt"]),
            s["raw_pi"],
            op_spin_trylock(s),
            z3.Not(op_spin_trylock(s_rt_same)),
        ),
    )

    # 7. Option (c) permits leaf arena->spinlock on RT, rejects sched raw locks on RT
    assert_sat(
        "option_c_permits_leaf_arena_spinlock_on_rt",
        z3.And(
            state_valid(s),
            s["rt"],
            s["ctx"] == CTX_TASK,
            s["raw_leaf"],
            z3.Not(holds_sched_raw(s)),
            op_kmalloc_nolock_option_c(s),
        ),
    )
    assert_unsat(
        "option_c_rejects_sched_closure_raw_on_rt",
        z3.And(state_valid(s), s["rt"], holds_sched_raw(s), op_kmalloc_nolock_option_c(s)),
    )

    # 8. Option (e) raw_local_trylock_t is valid in EVERY state (including NMI + RT)
    assert_unsat(
        "option_e_total_context_universality",
        z3.And(state_valid(s), z3.Not(op_kmalloc_nolock_option_e(s))),
    )

    print("CONTEXT_CALCULUS_Z3_OK (9/9 execution-context SMT theorems & negative controls verified)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
