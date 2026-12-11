------------------------------- MODULE RtGroupPick -------------------------------
(*
 * TLA+ model of the run-list bookkeeping of RT group scheduling on one CPU:
 * the root rt_rq, one child group G with its own rt_rq, and the group's
 * scheduling entity in the root.  It checks the BUG_ON in
 * pick_next_rt_entity() that a PI-boosted task in a throttled group can
 * reach through a DEQUEUE_SAVE/ENQUEUE_RESTORE requeue.
 *
 * Source: Linux v7.4-rc6 (292ac9b693fa).  tip sched/core at af472be82873
 * has the same enqueue/dequeue code (its rt.c diff only changes how rq->rd
 * is read).  Line numbers are v7.4-rc6 kernel/sched/rt.c unless noted.
 *
 *   564   rt_rq_throttled(): rt_throttled && !rt_nr_boosted
 *   572   rt_se_boosted(): group: rt_nr_boosted != 0; task: prio != normal_prio
 *   527   sched_rt_rq_enqueue(): enqueue_rt_entity(group se, 0) if !on_rq
 *   548   sched_rt_rq_dequeue(): dequeue_rt_entity(group se, 0) if on_rq
 *   958   rt_se_prio(): group: rt_rq->highest_prio.curr
 *  1010   dequeue_top_rt_rq(), 1027 enqueue_top_rt_rq(): rq->rt.rt_queued
 *  1079   inc_rt_prio(), 1090 dec_rt_prio(): highest_prio.curr from the bitmap
 *  1119   inc_rt_group(), 1128 dec_rt_group(): rt_nr_boosted
 *  1150   rt_se_nr_running(): a group counts its rt_nr_running
 *  1174   inc_rt_tasks(), 1187 dec_rt_tasks()
 *  1204   move_entity(): false for SAVE without MOVE
 *  1212   __delist_rt_entity(): clears the bit of the *current* rt_se_prio()
 *  1331   __enqueue_rt_entity(): throttled or empty group -> delist, return;
 *         otherwise list only if move_entity()
 *  1365   __dequeue_rt_entity(): delist only if move_entity()
 *  1383   dequeue_rt_stack(): top-down, then dequeue_top_rt_rq()
 *  1403   enqueue_rt_entity(), 1415 dequeue_rt_entity(): the latter re-enqueues
 *         every group entity whose group is not empty, with the same flags
 *  1690   pick_next_rt_entity(): BUG_ON(idx >= MAX_RT_PRIO);
 *         WARN_ON_ONCE(list_empty(queue))
 *  rt_mutex_setprio() (core.c 7798): SAVE|MOVE; when the priority does
 *         not change it only updates pi_top_task and returns (core.c 7829)
 *  __sched_setscheduler() (syscalls.c 503, 674): SAVE|MOVE, MOVE dropped
 *         for a PI-boosted task whose effective priority does not change
 *  set_user_nice() (syscalls.c 88), do_set_cpus_allowed() (core.c 2849),
 *         migrate_disable_switch() (core.c 2499, PREEMPT_RT): SAVE only
 *
 * Every action is one rq->lock critical section and runs atomically.  The
 * invariants are checked between them, where pick_task_rt() can run.
 *
 * Entities: H, a SCHED_FIFO task in G; L, a task in G that is SCHED_OTHER or
 * SCHED_FIFO and can be PI-boosted by a waiter of the same RT priority; P,
 * an optional SCHED_FIFO task in the root group; G, the group's entity.
 * Priorities (lower is higher): P 1, L 2, H 3; MaxRtPrio stands for
 * MAX_RT_PRIO and MaxRtPrio - 1 for MAX_RT_PRIO - 1.
 *
 * Fix:
 *   "none"         v7.4-rc6 and tip sched/core
 *   "relist"       __enqueue_rt_entity() lists the entity when it is not on a
 *                  list, also for ENQUEUE_RESTORE without ENQUEUE_MOVE
 *   "keep_listed"  __enqueue_rt_entity() delists a throttled group only for
 *                  a real move, so SAVE/RESTORE never takes it off its list
 *
 * Abstractions: runtime accounting is a nondeterministic Throttle and
 * Unthrottle (the period timer); push/pull, cpupri, rr_nr_running and
 * nr_running of the rq are left out; L's SCHED_OTHER side is not modelled.
 *)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    Fix,             \* "none", "relist", "keep_listed"
    EnableSaveRestore, \* set_user_nice() / do_set_cpus_allowed() / migrate_disable_switch()
    EnableSetsched,  \* sched_setscheduler() of L between SCHED_OTHER and SCHED_FIFO
    WithPreempter    \* P exists

