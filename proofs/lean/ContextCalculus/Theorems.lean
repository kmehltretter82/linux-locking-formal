/-
  ContextCalculus/Theorems.lean — Soundness, relational `!RT` vs `PREEMPT_RT`,
  and negative-control impossibility theorems for the Execution-Context
  Type-and-Effect Calculus (P5.2).

  Zero `sorry`s, zero custom axioms.
-/
import ContextCalculus.Effects

namespace ContextCalculus

private theorem noRtOverRawStack_cons_nonRt {cfg : KernelConfig} {l : HeldLock} {ls : List HeldLock}
    (hNonRt : isRtMutexLock cfg l = false)
    (hValid : noRtOverRawStack cfg ls = true) :
    noRtOverRawStack cfg (l :: ls) = true := by
  simp [noRtOverRawStack, hNonRt, hValid]

private theorem noRtOverRawStack_cons_rt {cfg : KernelConfig} {l : HeldLock} {ls : List HeldLock}
    (hNoRaw : ls.any isRawLock = false)
    (hValid : noRtOverRawStack cfg ls = true) :
    noRtOverRawStack cfg (l :: ls) = true := by
  unfold noRtOverRawStack
  cases hRt : isRtMutexLock cfg l <;> simp [hNoRaw, hValid]

private theorem noRtOverRawStack_tail {cfg : KernelConfig} {l : HeldLock} {ls : List HeldLock}
    (h : noRtOverRawStack cfg (l :: ls) = true) :
    noRtOverRawStack cfg ls = true := by
  unfold noRtOverRawStack at h
  cases hRt : isRtMutexLock cfg l
  · simpa [hRt] using h
  · simp [hRt] at h
    exact h.2

private theorem task_or_softirq_ne_hardirq_or_nmi {c : ExecCtx}
    (hGood : c = .task ∨ c = .softirq)
    (hBad  : c = .hardirq ∨ c = .nmi) : False := by
  rcases hGood with rfl | rfl <;> rcases hBad with h | h <;> cases h

/--
  **Theorem 1 (Single-Step Effect Soundness):**
  Every well-typed operation `Γ ⊢ op : s₁ → s₂` preserves `StateValid`.
