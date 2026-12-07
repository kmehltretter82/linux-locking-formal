---------------------------- MODULE counterexample ----------------------------

EXTENDS RtSpinTrylockDeadlock

(* Constant initialization state *)
ConstInit ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0

(* Initial state [_transition(0)] *)
State0 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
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

(* State1 [_transition(0)] *)
State1 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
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
    /\ rtOwner = "T0"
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

(* State2 [_transition(74)] *)
State2 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_try_first">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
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
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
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

(* State3 [_transition(76)] *)
State3 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_enqueue">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T2">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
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

(* State4 [_transition(41)] *)
State4 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_enqueue">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T2">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State5 [_transition(41)] *)
State5 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_enqueue">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T2">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State6 [_transition(28)] *)
State6 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_acquire_owner_pi">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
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
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T0"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State7 [_transition(41)] *)
State7 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_acquire_owner_pi">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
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
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T0"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State8 [_transition(78)] *)
State8 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_boost_rel_owner_pi">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T2">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T0"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State9 [_transition(80)] *)
State9 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_boost_rel_rq">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T2">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "T2">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T0"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State10 [_transition(29)] *)
State10 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_boost_done">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T2">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T0"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State11 [_transition(41)] *)
State11 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_boost_done">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T2">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "T0"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State12 [_transition(30)] *)
State12 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_rel_wait">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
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
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State13 [_transition(41)] *)
State13 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_slow_rel_wait">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", TRUE>>,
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
        <<"wait_lock", "T2">> })
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State14 [_transition(31)] *)
State14 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_hold_rt">>,
        <<"T1", "idle">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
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
    /\ rtOwner = "T0"
    /\ rtWaiters = {"T2"}
    /\ t2BoostOwner = "NONE"
    /\ taskState
      = SetAsFun({ <<"T0", "RUNNING">>,
        <<"T1", "RUNNING">>,
        <<"T2", "RTLOCK_WAIT">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "wait_lock">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State15 [_transition(40)] *)
State15 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_check">>,
        <<"T1", "idle">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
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
        <<"wait_lock", "T0">> })
    /\ rtOwner = "T0"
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

(* State16 [_transition(42)] *)
State16 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_mark_rel_pi">>,
        <<"T1", "idle">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T0">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T0">> })
    /\ rtOwner = "T0"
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

(* State17 [_transition(44)] *)
State17 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 50>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_deboost_rel_rq">>,
        <<"T1", "idle">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T0">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "T0">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T0">> })
    /\ rtOwner = "T0"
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

(* State18 [_transition(3)] *)
State18 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_deboosted">>,
        <<"T1", "idle">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "T0">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T0">> })
    /\ rtOwner = "T0"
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

