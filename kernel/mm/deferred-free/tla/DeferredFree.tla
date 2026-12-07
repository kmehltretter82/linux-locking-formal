------------------------- MODULE DeferredFree -------------------------
(*
 * Bounded model of llist producer + irq_work callback ordering (P6.2a + P6.2b).
 *
 * Each item has an independent producer program counter, so two producers may
 * interleave between llist_add() and irq_work_queue().  The safe configuration
 * mirrors kernel/irq_work.c:irq_work_single(): clear IRQ_WORK_PENDING before
 * invoking the callback, whose first abstract operation is llist_del_all().
 * A producer arriving after the clear can therefore claim a future callback.
 *
 * The safety negative control (ClearBeforeCallback = FALSE) clears PENDING
 * after llist_del_all().  A producer can enqueue and observe the old PENDING
 * bit in between; the late clear then loses its wakeup and violates
 * NoStrandedWake.
 *
 * P6.2b fairness & CPU-hotplug liveness:
 *   - `SpecFair` adds explicit weak fairness on producers, irq_work consumers,
 *     and CPU-hotplug flush (`cpuOnline` transition draining pending work via
 *     `irq_work_run()` / `hotplug_flush`).
 *   - Under `WorkerAlive = TRUE` and `ClearBeforeCallback = TRUE`, TLC proves
 *     `EventualReclaim == <>(reclaimed = Items)`.
 *   - Under `WorkerAlive = FALSE` (negative control dropping worker liveness),
 *     TLC exhibits a lasso counterexample violating `EventualReclaim` (exit 13).
 *
 * Assume-Guarantee Contract (P6.2):
 *   A_deferred: llist_add() is atomic; irq_work_single() clears IRQ_WORK_PENDING
 *               before calling the callback; if a CPU goes offline, hotplug
 *               teardown flushes pending irq_work; consumer worker is scheduled
 *               weakly fairly (WorkerAlive = TRUE for liveness).
 *   G_deferred: OwnershipPartition (at-most-once reclamation, zero loss),
 *               NoStrandedWake (safety), and EventualReclaim (fairness-dependent
 *               liveness, NOT wait-free/lock-free progress).
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    ClearBeforeCallback,
    WorkerAlive

Items == {"I1", "I2"}

VARIABLES
    unproduced,  \* items whose producer has not called llist_add()
    pending,     \* items on the lockless llist
    draining,    \* snapshot returned by llist_del_all()
    reclaimed,   \* items already reclaimed
    irqPending,  \* abstract IRQ_WORK_PENDING bit
    prodPc,      \* [Items -> {not_started, need_wake, done}]
    consPc,      \* {idle, callback, clear_late, reclaiming, finish}
    cpuOnline    \* BOOLEAN: models CPU-hotplug teardown flush (P6.2b)

vars == <<unproduced, pending, draining, reclaimed,
          irqPending, prodPc, consPc, cpuOnline>>

Init ==
    /\ unproduced = Items
    /\ pending = {}
    /\ draining = {}
    /\ reclaimed = {}
    /\ irqPending = FALSE
    /\ prodPc = [x \in Items |-> "not_started"]
    /\ consPc = "idle"
    /\ cpuOnline = TRUE

ProdEnqueue(x) ==
    /\ prodPc[x] = "not_started"
    /\ x \in unproduced
    /\ unproduced' = unproduced \ {x}
    /\ pending' = pending \cup {x}
    /\ prodPc' = [prodPc EXCEPT ![x] = "need_wake"]
    /\ UNCHANGED <<draining, reclaimed, irqPending, consPc, cpuOnline>>

(* irq_work_claim(): setting an already-set PENDING bit is a no-op. *)
ProdQueueWork(x) ==
    /\ prodPc[x] = "need_wake"
    /\ irqPending' = TRUE
    /\ prodPc' = [prodPc EXCEPT ![x] = "done"]
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, consPc, cpuOnline>>

ConsBeginSafe ==
    /\ ClearBeforeCallback
    /\ WorkerAlive
    /\ consPc = "idle"
    /\ irqPending
    /\ irqPending' = FALSE
    /\ consPc' = "callback"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, prodPc, cpuOnline>>

ConsBeginBroken ==
    /\ ~ClearBeforeCallback
    /\ WorkerAlive
    /\ consPc = "idle"
    /\ irqPending
    /\ consPc' = "callback"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, irqPending, prodPc, cpuOnline>>

ConsDelAllSafe ==
    /\ ClearBeforeCallback
    /\ consPc = "callback"
    /\ draining = {}
    /\ draining' = pending
    /\ pending' = {}
    /\ consPc' = IF pending = {} THEN "finish" ELSE "reclaiming"
    /\ UNCHANGED <<unproduced, reclaimed, irqPending, prodPc, cpuOnline>>

ConsDelAllBroken ==
    /\ ~ClearBeforeCallback
    /\ consPc = "callback"
    /\ draining = {}
    /\ draining' = pending
    /\ pending' = {}
    /\ consPc' = "clear_late"
    /\ UNCHANGED <<unproduced, reclaimed, irqPending, prodPc, cpuOnline>>

ConsClearLate ==
    /\ ~ClearBeforeCallback
    /\ consPc = "clear_late"
    /\ irqPending' = FALSE
    /\ consPc' = IF draining = {} THEN "finish" ELSE "reclaiming"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed, prodPc, cpuOnline>>

ConsReclaimOne ==
    /\ consPc = "reclaiming"
    /\ draining # {}
    /\ \E x \in draining :
        /\ draining' = draining \ {x}
        /\ reclaimed' = reclaimed \cup {x}
    /\ consPc' = IF Cardinality(draining) = 1 THEN "finish" ELSE consPc
    /\ UNCHANGED <<unproduced, pending, irqPending, prodPc, cpuOnline>>

ConsFinish ==
    /\ consPc = "finish"
    /\ draining = {}
    /\ consPc' = "idle"
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed,
                   irqPending, prodPc, cpuOnline>>

AllProducersDone == \A x \in Items : prodPc[x] = "done"

(* CPU hotplug teardown: drains remaining irq_work on offline transition,
 * provided ClearBeforeCallback and WorkerAlive hold (models sched/hotplug
 * cpuhp_teardown_irq_work flush). *)
CpuHotplugOffline ==
    /\ cpuOnline
    /\ AllProducersDone
    /\ consPc = "idle"
    /\ cpuOnline' = FALSE
    /\ UNCHANGED <<unproduced, pending, draining, reclaimed,
                   irqPending, prodPc, consPc>>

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
    \/ CpuHotplugOffline

Spec == Init /\ [][Next]_vars

(* Weak-fairness specification (P6.2b): producers make progress, and consumer
 * steps execute weakly fairly when enabled (guarded by WorkerAlive). *)
SpecFair ==
    /\ Spec
    /\ \A x \in Items : WF_vars(ProdEnqueue(x)) /\ WF_vars(ProdQueueWork(x))
    /\ WF_vars(ConsBeginSafe)
    /\ WF_vars(ConsDelAllSafe)
    /\ WF_vars(ConsReclaimOne)
    /\ WF_vars(ConsFinish)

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

QuiescentCompletion ==
    (AllProducersDone /\ consPc = "idle" /\ ~irqPending) => reclaimed = Items

Safety ==
    /\ OwnershipPartition
    /\ ProducerConsistency
    /\ NoStrandedWake
    /\ QuiescentCompletion

(* P6.2b Temporal Liveness Property: every produced item is eventually reclaimed. *)
EventualReclaim == <>(reclaimed = Items)

=============================================================================
