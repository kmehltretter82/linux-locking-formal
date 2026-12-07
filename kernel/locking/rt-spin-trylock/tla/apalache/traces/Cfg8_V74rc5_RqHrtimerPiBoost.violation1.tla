---------------------------- MODULE counterexample ----------------------------

EXTENDS RtSpinTrylockDeadlock

(* Constant initialization state *)
ConstInit ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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

(* State1 [_transition(50)] *)
State1 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"T1", "t1_enter_outer">>,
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
        <<"hrtimer_lock", "NONE">>,
        <<"pi_T0", "NONE">>,
        <<"pi_T1", "NONE">>,
        <<"pi_T2", "NONE">>,
        <<"pi_T3", "NONE">>,
        <<"rq0", "NONE">>,
        <<"rq1", "T1">>,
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

(* State2 [_transition(52)] *)
State2 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State3 [_transition(56)] *)
State3 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State4 [_transition(8)] *)
State4 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State5 [_transition(74)] *)
State5 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State6 [_transition(76)] *)
State6 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State7 [_transition(28)] *)
State7 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State8 [_transition(78)] *)
State8 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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

(* State9 [_transition(63)] *)
State9 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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
        <<"T1", "wait_lock">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* State10 [_transition(81)] *)
State10 ==
  EnableHrtimerWake = FALSE
    /\ EnableSlowTrylock = FALSE
    /\ EnableT3 = FALSE
    /\ GuardMode = "v74rc5_hardirq_nmi"
    /\ OuterHoldsRq = TRUE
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
        <<"rq1", "T1">>,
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
        <<"T1", "wait_lock">>,
        <<"T2", "rq1">>,
        <<"T3", "NONE">> })
    /\ wakeTarget
      = SetAsFun({ <<"T0", "NONE">>,
        <<"T1", "NONE">>,
        <<"T2", "NONE">>,
        <<"T3", "NONE">> })
    /\ wokenWaiter = "NONE"

(* The following formula holds true in the last state and violates the invariant *)
InvariantViolation ==
  Skolem((\E a_2 \in { "T0", "T1", "T2", "T3" }:
    Skolem((\E b_2 \in { "T0", "T1", "T2", "T3" }:
      (~(waitRaw[a_2] = "NONE") /\ rawOwner[waitRaw[a_2]] = b_2)
        /\ (~(waitRaw[b_2] = "NONE") /\ rawOwner[waitRaw[b_2]] = a_2)))))

================================================================================
(* Created by Apalache on Mon Dec 07 00:10:36 UTC 2026 *)
(* https://github.com/apalache-mc/apalache *)
