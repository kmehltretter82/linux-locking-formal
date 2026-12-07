------------------------- MODULE CpuHotplug -------------------------
(*
 * Bounded CPU-hotplug per-CPU teardown & `cpus_read_lock()` / RCU
 * synchronization model (`kernel/cpu.c`, `mm/slub.c` sheaf/per-CPU teardown) (P6.7).
 *
 * Models:
 *   - A target CPU progressing through `ONLINE -> DYING -> RCU_SYNC -> OFFLINE`
 *   - A worker/caller accessing that CPU's per-CPU allocator/sheaf resource
 *     under `cpus_read_lock()` (or RCU read lock) while `cpuState = "ONLINE"`.
 *   - Per-CPU resource drain (`perCpuData` flushed to global pool) before
 *     `OFFLINE`.
 *   - Negative control (`RequireCpusReadLock = FALSE`): caller skips
 *     `cpus_read_lock()` and accesses per-CPU storage after hotplug teardown
 *     moves CPU to `OFFLINE`, violating `NoAccessToOfflinePerCpu`!
 *
 * Assume-Guarantee Contract (P6.7-Hotplug):
 *   A_hp: Teardown acquires `cpus_write_lock()` (blocked while any reader holds
 *         `cpus_read_lock()`) and runs `synchronize_rcu()` before tearing down
 *         per-CPU storage.
 *   G_hp: `NoAccessToOfflinePerCpu` and `DrainedBeforeOffline` (per-CPU data
 *         is drained before CPU reaches `OFFLINE`, feeding P6.1b/P6.6).
 *   Progress class: lock-serialized teardown with bounded reader drain.
 *)
EXTENDS Naturals

CONSTANT RequireCpusReadLock

VARIABLES
    cpuState,       \* "ONLINE" | "DYING" | "RCU_SYNC" | "OFFLINE"
    cpusReadHeld,   \* BOOLEAN: caller holds cpus_read_lock()
    callerPc,       \* "idle" | "checked_online" | "accessing"
    perCpuHasData,  \* BOOLEAN: per-CPU sheaf/deferred queue non-empty
    globalHasData,  \* BOOLEAN: global barn/pool owns the drained item
    offlineAccess   \* BOOLEAN witness: caller accessed offline per-CPU data

vars == <<cpuState, cpusReadHeld, callerPc, perCpuHasData, globalHasData, offlineAccess>>

Init ==
    /\ cpuState      = "ONLINE"
    /\ cpusReadHeld  = FALSE
    /\ callerPc      = "idle"
    /\ perCpuHasData = TRUE
    /\ globalHasData = FALSE
    /\ offlineAccess = FALSE

CallerCheckOnline ==
    /\ callerPc = "idle"
    /\ cpuState = "ONLINE"
    /\ cpusReadHeld' = RequireCpusReadLock
    /\ callerPc'     = "checked_online"
    /\ UNCHANGED <<cpuState, perCpuHasData, globalHasData, offlineAccess>>

CallerAccessPerCpu ==
    /\ callerPc = "checked_online"
    /\ callerPc'      = "accessing"
    /\ offlineAccess' = (offlineAccess \/ (cpuState = "OFFLINE"))
    /\ UNCHANGED <<cpuState, cpusReadHeld, perCpuHasData, globalHasData>>

CallerDone ==
    /\ callerPc = "accessing"
    /\ callerPc'     = "idle"
    /\ cpusReadHeld' = FALSE
    /\ UNCHANGED <<cpuState, perCpuHasData, globalHasData, offlineAccess>>

\* Hotplug writer acquires cpus_write_lock (requires ~cpusReadHeld) -> DYING
HpBeginDying ==
    /\ cpuState = "ONLINE"
    /\ ~cpusReadHeld
    /\ cpuState' = "DYING"
    /\ UNCHANGED <<cpusReadHeld, callerPc, perCpuHasData, globalHasData, offlineAccess>>

\* Hotplug synchronize_rcu() step
HpSyncRcu ==
    /\ cpuState = "DYING"
    /\ ~cpusReadHeld
    /\ cpuState' = "RCU_SYNC"
    /\ UNCHANGED <<cpusReadHeld, callerPc, perCpuHasData, globalHasData, offlineAccess>>

\* Hotplug drains per-CPU sheaf/deferred items to global pool before marking OFFLINE
HpDrainAndOffline ==
    /\ cpuState = "RCU_SYNC"
    /\ ~cpusReadHeld
    /\ cpuState'      = "OFFLINE"
    /\ perCpuHasData' = FALSE
    /\ globalHasData' = (globalHasData \/ perCpuHasData)
    /\ UNCHANGED <<cpusReadHeld, callerPc, offlineAccess>>

Next ==
    \/ CallerCheckOnline
    \/ CallerAccessPerCpu
    \/ CallerDone
    \/ HpBeginDying
    \/ HpSyncRcu
    \/ HpDrainAndOffline

Spec == Init /\ [][Next]_vars

NoAccessToOfflinePerCpu == ~offlineAccess

DrainedBeforeOffline == (cpuState = "OFFLINE") => (~perCpuHasData /\ globalHasData)

DataConservation == (perCpuHasData # globalHasData)

Safety ==
    /\ NoAccessToOfflinePerCpu
    /\ DrainedBeforeOffline
    /\ DataConservation

=============================================================================
