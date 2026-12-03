------------------------- MODULE SlubNolock -------------------------
(*
 * Bounded ownership model for the proposed SLUB no-lock sheaf path (P6.1).
 *
 * This is deliberately a protocol model, not a proof of mm/slub.c.  It models:
 *   - one per-CPU sheaf protected by a non-sleeping trylock;
 *   - a shared barn protected by a separate lock;
 *   - Task/NMI interruption on each CPU;
 *   - allocation, free, barn refill, and deferred-free fallback; and
 *   - unique object-token ownership across all pools.
 *
 * Barn transfers are split into acquire/move/release steps so that contention
 * and NMI interruption occur while both locks are held.  Failed local-lock
 * acquisition never creates a waiting state: frees move to deferredQ and
 * allocations may release without transferring an object.
 *
 * UseTrylock = FALSE is a negative control: an NMI may enter the same per-CPU
 * critical section as the interrupted task.  TLC must violate
 * SheafMutualExclusion.
 *
 * Intentionally omitted: spare/RCU sheaves, KASAN hooks, capacity limits,
 * partial slab lists, memcg accounting, CPU hotplug, weak memory, and object
 * use after allocation.  Consequently this model establishes only its stated
 * bounded ownership and mutual-exclusion invariants.
 *)
EXTENDS Naturals, FiniteSets

CONSTANT UseTrylock

CPUs     == {"C0", "C1"}
Contexts == {"Task", "NMI"}
Actors   == CPUs \X Contexts
Objects  == {"O1", "O2", "O3"}
NONE     == "NONE"
NO_ACTOR == <<"NONE", "NONE">>

VARIABLES
    activeCtx,   \* [CPUs -> Contexts]
    sheafLock,   \* [CPUs -> Contexts \cup {NONE}]
    sheafUsers,  \* [CPUs -> SUBSET Contexts] (explicit CS membership witness)
    barnLock,    \* Actors \cup {NO_ACTOR}
    barnPc,      \* [Actors -> {idle, alloc_move, alloc_release, drain_move, drain_release}]
    sheafMain,   \* [CPUs -> SUBSET Objects]
    barnFull,    \* SUBSET Objects
    deferredQ,   \* SUBSET Objects
    liveObjs     \* SUBSET Objects held by callers

vars == <<activeCtx, sheafLock, sheafUsers, barnLock, barnPc,
          sheafMain, barnFull, deferredQ, liveObjs>>

Actor(c) == <<c, activeCtx[c]>>

Init ==
    /\ activeCtx = [c \in CPUs |-> "Task"]
    /\ sheafLock = [c \in CPUs |-> NONE]
    /\ sheafUsers = [c \in CPUs |-> {}]
    /\ barnLock = NO_ACTOR
    /\ barnPc = [a \in Actors |-> "idle"]
    /\ sheafMain = [c \in CPUs |-> IF c = "C0" THEN {"O1"} ELSE {"O2"}]
    /\ barnFull = {"O3"}
    /\ deferredQ = {}
    /\ liveObjs = {}

EnterNMI(c) ==
    /\ activeCtx[c] = "Task"
    /\ barnPc[<<c, "NMI">>] = "idle"
    /\ activeCtx' = [activeCtx EXCEPT ![c] = "NMI"]
    /\ UNCHANGED <<sheafLock, sheafUsers, barnLock, barnPc,
                   sheafMain, barnFull, deferredQ, liveObjs>>

ExitNMI(c) ==
    /\ activeCtx[c] = "NMI"
    /\ sheafLock[c] # "NMI"
    /\ barnLock # <<c, "NMI">>
    /\ barnPc[<<c, "NMI">>] = "idle"
    /\ activeCtx' = [activeCtx EXCEPT ![c] = "Task"]
    /\ UNCHANGED <<sheafLock, sheafUsers, barnLock, barnPc,
                   sheafMain, barnFull, deferredQ, liveObjs>>

