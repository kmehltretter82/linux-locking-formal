------------------------- MODULE LockdepSemantics -------------------------
(*
 * Operational model contrasting Linux lockdep's class-level dependency graph
 * against per-instance runtime deadlock (P8.2).
 *
 * Models:
 *   - Concrete lock instances:
 *       pi_T1, pi_T2 (BOTH belong to lockdep class "pi_lock"!)
 *       wait_lock    (belongs to lockdep class "wait_lock")
 *   - Two threads T1 and T2:
 *       - T1 acquires `pi_T1`, then blocking-acquires `wait_lock`, then releases.
 *       - T2 acquires `wait_lock`, then blocking-acquires `T2TargetPi` (`pi_T2`
 *         in the false-positive config vs `pi_T1` in the true-deadlock config!).
 *   - Every nested acquisition `held -> acquired` records a class edge
 *     `<<ClassOf(held), ClassOf(acquired)>>` in lockdep's `classEdges`.
 *
 * Configurations:
 *   1. `Cfg_LockdepInstanceSafe.cfg` (`T2TargetPi = "pi_T2"`):
 *      Instance-level deadlock is IMPOSSIBLE (`NoInstanceDeadlock` PASSES!).
 *   2. `Cfg_LockdepClassFalsePositiveProbe.cfg` (`T2TargetPi = "pi_T2"`):
 *      Lockdep's class graph VIOLATES `NoClassCycle` (`pi_lock -> wait_lock ->
 *      pi_lock`) despite 0 runtime deadlocks — exact P3.2b / class-collapse
 *      false-positive witness!
 *   3. `Cfg_LockdepTrueInstanceDeadlock.cfg` (`T2TargetPi = "pi_T1"`):
 *      True instance-level ABBA deadlock (`NoInstanceDeadlock` VIOLATED!).
 *)
EXTENDS Naturals, FiniteSets

CONSTANT T2TargetPi   \* "pi_T2" (class-level FP only) | "pi_T1" (true runtime ABBA)

Threads   == {"T1", "T2"}
Instances == {"pi_T1", "pi_T2", "wait_lock"}
Classes   == {"pi_lock", "wait_lock"}
NONE      == "NONE"

ClassOf(inst) ==
    IF inst \in {"pi_T1", "pi_T2"} THEN "pi_lock" ELSE "wait_lock"

VARIABLES
    owner,       \* [Instances -> Threads \cup {NONE}]
    waiting,     \* [Threads -> Instances \cup {NONE}]
    pc,          \* [Threads -> {"start", "hold1", "hold2", "done"}]
    classEdges   \* SUBSET (Classes \X Classes): lockdep recorded class order

vars == <<owner, waiting, pc, classEdges>>

Init ==
    /\ owner      = [i \in Instances |-> NONE]
    /\ waiting    = [t \in Threads |-> NONE]
    /\ pc         = [t \in Threads |-> "start"]
    /\ classEdges = {}

\* T1: acquire pi_T1, then wait_lock
T1_Acq1 ==
    /\ pc["T1"] = "start"
    /\ IF owner["pi_T1"] = NONE THEN
         /\ owner'   = [owner EXCEPT !["pi_T1"] = "T1"]
         /\ waiting' = [waiting EXCEPT !["T1"] = NONE]
         /\ pc'      = [pc EXCEPT !["T1"] = "hold1"]
       ELSE
         /\ waiting' = [waiting EXCEPT !["T1"] = "pi_T1"]
         /\ UNCHANGED <<owner, pc>>
    /\ UNCHANGED classEdges

T1_Acq2 ==
    /\ pc["T1"] = "hold1"
    /\ classEdges' = classEdges \cup {<<ClassOf("pi_T1"), ClassOf("wait_lock")>>}
    /\ IF owner["wait_lock"] = NONE THEN
         /\ owner'   = [owner EXCEPT !["wait_lock"] = "T1"]
         /\ waiting' = [waiting EXCEPT !["T1"] = NONE]
         /\ pc'      = [pc EXCEPT !["T1"] = "hold2"]
       ELSE
         /\ waiting' = [waiting EXCEPT !["T1"] = "wait_lock"]
         /\ UNCHANGED <<owner, pc>>

T1_Release ==
    /\ pc["T1"] = "hold2"
    /\ owner' = [owner EXCEPT !["wait_lock"] = NONE, !["pi_T1"] = NONE]
    /\ pc'    = [pc EXCEPT !["T1"] = "done"]
    /\ UNCHANGED <<waiting, classEdges>>

\* T2: acquire wait_lock, then T2TargetPi
T2_Acq1 ==
    /\ pc["T2"] = "start"
    /\ IF owner["wait_lock"] = NONE THEN
         /\ owner'   = [owner EXCEPT !["wait_lock"] = "T2"]
         /\ waiting' = [waiting EXCEPT !["T2"] = NONE]
         /\ pc'      = [pc EXCEPT !["T2"] = "hold1"]
       ELSE
         /\ waiting' = [waiting EXCEPT !["T2"] = "wait_lock"]
         /\ UNCHANGED <<owner, pc>>
    /\ UNCHANGED classEdges

T2_Acq2 ==
    /\ pc["T2"] = "hold1"
    /\ classEdges' = classEdges \cup {<<ClassOf("wait_lock"), ClassOf(T2TargetPi)>>}
    /\ IF owner[T2TargetPi] = NONE THEN
         /\ owner'   = [owner EXCEPT ![T2TargetPi] = "T2"]
         /\ waiting' = [waiting EXCEPT !["T2"] = NONE]
         /\ pc'      = [pc EXCEPT !["T2"] = "hold2"]
       ELSE
         /\ waiting' = [waiting EXCEPT !["T2"] = T2TargetPi]
         /\ UNCHANGED <<owner, pc>>

T2_Release ==
    /\ pc["T2"] = "hold2"
    /\ owner' = [owner EXCEPT ![T2TargetPi] = NONE, !["wait_lock"] = NONE]
    /\ pc'    = [pc EXCEPT !["T2"] = "done"]
    /\ UNCHANGED <<waiting, classEdges>>

Next ==
    \/ T1_Acq1 \/ T1_Acq2 \/ T1_Release
    \/ T2_Acq1 \/ T2_Acq2 \/ T2_Release

Spec == Init /\ [][Next]_vars

\* True per-instance runtime deadlock: T1 waits on a lock owned by T2 AND T2 waits on a lock owned by T1
NoInstanceDeadlock ==
    ~(/\ waiting["T1"] # NONE /\ owner[waiting["T1"]] = "T2"
      /\ waiting["T2"] # NONE /\ owner[waiting["T2"]] = "T1")

\* Lockdep class-level acyclicity (2-cycle check between pi_lock and wait_lock)
NoClassCycle ==
    ~(<< "pi_lock", "wait_lock" >> \in classEdges /\
      << "wait_lock", "pi_lock" >> \in classEdges)

=============================================================================
