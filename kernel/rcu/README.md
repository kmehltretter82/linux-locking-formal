# RCU Object Lifetime & CPU Hotplug Teardown (`kernel/rcu/`, `kernel/cpu.c`) — P6.7

Two composable TLA+ models establishing the RCU grace-period and CPU-hotplug guarantees assumed by `SlubNolockRefined` (`P6.1b`), `DeferredFree` (`P6.2b`), and `SchedHotplugPush` (`P6.6a`):

1. **`object-lifetime/tla/RcuObjectLifetime.tla` (`synchronize_rcu()` / `call_rcu()`):**
   - **Assumptions ($A_{\text{rcu}}$):** Readers dereference `pubPtr` inside `rcu_read_lock()`..`rcu_read_unlock()` and drop references on exit; writers publish with `rcu_assign_pointer()` before retiring old objects.
   - **Guarantees ($G_{\text{rcu}}$):** `NoUseAfterFree` and `PublishedIsLive`.
   - **Progress class:** Wait-free reader lookup; grace-period fairness-dependent reclamation.
   - **Configs:** `Cfg_RcuObjectLifetimeSafe.cfg` (`pass`), `Cfg_RcuObjectLifetimeBrokenNoGracePeriod.cfg` (`violation NoUseAfterFree`).

2. **`cpu-hotplug/tla/CpuHotplug.tla` (`cpus_read_lock()` + per-CPU teardown):**
   - **Assumptions ($A_{\text{hp}}$):** Hotplug writer acquires `cpus_write_lock()` (blocked by `cpus_read_lock()`) and runs `synchronize_rcu()` before tearing down per-CPU storage.
   - **Guarantees ($G_{\text{hp}}$):** `NoAccessToOfflinePerCpu`, `DrainedBeforeOffline`, `DataConservation`.
   - **Progress class:** Lock-serialized teardown with bounded reader drain.
   - **Configs:** `Cfg_CpuHotplugSafe.cfg` (`pass`), `Cfg_CpuHotplugBrokenNoReadLock.cfg` (`violation NoAccessToOfflinePerCpu`).
