# RT-Mutex Transitive PI & Scheduler Wakeup (`kernel/locking/rtmutex.c`, `kernel/sched/rt.c`) — P6.6b

Two focused TLA+ models capturing priority-inheritance chain propagation and `PREEMPT_RT` / `CONFIG_RT_GROUP_SCHED` wakeup/enqueue invariants on Linux `v7.4-rc5` (`fe6ff8d5d67`):

1. **`pi/tla/PriorityInheritance.tla` (`rt_mutex_adjust_prio_chain()`):**
   - **Assumptions ($A_{\text{pi}}$):** Acyclic lock ordering (`L1 < L2`), per-hop `pi_lock` + `wait_lock` serialization.
   - **Guarantees ($G_{\text{pi}}$):** `ImmediatePiInvariant` and `TransitivePiInvariant` across multi-lock chains once chain walk quiesces.
   - **Progress class:** Bounded-hop lock-chain walk.
   - **Configs:** `Cfg_PiChainSafe.cfg` (`pass`), `Cfg_PiChainBrokenNoTransitiveBoost.cfg` (`violation TransitivePiInvariant`).

2. **`wakeup/tla/SchedulerWakeup.tla` (`TASK_RTLOCK_WAIT` & `v7.4-rc5` `pick_task_rt()` `rt.c:1694` bug):**
   - **Assumptions ($A_{\text{wakeup}}$):** `p->pi_lock` and `rq->__lock` serialize `saved_state` and `rt_rq` enqueue/dequeue steps.
   - **Guarantees ($G_{\text{wakeup}}$):** `SavedWakeupPreserved` (no lost concurrent normal wakeups during `TASK_RTLOCK_WAIT`) and `NoThrottledChildPickedBug` (no throttled child `rt_rq` group entity queued on parent `rt_rq`).
   - **Progress class:** Lock-serialized finite-step state machine.
   - **Configs:** `Cfg_SchedWakeupSafe.cfg` (`pass`), `Cfg_SchedWakeup_V74rc5_RtGroupBug.cfg` (`violation NoThrottledChildPickedBug`, modeling the exact P3.7 `kernel/sched/rt.c:1694` `BUG()` via `rt.c:1344-1362`), `Cfg_SchedWakeup_BrokenSavedState.cfg` (`violation SavedWakeupPreserved`).
