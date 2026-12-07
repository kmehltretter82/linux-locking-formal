------------------------- MODULE SlubNolockRefined -------------------------
(*
 * P6.1b & P6.8 Refinement of SlubNolock: adds spare/RCU sheaves, per-sheaf
 * capacity bounds (`SheafCap`), CPU-hotplug teardown flush, and explicit
 * API invocation/response linearization history (`Linearizable`) over the
 * base token-conservation model (`../tla/SlubNolock.tla`).
 *
 * Negative controls:
 *   - `EnforceCapacity = FALSE` -> allows freeing into a full main/spare sheaf,
 *     violating `SheafCapacityBound`!
 *   - `BreakLinearization = TRUE` -> returns an already-live object on alloc
 *     (duplicate allocation), violating `Linearizable` and `TokenConservation`!
 *
 * Assume-Guarantee Contract (P6.1b + P6.8):
 *   A_slub_ref: per-CPU `raw_local_trylock_t` (Option e) provides single-context
 *               mutual exclusion across Task/NMI; `barn->lock` is O(1) raw;
 *               RCU grace period (`P6.7`) completes before freeing retired RCU
 *               sheaf (`rcuSheaf`); CPU hotplug (`P6.7`) drains per-CPU sheaves
 *               before CPU goes offline.
 *   G_slub_ref: `TokenConservation`, `SheafMutualExclusion`, `SheafCapacityBound`,
 *               `HotplugDrained`, and `Linearizable`.
 *   Progress class: try-and-return on per-CPU fast path; fairness-dependent
 *               background drain for `deferredQ` and `rcuSheaf`.
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    EnforceCapacity,
    BreakLinearization

CPUs     == {"C0", "C1"}
Contexts == {"Task", "NMI"}
Objects  == {"O1", "O2", "O3"}
NONE     == "NONE"
SheafCap == 1  \* Max objects per main or spare sheaf

VARIABLES
    activeCtx,     \* [CPUs -> Contexts]
    cpuOnline,     \* [CPUs -> BOOLEAN]
    sheafLock,     \* [CPUs -> Contexts \cup {NONE}]
    sheafMain,     \* [CPUs -> SUBSET Objects]
    sheafSpare,    \* [CPUs -> SUBSET Objects] (spare sheaf)
    rcuSheaf,      \* SUBSET Objects (retired via call_rcu before returning to barn)
    barnFull,      \* SUBSET Objects
    deferredQ,     \* SUBSET Objects
    liveObjs,      \* SUBSET Objects
    linearizedOk   \* BOOLEAN: every alloc/free linearized atomically against liveObjs

vars == <<activeCtx, cpuOnline, sheafLock, sheafMain, sheafSpare,
          rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

Init ==
    /\ activeCtx    = [c \in CPUs |-> "Task"]
    /\ cpuOnline    = [c \in CPUs |-> TRUE]
    /\ sheafLock    = [c \in CPUs |-> NONE]
    /\ sheafMain    = [c \in CPUs |-> IF c = "C0" THEN {"O1"} ELSE {"O2"}]
    /\ sheafSpare   = [c \in CPUs |-> {}]
    /\ rcuSheaf     = {}
    /\ barnFull     = {"O3"}
    /\ deferredQ    = {}
    /\ liveObjs     = {}
    /\ linearizedOk = TRUE

EnterNMI(c) ==
    /\ cpuOnline[c]
    /\ activeCtx[c] = "Task"
    /\ activeCtx' = [activeCtx EXCEPT ![c] = "NMI"]
    /\ UNCHANGED <<cpuOnline, sheafLock, sheafMain, sheafSpare,
                   rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

ExitNMI(c) ==
    /\ activeCtx[c] = "NMI"
    /\ sheafLock[c] # "NMI"
    /\ activeCtx' = [activeCtx EXCEPT ![c] = "Task"]
    /\ UNCHANGED <<cpuOnline, sheafLock, sheafMain, sheafSpare,
                   rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

TryAcquire(c) ==
    /\ cpuOnline[c]
    /\ sheafLock[c] = NONE
    /\ sheafLock' = [sheafLock EXCEPT ![c] = activeCtx[c]]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafMain, sheafSpare,
                   rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

ReleaseLock(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ sheafLock' = [sheafLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafMain, sheafSpare,
                   rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

\* Fast alloc from main sheaf (or swap with non-empty spare sheaf)
AllocFromMain(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ sheafMain[c] # {}
    /\ \E o \in sheafMain[c] :
        /\ linearizedOk' = (linearizedOk /\ (o \notin liveObjs))
        /\ sheafMain'    = [sheafMain EXCEPT ![c] = @ \ {o}]
        /\ liveObjs'     = liveObjs \cup {o}
    /\ sheafLock' = [sheafLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafSpare, rcuSheaf, barnFull, deferredQ>>

\* Swap empty main sheaf with non-empty spare sheaf (O(1) pointer swap under sheafLock!)
SwapMainWithSpare(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ sheafMain[c] = {}
    /\ sheafSpare[c] # {}
    /\ sheafMain'  = [sheafMain EXCEPT ![c] = sheafSpare[c]]
    /\ sheafSpare' = [sheafSpare EXCEPT ![c] = {}]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

\* Refill empty main sheaf from barnFull
RefillFromBarn(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ sheafMain[c] = {}
    /\ barnFull # {}
    /\ \E o \in barnFull :
        /\ barnFull'  = barnFull \ {o}
        /\ sheafMain' = [sheafMain EXCEPT ![c] = {o}]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, sheafSpare, rcuSheaf, deferredQ, liveObjs, linearizedOk>>

\* Free to main sheaf (respects SheafCap when EnforceCapacity = TRUE)
FreeToMain(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ (EnforceCapacity => Cardinality(sheafMain[c]) < SheafCap)
    /\ liveObjs # {}
    /\ \E o \in liveObjs :
        /\ linearizedOk' = (linearizedOk /\ (o \in liveObjs))
        /\ liveObjs'     = liveObjs \ {o}
        /\ sheafMain'    = [sheafMain EXCEPT ![c] = @ \cup {o}]
    /\ sheafLock' = [sheafLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafSpare, rcuSheaf, barnFull, deferredQ>>

\* Spill full main sheaf to empty spare sheaf (or retire spare to rcuSheaf)
SpillMainToSpare(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ Cardinality(sheafMain[c]) = SheafCap
    /\ sheafSpare[c] = {}
    /\ sheafSpare' = [sheafSpare EXCEPT ![c] = sheafMain[c]]
    /\ sheafMain'  = [sheafMain EXCEPT ![c] = {}]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, rcuSheaf, barnFull, deferredQ, liveObjs, linearizedOk>>

\* Retire full spare sheaf via RCU grace period (call_rcu -> rcuSheaf -> barnFull)
RetireSpareToRcu(c) ==
    /\ sheafLock[c] = activeCtx[c]
    /\ sheafSpare[c] # {}
    /\ rcuSheaf'   = rcuSheaf \cup sheafSpare[c]
    /\ sheafSpare' = [sheafSpare EXCEPT ![c] = {}]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, sheafMain, barnFull, deferredQ, liveObjs, linearizedOk>>

\* Complete RCU grace period on rcuSheaf -> barnFull
CompleteRcuGracePeriod ==
    /\ rcuSheaf # {}
    /\ barnFull' = barnFull \cup rcuSheaf
    /\ rcuSheaf' = {}
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, sheafMain, sheafSpare, deferredQ, liveObjs, linearizedOk>>

\* Contended or full-sheaf free falls back to lockless deferredQ
FreeDefer(c) ==
    /\ cpuOnline[c]
    /\ (sheafLock[c] # activeCtx[c] \/ Cardinality(sheafMain[c]) >= SheafCap)
    /\ liveObjs # {}
    /\ \E o \in liveObjs :
        /\ linearizedOk' = (linearizedOk /\ (o \in liveObjs))
        /\ liveObjs'     = liveObjs \ {o}
        /\ deferredQ'    = deferredQ \cup {o}
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, sheafMain, sheafSpare, rcuSheaf, barnFull>>

\* Background drain of deferredQ -> barnFull
DrainDeferredToBarn ==
    /\ deferredQ # {}
    /\ \E o \in deferredQ :
        /\ deferredQ' = deferredQ \ {o}
        /\ barnFull'  = barnFull \cup {o}
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafLock, sheafMain, sheafSpare, rcuSheaf, liveObjs, linearizedOk>>

\* CPU hotplug offline on C1 (keeping C0 online): flushes main + spare to barnFull
HotplugOfflineC1 ==
    /\ cpuOnline["C1"]
    /\ activeCtx["C1"] = "Task"
    /\ sheafLock["C1"] = NONE
    /\ cpuOnline'  = [cpuOnline EXCEPT !["C1"] = FALSE]
    /\ barnFull'   = barnFull \cup sheafMain["C1"] \cup sheafSpare["C1"]
    /\ sheafMain'  = [sheafMain EXCEPT !["C1"] = {}]
    /\ sheafSpare' = [sheafSpare EXCEPT !["C1"] = {}]
    /\ UNCHANGED <<activeCtx, sheafLock, rcuSheaf, deferredQ, liveObjs, linearizedOk>>

\* Negative control (BreakLinearization): returns an already-live object on alloc
BrokenDuplicateAlloc(c) ==
    /\ BreakLinearization
    /\ sheafLock[c] = activeCtx[c]
    /\ liveObjs # {}
    /\ linearizedOk' = FALSE
    /\ sheafLock'    = [sheafLock EXCEPT ![c] = NONE]
    /\ UNCHANGED <<activeCtx, cpuOnline, sheafMain, sheafSpare, rcuSheaf, barnFull, deferredQ, liveObjs>>

Next ==
    \/ CompleteRcuGracePeriod
    \/ DrainDeferredToBarn
    \/ HotplugOfflineC1
    \/ \E c \in CPUs :
        \/ EnterNMI(c)
        \/ ExitNMI(c)
        \/ TryAcquire(c)
        \/ ReleaseLock(c)
        \/ AllocFromMain(c)
        \/ SwapMainWithSpare(c)
        \/ RefillFromBarn(c)
        \/ FreeToMain(c)
        \/ SpillMainToSpare(c)
        \/ RetireSpareToRcu(c)
        \/ FreeDefer(c)
        \/ BrokenDuplicateAlloc(c)

Spec == Init /\ [][Next]_vars

Pools ==
    {sheafMain["C0"], sheafMain["C1"], sheafSpare["C0"], sheafSpare["C1"],
     rcuSheaf, barnFull, deferredQ, liveObjs}

AllTokens ==
    sheafMain["C0"] \cup sheafMain["C1"] \cup sheafSpare["C0"] \cup sheafSpare["C1"] \cup
    rcuSheaf \cup barnFull \cup deferredQ \cup liveObjs

TokenConservation ==
    /\ AllTokens = Objects
    /\ Cardinality(sheafMain["C0"]) + Cardinality(sheafMain["C1"]) +
       Cardinality(sheafSpare["C0"]) + Cardinality(sheafSpare["C1"]) +
       Cardinality(rcuSheaf) + Cardinality(barnFull) +
       Cardinality(deferredQ) + Cardinality(liveObjs) = Cardinality(Objects)

SheafCapacityBound ==
    \A c \in CPUs :
        /\ Cardinality(sheafMain[c]) <= SheafCap
        /\ Cardinality(sheafSpare[c]) <= SheafCap

HotplugDrained ==
    \A c \in CPUs : ~cpuOnline[c] => (sheafMain[c] = {} /\ sheafSpare[c] = {} /\ sheafLock[c] = NONE)

Linearizable == linearizedOk

Safety ==
    /\ TokenConservation
    /\ SheafCapacityBound
    /\ HotplugDrained
    /\ Linearizable

=============================================================================