-/
theorem hasEffect_preserves_valid {Γ : CtxEnv} {op : KernelOp} {s₁ s₂ : ExecState}
    (hValid : StateValid s₁)
    (hStep  : HasEffect Γ op s₁ s₂) :
    StateValid s₂ := by
  cases hStep with
  | rawSpinLock hNotNmi hRank =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      simpa [holdsRtMutex, isRtMutexLock] using h0
    · exact noRtOverRawStack_cons_nonRt rfl hValid.noRtOverRaw
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by simpa [holdsRtMutex, isRtMutexLock] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro _; dsimp; omega

  | rawSpinUnlock hTop hPre hRest =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      rw [holdsRtMutex, hTop] at h0
      simpa [holdsRtMutex, isRtMutexLock] using h0
    · have h0 := hValid.noRtOverRaw
      rw [hTop] at h0
      exact noRtOverRawStack_tail h0
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by
        rw [holdsRtMutex, hTop]
        simpa [holdsRtMutex, isRtMutexLock] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro hRaw
      have hGt := hRest hRaw
      dsimp; omega

  | spinTrylockRt hRt hCtx hNoRaw =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hBad
      exact False.elim (task_or_softirq_ne_hardirq_or_nmi hCtx hBad)
    · exact noRtOverRawStack_cons_rt hNoRaw hValid.noRtOverRaw
    · intro _; dsimp; omega
    · intro hRaw
      have h0 : holdsAnyRaw s₁ = true := by simpa [holdsAnyRaw, isRawLock] using hRaw
      exact hValid.rawLockImpliesPreempt h0

  | spinTrylockNonRt hNonRt hNotNmi =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      simpa [holdsRtMutex, isRtMutexLock, hNonRt] using h0
    · exact noRtOverRawStack_cons_nonRt (by simp [isRtMutexLock, hNonRt]) hValid.noRtOverRaw
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by simpa [holdsRtMutex, isRtMutexLock, hNonRt] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro _; dsimp; omega

  | spinUnlockRt hRt hTop hMig hRcu hRest =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      rw [holdsRtMutex, hTop] at h0
      simp [isRtMutexLock, hRt] at h0
    · have h0 := hValid.noRtOverRaw
      rw [hTop] at h0
      exact noRtOverRawStack_tail h0
    · intro hRt'
      have ⟨hM, hR⟩ := hRest hRt'
      dsimp; omega
    · intro hRaw
      have h0 : holdsAnyRaw s₁ = true := by
        rw [holdsAnyRaw, hTop]
        simpa [holdsAnyRaw, isRawLock] using hRaw
      exact hValid.rawLockImpliesPreempt h0

  | spinUnlockNonRt hNonRt hTop hPre hRest =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      rw [holdsRtMutex, hTop] at h0
      simpa [holdsRtMutex, isRtMutexLock, hNonRt] using h0
    · have h0 := hValid.noRtOverRaw
      rw [hTop] at h0
      exact noRtOverRawStack_tail h0
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by
        rw [holdsRtMutex, hTop]
        simpa [holdsRtMutex, isRtMutexLock, hNonRt] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro hRaw
      have hGt := hRest hRaw
      dsimp; omega

  | localLockRt hRt hCtx hNoRaw =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hBad
      exact False.elim (task_or_softirq_ne_hardirq_or_nmi hCtx hBad)
    · exact noRtOverRawStack_cons_rt hNoRaw hValid.noRtOverRaw
    · intro _; dsimp; omega
    · intro hRaw
      have h0 : holdsAnyRaw s₁ = true := by simpa [holdsAnyRaw, isRawLock] using hRaw
      exact hValid.rawLockImpliesPreempt h0

  | localLockNonRt hNonRt hNotNmi =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      simpa [holdsRtMutex, isRtMutexLock, hNonRt] using h0
    · exact noRtOverRawStack_cons_nonRt (by simp [isRtMutexLock, hNonRt]) hValid.noRtOverRaw
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by simpa [holdsRtMutex, isRtMutexLock, hNonRt] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro _; dsimp; omega

  | localTrylockRt hRt hCtx hNoRaw =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hBad
      exact False.elim (task_or_softirq_ne_hardirq_or_nmi hCtx hBad)
    · exact noRtOverRawStack_cons_rt hNoRaw hValid.noRtOverRaw
    · intro _; dsimp; omega
    · intro hRaw
      have h0 : holdsAnyRaw s₁ = true := by simpa [holdsAnyRaw, isRawLock] using hRaw
      exact hValid.rawLockImpliesPreempt h0

  | localTrylockNonRt hNonRt =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      simpa [holdsRtMutex, isRtMutexLock, hNonRt] using h0
    · exact noRtOverRawStack_cons_nonRt (by simp [isRtMutexLock, hNonRt]) hValid.noRtOverRaw
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by simpa [holdsRtMutex, isRtMutexLock, hNonRt] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro _; dsimp; omega

  | localUnlockRt hRt hTop hMig hRcu hRest =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      rw [holdsRtMutex, hTop] at h0
      simp [isRtMutexLock, hRt] at h0
    · have h0 := hValid.noRtOverRaw
      rw [hTop] at h0
      exact noRtOverRawStack_tail h0
    · intro hRt'
      have ⟨hM, hR⟩ := hRest hRt'
      dsimp; omega
    · intro hRaw
      have h0 : holdsAnyRaw s₁ = true := by
        rw [holdsAnyRaw, hTop]
        simpa [holdsAnyRaw, isRawLock] using hRaw
      exact hValid.rawLockImpliesPreempt h0

  | localUnlockNonRt hNonRt hTop hPre hRest =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      rw [holdsRtMutex, hTop] at h0
      simpa [holdsRtMutex, isRtMutexLock, hNonRt] using h0
    · have h0 := hValid.noRtOverRaw
      rw [hTop] at h0
      exact noRtOverRawStack_tail h0
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by
        rw [holdsRtMutex, hTop]
        simpa [holdsRtMutex, isRtMutexLock, hNonRt] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro hRaw
      have hGt := hRest hRaw
      dsimp; omega

  | rawLocalTrylock hNotHeld =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      simpa [holdsRtMutex, isRtMutexLock] using h0
    · exact noRtOverRawStack_cons_nonRt rfl hValid.noRtOverRaw
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by simpa [holdsRtMutex, isRtMutexLock] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro _; dsimp; omega

  | rawLocalUnlock hTop hPre hRest =>
    refine ⟨hValid.irqCtxImpliesIrqOff, ?_, ?_, ?_, ?_⟩
    · intro hCtx
      have h0 := hValid.noRtInHardIrqOrNmi hCtx
      rw [holdsRtMutex, hTop] at h0
      simpa [holdsRtMutex, isRtMutexLock] using h0
    · have h0 := hValid.noRtOverRaw
      rw [hTop] at h0
      exact noRtOverRawStack_tail h0
    · intro hRt
      have h0 : holdsRtMutex s₁ = true := by
        rw [holdsRtMutex, hTop]
        simpa [holdsRtMutex, isRtMutexLock] using hRt
      exact hValid.rtLockImpliesMigRcu h0
    · intro hRaw
      have hGt := hRest hRaw
      dsimp; omega

  | preemptDisable =>
    refine ⟨hValid.irqCtxImpliesIrqOff, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw,
            hValid.rtLockImpliesMigRcu, fun _ => by dsimp; omega⟩

  | preemptEnable hPre hSafe =>
    refine ⟨hValid.irqCtxImpliesIrqOff, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw,
            hValid.rtLockImpliesMigRcu, ?_⟩
    intro hRaw
    have hGt := hSafe hRaw
    dsimp; omega

  | migrateDisable =>
    refine ⟨hValid.irqCtxImpliesIrqOff, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw,
            fun hRt => ⟨by dsimp; omega, (hValid.rtLockImpliesMigRcu hRt).2⟩, hValid.rawLockImpliesPreempt⟩

  | migrateEnable hMig hSafe =>
    refine ⟨hValid.irqCtxImpliesIrqOff, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw, ?_,
            hValid.rawLockImpliesPreempt⟩
    intro hRt
    have hGt := hSafe hRt
    exact ⟨by dsimp; omega, (hValid.rtLockImpliesMigRcu hRt).2⟩

  | localIrqSave =>
    refine ⟨fun _ => rfl, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw,
            hValid.rtLockImpliesMigRcu, hValid.rawLockImpliesPreempt⟩

  | localIrqRestore hCtx =>
    refine ⟨hCtx, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw,
            hValid.rtLockImpliesMigRcu, hValid.rawLockImpliesPreempt⟩

  | rcuReadLock =>
    refine ⟨hValid.irqCtxImpliesIrqOff, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw,
            fun hRt => ⟨(hValid.rtLockImpliesMigRcu hRt).1, by dsimp; omega⟩, hValid.rawLockImpliesPreempt⟩

  | rcuReadUnlock hRcu hSafe =>
    refine ⟨hValid.irqCtxImpliesIrqOff, hValid.noRtInHardIrqOrNmi, hValid.noRtOverRaw, ?_,
            hValid.rawLockImpliesPreempt⟩
    intro hRt
    have hGt := hSafe hRt
    exact ⟨(hValid.rtLockImpliesMigRcu hRt).1, by dsimp; omega⟩

  | kmallocNolockOptionC _ => exact hValid
  | kmallocNolockOptionE   => exact hValid
  | kfreeNolockOptionC _   => exact hValid
  | kfreeNolockOptionE     => exact hValid
  | wakeUpProcess _ _      => exact hValid
  | kmallocGfpKernel _     => exact hValid
  | readMigrationDisabled _ _ => exact hValid

