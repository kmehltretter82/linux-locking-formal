/-
  ContextCalculus/Effects.lean — Type-and-effect judgments
    Γ ⊢ op : C_in → C_out
  for Linux kernel locking, preemption, IRQ, RCU, scheduling, and allocation
  operations across `!RT` and `PREEMPT_RT` (P5.2).
-/
import ContextCalculus.Types

namespace ContextCalculus

/-- Operations in the kernel execution-context calculus. -/
inductive KernelOp where
  | rawSpinLock (cls : RawClass)
  | rawSpinUnlock (cls : RawClass)
  | spinTrylock
  | spinUnlock
  | localLock
  | localUnlock
  | localTrylock
  | rawLocalTrylock
  | rawLocalUnlock
  | preemptDisable
  | preemptEnable
  | migrateDisable
  | migrateEnable
  | localIrqSave
  | localIrqRestore (savedIrqOff : Bool)
  | rcuReadLock
  | rcuReadUnlock
  | kmallocNolock (mode : NolockMode)
  | kfreeNolock (mode : NolockMode)
  | wakeUpProcess
  | kmallocGfpKernel
  | readMigrationDisabled
  deriving DecidableEq, Repr

/-- Helper: strict rank check when acquiring a raw lock (prevents raw lock cycles). -/
def canAcquireRawClass (s : ExecState) (cls : RawClass) : Bool :=
  s.heldLocks.all fun l =>
    match l with
    | .raw other => other.rank < cls.rank
    | _          => true

/--
  Type-and-effect judgment `HasEffect Γ op s_in s_out` (`Γ ⊢ op : C_in → C_out`).
  Every constructor encodes the exact Linux `v7.4-rc5` preconditions and state effects
  for both `!CONFIG_PREEMPT_RT` and `CONFIG_PREEMPT_RT`.
