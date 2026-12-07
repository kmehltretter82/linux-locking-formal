------------------------- MODULE RcuObjectLifetime -------------------------
(*
 * Bounded RCU grace-period object-lifetime model (`synchronize_rcu()` /
 * `call_rcu()` / `rcu_read_lock()` / `rcu_dereference()`) (P6.7).
 *
 * Models:
 *   - 2 reader threads `R1`, `R2` entering/exiting RCU read-side critical
 *     sections and dereferencing a shared RCU-protected pointer `pubPtr`.
 *   - Writer replacing `pubPtr` (`O1 -> O2`) and retiring `O1` via grace-period
 *     tracking (`gpSnap`: readers active at retirement must pass a quiescent
 *     state before `O1` is freed/reclaimed).
 *   - Negative control (`WaitForGracePeriod = FALSE`): frees retired object
 *     immediately without waiting for pre-existing RCU readers to exit,
 *     violating `NoUseAfterFree`!
 *
 * Assume-Guarantee Contract (P6.7-RCU):
 *   A_rcu: Readers dereference `pubPtr` only inside `rcu_read_lock()`..`rcu_read_unlock()`
 *          and drop local references on exit; writers publish with `rcu_assign_pointer`
 *          before retiring the previous object.
 *   G_rcu: `NoUseAfterFree` (no reader ever holds or dereferences a reclaimed object),
 *          `SingleReclaim` (at-most-once free).
 *   Progress class: wait-free reader lookup; grace-period fairness-dependent
 *          reclamation for writers (`synchronize_rcu` / `call_rcu`).
 *)
EXTENDS Naturals, FiniteSets

CONSTANT WaitForGracePeriod

Readers == {"R1", "R2"}
Objects == {"O1", "O2"}
NONE    == "NONE"

VARIABLES
    pubPtr,      \* Objects: currently published RCU pointer
    objState,    \* [Objects -> {"live", "retired", "reclaimed"}]
    inReadCs,    \* [Readers -> BOOLEAN]
    readerRef,   \* [Readers -> Objects \cup {NONE}]
    gpPending,   \* SUBSET Readers: readers that MUST pass a QS before reclaim
    uafSeen      \* BOOLEAN witness: reader accessed a reclaimed object

vars == <<pubPtr, objState, inReadCs, readerRef, gpPending, uafSeen>>

Init ==
    /\ pubPtr    = "O1"
    /\ objState  = [o \in Objects |-> IF o = "O1" THEN "live" ELSE "live"]
    /\ inReadCs  = [r \in Readers |-> FALSE]
    /\ readerRef = [r \in Readers |-> NONE]
    /\ gpPending = {}
    /\ uafSeen   = FALSE

ReaderEnter(r) ==
    /\ ~inReadCs[r]
    /\ inReadCs' = [inReadCs EXCEPT ![r] = TRUE]
    /\ UNCHANGED <<pubPtr, objState, readerRef, gpPending, uafSeen>>

ReaderDeref(r) ==
    /\ inReadCs[r]
    /\ readerRef[r] = NONE
    /\ readerRef' = [readerRef EXCEPT ![r] = pubPtr]
    /\ UNCHANGED <<pubPtr, objState, inReadCs, gpPending, uafSeen>>

\* Reader dereferences its held object (must still not be reclaimed!)
ReaderAccess(r) ==
    /\ inReadCs[r]
    /\ readerRef[r] # NONE
    /\ uafSeen' = (uafSeen \/ (objState[readerRef[r]] = "reclaimed"))
    /\ UNCHANGED <<pubPtr, objState, inReadCs, readerRef, gpPending>>

ReaderExit(r) ==
    /\ inReadCs[r]
    /\ inReadCs'  = [inReadCs EXCEPT ![r] = FALSE]
    /\ readerRef' = [readerRef EXCEPT ![r] = NONE]
    /\ gpPending' = gpPending \ {r}  \* Quiescent state observed for reader r!
    /\ UNCHANGED <<pubPtr, objState, uafSeen>>

\* Writer atomically swaps pubPtr from O1 -> O2 and retires O1, snapshotting active readers
WriterReplaceAndRetire ==
    /\ pubPtr = "O1"
    /\ objState["O1"] = "live"
    /\ pubPtr'    = "O2"
    /\ objState'  = [objState EXCEPT !["O1"] = "retired"]
    /\ gpPending' = {r \in Readers : inReadCs[r]}
    /\ UNCHANGED <<inReadCs, readerRef, uafSeen>>

\* Reclaim retired O1 once grace period completes (or immediately if negative control!)
ReclaimRetired ==
    /\ objState["O1"] = "retired"
    /\ (WaitForGracePeriod => gpPending = {})
    /\ objState' = [objState EXCEPT !["O1"] = "reclaimed"]
    /\ UNCHANGED <<pubPtr, inReadCs, readerRef, gpPending, uafSeen>>

Next ==
    \/ \E r \in Readers : ReaderEnter(r)
    \/ \E r \in Readers : ReaderDeref(r)
    \/ \E r \in Readers : ReaderAccess(r)
    \/ \E r \in Readers : ReaderExit(r)
    \/ WriterReplaceAndRetire
    \/ ReclaimRetired

Spec == Init /\ [][Next]_vars

NoUseAfterFree ==
    /\ ~uafSeen
    /\ \A r \in Readers : readerRef[r] # NONE => objState[readerRef[r]] # "reclaimed"

PublishedIsLive == objState[pubPtr] = "live"

Safety ==
    /\ NoUseAfterFree
    /\ PublishedIsLive

=============================================================================
