---------------------------- MODULE counterexample ----------------------------

EXTENDS RtSpinTrylockDeadlock

(* Constant initialization state *)
ConstInit ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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

(* State1 [_transition(88)] *)
State1 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "idle">>,
        <<"T2", "idle">>,
        <<"T3", "t3_rq">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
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

(* State2 [_transition(54)] *)
State2 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_check_guard">>,
        <<"T2", "idle">>,
        <<"T3", "t3_rq">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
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

(* State3 [_transition(90)] *)
State3 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_check_guard">>,
        <<"T2", "idle">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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

(* State4 [_transition(56)] *)
State4 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "idle">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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

(* State5 [_transition(93)] *)
State5 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "idle">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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
        <<"T3", "hrtimer_lock">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State6 [_transition(8)] *)
State6 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "idle">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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
        <<"T3", "hrtimer_lock">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State7 [_transition(74)] *)
State7 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_try_first">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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
        <<"T3", "hrtimer_lock">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State8 [_transition(77)] *)
State8 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_try_first">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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
        <<"T2", "pi_T2">>,
        <<"T3", "hrtimer_lock">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State9 [_transition(63)] *)
State9 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = TRUE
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
        <<"T3", TRUE>> })
    /\ pc
      = SetAsFun({ <<"T0", "idle">>,
        <<"T1", "t1_in_alloc">>,
        <<"T2", "t2_slow_try_first">>,
        <<"T3", "t3_hrtimer">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", TRUE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T3">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T3">>,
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
        <<"T1", "wait_lock">>,
        <<"T2", "pi_T2">>,
        <<"T3", "hrtimer_lock">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* The following formula holds true in the last state and violates the invariant *)
InvariantViolation ==
  Skolem((\E a_4 \in { "T0", "T1", "T2", "T3" }:
    Skolem((\E b_4 \in { "T0", "T1", "T2", "T3" }:
      Skolem((\E c_2 \in { "T0", "T1", "T2", "T3" }:
        ((~(waitRaw[a_4] = "NONE") /\ rawOwner[waitRaw[a_4]] = b_4)
            /\ (~(waitRaw[b_4] = "NONE") /\ rawOwner[waitRaw[b_4]] = c_2))
          /\ (~(waitRaw[c_2] = "NONE") /\ rawOwner[waitRaw[c_2]] = a_4)))))))

================================================================================
(* Created by Apalache on Mon Dec 07 00:17:04 UTC 2026 *)
(* https://github.com/apalache-mc/apalache *)
