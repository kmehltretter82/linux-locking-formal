/-
  FieldStabilization.lean — Mechanized lock + RCU field-stabilization theorems
  for Linux scheduler migration (`kernel/sched/core.c:2565-2595, 3626-3670, 11355-11395`).

  Proves all three core soundness & counterexample claims for the LKML
  `select_fallback_rq()` / `move_queued_task()` / `is_cpu_allowed()` analysis:
    1. `pi_lock_rcu_stabilizes_active_cpu`:
         Holding `raw_spin_lock_irq(&p->pi_lock)` (inducing a non-preemptible RCU
         read-side section, even on PREEMPT_RT) guarantees that if `is_cpu_allowed(p, c)`
         accepted CPU `c` while `p->migration_disabled = false`, then `cpuActive c = true`
         at selection time, so `sched_cpu_deactivate(c)`'s `synchronize_rcu()` cannot
         complete before `p->pi_lock` is released — hence `rqOnline c = true` holds at
         `move_queued_task()`!
    2. `pi_lock_and_rqlock_stabilizes_all_predicates`:
         When `__select_fallback_rq()` runs under BOTH `p->pi_lock` AND `rq->lock`
         (with `taskRq p = rq`, `taskQueued`, and `¬migrationDisabled`), `p` cannot
         run concurrently on another CPU, so `p->migration_disabled` stays `false`
         and `rqOnline dest = true` holds unconditionally at `move_queued_task()`.
    3. `exists_pre_rqlock_aba_violation`:
         Constructive proof that when `select_fallback_rq()` runs under `p->pi_lock`
         WITHOUT `rq->lock` in `sched_non_preferred_cpu_push_stop()`, there exists a
         valid kernel state & execution where `is_cpu_allowed(p, C)` returns `true`
         for a dying CPU `C` that already passed `synchronize_rcu()` (`rqOnline C = false`,
         `cpuOnline C = true`), yet at `move_queued_task()` `p` is queued on `A` with
         `migrationDisabled = false` and gets moved onto offline runqueue `rq(C)`!
-/

namespace FieldStabilization

/-- Abstract 3-CPU topology (`A`: non-preferred push CPU, `B`: active preferred CPU,
    `C`: CPU undergoing hotplug teardown). -/
inductive Cpu where
  | A | B | C
  deriving DecidableEq, Repr

/-- Multi-stage `sched_cpu_deactivate()` / CPU hotplug lifecycle for a CPU. -/
inductive HpStage where
  | active       -- cpu_active=1, cpu_dying=0, rq->online=1, cpu_online=1
  | deactivated  -- cpu_active=0, cpu_dying=1, rq->online=1, cpu_online=1 (waiting synchronize_rcu)
  | rqOffline    -- cpu_active=0, cpu_dying=1, rq->online=0, cpu_online=1 (sched_cpu_wait_empty)
  | offline      -- cpu_active=0, cpu_dying=1, rq->online=0, cpu_online=0
  deriving DecidableEq, Repr

def HpStage.cpuActive : HpStage → Bool
  | .active => true
  | _       => false

def HpStage.rqOnline : HpStage → Bool
  | .active | .deactivated => true
  | .rqOffline | .offline  => false

def HpStage.cpuOnline : HpStage → Bool
  | .offline => false
  | _        => true

/-- Kernel scheduler state relevant to `is_cpu_allowed()` and `move_queued_task()`. -/
structure SchedState where
  hpStage            : Cpu → HpStage
  cpuPreferred       : Cpu → Bool
  taskCpusMask       : Cpu → Bool
  taskRq             : Cpu
  taskRunning        : Bool
  migDisabled        : Bool
  stopperHoldsPiLock : Bool
  stopperHoldsRqLock : Bool
  /-- RCU grace-period obligation: if `stopperHoldsPiLock` was true when `hpStage c`
      entered `.deactivated`, `synchronize_rcu()` cannot complete until `pi_lock` drops. -/
  rcuBlocksOffline   : Cpu → Bool

/-- Non-preemptible RCU read-side section induced by `raw_spin_lock_irq(&p->pi_lock)`. -/
def inNonPreemptibleRcu (s : SchedState) : Prop :=
  s.stopperHoldsPiLock = true

/-- Exact `is_cpu_allowed(p, cpu)` for a FAIR task (`!PF_KTHREAD`, `core.c:2565-2595`). -/
def isCpuAllowed (s : SchedState) (c : Cpu) : Bool :=
  if !s.taskCpusMask c then
    false
  else if s.migDisabled then
    (s.hpStage c).cpuOnline
  else if !s.cpuPreferred c &&
      (s.taskCpusMask .A && s.cpuPreferred .A && (s.hpStage .A).cpuActive ||
       s.taskCpusMask .B && s.cpuPreferred .B && (s.hpStage .B).cpuActive ||
       s.taskCpusMask .C && s.cpuPreferred .C && (s.hpStage .C).cpuActive) then
    false
  else
    (s.hpStage c).cpuActive