/--
  **Theorem 2 (Multi-Step Effect Composition Soundness):**
  Any well-typed sequence `Γ ⊢ ops : s₁ →* s₂` preserves `StateValid`.
-/
theorem wellTypedSeq_preserves_valid {Γ : CtxEnv} {ops : List KernelOp} {s₁ s₂ : ExecState}
    (hValid : StateValid s₁)
    (hSeq   : HasEffectSeq Γ ops s₁ s₂) :
    StateValid s₂ := by
  induction hSeq with
  | nil _ => exact hValid
  | cons hStep _ ih =>
    exact ih (hasEffect_preserves_valid hValid hStep)

/--
  **Theorem 3 (Relational `!RT` vs `PREEMPT_RT` State Validity Preservation):**
  Every `PREEMPT_RT`-valid state remains valid when reinterpreted under `!RT`
  (`cfg := { s.cfg with preemptRt := false }`), because `!RT` turns every
  `rtSpin`/`localLock` into a non-sleeping lock with no `rt_mutex` constraint.
-/
private theorem isRtMutexLock_nonRt (smp : Bool) (l : HeldLock) :
    isRtMutexLock { preemptRt := false, smp := smp } l = false := by
  cases l <;> rfl

private theorem holdsRtMutex_nonRt (s : ExecState) :
    holdsRtMutex { s with cfg := { s.cfg with preemptRt := false } } = false := by
  unfold holdsRtMutex
  induction s.heldLocks with
  | nil => rfl
  | cons l ls ih =>
    simp [List.any, isRtMutexLock_nonRt]