ASSUME Fix \in {"none", "relist", "keep_listed"}

Ents == {"H", "L", "P", "G"}
Rqs == {"root", "grp"}
PP == 1
PL == 2
PH == 3
MaxRtPrio == 5
Prios == 1..(MaxRtPrio - 1)

VARIABLE s

InGroup(e) == e \in {"H", "L"}
RqOf(e) == IF InGroup(e) THEN "grp" ELSE "root"

FirstBit(bm) == IF bm = {} THEN MaxRtPrio
                ELSE CHOOSE p \in bm : \A q \in bm : p <= q

LInRt(S) == S.lPi \/ S.lPolicyRT

SePrio(S, e) == CASE e = "G" -> S.hi["grp"]
                  [] e = "H" -> PH
                  [] e = "L" -> PL
                  [] e = "P" -> PP

SeNr(S, e) == IF e = "G" THEN S.nr["grp"] ELSE 1

\* rt_se_boosted(): p->prio != p->normal_prio.  L's prio is PL while boosted,
\* its normal prio PL only under SCHED_FIFO.
SeBoosted(S, e) == CASE e = "G" -> S.nrB["grp"] > 0
                     [] e = "L" -> S.lPi /\ ~S.lPolicyRT
                     [] OTHER   -> FALSE

GroupThrottled(S) == S.thr /\ S.nrB["grp"] = 0

MoveEntity(flags) == ~("SAVE" \in flags /\ "MOVE" \notin flags)