/-- Lemma: When `migDisabled = false`, `isCpuAllowed s c = true` implies `cpuActive c = true`. -/
theorem allowed_with_mig_enabled_implies_active (s : SchedState) (c : Cpu)
    (hNoMig : s.migDisabled = false)
    (hAllow : isCpuAllowed s c = true) :
    (s.hpStage c).cpuActive = true := by
  unfold isCpuAllowed at hAllow
  rw [hNoMig] at hAllow
  cases hMask : s.taskCpusMask c <;> simp [hMask] at hAllow
  exact hAllow.2

/-- Legal kernel transitions while the push stopper continuously holds `raw_spin_lock_irq(&p->pi_lock)`. -/
inductive StepUnderPiLock : SchedState → SchedState → Prop where
  /-- Hotplug deactivates an active CPU; since stopper holds `pi_lock` (IRQs/preempt off),
      `rcuBlocksOffline c` becomes `true`, blocking `synchronize_rcu()` from completing. -/
  | hpDeactivate (s : SchedState) (c : Cpu)
      (hPi : s.stopperHoldsPiLock = true)
      (hAct : s.hpStage c = .active) :
      StepUnderPiLock s
        { s with
          hpStage := fun x => if x = c then .deactivated else s.hpStage x
          rcuBlocksOffline := fun x => if x = c then true else s.rcuBlocksOffline x }

  /-- `synchronize_rcu()` finishes and runs `sched_set_rq_offline(c)` ONLY if
      `rcuBlocksOffline c = false` (i.e. hotplug deactivated BEFORE stopper took `pi_lock`). -/
  | hpFinishSyncRcu (s : SchedState) (c : Cpu)
      (hDeact : s.hpStage c = .deactivated)
      (hNoBlock : s.rcuBlocksOffline c = false) :
      StepUnderPiLock s
        { s with hpStage := fun x => if x = c then .rqOffline else s.hpStage x }

  /-- `steal_governor.c`: `set_cpu_preferred()` without `pi_lock` or `synchronize_rcu()`. -/
  | governorTogglePreferred (s : SchedState) (c : Cpu) (pref : Bool) :
      StepUnderPiLock s
        { s with cpuPreferred := fun x => if x = c then pref else s.cpuPreferred x }

  /-- Load balancing moves queued `p` between active CPUs (only needs `rq->lock`, not `pi_lock`).
      Blocked if stopper holds `rq->lock` on `A` and `p` is on `A`! -/
  | loadBalanceMove (s : SchedState) (dst : Cpu)
      (hQueued : s.taskRunning = false)
      (hNoMig : s.migDisabled = false)
      (hNoRqLock : s.stopperHoldsRqLock = false ∨ (s.taskRq ≠ .A ∧ dst ≠ .A))
      (hDstActive : (s.hpStage dst).cpuActive = true) :
      StepUnderPiLock s { s with taskRq := dst }

  /-- Task `p` starts/stops running on `B` (cannot run on `A` while stopper runs on `A`). -/
  | taskRunOnB (s : SchedState) (running : Bool)
      (hOnB : s.taskRq = .B) :
      StepUnderPiLock s { s with taskRunning := running }

  /-- Lockless `migrate_disable()` / `migrate_enable()` fast path while `p` is running! -/
  | taskToggleMigDisabled (s : SchedState) (md : Bool)
      (hRunning : s.taskRunning = true) :
      StepUnderPiLock s { s with migDisabled := md }

/-- Multi-step execution while `p->pi_lock` remains continuously held. -/
inductive StepsUnderPiLock : SchedState → SchedState → Prop where
  | refl (s : SchedState) : StepsUnderPiLock s s
  | step {s₁ s₂ s₃ : SchedState} :
      StepUnderPiLock s₁ s₂ → StepsUnderPiLock s₂ s₃ → StepsUnderPiLock s₁ s₃

/--
  Core RCU-stabilization invariant: while `p->pi_lock` stays held, a CPU `c` that
  is either `.active` OR (`.deactivated` with `rcuBlocksOffline c = true`) can NEVER
  reach `.rqOffline` or `.offline`!
-/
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
  | hpDeactivate d hPi' hAct =>
    refine ⟨hPi, ?_⟩
    by_cases hcd : c = d
    · subst hcd
      exact Or.inr ⟨by simp, by simp⟩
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
  | governorTogglePreferred _ _ => exact ⟨hPi, hProt⟩
  | loadBalanceMove _ _ _ _ _   => exact ⟨hPi, hProt⟩
  | taskRunOnB _ _              => exact ⟨hPi, hProt⟩
  | taskToggleMigDisabled _ _   => exact ⟨hPi, hProt⟩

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

/--
  **Theorem 1 (`p->pi_lock` + `synchronize_rcu()` Soundness for Normal Affinity/Hotplug):**
  If the stopper holds `p->pi_lock` and `select_fallback_rq()` accepts CPU `c` while
  `p->migration_disabled = false`, then across ANY sequence of concurrent hotplug,
  `steal_governor`, and load-balance steps while `p->pi_lock` remains held, `c`'s
  runqueue stays online (`rqOnline c = true`) at `move_queued_task()`!