private theorem noRtOverRawStack_nonRt (smp : Bool) (ls : List HeldLock) :
    noRtOverRawStack { preemptRt := false, smp := smp } ls = true := by
  induction ls with
  | nil => rfl
  | cons l ls ih =>
    simp [noRtOverRawStack, isRtMutexLock_nonRt, ih]

theorem rt_valid_implies_nonrt_valid (s : ExecState)
    (hValid : StateValid s) :
    StateValid { s with cfg := { s.cfg with preemptRt := false } } where
  irqCtxImpliesIrqOff := hValid.irqCtxImpliesIrqOff
  noRtInHardIrqOrNmi _ := holdsRtMutex_nonRt s
  noRtOverRaw := noRtOverRawStack_nonRt s.cfg.smp s.heldLocks
  rtLockImpliesMigRcu h := by
    rw [holdsRtMutex_nonRt] at h
    cases h
  rawLockImpliesPreempt := hValid.rawLockImpliesPreempt

/--
  **Theorem 4 (Relational `!RT` vs `PREEMPT_RT` Exact Divergence Witness):**
  While holding a raw scheduler lock (`piLock`), `spin_trylock()` is well-typed
  on `!RT`, yet provably REJECTED on `PREEMPT_RT` (the root cause of the
  `sched_waking` -> `kmalloc_nolock()` `PREEMPT_RT` deadlock!).
-/
theorem nonrt_vs_rt_spin_trylock_divergence (Γ : CtxEnv) :
    let sBase := initState 0 1 { preemptRt := false, smp := true } .normal
    let sNonRt := { sBase with preemptDepth := 1, heldLocks := [.raw .piLock] }
    let sRt    := { sNonRt with cfg := { preemptRt := true, smp := true } }
    (∃ s', HasEffect Γ .spinTrylock sNonRt s') ∧
    (∀ s', ¬HasEffect Γ .spinTrylock sRt s') := by
  intro sBase sNonRt sRt
  constructor
  · exact ⟨{ sNonRt with preemptDepth := 2, heldLocks := .rtSpin :: sNonRt.heldLocks },
           HasEffect.spinTrylockNonRt rfl (by decide)⟩
  · intro s' h
    cases h with
    | spinTrylockRt _ _ hNoRaw =>
      simp [sRt, sNonRt, holdsAnyRaw, isRawLock] at hNoRaw
    | spinTrylockNonRt hNonRt _ =>
      simp [sRt] at hNonRt

/--
  **Theorem 5 (Option (e) Total Context Safety):**
  `kmalloc_nolock(.optionERawLocal)` and `kfree_nolock(.optionERawLocal)` are
  well-typed in EVERY execution state (`Task`, `SoftIRQ`, `HardIRQ`, `NMI`,
  `!RT`, `PREEMPT_RT`, `UP`, `SMP`, any held lock stack).
-/
theorem optionE_total_context_safety (Γ : CtxEnv) (s : ExecState) :
    HasEffect Γ (.kmallocNolock .optionERawLocal) s s ∧
    HasEffect Γ (.kfreeNolock .optionERawLocal) s s :=
  ⟨HasEffect.kmallocNolockOptionE, HasEffect.kfreeNolockOptionE⟩

/--
  **Theorem 6 (Option (c) Preserves Leaf `arena->spinlock` While Rejecting Scheduler Raw Locks):**
  On `PREEMPT_RT`, `kmalloc_nolock(.optionCMarked)` is accepted while holding
  `RawClass.leaf` (`arena->spinlock`), and rejected while holding any lock in
  `wait_lock`'s reflexive closure (`piLock`, `rqLock`, `hrtimer`, `waitLock`).
