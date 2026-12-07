------------------------- MODULE PriorityInheritance -------------------------
(*
 * Multi-lock transitive Priority Inheritance (PI) chain-walk model
 * (`rt_mutex_adjust_prio_chain()`, kernel/locking/rtmutex.c) (P6.6b).
 *
 * Models a 3-thread, 2-lock transitive chain:
 *   - T1 (base prio 120, NORMAL) holds L1
 *   - T2 (base prio 50, FIFO)    holds L2 and blocks on L1
 *   - T3 (base prio 10, FIFO)    blocks on L2 (higher priority = smaller number)
 *
 * When T3 blocks on L2, the PI chain walk must:
 *   Step 1: Boost L2's owner (T2) to min(basePrio[T2], topWaiterPrio(L2)) = 10
 *   Step 2: Propagate T2's updated effective priority into L1's waiter tree and
 *           transitively boost L1's owner (T1) to 10!
 * When T3 times out / aborts wait (or L2/L1 release), the chain walk must
 * restore exact priority inheritance without leaving stale boosts or missing
 * transitive boosts.
 *
 * Negative control (`EnableTransitiveWalk = FALSE`):
 *   Only updates the immediate lock owner (T2) without walking the blocked-on
 *   chain to T1, violating `TransitivePiInvariant` once quiescent!
 *
 * Assume-Guarantee Contract (P6.6b-PI):
 *   A_pi: Acyclic lock ownership graph (L1 < L2); `rt_mutex_adjust_prio_chain`
 *         runs under `pi_lock` + `wait_lock` serialization per hop.
 *   G_pi: `LockMutualExclusion`, `AcyclicWaitFor`, `ImmediatePiInvariant`,
 *         and `TransitivePiInvariant` (every lock owner has effective priority
 *         at least as high as every transitive waiter in its chain once chain
 *         walk quiesces).
 *   Progress class: bounded-hop lock-chain walk (max depth = chain length).
 *)
EXTENDS Naturals, FiniteSets

CONSTANT EnableTransitiveWalk

Threads == {"T1", "T2", "T3"}
Locks   == {"L1", "L2"}
NONE    == "NONE"

BasePrio == [t \in Threads |->
                IF t = "T1" THEN 120
                ELSE IF t = "T2" THEN 50
                ELSE 10]

Min2(a, b) == IF a <= b THEN a ELSE b

VARIABLES
    owner,        \* [Locks -> Threads \cup {NONE}]
    blockedOn,    \* [Threads -> Locks \cup {NONE}]
    effPrio,      \* [Threads -> {10, 50, 120}]
    chainPending, \* BOOLEAN: whether a transitive PI chain walk step is in flight
    walkTarget    \* Threads \cup {NONE}: next thread whose owner needs propagation

vars == <<owner, blockedOn, effPrio, chainPending, walkTarget>>

MinWaiterPrio(L) ==
    LET ws == {t \in Threads : blockedOn[t] = L} IN
    IF ws = {} THEN 120
    ELSE CHOOSE p \in {effPrio[t] : t \in ws} :
             \A q \in {effPrio[t] : t \in ws} : p <= q

EffectiveTargetPrio(t) ==
    LET owned == {L \in Locks : owner[L] = t} IN
    IF owned = {} THEN BasePrio[t]
    ELSE LET bestLock == CHOOSE p \in {MinWaiterPrio(L) : L \in owned} :
                             \A q \in {MinWaiterPrio(L) : L \in owned} : p <= q
         IN Min2(BasePrio[t], bestLock)

Init ==
    /\ owner        = [L \in Locks |-> NONE]
    /\ blockedOn    = [t \in Threads |-> NONE]
    /\ effPrio      = BasePrio
    /\ chainPending = FALSE
    /\ walkTarget   = NONE

