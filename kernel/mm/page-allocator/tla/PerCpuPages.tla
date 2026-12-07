------------------------- MODULE PerCpuPages -------------------------
(*
 * Bounded protocol & API-linearization model of Linux v7.4-rc5 per-CPU
 * page lists (`struct per_cpu_pages`, mm/page_alloc.c) under `alloc_pages_nolock()`
 * / `free_pages_nolock()` (`FPI_NOLOCK`) (P6.3 & P6.8).
 *
 * Models:
 *   - Per-CPU pagesets `pcp[c]` guarded by per-CPU `pcpLock[c]` (`local_trylock` /
 *     `pcp_trylock_prepare`, mm/page_alloc.c).
 *   - Shared zone buddy pool `zoneBuddy` guarded by `zoneLock` (`zone->lock`).
 *   - Deferred free queue `deferQ` used when `FPI_NOLOCK` cannot acquire
 *     `pcpLock[c]` (or when `pcp[c]` is full and nolock must not take `zone->lock`).
 *   - Explicit `alloc_pages_nolock` / `free_pages_nolock` invocation-response
 *     linearization check (`linearizedOk`): every returned page token was owned
 *     by the allocator (`pcp`) at its linearization point, and every freed token
 *     was uniquely live before its linearization point.
 *   - Context interruption (Task vs HardIRQ/NMI) and cross-CPU migration drain.
 *
 * Negative controls:
 *   - `AllowDoubleFree = TRUE`: skips live-set removal on free, violating
 *     `PageOwnershipConservation` and `Linearizable`.
 *   - `AllowZoneEscapeInNolock = TRUE`: lets `FPI_NOLOCK` contend on `zone->lock`
 *     instead of deferring (mm/page_alloc.c pre-FPI_NOLOCK / unsafe escape),
 *     violating `NoZoneLockInNolock`.
 *
 * Assume-Guarantee Contract (P6.3):
 *   A_pcp: `pcp_trylock_prepare` enforces single-owner mutual exclusion on each
 *          CPU's PCP list across Task/IRQ/NMI; callers free only live pages they
 *          own; deferred pages are drained under `zone->lock` in safe task context.
 *   G_pcp: `PageOwnershipConservation` (disjoint partition, zero page loss/double-free),
 *          `PcpMutualExclusion`, `NoZoneLockInNolock`, and `Linearizable`.
 *   Progress class: try-and-return on nolock fast path; fairness-dependent drain
 *          for deferred pages (NOT wait-free / NOT lock-free globally).
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    AllowDoubleFree,
    AllowZoneEscapeInNolock

CPUs     == {"C0", "C1"}
Contexts == {"Task", "IRQ"}
Pages    == {"P1", "P2", "P3"}
NONE     == "NONE"
PcpHigh  == 2  \* High watermark triggering bulk drain to zone->lock in safe context

VARIABLES
    activeCtx,      \* [CPUs -> Contexts]
    pcpLock,        \* [CPUs -> Contexts \cup {NONE}]
    zoneLock,       \* CPUs \cup {NONE} (only Task context may take zone->lock)
    pcp,            \* [CPUs -> SUBSET Pages]
    zoneBuddy,      \* SUBSET Pages
    deferQ,         \* SUBSET Pages (FPI_NOLOCK deferred free list)
    livePages,      \* SUBSET Pages held by callers
    zoneEscapeSeen, \* BOOLEAN witness: nolock path entered zone->lock
    linearizedOk,   \* BOOLEAN witness: API invocation/response linearization intact
    doubleFreeSeen  \* BOOLEAN witness: duplicate free detected

vars == <<activeCtx, pcpLock, zoneLock, pcp, zoneBuddy, deferQ, livePages,
          zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

Init ==
    /\ activeCtx = [c \in CPUs |-> "Task"]
    /\ pcpLock   = [c \in CPUs |-> NONE]
    /\ zoneLock  = NONE
    /\ pcp       = [c \in CPUs |-> IF c = "C0" THEN {"P1"} ELSE {"P2"}]
    /\ zoneBuddy = {"P3"}
    /\ deferQ    = {}
    /\ livePages = {}
    /\ zoneEscapeSeen = FALSE
    /\ linearizedOk   = TRUE
    /\ doubleFreeSeen = FALSE

EnterIRQ(c) ==
    /\ activeCtx[c] = "Task"
    /\ zoneLock # c
    /\ activeCtx' = [activeCtx EXCEPT ![c] = "IRQ"]
    /\ UNCHANGED <<pcpLock, zoneLock, pcp, zoneBuddy, deferQ, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

ExitIRQ(c) ==
    /\ activeCtx[c] = "IRQ"
    /\ pcpLock[c] # "IRQ"
    /\ activeCtx' = [activeCtx EXCEPT ![c] = "Task"]
    /\ UNCHANGED <<pcpLock, zoneLock, pcp, zoneBuddy, deferQ, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

\* Per-CPU trylock acquire (pcp_trylock_prepare)
PcpTrylockAcquire(c) ==
    /\ pcpLock[c] = NONE
    /\ pcpLock' = [pcpLock EXCEPT ![c] = activeCtx[c]]
    /\ UNCHANGED <<activeCtx, zoneLock, pcp, zoneBuddy, deferQ, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

PcpUnlock(c) ==
    /\ pcpLock[c] = activeCtx[c]
    /\ pcpLock' = [pcpLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, zoneLock, pcp, zoneBuddy, deferQ, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

\* Fast-path alloc_pages_nolock(): pop from local PCP when locked and non-empty.
\* Linearization point: atomic transfer p \in pcp[c] -> livePages.
AllocPagesNolockFast(c) ==
    /\ pcpLock[c] = activeCtx[c]
    /\ pcp[c] # {}
    /\ \E p \in pcp[c] :
        /\ linearizedOk' = (linearizedOk /\ (p \notin livePages))
        /\ pcp'          = [pcp EXCEPT ![c] = @ \ {p}]
        /\ livePages'    = livePages \cup {p}
    /\ pcpLock' = [pcpLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, zoneLock, zoneBuddy, deferQ, zoneEscapeSeen, doubleFreeSeen>>

\* Fast-path free_pages_nolock() (`FPI_NOLOCK`): push to local PCP when locked & below PcpHigh.
FreePagesNolockFast(c) ==
    /\ pcpLock[c] = activeCtx[c]
    /\ Cardinality(pcp[c]) < PcpHigh
    /\ livePages # {}
    /\ \E p \in livePages :
        /\ linearizedOk' = (linearizedOk /\ (p \in livePages) /\ (p \notin pcp[c]))
        /\ livePages'    = livePages \ {p}
        /\ pcp'          = [pcp EXCEPT ![c] = @ \cup {p}]
    /\ pcpLock' = [pcpLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, zoneLock, zoneBuddy, deferQ, zoneEscapeSeen, doubleFreeSeen>>

\* Safe FPI_NOLOCK fallback: when pcpLock[c] is contended OR pcp[c] is at PcpHigh,
\* defer to lockless deferQ WITHOUT touching zone->lock!
FreePagesNolockDefer(c) ==
    /\ (pcpLock[c] # activeCtx[c] \/ Cardinality(pcp[c]) >= PcpHigh)
    /\ livePages # {}
    /\ \E p \in livePages :
        /\ linearizedOk' = (linearizedOk /\ (p \in livePages))
        /\ livePages'    = livePages \ {p}
        /\ deferQ'       = deferQ \cup {p}
    /\ UNCHANGED <<activeCtx, pcpLock, zoneLock, pcp, zoneBuddy, zoneEscapeSeen, doubleFreeSeen>>

\* Negative control 1 (AllowDoubleFree): frees a page WITHOUT removing from livePages
\* (or double-frees a page already in pcp/zoneBuddy), breaking conservation & linearization!
BrokenDoubleFree(c) ==
    /\ AllowDoubleFree
    /\ pcpLock[c] = activeCtx[c]
    /\ livePages # {}
    /\ \E p \in livePages :
        /\ pcp'            = [pcp EXCEPT ![c] = @ \cup {p}]
        /\ doubleFreeSeen' = TRUE
        /\ linearizedOk'   = FALSE
    /\ pcpLock' = [pcpLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, zoneLock, zoneBuddy, deferQ, livePages, zoneEscapeSeen>>

\* Negative control 2 (AllowZoneEscapeInNolock): FPI_NOLOCK escapes to zone->lock
\* when PCP is full/contended in IRQ/nolock context (violates NoZoneLockInNolock!).
BrokenZoneEscapeInNolock(c) ==
    /\ AllowZoneEscapeInNolock
    /\ (activeCtx[c] = "IRQ" \/ Cardinality(pcp[c]) >= PcpHigh)
    /\ livePages # {}
    /\ zoneLock = NONE
    /\ \E p \in livePages :
        /\ livePages'      = livePages \ {p}
        /\ zoneBuddy'      = zoneBuddy \cup {p}
        /\ zoneEscapeSeen' = TRUE
    /\ UNCHANGED <<activeCtx, pcpLock, zoneLock, pcp, deferQ, linearizedOk, doubleFreeSeen>>

\* Safe Task-context zone->lock refill (rmqueue_bulk) & bulk drain (free_pcppages_bulk)
SafeTaskZoneRefill(c) ==
    /\ activeCtx[c] = "Task"
    /\ pcpLock[c] = "Task"
    /\ pcp[c] = {}
    /\ zoneBuddy # {}
    /\ zoneLock = NONE
    /\ \E p \in zoneBuddy :
        /\ zoneBuddy' = zoneBuddy \ {p}
        /\ pcp'       = [pcp EXCEPT ![c] = @ \cup {p}]
    /\ UNCHANGED <<activeCtx, pcpLock, zoneLock, deferQ, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

SafeTaskZoneDrainPcp(c) ==
    /\ activeCtx[c] = "Task"
    /\ pcpLock[c] = "Task"
    /\ Cardinality(pcp[c]) >= PcpHigh
    /\ zoneLock = NONE
    /\ \E p \in pcp[c] :
        /\ pcp'       = [pcp EXCEPT ![c] = @ \ {p}]
        /\ zoneBuddy' = zoneBuddy \cup {p}
    /\ UNCHANGED <<activeCtx, pcpLock, zoneLock, deferQ, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

\* Safe Task-context worker draining FPI_NOLOCK deferQ back to zoneBuddy under zone->lock
SafeTaskDrainDefer(c) ==
    /\ activeCtx[c] = "Task"
    /\ deferQ # {}
    /\ zoneLock = NONE
    /\ \E p \in deferQ :
        /\ deferQ'    = deferQ \ {p}
        /\ zoneBuddy' = zoneBuddy \cup {p}
    /\ UNCHANGED <<activeCtx, pcpLock, zoneLock, pcp, livePages,
                   zoneEscapeSeen, linearizedOk, doubleFreeSeen>>

Next ==
    \E c \in CPUs :
        \/ EnterIRQ(c)
        \/ ExitIRQ(c)
        \/ PcpTrylockAcquire(c)
        \/ PcpUnlock(c)
        \/ AllocPagesNolockFast(c)
        \/ FreePagesNolockFast(c)
        \/ FreePagesNolockDefer(c)
        \/ BrokenDoubleFree(c)
        \/ BrokenZoneEscapeInNolock(c)
        \/ SafeTaskZoneRefill(c)
        \/ SafeTaskZoneDrainPcp(c)
        \/ SafeTaskDrainDefer(c)

Spec == Init /\ [][Next]_vars

AllPools == pcp["C0"] \cup pcp["C1"] \cup zoneBuddy \cup deferQ \cup livePages

PageOwnershipConservation ==
    /\ ~doubleFreeSeen
    /\ AllPools = Pages
    /\ pcp["C0"] \cap pcp["C1"] = {}
    /\ (pcp["C0"] \cup pcp["C1"]) \cap zoneBuddy = {}
    /\ (pcp["C0"] \cup pcp["C1"] \cup zoneBuddy) \cap deferQ = {}
    /\ (pcp["C0"] \cup pcp["C1"] \cup zoneBuddy \cup deferQ) \cap livePages = {}
    /\ Cardinality(pcp["C0"]) + Cardinality(pcp["C1"]) +
       Cardinality(zoneBuddy) + Cardinality(deferQ) + Cardinality(livePages)
       = Cardinality(Pages)

NoZoneLockInNolock == ~zoneEscapeSeen

Linearizable == linearizedOk

Safety ==
    /\ PageOwnershipConservation
    /\ NoZoneLockInNolock
    /\ Linearizable

=============================================================================