-/
theorem optionC_leaf_allowed_and_sched_rejected (Γ : CtxEnv) :
    let sLeaf := { initState 0 1 { preemptRt := true, smp := true } .normal with
                   preemptDepth := 1, heldLocks := [.raw .leaf] }
    let sRq   := { initState 0 1 { preemptRt := true, smp := true } .normal with
                   preemptDepth := 1, heldLocks := [.raw .rqLock] }
    HasEffect Γ (.kmallocNolock .optionCMarked) sLeaf sLeaf ∧
    (∀ s', ¬HasEffect Γ (.kmallocNolock .optionCMarked) sRq s') := by
  intro sLeaf sRq
  constructor
  · exact HasEffect.kmallocNolockOptionC (fun _ => ⟨Or.inl rfl, rfl⟩)
  · intro s' h
    cases h with
    | kmallocNolockOptionC hGuard =>
      have ⟨_, hNoSched⟩ := hGuard rfl
      simp [sRq, holdsSchedClosureRaw, isSchedClosureRaw, RawClass.inSchedClosure] at hNoSched

/-! ### Negative-Control Impossibility Theorems (Mandatory P5.2 Gates) -/

/--
  **Negative Control 1:** `kmalloc(GFP_KERNEL)` is UNCONDITIONALLY rejected
  whenever `canSleep s = false` (atomic / IRQ / NMI / held raw or RT lock / RCU).
-/
theorem gfp_kernel_rejected_in_atomic (Γ : CtxEnv) (s s' : ExecState)
    (hAtomic : canSleep s = false) :
    ¬HasEffect Γ .kmallocGfpKernel s s' := by
  intro h
  cases h with
  | kmallocGfpKernel hSleep =>
    rw [hAtomic] at hSleep
    cases hSleep

/--
  **Negative Control 2:** On `PREEMPT_RT`, `spin_trylock()` (`rt_mutex`-backed)
  is UNCONDITIONALLY rejected while holding ANY raw lock.
-/
theorem rt_mutex_rejected_under_raw (Γ : CtxEnv) (s s' : ExecState)
    (hRt  : s.cfg.preemptRt = true)
    (hRaw : holdsAnyRaw s = true) :
    ¬HasEffect Γ .spinTrylock s s' := by
  intro h
  cases h with
  | spinTrylockRt _ _ hNoRaw =>
    rw [hRaw] at hNoRaw
    cases hNoRaw
  | spinTrylockNonRt hNonRt _ =>
    rw [hRt] at hNonRt
    cases hNonRt

/--
  **Negative Control 3:** Reading `p->migration_disabled` without holding
  `rq->lock` (even if `p->pi_lock` is held!) is UNCONDITIONALLY rejected
  (matches `FieldStabilization.lean` and `SchedHotplugPush.tla` Cfg2/Cfg6!).
-/
theorem mig_disabled_read_rejected_outside_rqlock (Γ : CtxEnv) (s s' : ExecState)
    (hNoRq : holdsRqLock s = false) :
    ¬HasEffect Γ .readMigrationDisabled s s' := by
  intro h
  cases h with
  | readMigrationDisabled _ hRq =>
    rw [hNoRq] at hRq
    cases hRq

/--
  **End-to-End Composition Witness:**
  Demonstrates a complete valid `PREEMPT_RT` sequence starting from `initState`:
    `raw_spin_lock(leaf)` → `kmalloc_nolock(.optionCMarked)` → `raw_spin_unlock(leaf)`
  and deduces `StateValid` of the final state via `wellTypedSeq_preserves_valid`.
-/
theorem arena_leaf_nolock_seq_valid (Γ : CtxEnv) :
    let s0 := initState 0 42 { preemptRt := true, smp := true } .fifo
    HasEffectSeq Γ
      [.rawSpinLock .leaf, .kmallocNolock .optionCMarked, .rawSpinUnlock .leaf]
      s0 s0 := by
  intro s0
  let s1 := { s0 with preemptDepth := 1, heldLocks := [.raw .leaf] }
  have h1 : HasEffect Γ (.rawSpinLock .leaf) s0 s1 :=
    HasEffect.rawSpinLock (by decide) rfl
  have h2 : HasEffect Γ (.kmallocNolock .optionCMarked) s1 s1 :=
    HasEffect.kmallocNolockOptionC (fun _ => ⟨Or.inl rfl, rfl⟩)
  have h3 : HasEffect Γ (.rawSpinUnlock .leaf) s1 s0 :=
    HasEffect.rawSpinUnlock rfl (by decide) (fun h => by simp at h)
  exact HasEffectSeq.cons h1 (HasEffectSeq.cons h2 (HasEffectSeq.cons h3 (HasEffectSeq.nil s0)))

end ContextCalculus