(* A real trylock succeeds only from NONE.  The negative control overwrites
 * the owner and adds a second explicit user when an NMI interrupted Task. *)
SheafTryAcquire(c) ==
    LET ctx == activeCtx[c] IN
    /\ barnPc[Actor(c)] = "idle"
    /\ (sheafLock[c] = NONE \/ ~UseTrylock)
    /\ sheafLock' = [sheafLock EXCEPT ![c] = ctx]
    /\ sheafUsers' = [sheafUsers EXCEPT ![c] = @ \cup {ctx}]
    /\ UNCHANGED <<activeCtx, barnLock, barnPc, sheafMain,
                   barnFull, deferredQ, liveObjs>>

SheafRelease(c) ==
    LET ctx == activeCtx[c] IN
    /\ sheafLock[c] = ctx
    /\ barnPc[Actor(c)] = "idle"
    /\ sheafLock' = [sheafLock EXCEPT ![c] = NONE]
    /\ sheafUsers' = [sheafUsers EXCEPT ![c] = @ \ {ctx}]
    /\ UNCHANGED <<activeCtx, barnLock, barnPc, sheafMain,
                   barnFull, deferredQ, liveObjs>>

AllocFromSheaf(c) ==
    LET ctx == activeCtx[c] IN
    /\ sheafLock[c] = ctx
    /\ barnPc[Actor(c)] = "idle"
    /\ sheafMain[c] # {}
    /\ \E o \in sheafMain[c] :
        /\ sheafMain' = [sheafMain EXCEPT ![c] = @ \ {o}]
        /\ liveObjs' = liveObjs \cup {o}
    /\ sheafLock' = [sheafLock EXCEPT ![c] = NONE]
    /\ sheafUsers' = [sheafUsers EXCEPT ![c] = @ \ {ctx}]
    /\ UNCHANGED <<activeCtx, barnLock, barnPc, barnFull, deferredQ>>

FreeToSheaf(c) ==
    LET ctx == activeCtx[c] IN
    /\ sheafLock[c] = ctx
    /\ barnPc[Actor(c)] = "idle"
    /\ liveObjs # {}
    /\ \E o \in liveObjs :
        /\ liveObjs' = liveObjs \ {o}
        /\ sheafMain' = [sheafMain EXCEPT ![c] = @ \cup {o}]
    /\ sheafLock' = [sheafLock EXCEPT ![c] = NONE]
    /\ sheafUsers' = [sheafUsers EXCEPT ![c] = @ \ {ctx}]
    /\ UNCHANGED <<activeCtx, barnLock, barnPc, barnFull, deferredQ>>