\* __delist_rt_entity()
Delist(S, e) ==
    LET r == RqOf(e)
        q == [p \in Prios |-> SelectSeq(S.queue[r][p], LAMBDA x : x # e)]
        p0 == SePrio(S, e)
    IN [S EXCEPT !.queue[r] = q,
                 !.bitmap[r] = IF p0 \in Prios /\ q[p0] = <<>> THEN @ \ {p0} ELSE @,
                 !.onList[e] = FALSE]

\* list_add()/list_add_tail() + __set_bit(); a second add corrupts the list
AddToList(S, e, head) ==
    LET r == RqOf(e)
        p == SePrio(S, e)
    IN IF S.onList[e] \/ p \notin Prios
       THEN [S EXCEPT !.warned = TRUE]
       ELSE [S EXCEPT !.queue[r][p] = IF head THEN <<e>> \o @ ELSE Append(@, e),
                      !.bitmap[r] = @ \cup {p},
                      !.onList[e] = TRUE]

\* inc_rt_tasks(): rt_nr_running, inc_rt_prio(), inc_rt_group()
IncRtTasks(S, e, r) ==
    LET p == SePrio(S, e)
    IN [S EXCEPT !.nr[r] = @ + SeNr(S, e),
                 !.hi[r] = IF p < @ THEN p ELSE @,
                 !.nrB[r] = IF SeBoosted(S, e) THEN @ + 1 ELSE @]

\* dec_rt_tasks(): rt_nr_running, dec_rt_prio(), dec_rt_group()
DecRtTasks(S, e, r) ==
    LET p == SePrio(S, e)
        n == S.nr[r] - SeNr(S, e)
    IN [S EXCEPT !.nr[r] = n,
                 !.hi[r] = IF n > 0
                           THEN (IF p = @ THEN FirstBit(S.bitmap[r]) ELSE @)
                           ELSE MaxRtPrio - 1,
                 !.nrB[r] = IF SeBoosted(S, e) THEN @ - 1 ELSE @]

\* __enqueue_rt_entity()
EnqueueEnt(S, e, flags) ==
    IF e = "G" /\ (GroupThrottled(S) \/ S.nr["grp"] = 0)
    THEN IF S.onList[e] /\ (Fix # "keep_listed" \/ MoveEntity(flags))
         THEN Delist(S, e) ELSE S
    ELSE LET listIt == MoveEntity(flags) \/ (Fix = "relist" /\ ~S.onList[e])
             S1 == IF listIt THEN AddToList(S, e, "HEAD" \in flags) ELSE S
         IN IncRtTasks([S1 EXCEPT !.onRq[e] = TRUE], e, RqOf(e))

\* __dequeue_rt_entity()
DequeueEnt(S, e, flags) ==
    LET S1 == IF MoveEntity(flags)
              THEN IF S.onList[e] THEN Delist(S, e) ELSE [S EXCEPT !.warned = TRUE]
              ELSE S
    IN DecRtTasks([S1 EXCEPT !.onRq[e] = FALSE], e, RqOf(e))

\* dequeue_rt_stack() + dequeue_top_rt_rq()
DequeueRtStack(S, e, flags) ==
    LET S1 == IF InGroup(e) /\ S.onRq["G"] THEN DequeueEnt(S, "G", flags) ELSE S
        S2 == IF S1.onRq[e] THEN DequeueEnt(S1, e, flags) ELSE S1
    IN [S2 EXCEPT !.queued = FALSE]

\* enqueue_top_rt_rq() (the root rt_rq itself is not throttled here)
EnqueueTop(S) ==
    IF ~S.queued /\ S.nr["root"] > 0 THEN [S EXCEPT !.queued = TRUE] ELSE S

\* enqueue_rt_entity()
EnqueueRtEntity(S, e, flags) ==
    LET S1 == DequeueRtStack(S, e, flags)
        S2 == EnqueueEnt(S1, e, flags)
        S3 == IF InGroup(e) THEN EnqueueEnt(S2, "G", flags) ELSE S2
    IN EnqueueTop(S3)

\* dequeue_rt_entity(): re-enqueue each non-empty group entity on the path
DequeueRtEntity(S, e, flags) ==
    LET S1 == DequeueRtStack(S, e, flags)
        S2 == IF (e = "G" \/ InGroup(e)) /\ S1.nr["grp"] > 0
              THEN EnqueueEnt(S1, "G", flags) ELSE S1
    IN EnqueueTop(S2)

Init ==
    s = [queue   |-> [r \in Rqs |-> [p \in Prios |-> <<>>]],
         bitmap  |-> [r \in Rqs |-> {}],
         onRq    |-> [e \in Ents |-> FALSE],
         onList  |-> [e \in Ents |-> FALSE],
         nr      |-> [r \in Rqs |-> 0],
         nrB     |-> [r \in Rqs |-> 0],
         hi      |-> [r \in Rqs |-> MaxRtPrio - 1],
         queued  |-> FALSE,
         thr     |-> FALSE,
         lPolicyRT |-> FALSE,
         lPi     |-> FALSE,
         warned  |-> FALSE]

\* H wakes up / blocks (enqueue_task_rt(ENQUEUE_WAKEUP), dequeue_task_rt(DEQUEUE_SLEEP))
HogWake == ~s.onRq["H"] /\ s' = EnqueueRtEntity(s, "H", {})
HogSleep == s.onRq["H"] /\ s' = DequeueRtEntity(s, "H", {})

\* update_curr_rt() -> sched_rt_runtime_exceeded(): rt_throttled = 1, and
\* sched_rt_rq_dequeue() if the group now counts as throttled
Throttle ==
    /\ ~s.thr /\ s.nr["grp"] > 0
    /\ s' = LET S1 == [s EXCEPT !.thr = TRUE]
            IN IF GroupThrottled(S1) /\ S1.onRq["G"]
               THEN DequeueRtEntity(S1, "G", {}) ELSE S1

\* do_sched_rt_period_timer(): rt_throttled = 0, sched_rt_rq_enqueue()
Unthrottle ==
    /\ s.thr
    /\ s' = LET S1 == [s EXCEPT !.thr = FALSE]
            IN IF S1.nr["grp"] > 0 /\ ~S1.onRq["G"]
               THEN EnqueueRtEntity(S1, "G", {}) ELSE S1

\* rt_mutex_setprio(L, waiter at priority PL).  A SCHED_FIFO L already has
\* priority PL: the kernel records the waiter and returns without a requeue.
Boost ==
    /\ ~s.lPi
    /\ s' = IF s.lPolicyRT
            THEN [s EXCEPT !.lPi = TRUE]
            ELSE EnqueueRtEntity([s EXCEPT !.lPi = TRUE], "L", {"SAVE", "MOVE"})

\* rt_mutex_setprio(L, NULL).  For a SCHED_FIFO L the priority stays PL, so
\* again no requeue.
Unboost ==
    /\ s.lPi
    /\ s' = IF s.lPolicyRT
            THEN [s EXCEPT !.lPi = FALSE]
            ELSE [DequeueRtEntity(s, "L", {"SAVE", "MOVE"}) EXCEPT !.lPi = FALSE]

\* set_user_nice(), do_set_cpus_allowed(), migrate_disable_switch():
\* a DEQUEUE_SAVE / ENQUEUE_RESTORE pair that changes nothing the RT class sees
SaveRestore(t) ==
    /\ IF t = "L" THEN LInRt(s) ELSE s.onRq[t]
    /\ s' = EnqueueRtEntity(DequeueRtEntity(s, t, {"SAVE"}), t, {"SAVE"})

\* __sched_setscheduler(L, SCHED_FIFO at PL)
ToFifo ==
    /\ ~s.lPolicyRT
    /\ s' = IF s.lPi
            THEN LET S1 == DequeueRtEntity(s, "L", {"SAVE"})
                 IN EnqueueRtEntity([S1 EXCEPT !.lPolicyRT = TRUE], "L", {"SAVE"})
            ELSE EnqueueRtEntity([s EXCEPT !.lPolicyRT = TRUE], "L", {"SAVE", "MOVE"})

\* __sched_setscheduler(L, SCHED_OTHER)
ToOther ==
    /\ s.lPolicyRT
    /\ s' = IF s.lPi
            THEN LET S1 == DequeueRtEntity(s, "L", {"SAVE"})
                 IN EnqueueRtEntity([S1 EXCEPT !.lPolicyRT = FALSE], "L", {"SAVE"})
            ELSE [DequeueRtEntity(s, "L", {"SAVE", "MOVE"}) EXCEPT !.lPolicyRT = FALSE]

PWake == ~s.onRq["P"] /\ s' = EnqueueRtEntity(s, "P", {})
PSleep == s.onRq["P"] /\ s' = DequeueRtEntity(s, "P", {})

Next ==
    \/ HogWake \/ HogSleep
    \/ Throttle \/ Unthrottle
    \/ Boost \/ Unboost
    \/ EnableSaveRestore /\ \E t \in {"H", "L"} : SaveRestore(t)
    \/ EnableSetsched /\ (ToFifo \/ ToOther)
    \/ WithPreempter /\ (PWake \/ PSleep)

Spec == Init /\ [][Next]_s

----------------------------------------------------------------------------------

\* pick_task_rt() -> pick_next_rt_entity() on the root and then on G:
\* neither the BUG_ON(idx >= MAX_RT_PRIO) nor the WARN_ON_ONCE(list_empty()) fires.
NoPickBug ==
    s.queued =>
        LET i == FirstBit(s.bitmap["root"])
        IN /\ i < MaxRtPrio
           /\ s.queue["root"][i] # <<>>
           /\ Head(s.queue["root"][i]) = "G" =>
                LET j == FirstBit(s.bitmap["grp"])
                IN j < MaxRtPrio /\ s.queue["grp"][j] # <<>>

\* Outside an rq->lock section an entity is on a run list iff it is queued.
ListedIffQueued == \A e \in Ents : s.onRq[e] = s.onList[e]

\* A throttled group is not on the root's run list.
ThrottledGroupNotListed == GroupThrottled(s) => ~s.onList["G"]

BitmapMatchesQueues ==
    \A r \in Rqs, p \in Prios : (p \in s.bitmap[r]) = (s.queue[r][p] # <<>>)

CountsMatch ==
    /\ s.nr["grp"] = Cardinality({t \in {"H", "L"} : s.onRq[t]})
    /\ s.nr["root"] = (IF s.onRq["G"] THEN s.nr["grp"] ELSE 0)
                      + (IF s.onRq["P"] THEN 1 ELSE 0)
    /\ s.nrB["grp"] = IF s.onRq["L"] /\ SeBoosted(s, "L") THEN 1 ELSE 0
    /\ s.queued = (s.nr["root"] > 0)
    /\ s.onRq["L"] = LInRt(s)

\* No WARN_ON_ONCE(on_list) / WARN_ON_ONCE(!on_list) in the list helpers.
NoListWarning == ~s.warned
=============================================================================