-/
inductive HasEffect (Γ : CtxEnv) : KernelOp → ExecState → ExecState → Prop where

  /-- `raw_spin_lock()` / `raw_spin_lock_irqsave()`: disables preemption (and IRQs if needed);
      never sleeps; legal in Task, SoftIRQ, HardIRQ (not NMI for general scheduler locks). -/
  | rawSpinLock {s : ExecState} {cls : RawClass}
      (hNotNmi : s.ctx ≠ .nmi)
      (hRank   : canAcquireRawClass s cls = true) :
      HasEffect Γ (.rawSpinLock cls) s
        { s with
          preemptDepth := s.preemptDepth + 1
          heldLocks    := .raw cls :: s.heldLocks }

  /-- `raw_spin_unlock()`: must match top of LIFO lock stack. -/
  | rawSpinUnlock {s : ExecState} {cls : RawClass} {rest : List HeldLock}
      (hTop     : s.heldLocks = .raw cls :: rest)
      (hPreempt : s.preemptDepth > 0)
      (hRest    : rest.any isRawLock = true → s.preemptDepth > 1) :
      HasEffect Γ (.rawSpinUnlock cls) s
        { s with
          preemptDepth := s.preemptDepth - 1
          heldLocks    := rest }

  /--
    `spin_trylock()` — Config-aware!
      - On `PREEMPT_RT` (`cfg.preemptRt = true`): backed by `rt_mutex`; FORBIDDEN in
        HardIRQ/NMI and FORBIDDEN while holding any raw lock (`holdsAnyRaw s = false`);
        increments `migrateDepth` and `rcuDepth` (matching `rt_spin_trylock` + `migrate_disable`).
      - On `!RT` (`cfg.preemptRt = false`): backed by raw spinlock; legal in Task/SoftIRQ/HardIRQ
        (not NMI); increments `preemptDepth`.
  -/
  | spinTrylockRt {s : ExecState}
      (hRt      : s.cfg.preemptRt = true)
      (hCtx     : s.ctx = .task ∨ s.ctx = .softirq)
      (hNoRaw   : holdsAnyRaw s = false) :
      HasEffect Γ .spinTrylock s
        { s with
          migrateDepth := s.migrateDepth + 1
          rcuDepth     := s.rcuDepth + 1
          heldLocks    := .rtSpin :: s.heldLocks }

  | spinTrylockNonRt {s : ExecState}
      (hNonRt   : s.cfg.preemptRt = false)
      (hNotNmi  : s.ctx ≠ .nmi) :
      HasEffect Γ .spinTrylock s
        { s with
          preemptDepth := s.preemptDepth + 1
          heldLocks    := .rtSpin :: s.heldLocks }

  /-- `spin_unlock()` — Config-aware inverse of `spin_trylock()`. -/
  | spinUnlockRt {s : ExecState} {rest : List HeldLock}
      (hRt   : s.cfg.preemptRt = true)
      (hTop  : s.heldLocks = .rtSpin :: rest)
      (hMig  : s.migrateDepth > 0)
      (hRcu  : s.rcuDepth > 0)
      (hRest : rest.any (isRtMutexLock s.cfg) = true → s.migrateDepth > 1 ∧ s.rcuDepth > 1) :
      HasEffect Γ .spinUnlock s
        { s with
          migrateDepth := s.migrateDepth - 1
          rcuDepth     := s.rcuDepth - 1
          heldLocks    := rest }

  | spinUnlockNonRt {s : ExecState} {rest : List HeldLock}
      (hNonRt  : s.cfg.preemptRt = false)
      (hTop    : s.heldLocks = .rtSpin :: rest)
      (hPre    : s.preemptDepth > 0)
      (hRest   : rest.any isRawLock = true → s.preemptDepth > 1) :
      HasEffect Γ .spinUnlock s
        { s with
          preemptDepth := s.preemptDepth - 1
          heldLocks    := rest }

  /-- `local_lock()` / `local_trylock()` — `rt_mutex` on RT, `preempt_disable` on `!RT`. -/
  | localLockRt {s : ExecState}
      (hRt    : s.cfg.preemptRt = true)
      (hCtx   : s.ctx = .task ∨ s.ctx = .softirq)
      (hNoRaw : holdsAnyRaw s = false) :
      HasEffect Γ .localLock s
        { s with
          migrateDepth := s.migrateDepth + 1
          rcuDepth     := s.rcuDepth + 1
          heldLocks    := .localLock :: s.heldLocks }

  | localLockNonRt {s : ExecState}
      (hNonRt  : s.cfg.preemptRt = false)
      (hNotNmi : s.ctx ≠ .nmi) :
      HasEffect Γ .localLock s
        { s with
          preemptDepth := s.preemptDepth + 1
          heldLocks    := .localLock :: s.heldLocks }

  | localTrylockRt {s : ExecState}
      (hRt    : s.cfg.preemptRt = true)
      (hCtx   : s.ctx = .task ∨ s.ctx = .softirq)
      (hNoRaw : holdsAnyRaw s = false) :
      HasEffect Γ .localTrylock s
        { s with
          migrateDepth := s.migrateDepth + 1
          rcuDepth     := s.rcuDepth + 1
          heldLocks    := .localLock :: s.heldLocks }

  | localTrylockNonRt {s : ExecState}
      (hNonRt : s.cfg.preemptRt = false) :
      HasEffect Γ .localTrylock s
        { s with
          preemptDepth := s.preemptDepth + 1
          heldLocks    := .localLock :: s.heldLocks }

  | localUnlockRt {s : ExecState} {rest : List HeldLock}
      (hRt   : s.cfg.preemptRt = true)
      (hTop  : s.heldLocks = .localLock :: rest)
      (hMig  : s.migrateDepth > 0)
      (hRcu  : s.rcuDepth > 0)
      (hRest : rest.any (isRtMutexLock s.cfg) = true → s.migrateDepth > 1 ∧ s.rcuDepth > 1) :
      HasEffect Γ .localUnlock s
        { s with
          migrateDepth := s.migrateDepth - 1
          rcuDepth     := s.rcuDepth - 1
          heldLocks    := rest }

  | localUnlockNonRt {s : ExecState} {rest : List HeldLock}
      (hNonRt : s.cfg.preemptRt = false)
      (hTop   : s.heldLocks = .localLock :: rest)
      (hPre   : s.preemptDepth > 0)
      (hRest  : rest.any isRawLock = true → s.preemptDepth > 1) :
      HasEffect Γ .localUnlock s
        { s with
          preemptDepth := s.preemptDepth - 1
          heldLocks    := rest }

  /-- Option (e) `raw_local_trylock_t`: atomic cmpxchg on per-CPU flag, safe in EVERY context
      (Task, SoftIRQ, HardIRQ, NMI) on both `!RT` and `PREEMPT_RT`! -/
  | rawLocalTrylock {s : ExecState}
      (hNotHeld : holdsRawLocal s = false) :
      HasEffect Γ .rawLocalTrylock s
        { s with
          preemptDepth := s.preemptDepth + 1
          heldLocks    := .rawLocalTrylock :: s.heldLocks }

  | rawLocalUnlock {s : ExecState} {rest : List HeldLock}
      (hTop : s.heldLocks = .rawLocalTrylock :: rest)
      (hPre : s.preemptDepth > 0)
      (hRest : rest.any isRawLock = true → s.preemptDepth > 1) :
      HasEffect Γ .rawLocalUnlock s
        { s with
          preemptDepth := s.preemptDepth - 1
          heldLocks    := rest }

  /-- `preempt_disable()` / `preempt_enable()`. -/
  | preemptDisable {s : ExecState} :
      HasEffect Γ .preemptDisable s { s with preemptDepth := s.preemptDepth + 1 }

  | preemptEnable {s : ExecState}
      (hPre  : s.preemptDepth > 0)
      (hSafe : holdsAnyRaw s = true → s.preemptDepth > 1) :
      HasEffect Γ .preemptEnable s { s with preemptDepth := s.preemptDepth - 1 }

  /-- `migrate_disable()` / `migrate_enable()`. -/
  | migrateDisable {s : ExecState} :
      HasEffect Γ .migrateDisable s { s with migrateDepth := s.migrateDepth + 1 }

  | migrateEnable {s : ExecState}
      (hMig  : s.migrateDepth > 0)
      (hSafe : holdsRtMutex s = true → s.migrateDepth > 1) :
      HasEffect Γ .migrateEnable s { s with migrateDepth := s.migrateDepth - 1 }

  /-- `local_irq_save()` / `local_irq_restore()`. -/
  | localIrqSave {s : ExecState} :
      HasEffect Γ .localIrqSave s { s with irqOff := true }

  | localIrqRestore {s : ExecState} {saved : Bool}
      (hCtx : (s.ctx = .hardirq ∨ s.ctx = .nmi) → saved = true) :
      HasEffect Γ (.localIrqRestore saved) s { s with irqOff := saved }

  /-- `rcu_read_lock()` / `rcu_read_unlock()`. -/
  | rcuReadLock {s : ExecState} :
      HasEffect Γ .rcuReadLock s { s with rcuDepth := s.rcuDepth + 1 }

  | rcuReadUnlock {s : ExecState}
      (hRcu  : s.rcuDepth > 0)
      (hSafe : holdsRtMutex s = true → s.rcuDepth > 1) :
      HasEffect Γ .rcuReadUnlock s { s with rcuDepth := s.rcuDepth - 1 }

  /-- `kmalloc_nolock()` under Option (c) marked guard: safe in Task/SoftIRQ whenever
      NOT holding any raw lock in the `wait_lock` closure (still permits leaf `arena->spinlock`!),
      or on `!RT` in any context. -/
  | kmallocNolockOptionC {s : ExecState}
      (hGuard : s.cfg.preemptRt = true →
                  (s.ctx = .task ∨ s.ctx = .softirq) ∧ holdsSchedClosureRaw s = false) :
      HasEffect Γ (.kmallocNolock .optionCMarked) s s

  /-- `kmalloc_nolock()` under Option (e) `raw_local_trylock_t`: unconditionally safe in ANY context. -/
  | kmallocNolockOptionE {s : ExecState} :
      HasEffect Γ (.kmallocNolock .optionERawLocal) s s

  /-- `kfree_nolock()` under Option (c) or Option (e). -/
  | kfreeNolockOptionC {s : ExecState}
      (hGuard : s.cfg.preemptRt = true →
                  (s.ctx = .task ∨ s.ctx = .softirq) ∧ holdsSchedClosureRaw s = false) :
      HasEffect Γ (.kfreeNolock .optionCMarked) s s

  | kfreeNolockOptionE {s : ExecState} :
      HasEffect Γ (.kfreeNolock .optionERawLocal) s s

  /-- `wake_up_process()`: acquires `p->pi_lock` and `rq->lock` internally;
      forbidden in NMI and forbidden if holding locks ranked >= `piLock`. -/
  | wakeUpProcess {s : ExecState}
      (hNotNmi : s.ctx ≠ .nmi)
      (hRank   : canAcquireRawClass s .piLock = true) :
      HasEffect Γ .wakeUpProcess s s

  /-- `kmalloc(GFP_KERNEL)`: requires sleepable Task context (`canSleep s = true`). -/
  | kmallocGfpKernel {s : ExecState}
      (hSleep : canSleep s = true) :
      HasEffect Γ .kmallocGfpKernel s s

  /-- Reading `p->migration_disabled` stably during scheduler push-stopper fallback
      (`FieldStabilization.lean` Theorem 4): requires BOTH `p->pi_lock` AND `rq->lock`! -/
  | readMigrationDisabled {s : ExecState}
      (hPi : holdsPiLock s = true)
      (hRq : holdsRqLock s = true) :
      HasEffect Γ .readMigrationDisabled s s

/-- Multi-step well-typed effect composition `Γ ⊢ ops : C_0 →* C_n`. -/
inductive HasEffectSeq (Γ : CtxEnv) : List KernelOp → ExecState → ExecState → Prop where
  | nil  (s : ExecState) : HasEffectSeq Γ [] s s
  | cons {op : KernelOp} {ops : List KernelOp} {s₁ s₂ s₃ : ExecState} :
      HasEffect Γ op s₁ s₂ → HasEffectSeq Γ ops s₂ s₃ → HasEffectSeq Γ (op :: ops) s₁ s₃

end ContextCalculus