(* NMI-safe free fallback when the interrupted context owns this CPU's sheaf. *)
FreeDeferContended(c) ==
    LET ctx == activeCtx[c] IN
    /\ sheafLock[c] # NONE
    /\ sheafLock[c] # ctx
    /\ liveObjs # {}
    /\ \E o \in liveObjs :
        /\ liveObjs' = liveObjs \ {o}
        /\ deferredQ' = deferredQ \cup {o}
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, barnLock, barnPc,
                   sheafMain, barnFull>>

AllocBarnAcquire(c) ==
    LET a == Actor(c) IN
    /\ sheafLock[c] = activeCtx[c]
    /\ sheafMain[c] = {}
    /\ barnFull # {}
    /\ barnLock = NO_ACTOR
    /\ barnPc[a] = "idle"
    /\ barnLock' = a
    /\ barnPc' = [barnPc EXCEPT ![a] = "alloc_move"]
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, sheafMain,
                   barnFull, deferredQ, liveObjs>>

AllocBarnMove(c) ==
    LET a == Actor(c) IN
    /\ barnLock = a
    /\ barnPc[a] = "alloc_move"
    /\ \E o \in barnFull :
        /\ barnFull' = barnFull \ {o}
        /\ sheafMain' = [sheafMain EXCEPT ![c] = @ \cup {o}]
    /\ barnPc' = [barnPc EXCEPT ![a] = "alloc_release"]
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, barnLock,
                   deferredQ, liveObjs>>

AllocBarnRelease(c) ==
    LET a == Actor(c) IN
    /\ barnLock = a
    /\ barnPc[a] = "alloc_release"
    /\ barnLock' = NO_ACTOR
    /\ barnPc' = [barnPc EXCEPT ![a] = "idle"]
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, sheafMain,
                   barnFull, deferredQ, liveObjs>>

DrainBarnAcquire(c) ==
    LET a == Actor(c) IN
    /\ activeCtx[c] = "Task"
    /\ deferredQ # {}
    /\ barnLock = NO_ACTOR
    /\ barnPc[a] = "idle"
    /\ barnLock' = a
    /\ barnPc' = [barnPc EXCEPT ![a] = "drain_move"]
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, sheafMain,
                   barnFull, deferredQ, liveObjs>>

DrainBarnMove(c) ==
    LET a == Actor(c) IN
    /\ barnLock = a
    /\ barnPc[a] = "drain_move"
    /\ \E o \in deferredQ :
        /\ deferredQ' = deferredQ \ {o}
        /\ barnFull' = barnFull \cup {o}
    /\ barnPc' = [barnPc EXCEPT ![a] = "drain_release"]
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, barnLock,
                   sheafMain, liveObjs>>

DrainBarnRelease(c) ==
    LET a == Actor(c) IN
    /\ barnLock = a
    /\ barnPc[a] = "drain_release"
    /\ barnLock' = NO_ACTOR
    /\ barnPc' = [barnPc EXCEPT ![a] = "idle"]
    /\ UNCHANGED <<activeCtx, sheafLock, sheafUsers, sheafMain,
                   barnFull, deferredQ, liveObjs>>

Next ==
    \E c \in CPUs :
        \/ EnterNMI(c)
        \/ ExitNMI(c)
        \/ SheafTryAcquire(c)
        \/ SheafRelease(c)
        \/ AllocFromSheaf(c)
        \/ FreeToSheaf(c)
        \/ FreeDeferContended(c)
        \/ AllocBarnAcquire(c)
        \/ AllocBarnMove(c)
        \/ AllocBarnRelease(c)
        \/ DrainBarnAcquire(c)
        \/ DrainBarnMove(c)
        \/ DrainBarnRelease(c)

Spec == Init /\ [][Next]_vars

AllPools ==
    sheafMain["C0"] \cup sheafMain["C1"] \cup barnFull \cup deferredQ \cup liveObjs

PairwiseDisjoint ==
    /\ sheafMain["C0"] \cap sheafMain["C1"] = {}
    /\ (sheafMain["C0"] \cup sheafMain["C1"]) \cap barnFull = {}
    /\ (sheafMain["C0"] \cup sheafMain["C1"] \cup barnFull) \cap deferredQ = {}
    /\ (sheafMain["C0"] \cup sheafMain["C1"] \cup barnFull \cup deferredQ)
       \cap liveObjs = {}

TokenConservation ==
    /\ AllPools = Objects
    /\ PairwiseDisjoint
    /\ Cardinality(sheafMain["C0"]) + Cardinality(sheafMain["C1"]) +
       Cardinality(barnFull) + Cardinality(deferredQ) + Cardinality(liveObjs)
       = Cardinality(Objects)

SheafMutualExclusion == \A c \in CPUs : Cardinality(sheafUsers[c]) <= 1

LockUserConsistency ==
    \A c \in CPUs :
        /\ (sheafLock[c] = NONE) = (sheafUsers[c] = {})
        /\ (sheafLock[c] # NONE) => sheafLock[c] \in sheafUsers[c]

Safety ==
    /\ TokenConservation
    /\ SheafMutualExclusion
    /\ LockUserConsistency

=============================================================================
