------------------------- MODULE DeferredFree -------------------------
(*
 * Bounded model of llist producer + irq_work callback ordering (P6.2).
 *
 * Each item has an independent producer program counter, so two producers may
 * interleave between llist_add() and irq_work_queue().  The safe configuration
 * mirrors kernel/irq_work.c:irq_work_single(): clear IRQ_WORK_PENDING before
 * invoking the callback, whose first abstract operation is llist_del_all().
 * A producer arriving after the clear can therefore claim a future callback.
 *
 * The negative control clears PENDING after llist_del_all().  A producer can
 * enqueue and observe the old PENDING bit in between; the late clear then loses
 * its wakeup and violates NoStrandedWake.
 *
 * OwnershipPartition proves bounded at-most-once transfer and no token loss.
 * It does not prove eventual reclamation: Spec permits stuttering and contains
 * no scheduler/CPU-hotplug fairness assumptions.  QuiescentCompletion only
 * characterizes a terminal state after all producers and callbacks finish.
 *)
EXTENDS Naturals, FiniteSets

CONSTANT ClearBeforeCallback

Items == {"I1", "I2"}

VARIABLES
    unproduced,  \* items whose producer has not called llist_add()
    pending,     \* items on the lockless llist
    draining,    \* snapshot returned by llist_del_all()
    reclaimed,   \* items already reclaimed
    irqPending,  \* abstract IRQ_WORK_PENDING bit
    prodPc,      \* [Items -> {not_started, need_wake, done}]
    consPc       \* {idle, callback, clear_late, reclaiming, finish}

vars == <<unproduced, pending, draining, reclaimed,
          irqPending, prodPc, consPc>>

Init ==
    /\ unproduced = Items
    /\ pending = {}
    /\ draining = {}
    /\ reclaimed = {}
    /\ irqPending = FALSE
    /\ prodPc = [x \in Items |-> "not_started"]
    /\ consPc = "idle"

ProdEnqueue(x) ==
    /\ prodPc[x] = "not_started"
    /\ x \in unproduced
    /\ unproduced' = unproduced \ {x}
    /\ pending' = pending \cup {x}
    /\ prodPc' = [prodPc EXCEPT ![x] = "need_wake"]
    /\ UNCHANGED <<draining, reclaimed, irqPending, consPc>>

(* irq_work_claim(): setting an already-set PENDING bit is a no-op. *)
ProdQueueWork(x) ==
    /\ prodPc[x] = "need_wake"
    /\ irqPending' = TRUE
    /\ prodPc' = [prodPc EXCEPT ![x] = "done"]
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, consPc>>

ConsBeginSafe ==
    /\ ClearBeforeCallback
    /\ consPc = "idle"
    /\ irqPending
    /\ irqPending' = FALSE
    /\ consPc' = "callback"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, prodPc>>

ConsBeginBroken ==
    /\ ~ClearBeforeCallback
    /\ consPc = "idle"
    /\ irqPending
    /\ consPc' = "callback"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, irqPending, prodPc>>

ConsDelAllSafe ==
    /\ ClearBeforeCallback
    /\ consPc = "callback"
    /\ draining = {}
    /\ draining' = pending
    /\ pending' = {}
    /\ consPc' = IF pending = {} THEN "finish" ELSE "reclaiming"
    /\ UNCHANGED <<unproduced, reclaimed, irqPending, prodPc>>

ConsDelAllBroken ==
    /\ ~ClearBeforeCallback
    /\ consPc = "callback"
    /\ draining = {}
    /\ draining' = pending
    /\ pending' = {}
    /\ consPc' = "clear_late"
    /\ UNCHANGED <<unproduced, reclaimed, irqPending, prodPc>>

ConsClearLate ==
    /\ ~ClearBeforeCallback
    /\ consPc = "clear_late"
    /\ irqPending' = FALSE
    /\ consPc' = IF draining = {} THEN "finish" ELSE "reclaiming"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, prodPc>>

ConsReclaimOne ==
    /\ consPc = "reclaiming"
    /\ draining # {}
    /\ \E x \in draining :
        /\ draining' = draining \ {x}
        /\ reclaimed' = reclaimed \cup {x}
    /\ consPc' = IF Cardinality(draining) = 1 THEN "finish" ELSE consPc
    /\ UNCHANGED <<unproduced, pending, irqPending, prodPc>>

ConsFinish ==
    /\ consPc = "finish"
    /\ draining = {}
    /\ consPc' = "idle"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed,
                   irqPending, prodPc>>

Next ==
    \/ \E x \in Items : ProdEnqueue(x)
    \/ \E x \in Items : ProdQueueWork(x)
    \/ ConsBeginSafe
    \/ ConsBeginBroken
    \/ ConsDelAllSafe
    \/ ConsDelAllBroken
    \/ ConsClearLate
    \/ ConsReclaimOne
    \/ ConsFinish

Spec == Init /\ [][Next]_vars

OwnershipPartition ==
    /\ (unproduced \cup pending \cup draining \cup reclaimed) = Items
    /\ unproduced \cap pending = {}
    /\ unproduced \cap draining = {}
    /\ unproduced \cap reclaimed = {}
    /\ pending \cap draining = {}
    /\ pending \cap reclaimed = {}
    /\ draining \cap reclaimed = {}

ProducerConsistency ==
    unproduced = {x \in Items : prodPc[x] = "not_started"}

NoProducerOwesWake == \A x \in Items : prodPc[x] # "need_wake"

(* callback means the consumer has cleared PENDING and is about to drain the
 * current list; in every other state an unowned pending list needs a wake. *)
NoStrandedWake ==
    (pending # {} /\ NoProducerOwesWake) =>
        (irqPending \/ consPc = "callback")

AllProducersDone == \A x \in Items : prodPc[x] = "done"

QuiescentCompletion ==
    (AllProducersDone /\ consPc = "idle" /\ ~irqPending) => reclaimed = Items

Safety ==
    /\ OwnershipPartition
    /\ ProducerConsistency
    /\ NoStrandedWake
    /\ QuiescentCompletion

=============================================================================