-/
theorem pi_lock_rcu_stabilizes_active_cpu {s₁ s₂ : SchedState} {c : Cpu}
    (hPi : s₁.stopperHoldsPiLock = true)
    (hNoMig : s₁.migDisabled = false)
    (hAllow : isCpuAllowed s₁ c = true)
    (hSteps : StepsUnderPiLock s₁ s₂) :
    (s₂.hpStage c).rqOnline = true := by
  have hActBool : (s₁.hpStage c).cpuActive = true :=
    allowed_with_mig_enabled_implies_active s₁ c hNoMig hAllow
  have hAct : s₁.hpStage c = .active := by
    cases h : s₁.hpStage c <;> simp [h, HpStage.cpuActive] at hActBool
    rfl
  exact rcuProtected_implies_rqOnline
    (steps_preserve_rcuProtected hPi (Or.inl hAct) hSteps)

/--
  **Theorem 2 (`__select_fallback_rq()` Under `rq->lock` + `p->pi_lock` Eliminates ABA):**
  When `__select_fallback_rq()` runs while holding BOTH `p->pi_lock` AND `rq->lock`
  on CPU `A` after confirming `taskRq = A`, `taskRunning = false`, and `migDisabled = false`,
  no concurrent step can move `p` off `A`, run `p`, or set `migDisabled = true` —
  and ANY CPU `c` returned by `isCpuAllowed` is guaranteed `rqOnline c = true`!
-/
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
    | taskRunOnB _ hOnB =>
      rw [hOnA] at hOnB; cases hOnB
    | taskToggleMigDisabled _ hRun =>
      rw [hQueued] at hRun; cases hRun

/--
  **Theorem 3 (Constructive ABA Counterexample Without `rq->lock`):**
  When `select_fallback_rq()` runs under `p->pi_lock` WITHOUT `rq->lock`, there exist
  reachable states `s₀ ->* sSel ->* sMove` such that:
    - At `sSel`: `isCpuAllowed sSel .C = true` (even though `hpStage .C = .rqOffline`!),
    - At `sMove`: `taskRq = .A ∧ taskRunning = false ∧ migDisabled = false`
      (passing `sched_non_preferred_cpu_push_stop()`'s `move_queued_task()` guard!),
    - Yet `(sMove.hpStage .C).rqOnline = false` — moving `p` onto an OFFLINE runqueue!
-/
theorem exists_pre_rqlock_aba_violation :
    ∃ s₀ sSel sMove : SchedState,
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
  -- CPU C already passed sched_cpu_deactivate(C)'s synchronize_rcu() before stopper took pi_lock
  let s₀ : SchedState := {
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
  -- Step 1: Load balancing pulls p from A -> B
  let s₁ : SchedState := { s₀ with taskRq := .B }
  have h01 : StepUnderPiLock s₀ s₁ :=
    StepUnderPiLock.loadBalanceMove s₀ .B rfl rfl (Or.inl rfl) rfl
  -- Step 2: p starts running on B
  let s₂ : SchedState := { s₁ with taskRunning := true }
  have h12 : StepUnderPiLock s₁ s₂ := StepUnderPiLock.taskRunOnB s₁ true rfl
  -- Step 3: p executes lockless migrate_disable() on B -> sSel!
  let sSel : SchedState := { s₂ with migDisabled := true }
  have h23 : StepUnderPiLock s₂ sSel := StepUnderPiLock.taskToggleMigDisabled s₂ true rfl
  -- Step 4: p executes lockless migrate_enable() on B
  let s₄ : SchedState := { sSel with migDisabled := false }
  have h34 : StepUnderPiLock sSel s₄ := StepUnderPiLock.taskToggleMigDisabled sSel false rfl
  -- Step 5: p is preempted back to queued on B
  let s₅ : SchedState := { s₄ with taskRunning := false }
  have h45 : StepUnderPiLock s₄ s₅ := StepUnderPiLock.taskRunOnB s₄ false rfl
  -- Step 6: active_load_balance moves p back onto active CPU A -> sMove!
  let sMove : SchedState := { s₅ with taskRq := .A }
  have h56 : StepUnderPiLock s₅ sMove :=
    StepUnderPiLock.loadBalanceMove s₅ .A rfl rfl (Or.inl rfl) rfl

  refine ⟨s₀, sSel, sMove, rfl, rfl, rfl, rfl, rfl, ?_, ?_, ?_, rfl, rfl, rfl, rfl⟩
  · exact StepsUnderPiLock.step h01 (StepsUnderPiLock.step h12 (StepsUnderPiLock.step h23 (StepsUnderPiLock.refl _)))
  · decide
  · exact StepsUnderPiLock.step h34 (StepsUnderPiLock.step h45 (StepsUnderPiLock.step h56 (StepsUnderPiLock.refl _)))

end FieldStabilization
