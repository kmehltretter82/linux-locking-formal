------------------------- MODULE RtSpinTrylockIndInv -------------------------
(*
 * Apalache inductive invariant for RtSpinTrylockDeadlock.tla (P4.2).
 *
 * Extends RtSpinTrylockDeadlock without modifying its transition relation or
 * safety invariants.  Used with Apalache 0.63 to prove unbounded Safety
 * (Init => IndInv, IndInv /\ Next => IndInv', IndInv => Safety) for the
 * passing configurations (Cfg4, Cfg5, Cfg6, Cfg9) alongside bounded checking.
 *)
EXTENDS RtSpinTrylockDeadlock

T0_PCs == {
    "idle", "t0_hold_rt", "t0_unlock_check", "t0_unlock_mark_rel_pi",
    "t0_unlock_deboost_rel_rq", "t0_unlock_deboosted", "t0_unlock_drop_wait",
    "t0_wake_pi", "t0_wake_rq", "t0_wake_rel_rq", "t0_wake_rel_pi", "t0_done"
}

T1_PCs == {
    "idle", "t1_enter_outer", "t1_check_guard", "t1_trylock",
    "t1_trylock_slow_check", "t1_trylock_slow_steal_rel_pi",
    "t1_trylock_slow_steal_drop_wait", "t1_in_alloc", "t1_unlock_check",
    "t1_unlock_mark_rel_pi", "t1_unlock_deboost_rel_rq", "t1_unlock_deboosted",
    "t1_unlock_drop_wait", "t1_wake_pi", "t1_wake_rq", "t1_wake_post_rq",
    "t1_wake_rel_hrtimer", "t1_wake_rel_rq", "t1_wake_rel_pi",
    "t1_release_outer", "t1_release_rq"
}

T2_PCs == {
    "idle", "t2_hold_rt", "t2_slow_try_first", "t2_slow_enqueue",
    "t2_slow_acquire_owner_pi", "t2_slow_boost_rel_owner_pi",
    "t2_slow_boost_rel_rq", "t2_slow_boost_done", "t2_slow_rel_wait",
    "t2_blocked", "t2_woken_try", "t2_woken_rel_pi",
    "t2_woken_fixup_drop_wait", "t2_unlock_safe"
}

T3_PCs == {
    "idle", "t3_rq", "t3_hrtimer", "t3_rel_hrtimer", "t3_rel_rq", "t3_rel_pi"
}

AllPCs == T0_PCs \cup T1_PCs \cup T2_PCs \cup T3_PCs

PrioDomain == {BasePrio("T0"), BasePrio("T1"), BasePrio("T2"), BasePrio("T3")}

TypeOK ==
    /\ rawOwner        \in [RawLocks -> Threads \cup {NONE}]
    /\ waitRaw         \in [Threads -> RawLocks \cup {NONE}]
    /\ rtOwner         \in {"T0", "T1", "T2", NONE}
    /\ hasWaitersBit   \in BOOLEAN
    /\ rtWaiters       \in SUBSET {"T2"}
    /\ wokenWaiter     \in {"T2", NONE}
    /\ wakeTarget      \in [Threads -> {"T2", NONE}]
    /\ effPrio         \in [Threads -> PrioDomain]
    /\ taskState       \in [Threads -> {"RUNNING", "RTLOCK_WAIT"}]
    /\ irqDisabled     \in [Threads -> BOOLEAN]
    /\ preemptDisabled \in [Threads -> BOOLEAN]
    /\ t2BoostOwner    \in {"T0", "T1", NONE}
    /\ piTop           \in [Threads -> {"T2", NONE}]
    /\ pc              \in [Threads -> AllPCs]

\* Per-thread PC domains and configuration-gated unreachable PCs
PcDomains ==
    /\ pc["T0"] \in T0_PCs
    /\ pc["T1"] \in T1_PCs
    /\ pc["T2"] \in T2_PCs
    /\ pc["T3"] \in T3_PCs
    /\ (~EnableT3) => (pc["T3"] = "idle")
    /\ (~OuterHoldsRq) => (pc["T1"] \notin {"t1_enter_outer", "t1_release_rq"})
    /\ (~EnableHrtimerWake) => (pc["T1"] # "t1_wake_rel_hrtimer")
    /\ (~EnableSlowTrylock) =>
         (pc["T1"] \notin {"t1_trylock_slow_check",
                           "t1_trylock_slow_steal_rel_pi",
                           "t1_trylock_slow_steal_drop_wait"})
    /\ (~GuardAllows) =>
         (pc["T1"] \in {"idle", "t1_enter_outer", "t1_check_guard",
                        "t1_release_outer", "t1_release_rq"})
    \* In Cfg6 (RequireContendedT1 and equal-prio FIFO T1/T2), T1 never steals
    \* and never enters t1_in_alloc or its unlock/wake paths.
    /\ (RequireContendedT1 /\ ~CanSteal("T1", "T2")) =>
         (pc["T1"] \in {"idle", "t1_enter_outer", "t1_check_guard", "t1_trylock",
                        "t1_trylock_slow_check", "t1_release_outer", "t1_release_rq"})

\* Exact raw-lock ownership predicate per thread
HoldsT0(L) ==
    \/ (L = "wait_lock" /\ pc["T0"] \in {"t0_unlock_check", "t0_unlock_mark_rel_pi",
                                         "t0_unlock_deboost_rel_rq", "t0_unlock_deboosted",
                                         "t0_unlock_drop_wait"})
    \/ (L = "pi_T0"     /\ pc["T0"] \in {"t0_unlock_mark_rel_pi", "t0_unlock_deboost_rel_rq",
                                         "t0_unlock_deboosted"})
    \/ (L = "rq0"       /\ pc["T0"] = "t0_unlock_deboost_rel_rq")
    \/ (L = "pi_T2"     /\ pc["T0"] \in {"t0_wake_rq", "t0_wake_rel_rq", "t0_wake_rel_pi"})
    \/ (L = "rq2"       /\ pc["T0"] = "t0_wake_rel_rq")

HoldsT1(L) ==
    \/ (OuterHoldsRq /\ L = "rq1" /\ pc["T1"] # "idle")
    \/ (L = OuterLock /\ pc["T1"] \notin {"idle", "t1_enter_outer", "t1_release_rq"})
    \/ (L = "wait_lock" /\ pc["T1"] \in {"t1_trylock_slow_check", "t1_trylock_slow_steal_rel_pi",
                                         "t1_trylock_slow_steal_drop_wait", "t1_unlock_check",
                                         "t1_unlock_mark_rel_pi", "t1_unlock_deboost_rel_rq",
                                         "t1_unlock_deboosted", "t1_unlock_drop_wait"})
    \/ (L = "pi_T1"     /\ pc["T1"] \in {"t1_trylock_slow_steal_rel_pi", "t1_unlock_mark_rel_pi",
                                         "t1_unlock_deboost_rel_rq", "t1_unlock_deboosted"})
    \/ (L = "rq1"       /\ pc["T1"] = "t1_unlock_deboost_rel_rq")
    \/ (L = "pi_T2"     /\ pc["T1"] \in {"t1_wake_rq", "t1_wake_post_rq", "t1_wake_rel_hrtimer",
                                         "t1_wake_rel_rq", "t1_wake_rel_pi"})
    \/ (L = "rq2"       /\ pc["T1"] \in {"t1_wake_post_rq", "t1_wake_rel_hrtimer", "t1_wake_rel_rq"})
    \/ (L = "hrtimer_lock" /\ pc["T1"] = "t1_wake_rel_hrtimer")

HoldsT2(L) ==
    \/ (L = "wait_lock" /\ pc["T2"] \in {"t2_slow_try_first", "t2_slow_enqueue",
                                         "t2_slow_acquire_owner_pi", "t2_slow_boost_rel_owner_pi",
                                         "t2_slow_boost_rel_rq", "t2_slow_boost_done",
                                         "t2_slow_rel_wait", "t2_woken_try", "t2_woken_rel_pi",
                                         "t2_woken_fixup_drop_wait", "t2_unlock_safe"})
    \/ (L = "pi_T2"     /\ pc["T2"] \in {"t2_slow_enqueue", "t2_woken_rel_pi"})
    \/ (t2BoostOwner # NONE /\ L = PiLockOf(t2BoostOwner) /\
        pc["T2"] \in {"t2_slow_boost_rel_owner_pi", "t2_slow_boost_rel_rq", "t2_slow_boost_done"})
    \/ (t2BoostOwner # NONE /\ L = RqOf(t2BoostOwner) /\ pc["T2"] = "t2_slow_boost_rel_rq")

HoldsT3(L) ==
    \/ (L = "pi_T2"        /\ pc["T3"] \in {"t3_rq", "t3_hrtimer", "t3_rel_hrtimer",
                                            "t3_rel_rq", "t3_rel_pi"})
    \/ (L = "rq2"          /\ pc["T3"] \in {"t3_hrtimer", "t3_rel_hrtimer", "t3_rel_rq"})
    \/ (L = "hrtimer_lock" /\ pc["T3"] = "t3_rel_hrtimer")

Holds(t, L) ==
    CASE t = "T0" -> HoldsT0(L)
      [] t = "T1" -> HoldsT1(L)
      [] t = "T2" -> HoldsT2(L)
      [] t = "T3" -> HoldsT3(L)

RawOwnershipInv ==
    \A L \in RawLocks :
        /\ \A t \in Threads : (rawOwner[L] = t) <=> Holds(t, L)
        /\ (rawOwner[L] = NONE) <=> (\A t \in Threads : ~Holds(t, L))

\* Strict global raw-lock rank order that holds on all passing configs:
\*   Cfg4/Cfg9: T1 never enters rt_mutex (~GuardAllows), so T1 only takes rq1 -> hrtimer_lock.
\*   Cfg5:      OuterLock = arena_lock (rank 1) is a leaf never taken below wait_lock.
\*   Cfg6:      EnableT3 = FALSE and T1 never steals, so hrtimer_lock is never taken below wait_lock
\*              (rank 1, strictly below wait_lock).
HrtimerIsLeaf == (~EnableT3) /\ RequireContendedT1 /\ (~CanSteal("T1", "T2"))

LockRank(L) ==
    CASE L = "arena_lock"   -> 1
      [] L = "hrtimer_lock" -> IF HrtimerIsLeaf THEN 1 ELSE 9
      [] L = "wait_lock"    -> 2
      [] L = "pi_T0"        -> 3
      [] L = "rq0"          -> 4
      [] L = "pi_T1"        -> 5
      [] L = "rq1"          -> 6
      [] L = "pi_T2"        -> 7
      [] L = "rq2"          -> 8
      [] L = "pi_T3"        -> 10
      [] OTHER              -> 11

\* Every held raw lock of a waiting thread strictly precedes the lock it waits on.
\* By transitivity of <, no cycle of any length (1, 2, 3, or 4) can exist.
WaitInv ==
    \A t \in Threads :
        (waitRaw[t] # NONE) =>
            (\A H \in RawLocks : (rawOwner[H] = t) => (LockRank(H) < LockRank(waitRaw[t])))

\* Exact rt_mutex, waiter, wakeup, boost, and priority invariants
RtMutexInv ==
    /\ (rtOwner = "T0") <=> (pc["T0"] \in {"t0_hold_rt", "t0_unlock_check",
                                           "t0_unlock_mark_rel_pi", "t0_unlock_deboost_rel_rq",
                                           "t0_unlock_deboosted"})
    /\ (rtOwner = "T1") <=> (pc["T1"] \in {"t1_trylock_slow_steal_drop_wait", "t1_in_alloc",
                                           "t1_unlock_check", "t1_unlock_mark_rel_pi",
                                           "t1_unlock_deboost_rel_rq", "t1_unlock_deboosted"})
    /\ (rtOwner = "T2") <=> (pc["T2"] \in {"t2_woken_fixup_drop_wait", "t2_hold_rt",
                                           "t2_unlock_safe"})
    /\ ("T2" \in rtWaiters) <=> (pc["T2"] \in {"t2_slow_acquire_owner_pi",
                                               "t2_slow_boost_rel_owner_pi",
                                               "t2_slow_boost_rel_rq", "t2_slow_boost_done",
                                               "t2_slow_rel_wait", "t2_blocked",
                                               "t2_woken_try", "t2_woken_rel_pi"})
    /\ (rtWaiters # {}) => hasWaitersBit
    /\ (rawOwner["wait_lock"] = NONE) => (hasWaitersBit <=> (rtWaiters # {}))
    /\ (pc["T0"] \in {"t0_unlock_mark_rel_pi", "t0_unlock_deboost_rel_rq",
                      "t0_unlock_deboosted", "t0_unlock_drop_wait"}) => (rtWaiters # {})
    /\ (pc["T1"] \in {"t1_trylock_slow_check", "t1_trylock_slow_steal_rel_pi",
                      "t1_trylock_slow_steal_drop_wait", "t1_unlock_mark_rel_pi",
                      "t1_unlock_deboost_rel_rq", "t1_unlock_deboosted",
                      "t1_unlock_drop_wait"}) => (rtWaiters # {})
    /\ (pc["T1"] = "t1_trylock_slow_steal_rel_pi") => (rtOwner = NONE /\ hasWaitersBit)
    /\ (pc["T2"] = "t2_woken_rel_pi") => (rtOwner = NONE /\ hasWaitersBit)
    /\ (pc["T2"] \in {"t2_slow_enqueue", "t2_slow_acquire_owner_pi",
                      "t2_slow_boost_rel_owner_pi", "t2_slow_boost_rel_rq",
                      "t2_slow_boost_done", "t2_slow_rel_wait"}) =>
         (rtOwner \in {"T0", "T1"} /\ hasWaitersBit)
    /\ (pc["T2"] \in {"t2_slow_acquire_owner_pi", "t2_slow_boost_rel_owner_pi",
                      "t2_slow_boost_rel_rq", "t2_slow_boost_done"}) =>
         (t2BoostOwner \in {"T0", "T1"} /\ t2BoostOwner = rtOwner)
    /\ (pc["T2"] \notin {"t2_slow_acquire_owner_pi", "t2_slow_boost_rel_owner_pi",
                         "t2_slow_boost_rel_rq", "t2_slow_boost_done"}) =>
         (t2BoostOwner = NONE)
    /\ (rtWaiters # {} /\ rtOwner = NONE) => (wokenWaiter = "T2")
    /\ (wakeTarget["T0"] = "T2") <=> (pc["T0"] \in {"t0_unlock_drop_wait", "t0_wake_pi",
                                                    "t0_wake_rq", "t0_wake_rel_rq",
                                                    "t0_wake_rel_pi"})
    /\ (wakeTarget["T1"] = "T2") <=> (pc["T1"] \in {"t1_unlock_drop_wait", "t1_wake_pi",
                                                    "t1_wake_rq", "t1_wake_post_rq",
                                                    "t1_wake_rel_hrtimer", "t1_wake_rel_rq",
                                                    "t1_wake_rel_pi"})
    /\ wakeTarget["T2"] = NONE
    /\ wakeTarget["T3"] = NONE
    /\ taskState["T0"] = "RUNNING"
    /\ taskState["T1"] = "RUNNING"
    /\ taskState["T3"] = "RUNNING"
    /\ TaskStateConsistency
    /\ (pc["T2"] = "t2_slow_try_first" /\ taskState["T2"] = "RTLOCK_WAIT") =>
         (rtOwner \in {"T0", "T1"} /\ hasWaitersBit)
    /\ effPrio["T2"] = BasePrio("T2")
    /\ effPrio["T3"] = BasePrio("T3")
    /\ effPrio["T0"] \in {BasePrio("T0"), Min(BasePrio("T0"), BasePrio("T2"))}
    /\ effPrio["T1"] \in {BasePrio("T1"), Min(BasePrio("T1"), BasePrio("T2"))}

IndInv ==
    /\ TypeOK
    /\ PcDomains
    /\ RawOwnershipInv
    /\ WaitInv
    /\ RtMutexInv

================================================================================
