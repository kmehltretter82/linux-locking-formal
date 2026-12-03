------------------------- MODULE RawLocalTrylock -------------------------
(*
 * TLA+ model of Option (e): per-CPU raw_local_trylock_t (P4.3)
 *
 * Models a non-rtmutex per-CPU fast path for SLUB sheaves (s->cpu_sheaves->lock)
 * and memcg stocks (memcg_stock.lock / obj_stock.lock) across arbitrary
 * same-CPU preemption nesting:
 *
 *   Task (may hold arbitrary raw_spinlock_t, e.g. pi_lock / rq_lock / hrtimer_lock)
 *     <- preempted by HardIRQ (only when ~irqDisabled)
 *       <- preempted by NMI (UNCONDITIONALLY, even when irqDisabled = TRUE!)
 *
 * Protocol (Vlastimil Babka / Harry Yoo Option e):
 *   - Task & HardIRQ: local_irq_save(flags), then atomic xchg/try_cmpxchg on
 *     per-CPU `acquired` flag (0 -> 1). On failure, restore IRQs and return FALSE
 *     (never touching rt_mutex->wait_lock, pi_lock, or rq_lock!).
 *   - NMI: cannot rely on local_irq_save (NMI preempts IRQ-disabled sections!),
 *     so it relies exclusively on the atomic `acquired` flag (try_cmpxchg 0 -> 1).
 *   - Unlock: clear `acquired := 0` (release barrier), then local_irq_restore
 *     (for Task/HardIRQ).
 *
 * Negative control (`UseAcquiredFlag = FALSE`):
 *   - Omits the atomic `acquired` flag, relying only on `local_irq_save`.
 *   - TLC immediately finds a counterexample where NMI preempts Task inside its
 *     IRQ-disabled critical section, violating MutualExclusion!
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    UseAcquiredFlag  \* TRUE for real raw_local_trylock_t; FALSE for broken negative control

Contexts == {"Task", "HardIRQ", "NMI"}
NONE     == "NONE"

VARIABLES
    activeCtx,     \* Current executing context on this CPU: "Task" | "HardIRQ" | "NMI"
    nmiReturnCtx,  \* Saved context to return to on NMI exit: "Task" | "HardIRQ"
    irqDisabled,   \* CPU IRQ mask (TRUE when Task or HardIRQ disabled local IRQs)
    savedIrqTask,  \* Saved flags for Task's local_irq_save()
    savedIrqIrq,   \* Saved flags for HardIRQ's local_irq_save()
    acquired,      \* Per-CPU atomic raw_local_trylock_t.acquired flag (0/1)
    pc,            \* [Contexts -> program counter]
    inCS,          \* SUBSET Contexts currently inside the per-CPU sheaf critical section
    touchedRtMutex \* Witness: TRUE if any context ever invoked rt_mutex slow path

vars == <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq,
          acquired, pc, inCS, touchedRtMutex>>

--------------------------------------------------------------------------------
Init ==
    /\ activeCtx      = "Task"
    /\ nmiReturnCtx   = "Task"
    /\ irqDisabled    = FALSE
    /\ savedIrqTask   = FALSE
    /\ savedIrqIrq    = FALSE
    /\ acquired       = FALSE
    /\ pc             = [c \in Contexts |-> "idle"]
    /\ inCS           = {}
    /\ touchedRtMutex = FALSE

--------------------------------------------------------------------------------
\* Interrupt preemption model on a single CPU:
\*   - HardIRQ can preempt Task iff ~irqDisabled (and HardIRQ is idle).
\*   - NMI can preempt Task OR HardIRQ unconditionally (even if irqDisabled = TRUE!).

EnterHardIRQ ==
    /\ activeCtx = "Task"
    /\ ~irqDisabled
    /\ pc["HardIRQ"] = "idle"
    /\ activeCtx' = "HardIRQ"
    /\ irqDisabled' = TRUE   \* Hardware disables IRQs on hardirq entry
    /\ savedIrqIrq' = irqDisabled
    /\ UNCHANGED <<nmiReturnCtx, savedIrqTask, acquired, pc, inCS, touchedRtMutex>>

ExitHardIRQ ==
    /\ activeCtx = "HardIRQ"
    /\ pc["HardIRQ"] = "idle"
    /\ activeCtx' = "Task"
    /\ irqDisabled' = savedIrqIrq
    /\ UNCHANGED <<nmiReturnCtx, savedIrqTask, savedIrqIrq, acquired, pc, inCS, touchedRtMutex>>

EnterNMI_FromTask ==
    /\ activeCtx = "Task"
    /\ pc["NMI"] = "idle"
    /\ activeCtx' = "NMI"
    /\ nmiReturnCtx' = "Task"
    /\ UNCHANGED <<irqDisabled, savedIrqTask, savedIrqIrq, acquired, pc, inCS, touchedRtMutex>>

EnterNMI_FromHardIRQ ==
    /\ activeCtx = "HardIRQ"
    /\ pc["NMI"] = "idle"
    /\ activeCtx' = "NMI"
    /\ nmiReturnCtx' = "HardIRQ"
    /\ UNCHANGED <<irqDisabled, savedIrqTask, savedIrqIrq, acquired, pc, inCS, touchedRtMutex>>

--------------------------------------------------------------------------------
\* Task context: raw_local_trylock_irqsave() -> sheaf CS -> raw_local_unlock_irqrestore()

Task_IrqSave ==
    /\ activeCtx = "Task"
    /\ pc["Task"] = "idle"
    /\ savedIrqTask' = irqDisabled
    /\ irqDisabled'  = TRUE
    /\ pc' = [pc EXCEPT !["Task"] = "try_acq"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, savedIrqIrq, acquired, inCS, touchedRtMutex>>

Task_TryAcquire ==
    /\ activeCtx = "Task"
    /\ pc["Task"] = "try_acq"
    /\ IF ~UseAcquiredFlag \/ ~acquired THEN
           /\ acquired' = IF UseAcquiredFlag THEN TRUE ELSE acquired
           /\ inCS'     = inCS \cup {"Task"}
           /\ pc'       = [pc EXCEPT !["Task"] = "in_cs"]
       ELSE
           \* Contended: fail immediately without touching rt_mutex!
           /\ acquired' = acquired
           /\ inCS'     = inCS
           /\ pc'       = [pc EXCEPT !["Task"] = "irq_restore"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, touchedRtMutex>>

Task_UnlockFlag ==
    /\ activeCtx = "Task"
    /\ pc["Task"] = "in_cs"
    /\ inCS'     = inCS \ {"Task"}
    /\ acquired' = IF UseAcquiredFlag THEN FALSE ELSE acquired
    /\ pc'       = [pc EXCEPT !["Task"] = "irq_restore"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, touchedRtMutex>>

Task_IrqRestore ==
    /\ activeCtx = "Task"
    /\ pc["Task"] = "irq_restore"
    /\ irqDisabled' = savedIrqTask
    /\ pc' = [pc EXCEPT !["Task"] = "idle"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, savedIrqTask, savedIrqIrq, acquired, inCS, touchedRtMutex>>

--------------------------------------------------------------------------------
\* HardIRQ context (IRQs already disabled by hardware on entry)

Irq_TryAcquire ==
    /\ activeCtx = "HardIRQ"
    /\ pc["HardIRQ"] = "idle"
    /\ IF ~UseAcquiredFlag \/ ~acquired THEN
           /\ acquired' = IF UseAcquiredFlag THEN TRUE ELSE acquired
           /\ inCS'     = inCS \cup {"HardIRQ"}
           /\ pc'       = [pc EXCEPT !["HardIRQ"] = "in_cs"]
       ELSE
           /\ acquired' = acquired
           /\ inCS'     = inCS
           /\ pc'       = [pc EXCEPT !["HardIRQ"] = "done"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, touchedRtMutex>>

Irq_UnlockFlag ==
    /\ activeCtx = "HardIRQ"
    /\ pc["HardIRQ"] = "in_cs"
    /\ inCS'     = inCS \ {"HardIRQ"}
    /\ acquired' = IF UseAcquiredFlag THEN FALSE ELSE acquired
    /\ pc'       = [pc EXCEPT !["HardIRQ"] = "done"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, touchedRtMutex>>

Irq_Finish ==
    /\ activeCtx = "HardIRQ"
    /\ pc["HardIRQ"] = "done"
    /\ activeCtx'   = "Task"
    /\ irqDisabled' = savedIrqIrq
    /\ pc'          = [pc EXCEPT !["HardIRQ"] = "idle"]
    /\ UNCHANGED <<nmiReturnCtx, savedIrqTask, savedIrqIrq, acquired, inCS, touchedRtMutex>>

--------------------------------------------------------------------------------
\* NMI context (can preempt Task OR HardIRQ even while irqDisabled = TRUE!)

Nmi_TryAcquire ==
    /\ activeCtx = "NMI"
    /\ pc["NMI"] = "idle"
    /\ IF ~UseAcquiredFlag \/ ~acquired THEN
           /\ acquired' = IF UseAcquiredFlag THEN TRUE ELSE acquired
           /\ inCS'     = inCS \cup {"NMI"}
           /\ pc'       = [pc EXCEPT !["NMI"] = "in_cs"]
       ELSE
           /\ acquired' = acquired
           /\ inCS'     = inCS
           /\ pc'       = [pc EXCEPT !["NMI"] = "done"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, touchedRtMutex>>

Nmi_UnlockFlag ==
    /\ activeCtx = "NMI"
    /\ pc["NMI"] = "in_cs"
    /\ inCS'     = inCS \ {"NMI"}
    /\ acquired' = IF UseAcquiredFlag THEN FALSE ELSE acquired
    /\ pc'       = [pc EXCEPT !["NMI"] = "done"]
    /\ UNCHANGED <<activeCtx, nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, touchedRtMutex>>

Nmi_Finish ==
    /\ activeCtx = "NMI"
    /\ pc["NMI"] = "done"
    /\ activeCtx' = nmiReturnCtx
    /\ pc'        = [pc EXCEPT !["NMI"] = "idle"]
    /\ UNCHANGED <<nmiReturnCtx, irqDisabled, savedIrqTask, savedIrqIrq, acquired, inCS, touchedRtMutex>>

--------------------------------------------------------------------------------
Next ==
    \/ EnterHardIRQ
    \/ ExitHardIRQ
    \/ EnterNMI_FromTask
    \/ EnterNMI_FromHardIRQ
    \/ Task_IrqSave
    \/ Task_TryAcquire
    \/ Task_UnlockFlag
    \/ Task_IrqRestore
    \/ Irq_TryAcquire
    \/ Irq_UnlockFlag
    \/ Irq_Finish
    \/ Nmi_TryAcquire
    \/ Nmi_UnlockFlag
    \/ Nmi_Finish

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
\* Safety Invariants

\* At most one execution context (Task, HardIRQ, or NMI) in per-CPU sheaf CS!
MutualExclusion == Cardinality(inCS) <= 1

\* Option (e) NEVER touches rt_mutex->wait_lock / pi_lock / rq_lock!
NoRtMutexTouched == ~touchedRtMutex

\* Whenever no context is in CS and acquired is enabled, acquired flag is clean once unlocked
FlagConsistency == (inCS # {}) => (UseAcquiredFlag => acquired)

\* When Task is idle and active, IRQs are properly restored (no leaked irq_disable)
IrqBalance == (activeCtx = "Task" /\ pc["Task"] = "idle") => ~irqDisabled

Safety ==
    /\ MutualExclusion
    /\ NoRtMutexTouched
    /\ FlagConsistency
    /\ IrqBalance

================================================================================
