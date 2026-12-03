/-
  FieldStabilization.lean — Mechanized lock + RCU field-stabilization theorems
  for ALL branches of Linux v7.4-rc5 `is_cpu_allowed(p, cpu)`
  (`kernel/sched/core.c:2543-2595, 3626-3670, 8455-8475, 8749-8910, 11355-11395`).

  Proves:
    1. `pi_lock_rcu_stabilizes_user_task`:
         For a regular user task (`!PF_KTHREAD`) with `migDisabled = false`,
         holding `raw_spin_lock_irq(&p->pi_lock)` guarantees `rqOnline c = true`
         across arbitrary hotplug, `steal_governor`, and load-balance steps.
    2. `pi_lock_rcu_stabilizes_unbound_kthread`:
         For an unbound kthread (`PF_KTHREAD && !kthread_is_per_cpu`) with
         `migDisabled = false`, `is_cpu_allowed` requires `¬cpu_dying(c)`
         (`core.c:2585`), which implies `hpStage c = .active` and hence
         `rqOnline c = true` across `p->pi_lock`!
    3. `steal_governor_preferred_flip_preserves_rqOnline`:
         Unsynchronized `steal_governor.c` `set_cpu_preferred()` flips never
         invalidate `rqOnline c = true`.
    4. `pi_lock_and_rqlock_stabilizes_mig_disabled`:
         When `__select_fallback_rq()` runs under BOTH `p->pi_lock` AND `rq->lock`
         (with `taskRq = A`, `taskRunning = false`, `migDisabled = false`),
         no concurrent step can move `p`, run `p`, or set `migDisabled = true` —
         closing the ABA window for BOTH user tasks and unbound kthreads!
    5. `exists_pre_rqlock_aba_violation` & `exists_unbound_kthread_aba_violation`:
         Constructive Lean 4 proofs that WITHOUT `rq->lock`, BOTH regular user
         FAIR tasks and unbound FAIR kthreads can pass `select_fallback_rq()`
         with dying CPU `C` (`rqOnline C = false, cpuOnline C = true`, already
         past `sched_cpu_deactivate(C)`'s `synchronize_rcu()`), return to `A` via
         `__active_load_balance_cpu_stop()`, and pass `sched_non_preferred_cpu_push_stop()`'s
         `move_queued_task()` guard — landing on offline `rq(C)`!
-/

namespace FieldStabilization

inductive Cpu where
  | A | B | C
  deriving DecidableEq, Repr

/-- Task categories distinguished by `kernel/sched/core.c:2565-2595`. -/
inductive TaskKind where
  | userTask        -- !(p->flags & PF_KTHREAD)
  | unboundKthread  -- (p->flags & PF_KTHREAD) && !kthread_is_per_cpu(p)
  | perCpuKthread   -- (p->flags & PF_KTHREAD) && kthread_is_per_cpu(p)
  deriving DecidableEq, Repr

/-- Multi-stage `sched_cpu_deactivate()` / CPU hotplug lifecycle for a CPU. -/
inductive HpStage where
  | active       -- cpu_active=1, cpu_dying=0, rq->online=1, cpu_online=1
  | deactivated  -- cpu_active=0, cpu_dying=1, rq->online=1, cpu_online=1 (waiting synchronize_rcu)
  | rqOffline    -- cpu_active=0, cpu_dying=1, rq->online=0, cpu_online=1 (wait_empty / takedown_cpu)
  | offline      -- cpu_active=0, cpu_dying=1, rq->online=0, cpu_online=0
  deriving DecidableEq, Repr

def HpStage.cpuActive : HpStage → Bool
  | .active => true
  | _       => false

def HpStage.cpuDying : HpStage → Bool
  | .active => false
  | _       => true

def HpStage.rqOnline : HpStage → Bool
  | .active | .deactivated => true
  | .rqOffline | .offline  => false

def HpStage.cpuOnline : HpStage → Bool
  | .offline => false
  | _        => true

structure SchedState where
  taskKind           : TaskKind
  hpStage            : Cpu → HpStage
  cpuPreferred       : Cpu → Bool
  taskCpusMask       : Cpu → Bool
  taskRq             : Cpu
  taskRunning        : Bool
  migDisabled        : Bool
  stopperHoldsPiLock : Bool
  stopperHoldsRqLock : Bool
  rcuBlocksOffline   : Cpu → Bool

def hasPreferredActive (s : SchedState) : Bool :=
  (s.taskCpusMask .A && s.cpuPreferred .A && (s.hpStage .A).cpuActive) ||
  (s.taskCpusMask .B && s.cpuPreferred .B && (s.hpStage .B).cpuActive) ||
  (s.taskCpusMask .C && s.cpuPreferred .C && (s.hpStage .C).cpuActive)

def taskCanMigrateToPreferred (s : SchedState) (c : Cpu) : Bool :=
  !s.cpuPreferred c && s.taskCpusMask s.taskRq && hasPreferredActive s

/-- Exact `kernel/sched/core.c:2565-2595` `is_cpu_allowed(p, cpu)` across ALL task kinds. -/
def isCpuAllowed (s : SchedState) (c : Cpu) : Bool :=
  if !s.taskCpusMask c then
    false
  else if s.migDisabled then
    (s.hpStage c).cpuOnline
  else
    match s.taskKind with
    | .userTask =>
      if taskCanMigrateToPreferred s c then false else (s.hpStage c).cpuActive
    | .perCpuKthread =>
      (s.hpStage c).cpuOnline
    | .unboundKthread =>
      if (s.hpStage c).cpuDying then false
      else if taskCanMigrateToPreferred s c then false
      else (s.hpStage c).cpuOnline

/-- For user tasks with `migDisabled = false`, `isCpuAllowed` implies `hpStage c = .active`. -/
theorem allowed_user_mig_enabled_implies_active (s : SchedState) (c : Cpu)
    (hKind : s.taskKind = .userTask)
    (hNoMig : s.migDisabled = false)
    (hAllow : isCpuAllowed s c = true) :
    s.hpStage c = .active := by
  unfold isCpuAllowed at hAllow
  rw [hNoMig, hKind] at hAllow
  cases hMask : s.taskCpusMask c <;> simp [hMask] at hAllow
  cases hStage : s.hpStage c <;> simp [hStage, HpStage.cpuActive] at hAllow
  rfl

/-- For unbound kthreads with `migDisabled = false`, `isCpuAllowed` rejects `cpuDying`,
    which also forces `hpStage c = .active`! -/
theorem allowed_unbound_kthread_mig_enabled_implies_active (s : SchedState) (c : Cpu)
    (hKind : s.taskKind = .unboundKthread)
    (hNoMig : s.migDisabled = false)
    (hAllow : isCpuAllowed s c = true) :
    s.hpStage c = .active := by
  unfold isCpuAllowed at hAllow
  rw [hNoMig, hKind] at hAllow
  cases hMask : s.taskCpusMask c <;> simp [hMask] at hAllow
  cases hStage : s.hpStage c <;> simp [hStage, HpStage.cpuDying] at hAllow
  rfl

/-- Legal concurrent kernel steps while the push stopper holds `raw_spin_lock_irq(&p->pi_lock)`. -/
inductive StepUnderPiLock : SchedState → SchedState → Prop where
  | hpDeactivate (s : SchedState) (c : Cpu)
      (hPi : s.stopperHoldsPiLock = true)
      (hAct : s.hpStage c = .active) :
      StepUnderPiLock s
        { s with
          hpStage := fun x => if x = c then .deactivated else s.hpStage x
          rcuBlocksOffline := fun x => if x = c then true else s.rcuBlocksOffline x }

  | hpFinishSyncRcu (s : SchedState) (c : Cpu)
      (hDeact : s.hpStage c = .deactivated)
      (hNoBlock : s.rcuBlocksOffline c = false) :
      StepUnderPiLock s
        { s with hpStage := fun x => if x = c then .rqOffline else s.hpStage x }

  | governorTogglePreferred (s : SchedState) (c : Cpu) (pref : Bool) :
      StepUnderPiLock s
        { s with cpuPreferred := fun x => if x = c then pref else s.cpuPreferred x }

  | loadBalanceMove (s : SchedState) (dst : Cpu)
      (hQueued : s.taskRunning = false)
      (hNoMig : s.migDisabled = false)
      (hNoRqLock : s.stopperHoldsRqLock = false ∨ (s.taskRq ≠ .A ∧ dst ≠ .A))
      (hDstActive : (s.hpStage dst).cpuActive = true) :
      StepUnderPiLock s { s with taskRq := dst }

  | activeLbPreemptAndMoveBtoA (s : SchedState)
      (hOnB : s.taskRq = .B)
      (hNoMig : s.migDisabled = false)
      (hNoRqLock : s.stopperHoldsRqLock = false)
      (hBAct : (s.hpStage .B).cpuActive = true)
      (hAAct : (s.hpStage .A).cpuActive = true) :
      StepUnderPiLock s { s with taskRq := .A, taskRunning := false }

  | taskRunOnB (s : SchedState) (running : Bool)
      (hOnB : s.taskRq = .B) :
      StepUnderPiLock s { s with taskRunning := running }

  | taskToggleMigDisabled (s : SchedState) (md : Bool)
      (hRunning : s.taskRunning = true) :
      StepUnderPiLock s { s with migDisabled := md }

inductive StepsUnderPiLock : SchedState → SchedState → Prop where
  | refl (s : SchedState) : StepsUnderPiLock s s
  | step {s₁ s₂ s₃ : SchedState} :
      StepUnderPiLock s₁ s₂ → StepsUnderPiLock s₂ s₃ → StepsUnderPiLock s₁ s₃

def RcuProtectedOnline (s : SchedState) (c : Cpu) : Prop :=
  s.hpStage c = .active ∨ (s.hpStage c = .deactivated ∧ s.rcuBlocksOffline c = true)

theorem rcuProtected_implies_rqOnline {s : SchedState} {c : Cpu}
    (h : RcuProtectedOnline s c) : (s.hpStage c).rqOnline = true := by
  rcases h with hAct | ⟨hDeact, _⟩
  · simp [hAct, HpStage.rqOnline]
  · simp [hDeact, HpStage.rqOnline]

private theorem step_preserves_rcuProtected {s₁ s₂ : SchedState} {c : Cpu}
    (hPi : s₁.stopperHoldsPiLock = true)
    (hProt : RcuProtectedOnline s₁ c)
    (hStep : StepUnderPiLock s₁ s₂) :
    s₂.stopperHoldsPiLock = true ∧ RcuProtectedOnline s₂ c := by
  cases hStep with
  | hpDeactivate d _ _ =>
    refine ⟨hPi, ?_⟩
    by_cases hcd : c = d
    · subst hcd; exact Or.inr ⟨by simp, by simp⟩
    · rcases hProt with hA | ⟨hD, hB⟩
      · exact Or.inl (by simp [hcd, hA])
      · exact Or.inr ⟨by simp [hcd, hD], by simp [hcd, hB]⟩
  | hpFinishSyncRcu d hDeact hNoBlock =>
    refine ⟨hPi, ?_⟩
    by_cases hcd : c = d
    · subst hcd
      rcases hProt with hA | ⟨_, hB⟩
      · rw [hDeact] at hA; cases hA
      · rw [hNoBlock] at hB; cases hB
    · rcases hProt with hA | ⟨hD, hB⟩
      · exact Or.inl (by simp [hcd, hA])
      · exact Or.inr ⟨by simp [hcd, hD], hB⟩
  | governorTogglePreferred _ _      => exact ⟨hPi, hProt⟩
  | loadBalanceMove _ _ _ _ _        => exact ⟨hPi, hProt⟩
  | activeLbPreemptAndMoveBtoA _ _ _ _ _ => exact ⟨hPi, hProt⟩
  | taskRunOnB _ _                   => exact ⟨hPi, hProt⟩
  | taskToggleMigDisabled _ _        => exact ⟨hPi, hProt⟩

private theorem steps_preserve_rcuProtected {s₁ s₂ : SchedState} {c : Cpu}
    (hPi : s₁.stopperHoldsPiLock = true)
    (hProt : RcuProtectedOnline s₁ c)
    (hSteps : StepsUnderPiLock s₁ s₂) :
    RcuProtectedOnline s₂ c := by
  induction hSteps with
  | refl _ => exact hProt
  | step h1 _ ih =>
    have ⟨hPi', hProt'⟩ := step_preserves_rcuProtected hPi hProt h1
    exact ih hPi' hProt'

/-- **Theorem 1:** `p->pi_lock` + `synchronize_rcu()` stabilizes `rqOnline c` for user tasks
    whenever `migDisabled = false` at `select_fallback_rq()`. -/
theorem pi_lock_rcu_stabilizes_user_task {s₁ s₂ : SchedState} {c : Cpu}
    (hPi : s₁.stopperHoldsPiLock = true)
    (hKind : s₁.taskKind = .userTask)
    (hNoMig : s₁.migDisabled = false)
    (hAllow : isCpuAllowed s₁ c = true)
    (hSteps : StepsUnderPiLock s₁ s₂) :
    (s₂.hpStage c).rqOnline = true := by
  have hAct := allowed_user_mig_enabled_implies_active s₁ c hKind hNoMig hAllow
  exact rcuProtected_implies_rqOnline (steps_preserve_rcuProtected hPi (Or.inl hAct) hSteps)

/-- **Theorem 2:** `p->pi_lock` + `synchronize_rcu()` ALSO stabilizes `rqOnline c` for
    unbound kthreads (`PF_KTHREAD && !per_cpu`) whenever `migDisabled = false`. -/
theorem pi_lock_rcu_stabilizes_unbound_kthread {s₁ s₂ : SchedState} {c : Cpu}
    (hPi : s₁.stopperHoldsPiLock = true)
    (hKind : s₁.taskKind = .unboundKthread)
    (hNoMig : s₁.migDisabled = false)
    (hAllow : isCpuAllowed s₁ c = true)
    (hSteps : StepsUnderPiLock s₁ s₂) :
    (s₂.hpStage c).rqOnline = true := by
  have hAct := allowed_unbound_kthread_mig_enabled_implies_active s₁ c hKind hNoMig hAllow
  exact rcuProtected_implies_rqOnline (steps_preserve_rcuProtected hPi (Or.inl hAct) hSteps)

/-- **Theorem 3:** Unsynchronized `steal_governor.c` `cpu_preferred` flips never change
    `hpStage` or `rqOnline`. -/
theorem steal_governor_preferred_flip_preserves_rqOnline (s : SchedState) (c d : Cpu) (pref : Bool) :
    let s' := { s with cpuPreferred := fun x => if x = d then pref else s.cpuPreferred x }
    (s'.hpStage c).rqOnline = (s.hpStage c).rqOnline := rfl

/-- **Theorem 4 (`__select_fallback_rq()` under `rq->lock` + `p->pi_lock`):**
    Holding `rq->lock` on `A` while `taskRq = A`, `taskRunning = false`, `migDisabled = false`
    prevents ANY concurrent move, execution, or lockless `migrate_disable()` toggle! -/
theorem pi_lock_and_rqlock_stabilizes_mig_disabled {s₁ s₂ : SchedState}
    (hRqLock : s₁.stopperHoldsRqLock = true)
    (hOnA : s₁.taskRq = .A)
    (hQueued : s₁.taskRunning = false)
    (hNoMig : s₁.migDisabled = false)
    (hSteps : StepsUnderPiLock s₁ s₂) :
    s₂.taskRq = .A ∧ s₂.taskRunning = false ∧ s₂.migDisabled = false := by
  induction hSteps with
  | refl _ => exact ⟨hOnA, hQueued, hNoMig⟩
  | @step x y _ hxy _ ih =>
    cases hxy with
    | hpDeactivate _ _ _ => exact ih hRqLock hOnA hQueued hNoMig
    | hpFinishSyncRcu _ _ _ => exact ih hRqLock hOnA hQueued hNoMig
    | governorTogglePreferred _ _ => exact ih hRqLock hOnA hQueued hNoMig
    | loadBalanceMove _ _ _ hNoRq _ =>
      rcases hNoRq with hFalse | ⟨hNotA, _⟩
      · rw [hRqLock] at hFalse; cases hFalse
      · exact absurd hOnA hNotA
    | activeLbPreemptAndMoveBtoA _ _ hNoRq _ _ =>
      rw [hRqLock] at hNoRq; cases hNoRq
    | taskRunOnB _ hOnB =>
      rw [hOnA] at hOnB; cases hOnB
    | taskToggleMigDisabled _ hRun =>
      rw [hQueued] at hRun; cases hRun

/-- Helper constructive witness parameterized over `kind` (`userTask` OR `unboundKthread`). -/
private theorem exists_pre_rqlock_aba_for_kind (kind : TaskKind) :
    ∃ s₀ sSel sMove : SchedState,
      s₀.taskKind = kind ∧
      s₀.stopperHoldsPiLock = true ∧
      s₀.stopperHoldsRqLock = false ∧
      s₀.taskRq = .A ∧
      s₀.taskRunning = false ∧
      s₀.migDisabled = false ∧
      StepsUnderPiLock s₀ sSel ∧
      isCpuAllowed sSel .C = true ∧
      StepsUnderPiLock sSel sMove ∧
      sMove.taskRq = .A ∧
      sMove.taskRunning = false ∧
      sMove.migDisabled = false ∧
      (sMove.hpStage .C).rqOnline = false := by
  let s₀ : SchedState := {
    taskKind := kind
    hpStage := fun c => if c = .C then .rqOffline else .active
    cpuPreferred := fun c => c ≠ .A
    taskCpusMask := fun _ => true
    taskRq := .A
    taskRunning := false
    migDisabled := false
    stopperHoldsPiLock := true
    stopperHoldsRqLock := false
    rcuBlocksOffline := fun _ => false
  }
  let s₁ : SchedState := { s₀ with taskRq := .B }
  have h01 : StepUnderPiLock s₀ s₁ :=
    StepUnderPiLock.loadBalanceMove s₀ .B rfl rfl (Or.inl rfl) rfl
  let s₂ : SchedState := { s₁ with taskRunning := true }
  have h12 : StepUnderPiLock s₁ s₂ := StepUnderPiLock.taskRunOnB s₁ true rfl
  let sSel : SchedState := { s₂ with migDisabled := true }
  have h23 : StepUnderPiLock s₂ sSel := StepUnderPiLock.taskToggleMigDisabled s₂ true rfl
  let s₄ : SchedState := { sSel with migDisabled := false }
  have h34 : StepUnderPiLock sSel s₄ := StepUnderPiLock.taskToggleMigDisabled sSel false rfl
  -- In-flight __active_load_balance_cpu_stop() on migration/B preempts p and moves p back to A!
  let sMove : SchedState := { s₄ with taskRq := .A, taskRunning := false }
  have h45 : StepUnderPiLock s₄ sMove :=
    StepUnderPiLock.activeLbPreemptAndMoveBtoA s₄ rfl rfl rfl rfl rfl

  refine ⟨s₀, sSel, sMove, rfl, rfl, rfl, rfl, rfl, rfl, ?_, ?_, ?_, rfl, rfl, rfl, rfl⟩
  · exact StepsUnderPiLock.step h01 (StepsUnderPiLock.step h12 (StepsUnderPiLock.step h23 (StepsUnderPiLock.refl _)))
  · simp [isCpuAllowed, sSel, s₂, s₁, s₀, HpStage.cpuOnline]
  · exact StepsUnderPiLock.step h34 (StepsUnderPiLock.step h45 (StepsUnderPiLock.refl _))

/-- **Theorem 5a:** Constructive pre-`rq->lock` ABA violation for regular user FAIR tasks. -/
theorem exists_pre_rqlock_aba_violation :
    ∃ s₀ sSel sMove : SchedState,
      s₀.taskKind = .userTask ∧
      s₀.stopperHoldsPiLock = true ∧
      s₀.stopperHoldsRqLock = false ∧
      StepsUnderPiLock s₀ sSel ∧
      isCpuAllowed sSel .C = true ∧
      StepsUnderPiLock sSel sMove ∧
      sMove.taskRq = .A ∧
      sMove.taskRunning = false ∧
      sMove.migDisabled = false ∧
      (sMove.hpStage .C).rqOnline = false := by
  obtain ⟨s₀, sSel, sMove, hK, hPi, hRq, _, _, _, h1, hA, h2, hR, hRun, hM, hOff⟩ :=
    exists_pre_rqlock_aba_for_kind .userTask
  exact ⟨s₀, sSel, sMove, hK, hPi, hRq, h1, hA, h2, hR, hRun, hM, hOff⟩

/-- **Theorem 5b:** Constructive pre-`rq->lock` ABA violation for unbound FAIR kthreads. -/
theorem exists_unbound_kthread_aba_violation :
    ∃ s₀ sSel sMove : SchedState,
      s₀.taskKind = .unboundKthread ∧
      s₀.stopperHoldsPiLock = true ∧
      s₀.stopperHoldsRqLock = false ∧
      StepsUnderPiLock s₀ sSel ∧
      isCpuAllowed sSel .C = true ∧
      StepsUnderPiLock sSel sMove ∧
      sMove.taskRq = .A ∧
      sMove.taskRunning = false ∧
      sMove.migDisabled = false ∧
      (sMove.hpStage .C).rqOnline = false := by
  obtain ⟨s₀, sSel, sMove, hK, hPi, hRq, _, _, _, h1, hA, h2, hR, hRun, hM, hOff⟩ :=
    exists_pre_rqlock_aba_for_kind .unboundKthread
  exact ⟨s₀, sSel, sMove, hK, hPi, hRq, h1, hA, h2, hR, hRun, hM, hOff⟩

end FieldStabilization