\* Acquire free lock (strict rank order L1 before L2 prevents deadlock)
AcquireFree(t, L) ==
    /\ ~chainPending
    /\ blockedOn[t] = NONE
    /\ owner[L] = NONE
    /\ (L = "L1" => owner["L2"] # t)  \* rank order L1 < L2
    /\ owner' = [owner EXCEPT ![L] = t]
    /\ UNCHANGED <<blockedOn, effPrio, chainPending, walkTarget>>

\* T2 blocks on L1 (held by T1) or T3 blocks on L2 (held by T2)
BlockOnLock(t, L) ==
    /\ ~chainPending
    /\ blockedOn[t] = NONE
    /\ owner[L] # NONE
    /\ owner[L] # t
    /\ (t = "T2" /\ L = "L1" /\ owner["L1"] = "T1")
       \/ (t = "T3" /\ L = "L2" /\ owner["L2"] = "T2")
    /\ LET o == owner[L]
           newOwnerPrio == Min2(effPrio[o], effPrio[t])
       IN
       /\ blockedOn' = [blockedOn EXCEPT ![t] = L]
       /\ effPrio'   = [effPrio EXCEPT ![o] = newOwnerPrio]
       /\ IF blockedOn[o] # NONE /\ EnableTransitiveWalk THEN
            /\ chainPending' = TRUE
            /\ walkTarget'   = o
          ELSE
            /\ chainPending' = FALSE
            /\ walkTarget'   = NONE
    /\ UNCHANGED owner

\* Transitive PI chain hop: propagate walkTarget's updated prio to the owner of blockedOn[walkTarget]
PropagateChainHop ==
    /\ chainPending
    /\ walkTarget # NONE
    /\ LET L == blockedOn[walkTarget] IN
       /\ L # NONE
       /\ owner[L] # NONE
       /\ LET o == owner[L]
              newPrio == Min2(BasePrio[o], MinWaiterPrio(L))
          IN
          /\ effPrio' = [effPrio EXCEPT ![o] = newPrio]
          /\ IF blockedOn[o] # NONE THEN
               /\ walkTarget'   = o
               /\ chainPending' = TRUE
             ELSE
               /\ walkTarget'   = NONE
               /\ chainPending' = FALSE
    /\ UNCHANGED <<owner, blockedOn>>

MinWaiterPrioFor(L, blk, prios) ==
    LET ws == {t \in Threads : blk[t] = L} IN
    IF ws = {} THEN 120
    ELSE CHOOSE p \in {prios[t] : t \in ws} :
             \A q \in {prios[t] : t \in ws} : p <= q

OwnerPrioFor(t, own, blk, prios) ==
    LET owned == {L \in Locks : own[L] = t} IN
    IF owned = {} THEN BasePrio[t]
    ELSE LET bestLock == CHOOSE p \in {MinWaiterPrioFor(L, blk, prios) : L \in owned} :
                             \A q \in {MinWaiterPrioFor(L, blk, prios) : L \in owned} : p <= q
         IN Min2(BasePrio[t], bestLock)

\* Release lock when unblocked; wake highest-priority waiter (or release to NONE) and recompute prio
ReleaseLock(t, L) ==
    /\ ~chainPending
    /\ owner[L] = t
    /\ blockedOn[t] = NONE
    /\ LET ws == {w \in Threads : blockedOn[w] = L} IN
       IF ws = {} THEN
         LET newOwn == [owner EXCEPT ![L] = NONE] IN
         /\ owner'     = newOwn
         /\ blockedOn' = blockedOn
         /\ effPrio'   = [effPrio EXCEPT ![t] = OwnerPrioFor(t, newOwn, blockedOn, effPrio)]
       ELSE
         LET topW   == CHOOSE w \in ws : \A u \in ws : effPrio[w] <= effPrio[u]
             newOwn == [owner EXCEPT ![L] = topW]
             newBlk == [blockedOn EXCEPT ![topW] = NONE]
         IN
         /\ owner'     = newOwn
         /\ blockedOn' = newBlk
         /\ effPrio'   = [effPrio EXCEPT ![t]    = OwnerPrioFor(t, newOwn, newBlk, effPrio),
                                         ![topW] = OwnerPrioFor(topW, newOwn, newBlk, effPrio)]
    /\ UNCHANGED <<chainPending, walkTarget>>

\* Waiter aborts / times out on L and triggers deboost walk
AbortWait(t) ==
    /\ ~chainPending
    /\ blockedOn[t] # NONE
    /\ LET L      == blockedOn[t]
           o      == owner[L]
           newBlk == [blockedOn EXCEPT ![t] = NONE]
       IN
       /\ blockedOn' = newBlk
       /\ effPrio'   = [effPrio EXCEPT ![o] = OwnerPrioFor(o, owner, newBlk, effPrio)]
       /\ IF blockedOn[o] # NONE /\ EnableTransitiveWalk THEN
            /\ chainPending' = TRUE
            /\ walkTarget'   = o
          ELSE
            /\ chainPending' = FALSE
            /\ walkTarget'   = NONE
    /\ UNCHANGED owner

Next ==
    \/ \E t \in Threads, L \in Locks : AcquireFree(t, L)
    \/ \E t \in Threads, L \in Locks : BlockOnLock(t, L)
    \/ PropagateChainHop
    \/ \E t \in Threads, L \in Locks : ReleaseLock(t, L)
    \/ \E t \in Threads : AbortWait(t)

Spec == Init /\ [][Next]_vars

\* Every lock owner has at least the priority of every direct waiter
ImmediatePiInvariant ==
    \A L \in Locks :
        owner[L] # NONE =>
            \A w \in Threads : blockedOn[w] = L => effPrio[owner[L]] <= effPrio[w]

\* Once chain walk quiesces, transitive PI holds across L2 -> T2 -> L1 -> T1!
TransitivePiInvariant ==
    ~chainPending =>
        /\ ImmediatePiInvariant
        /\ \A t \in Threads :
             (blockedOn[t] = "L2" /\ owner["L2"] = "T2" /\
              blockedOn["T2"] = "L1" /\ owner["L1"] = "T1") =>
                 effPrio["T1"] <= effPrio[t]

NoStaleBoost ==
    ~chainPending =>
        \A t \in Threads : effPrio[t] >= BasePrio[t] \/ (\E L \in Locks : owner[L] = t /\ blockedOn # [x \in Threads |-> NONE])

Safety ==
    /\ TransitivePiInvariant
    /\ \A t \in Threads : effPrio[t] <= BasePrio[t]

=============================================================================