(* State19 [_transition(4)] *)
State19 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", FALSE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_drop_wait">>,
        <<"T1", "idle">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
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
        <<"wait_lock", "T0">> })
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State20 [_transition(54)] *)
State20 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_drop_wait">>,
        <<"T1", "t1_check_guard">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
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
        <<"wait_lock", "T0">> })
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State21 [_transition(56)] *)
State21 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_unlock_drop_wait">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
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
        <<"wait_lock", "T0">> })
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State22 [_transition(5)] *)
State22 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_wake_pi">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State23 [_transition(46)] *)
State23 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_wake_rq">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T0">>,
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State24 [_transition(48)] *)
State24 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_wake_rel_rq">>,
        <<"T1", "t1_trylock">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T0">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T0">>,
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State25 [_transition(58)] *)
State25 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_wake_rel_rq">>,
        <<"T1", "t1_trylock_slow_check">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T0">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T0">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T1">> })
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
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State26 [_transition(6)] *)
State26 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_wake_rel_pi">>,
        <<"T1", "t1_trylock_slow_check">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T0">>,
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
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State27 [_transition(83)] *)
State27 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_wake_rel_pi">>,
        <<"T1", "t1_trylock_slow_check">>,
        <<"T2", "t2_blocked">>,
        <<"T3", "idle">> })
    /\ piTop
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ preemptDisabled
      = SetAsFun({ <<"T0", TRUE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ rawOwner
      = SetAsFun({ <<"arena_lock", "NONE">>,
        <<"hrtimer_lock", "T1">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "T0">>,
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
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "T2">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State28 [_transition(7)] *)
State28 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_trylock_slow_check">>,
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
        <<"wait_lock", "T1">> })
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State29 [_transition(83)] *)
State29 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_trylock_slow_check">>,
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
        <<"wait_lock", "T1">> })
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State30 [_transition(60)] *)
State30 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_trylock_slow_steal_rel_pi">>,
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
        <<"T2", TRUE>>,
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State31 [_transition(12)] *)
State31 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_trylock_slow_steal_drop_wait">>,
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
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State32 [_transition(13)] *)
State32 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_in_alloc">>,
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
        <<"wait_lock", "NONE">> })
    /\ rtOwner = "T1"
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State33 [_transition(62)] *)
State33 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_unlock_check">>,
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
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State34 [_transition(83)] *)
State34 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_unlock_check">>,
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
        <<"wait_lock", "T1">> })
    /\ rtOwner = "T1"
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State35 [_transition(64)] *)
State35 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_unlock_mark_rel_pi">>,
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
        <<"T2", TRUE>>,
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
        <<"T2", "RUNNING">>,
        <<"T3", "RUNNING">> })
    /\ waitRaw
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State36 [_transition(18)] *)
State36 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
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
        <<"wait_lock", "T1">> })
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State37 [_transition(83)] *)
State37 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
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
        <<"wait_lock", "T1">> })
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State38 [_transition(83)] *)
State38 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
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
        <<"wait_lock", "T1">> })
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State39 [_transition(19)] *)
State39 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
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
        <<"T2", "wait_lock">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "T2"

(* State40 [_transition(82)] *)
State40 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_pi">>,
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
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "NONE">>,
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

(* State41 [_transition(84)] *)
State41 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_pi">>,
        <<"T2", "t2_woken_rel_pi">>,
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

(* State42 [_transition(32)] *)
State42 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_pi">>,
        <<"T2", "t2_woken_fixup_drop_wait">>,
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
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State43 [_transition(68)] *)
State43 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = TRUE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", TRUE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_rq">>,
        <<"T2", "t2_woken_fixup_drop_wait">>,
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
        <<"rq2", "NONE">>,
        <<"rq3", "NONE">>,
        <<"wait_lock", "T2">> })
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
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State44 [_transition(33)] *)
State44 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_rq">>,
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
        <<"pi_T2", "T1">>,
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
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State45 [_transition(70)] *)
State45 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_post_rq">>,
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
        <<"pi_T2", "T1">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T1">>,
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
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State46 [_transition(73)] *)
State46 ==
  EnableHrtimerWake = TRUE
    /\ EnableSlowTrylock = TRUE
    /\ EnableT3 = FALSE
    /\ GuardMode = "option_c_pi_rq"
    /\ OuterHoldsRq = FALSE
    /\ OuterLock = "hrtimer_lock"
    /\ RequireContendedT1 = TRUE
    /\ T1BasePrio = 40
    /\ T1Class = "FIFO"
    /\ T1Deadline = 0
    /\ T2BasePrio = 50
    /\ T2Class = "FIFO"
    /\ T2Deadline = 0
    /\ effPrio
      = SetAsFun({ <<"T0", 120>>, <<"T1", 40>>, <<"T2", 50>>, <<"T3", 120>> })
    /\ hasWaitersBit = FALSE
    /\ irqDisabled
      = SetAsFun({ <<"T0", FALSE>>,
        <<"T1", TRUE>>,
        <<"T2", FALSE>>,
        <<"T3", FALSE>> })
    /\ pc
      = SetAsFun({ <<"T0", "t0_done">>,
        <<"T1", "t1_wake_post_rq">>,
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
        <<"pi_T2", "T1">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "NONE">>,
        <<"rq2", "T1">>,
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
        <<"T1", "hrtimer_lock">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "T2">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* The following formula holds true in the last state and violates the invariant *)
InvariantViolation ==
  Skolem((\E t_10 \in { "T0", "T1", "T2", "T3" }:
    ~(waitRaw[t_10] = "NONE") /\ rawOwner[waitRaw[t_10]] = t_10))

================================================================================
(* Created by Apalache on Mon Dec 07 00:22:39 UTC 2026 *)
(* https://github.com/apalache-mc/apalache *)
