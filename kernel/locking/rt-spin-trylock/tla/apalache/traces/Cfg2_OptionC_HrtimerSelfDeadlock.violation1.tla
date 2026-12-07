---------------------------- MODULE counterexample ----------------------------

EXTENDS RtSpinTrylockDeadlock

(* Constant initialization state *)
ConstInit ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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

(* State1 [_transition(26)] *)
State1 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
        <<"T2", "t2_hold_rt">>,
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
    /\ rtOwner = "T2"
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

(* State2 [_transition(54)] *)
State2 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
        <<"T2", "t2_hold_rt">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "T2"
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

(* State3 [_transition(35)] *)
State3 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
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

(* State4 [_transition(26)] *)
State4 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
        <<"T2", "t2_hold_rt">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "T2"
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

(* State5 [_transition(35)] *)
State5 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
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

(* State6 [_transition(56)] *)
State6 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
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

(* State7 [_transition(8)] *)
State7 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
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

(* State8 [_transition(74)] *)
State8 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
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
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_try_first">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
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

(* State9 [_transition(76)] *)
State9 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_enqueue">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T2">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State10 [_transition(28)] *)
State10 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_acquire_owner_pi">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T1"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State11 [_transition(78)] *)
State11 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_boost_rel_owner_pi">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "T2">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T1"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State12 [_transition(80)] *)
State12 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_boost_rel_rq">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "T2">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "T2">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T1"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State13 [_transition(29)] *)
State13 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_boost_done">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "T2">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T1"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State14 [_transition(30)] *)
State14 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_rel_wait">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State15 [_transition(31)] *)
State15 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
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
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State16 [_transition(62)] *)
State16 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_unlock_check">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State17 [_transition(64)] *)
State17 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_unlock_mark_rel_pi">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "T1">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State18 [_transition(66)] *)
State18 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_unlock_deboost_rel_rq">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "T1">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "T1">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State19 [_transition(17)] *)
State19 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_unlock_deboosted">>,
        <<"T2", "t2_blocked">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "T1">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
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

(* State20 [_transition(18)] *)
State20 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_unlock_drop_wait">>,
        <<"T2", "t2_blocked">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T1">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State21 [_transition(19)] *)
State21 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_wake_pi">>,
        <<"T2", "t2_blocked">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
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
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State22 [_transition(68)] *)
State22 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_wake_rq">>,
        <<"T2", "t2_blocked">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T1">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State23 [_transition(70)] *)
State23 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_wake_post_rq">>,
        <<"T2", "t2_blocked">>,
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
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T1">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T1">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {"T2"}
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
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State24 [_transition(82)] *)
State24 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_wake_post_rq">>,
        <<"T2", "t2_woken_try">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T1">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T1">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {"T2"}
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
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State25 [_transition(73)] *)
State25 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = FALSE
    /\ T1BasePrio = 120
    /\ T1Class = "NORMAL"
    /\ T1Deadline = 0
    /\ T2BasePrio = 120
    /\ T2Class = "NORMAL"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 120>>, <<"T2", 120>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_wake_post_rq">>,
        <<"T2", "t2_woken_try">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T1">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T1">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "NONE"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "hrtimer_lock">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* The following formula holds true in the last state and violates the invariant *)
InvariantViolation ==
  Skolem((\E t_10 \in { "T0", "T1", "T2", "T3" }:
    ~(waitRaw[t_10] = "NONE") /\ rawOwner[waitRaw[t_10]] = t_10))

================================================================================
(* Created by Apalache on Mon Dec 07 00:20:07 UTC 2026 *)
(* https://github.com/apalache-mc/apalache *)
