---------------------------- MODULE counterexample ----------------------------

EXTENDS RtSpinTrylockDeadlock

(* Constant initialization state *)
ConstInit ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "arena_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0

(* Initial state [_transition(0)] *)
State0 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "arena_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "idle">>,
        <<"T2", "idle">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State1 [_transition(54)] *)
State1 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "arena_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_check_guard">>,
        <<"T2", "idle">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "T1">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State2 [_transition(56)] *)
State2 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "arena_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "idle">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "T1">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State3 [_transition(8)] *)
State3 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "arena_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "idle">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "T1">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* The following formula holds true in the last state and violates the invariant *)
InvariantViolation == pc["T1"] = "t1_in_alloc"

================================================================================
(* Created by Apalache on Sun Dec 06 23:45:18 UTC 2026 *)
(* https://github.com/apalache-mc/apalache *)
