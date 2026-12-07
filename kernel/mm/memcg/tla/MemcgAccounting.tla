------------------------- MODULE MemcgAccounting -------------------------
(*
 * Bounded protocol & charge-conservation model of Linux `mm/memcontrol.c`
 * per-CPU `obj_stock` + `memcg_stock` batching and `slab/for-7.5/kmalloc_nolock`
 * (`94fa741f681`) fixes for `obj_cgroup_charge_nolock()`,
 * `memcg_alloc_abort_single()`, and deferred `obj_cgroup_release()` (P6.4).
 *
 * Models hierarchical accounting conservation:
 *     C_recorded == C_live + C_reserved + C_pending
 * where:
 *   - C_recorded: total bytes charged against the parent memcg page counter
 *   - C_live    : bytes currently charged to live allocated objects
 *   - C_reserved: cached pre-charged bytes sitting in per-CPU `obj_stock`
 *   - C_pending : bytes awaiting asynchronous uncharge/release on deferred queue
 *
 * Negative controls (seeded pre-`94fa741f681` upstream bugs):
 *   - `BugAbortLeak = TRUE`: models pre-`94fa741f681` `memcg_alloc_abort_single()`
 *     forgetting to return charge on failed nolock allocation, violating
 *     `ChargeConservation`!
 *   - `BugSyncObjcgRelease = TRUE`: models pre-`94fa741f681` invoking synchronous
 *     `obj_cgroup_release()` (taking sleeping/contended cgroup locks) directly
 *     inside atomic `kfree_nolock()` / abort path, violating
 *     `NoSyncObjcgReleaseInNolock`!
 *
 * Assume-Guarantee Contract (P6.4):
 *   A_memcg: per-CPU stock lock enforces mutual exclusion on `stock[c]`;
 *            object sizes are bounded positive quanta (`1`); callers abort or
 *            free only charges they initiated.
 *   G_memcg: `ChargeConservation` (C_recorded = C_live + C_reserved + C_pending),
 *            `NonNegativeCounters`, `NoSyncObjcgReleaseInNolock`.
 *   Progress class: try-and-return on nolock fast path; fairness-dependent
 *            asynchronous drain for `pendingUncharge` / `pendingRelease`.
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    BugAbortLeak,
    BugSyncObjcgRelease

MaxCharge == 4  \* Bounded charge budget (objects of unit quantum 1)

VARIABLES
    cRecorded,          \* 0..MaxCharge: charge recorded in memcg hierarchy
    cLive,              \* 0..MaxCharge: charge backed by live caller objects
    cReserved,          \* 0..MaxCharge: pre-charged bytes in per-CPU obj_stock
    cPending,           \* 0..MaxCharge: bytes queued for deferred uncharge
    inFlightAbort,      \* 0..1: transient object charged then aborted before publish
    syncReleaseCalled   \* BOOLEAN witness: synchronous obj_cgroup_release in nolock

vars == <<cRecorded, cLive, cReserved, cPending, inFlightAbort, syncReleaseCalled>>

Init ==
    /\ cRecorded         = 2
    /\ cLive             = 0
    /\ cReserved         = 2
    /\ cPending          = 0
    /\ inFlightAbort     = 0
    /\ syncReleaseCalled = FALSE

\* Refill per-CPU obj_stock from parent memcg (safe task context or page stock)
RefillStock ==
    /\ cRecorded < MaxCharge
    /\ cRecorded' = cRecorded + 1
    /\ cReserved' = cReserved + 1
    /\ UNCHANGED <<cLive, cPending, inFlightAbort, syncReleaseCalled>>

\* Fast-path obj_cgroup_charge_nolock(): consume from per-CPU obj_stock -> live
ChargeNolockFast ==
    /\ cReserved > 0
    /\ inFlightAbort = 0
    /\ cReserved' = cReserved - 1
    /\ cLive'     = cLive + 1
    /\ UNCHANGED <<cRecorded, cPending, inFlightAbort, syncReleaseCalled>>

\* Allocation charged obj_stock, then slab allocation fails -> enters abort path
ChargeThenFailBeforePublish ==
    /\ cReserved > 0
    /\ inFlightAbort = 0
    /\ cReserved'     = cReserved - 1
    /\ inFlightAbort' = 1
    /\ UNCHANGED <<cRecorded, cLive, cPending, syncReleaseCalled>>

\* Post-94fa741f681 safe `memcg_alloc_abort_single()`: returns charge to stock or pending
AbortSingleSafe ==
    /\ ~BugAbortLeak
    /\ inFlightAbort = 1
    /\ inFlightAbort' = 0
    /\ cPending'      = cPending + 1
    /\ UNCHANGED <<cRecorded, cLive, cReserved, syncReleaseCalled>>

\* Pre-94fa741f681 negative control: drops charge without restoring stock/pending
AbortSingleBrokenLeak ==
    /\ BugAbortLeak
    /\ inFlightAbort = 1
    /\ inFlightAbort' = 0
    /\ UNCHANGED <<cRecorded, cLive, cReserved, cPending, syncReleaseCalled>>

\* Safe `kfree_nolock()` uncharge: returns to stock or defers to async release queue
UnchargeNolockToStock ==
    /\ cLive > 0
    /\ cLive'     = cLive - 1
    /\ cReserved' = cReserved + 1
    /\ UNCHANGED <<cRecorded, cPending, inFlightAbort, syncReleaseCalled>>

UnchargeNolockDefer ==
    /\ cLive > 0
    /\ cLive'    = cLive - 1
    /\ cPending' = cPending + 1
    /\ UNCHANGED <<cRecorded, cReserved, inFlightAbort, syncReleaseCalled>>

\* Pre-94fa741f681 negative control: synchronous `obj_cgroup_release()` in nolock context!
BrokenSyncObjcgReleaseInNolock ==
    /\ BugSyncObjcgRelease
    /\ cLive > 0
    /\ cLive'             = cLive - 1
    /\ cRecorded'         = cRecorded - 1
    /\ syncReleaseCalled' = TRUE
    /\ UNCHANGED <<cReserved, cPending, inFlightAbort>>

\* Safe Task-context drain of per-CPU stock / deferred uncharge back to parent memcg
DrainStockToParent ==
    /\ cReserved > 0
    /\ cRecorded > 0
    /\ cReserved' = cReserved - 1
    /\ cRecorded' = cRecorded - 1
    /\ UNCHANGED <<cLive, cPending, inFlightAbort, syncReleaseCalled>>

DrainPendingDeferred ==
    /\ cPending > 0
    /\ cRecorded > 0
    /\ cPending'  = cPending - 1
    /\ cRecorded' = cRecorded - 1
    /\ UNCHANGED <<cLive, cReserved, inFlightAbort, syncReleaseCalled>>

Next ==
    \/ RefillStock
    \/ ChargeNolockFast
    \/ ChargeThenFailBeforePublish
    \/ AbortSingleSafe
    \/ AbortSingleBrokenLeak
    \/ UnchargeNolockToStock
    \/ UnchargeNolockDefer
    \/ BrokenSyncObjcgReleaseInNolock
    \/ DrainStockToParent
    \/ DrainPendingDeferred

Spec == Init /\ [][Next]_vars

\* Core accounting conservation law (P6.4):
\* C_recorded == C_live + C_reserved + C_pending (+ transient in-flight abort before return)
ChargeConservation ==
    cRecorded = cLive + cReserved + cPending + inFlightAbort

NoSyncObjcgReleaseInNolock == ~syncReleaseCalled

BoundedCounters ==
    /\ cRecorded \in 0..MaxCharge
    /\ cLive     \in 0..MaxCharge
    /\ cReserved \in 0..MaxCharge
    /\ cPending  \in 0..MaxCharge

Safety ==
    /\ ChargeConservation
    /\ NoSyncObjcgReleaseInNolock
    /\ BoundedCounters

=============================================================================
