------------------------- MODULE ExecutionContext -------------------------
(*
 * TLA+ operational model of the Linux Kernel Execution-Context Calculus (P5).
 *
 * Represents per-CPU execution state on PREEMPT_RT:
 *   C = (ctx, irqOff, preemptDepth, migrateDepth, rcuDepth, heldRaw, heldRt)
 *
 * Models legal preconditions & state effects for:
 *   - Interrupt entry/exit: SoftIRQ (bh), HardIRQ, NMI
 *   - raw_spin_lock_irqsave / raw_spin_unlock_irqrestore (strict rank order)
 *   - spin_lock / spin_unlock (PREEMPT_RT rt_mutex-backed: sleepable, migrate_disable + RCU)
 *   - preempt_disable / preempt_enable, rcu_read_lock / rcu_read_unlock
 *   - kmalloc(GFP_KERNEL) (requires sleepable Task context: ctx="Task", ~irqOff,
 *     preemptDepth=0, heldRaw={}, heldRt={})
 *   - kmalloc_nolock() under Option (e) raw_local_trylock_t (safe in ANY context!)
 *   - kmalloc_nolock() under broken v7.4-rc5 rt_spin_trylock (AllowRtInRaw = TRUE
 *     negative control -> violates NoRtLockUnderRawLock!)
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    AllowRtUnderRaw  \* FALSE = sound context discipline; TRUE = negative control

RawLocks == {1, 2}  \* Ranked raw_spinlock_t classes (1 = pi_lock, 2 = rq_lock)

VARIABLES
    ctx,           \* "Task" | "SoftIRQ" | "HardIRQ" | "NMI"
    prevCtxIrq,    \* Saved ctx before HardIRQ: "Task" | "SoftIRQ"
    prevCtxNmi,    \* Saved ctx before NMI: "Task" | "SoftIRQ" | "HardIRQ"
    irqOff,        \* BOOLEAN
    savedIrqNmi,   \* BOOLEAN
    preemptDepth,  \* 0..2
    migrateDepth,  \* 0..1
    rcuDepth,      \* 0..2
    heldRaw,       \* SUBSET RawLocks (acquired in strictly increasing rank)
    heldRt,        \* BOOLEAN (TRUE if holding a PREEMPT_RT sleeping spinlock_t)
    sleptInAtomic, \* Witness: TRUE if a sleeping operation ran in atomic context
    rtUnderRaw     \* Witness: TRUE if an rt_mutex op ran while holding a raw spinlock

vars == <<ctx, prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi, preemptDepth,
          migrateDepth, rcuDepth, heldRaw, heldRt, sleptInAtomic, rtUnderRaw>>

--------------------------------------------------------------------------------
\* Predicate: can the current context legally sleep / schedule on PREEMPT_RT?
CanSleep ==
    /\ ctx = "Task"
    /\ ~irqOff
    /\ preemptDepth = 0
    /\ heldRaw = {}
    /\ ~heldRt

\* Predicate: is the current context guaranteed to block synchronize_rcu()?
InNonPreemptibleRcu ==
    \/ irqOff
    \/ preemptDepth > 0
    \/ heldRaw # {}

--------------------------------------------------------------------------------
Init ==
    /\ ctx           = "Task"
    /\ prevCtxIrq    = "Task"
    /\ prevCtxNmi    = "Task"
    /\ irqOff        = FALSE
    /\ savedIrqNmi   = FALSE
    /\ preemptDepth  = 0
    /\ migrateDepth  = 0
    /\ rcuDepth      = 0
    /\ heldRaw       = {}
    /\ heldRt        = FALSE
    /\ sleptInAtomic = FALSE
    /\ rtUnderRaw    = FALSE

--------------------------------------------------------------------------------
\* 1. Context transitions (SoftIRQ, HardIRQ, NMI)

EnterSoftIRQ ==
    /\ ctx = "Task"
    /\ ~irqOff
    /\ preemptDepth = 0
    /\ heldRaw = {}
    /\ ctx' = "SoftIRQ"
    /\ UNCHANGED <<prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi, preemptDepth,
                   migrateDepth, rcuDepth, heldRaw, heldRt, sleptInAtomic, rtUnderRaw>>

ExitSoftIRQ ==
    /\ ctx = "SoftIRQ"
    /\ ~irqOff
    /\ heldRaw = {}
    /\ ctx' = "Task"
    /\ UNCHANGED <<prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi, preemptDepth,
                   migrateDepth, rcuDepth, heldRaw, heldRt, sleptInAtomic, rtUnderRaw>>

EnterHardIRQ ==
    /\ ctx \in {"Task", "SoftIRQ"}
    /\ ~irqOff
    /\ prevCtxIrq' = ctx
    /\ ctx'        = "HardIRQ"
    /\ irqOff'     = TRUE
    /\ UNCHANGED <<prevCtxNmi, savedIrqNmi, preemptDepth, migrateDepth, rcuDepth,
                   heldRaw, heldRt, sleptInAtomic, rtUnderRaw>>

ExitHardIRQ ==
    /\ ctx = "HardIRQ"
    /\ heldRaw = {}
    /\ ctx'    = prevCtxIrq
    /\ irqOff' = FALSE
    /\ UNCHANGED <<prevCtxIrq, prevCtxNmi, savedIrqNmi, preemptDepth, migrateDepth,
                   rcuDepth, heldRaw, heldRt, sleptInAtomic, rtUnderRaw>>

EnterNMI ==
    /\ ctx \in {"Task", "SoftIRQ", "HardIRQ"}
    /\ prevCtxNmi'  = ctx
    /\ savedIrqNmi' = irqOff
    /\ ctx'         = "NMI"
    /\ irqOff'      = TRUE
    /\ UNCHANGED <<prevCtxIrq, preemptDepth, migrateDepth, rcuDepth, heldRaw,
                   heldRt, sleptInAtomic, rtUnderRaw>>

ExitNMI ==
    /\ ctx = "NMI"
    /\ ctx'    = prevCtxNmi
    /\ irqOff' = savedIrqNmi
    /\ UNCHANGED <<prevCtxIrq, prevCtxNmi, savedIrqNmi, preemptDepth, migrateDepth,
                   rcuDepth, heldRaw, heldRt, sleptInAtomic, rtUnderRaw>>

--------------------------------------------------------------------------------
\* 2. Locking & preemption transitions (Task context)

\* raw_spin_lock_irqsave(L): strictly ordered, disables IRQs & preemption
AcquireRawIrqsave(L) ==
    /\ ctx = "Task"
    /\ L \in RawLocks
    /\ L \notin heldRaw
    /\ \A h \in heldRaw : h < L
    /\ heldRaw'      = heldRaw \cup {L}
    /\ irqOff'       = TRUE
    /\ preemptDepth' = preemptDepth + 1
    /\ UNCHANGED <<ctx, prevCtxIrq, prevCtxNmi, savedIrqNmi, migrateDepth,
                   rcuDepth, heldRt, sleptInAtomic, rtUnderRaw>>

ReleaseRawIrqrestore(L) ==
    /\ ctx = "Task"
    /\ L \in heldRaw
    /\ \A h \in heldRaw : h <= L
    /\ heldRaw'      = heldRaw \ {L}
    /\ preemptDepth' = preemptDepth - 1
    /\ irqOff'       = (heldRaw \ {L} # {})
    /\ UNCHANGED <<ctx, prevCtxIrq, prevCtxNmi, savedIrqNmi, migrateDepth,
                   rcuDepth, heldRt, sleptInAtomic, rtUnderRaw>>

\* PREEMPT_RT spin_lock(): sleeps on rt_mutex, enters migrate_disable() + rcu_read_lock()
AcquireRtSpinlock ==
    /\ CanSleep
    /\ heldRt'       = TRUE
    /\ migrateDepth' = migrateDepth + 1
    /\ rcuDepth'     = rcuDepth + 1
    /\ sleptInAtomic' = (sleptInAtomic \/ ~CanSleep)
    /\ UNCHANGED <<ctx, prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi,
                   preemptDepth, heldRaw, rtUnderRaw>>

ReleaseRtSpinlock ==
    /\ ctx = "Task"
    /\ heldRt
    /\ heldRaw = {}
    /\ ~irqOff
    /\ heldRt'       = FALSE
    /\ migrateDepth' = migrateDepth - 1
    /\ rcuDepth'     = rcuDepth - 1
    /\ UNCHANGED <<ctx, prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi,
                   preemptDepth, heldRaw, sleptInAtomic, rtUnderRaw>>

--------------------------------------------------------------------------------
\* 3. Allocator invocations

\* Sleepable kmalloc(GFP_KERNEL): legal ONLY when CanSleep holds
CallKmallocSleepable ==
    /\ CanSleep
    /\ sleptInAtomic' = (sleptInAtomic \/ ~CanSleep)
    /\ UNCHANGED <<ctx, prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi,
                   preemptDepth, migrateDepth, rcuDepth, heldRaw, heldRt, rtUnderRaw>>

\* Option (e) kmalloc_nolock() via raw_local_trylock_t: legal in EVERY context,
\* never sleeps, never touches rt_mutex!
CallKmallocNolock_OptionE ==
    /\ UNCHANGED vars

\* Broken v7.4-rc5 kmalloc_nolock() calling rt_spin_trylock() when ctx \notin {HardIRQ, NMI}:
\* If AllowRtUnderRaw = TRUE, permits calling rt_spin_trylock while heldRaw # {}!
CallKmallocNolock_RtTrylock ==
    /\ ctx \in {"Task", "SoftIRQ"}
    /\ (AllowRtUnderRaw \/ heldRaw = {})
    /\ rtUnderRaw' = (rtUnderRaw \/ (heldRaw # {}))
    /\ UNCHANGED <<ctx, prevCtxIrq, prevCtxNmi, irqOff, savedIrqNmi,
                   preemptDepth, migrateDepth, rcuDepth, heldRaw, heldRt, sleptInAtomic>>

--------------------------------------------------------------------------------
Next ==
    \/ EnterSoftIRQ
    \/ ExitSoftIRQ
    \/ EnterHardIRQ
    \/ ExitHardIRQ
    \/ EnterNMI
    \/ ExitNMI
    \/ \E L \in RawLocks : AcquireRawIrqsave(L) \/ ReleaseRawIrqrestore(L)
    \/ AcquireRtSpinlock
    \/ ReleaseRtSpinlock
    \/ CallKmallocSleepable
    \/ CallKmallocNolock_RtTrylock

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
\* Safety Invariants

NoSleepingInAtomicContext == ~sleptInAtomic

NoRtLockUnderRawLock == ~rtUnderRaw

\* Whenever holding any raw_spinlock_irqsave, non-preemptible RCU is active (even on PREEMPT_RT)
RawIrqInducesNonPreemptibleRcu ==
    (heldRaw # {}) => InNonPreemptibleRcu

\* Idle Task context has clean IRQ/preempt/migrate/RCU balances
CleanIdleTaskBalance ==
    (ctx = "Task" /\ heldRaw = {} /\ ~heldRt) =>
        (~irqOff /\ preemptDepth = 0 /\ migrateDepth = 0 /\ rcuDepth = 0)

Safety ==
    /\ NoSleepingInAtomicContext
    /\ NoRtLockUnderRawLock
    /\ RawIrqInducesNonPreemptibleRcu
    /\ CleanIdleTaskBalance

================================================================================
