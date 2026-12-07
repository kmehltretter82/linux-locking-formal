/-
  ParameterizedAllocator.lean — Unbounded N-CPU / M-object parameterized
  conservation, mutual-exclusion, and linearization theorems discharging the
  fixed-CPU/fixed-object bounds of `SlubNolock.tla`, `SlubNolockRefined.tla`,
  and `PerCpuPages.tla` (P6.8).

  Zero `sorry`s, zero custom axioms.
-/

namespace ParameterizedAllocator

/-- Context executing on a CPU (`Task`, `HardIRQ`, or `NMI`). -/
inductive Ctx where
  | task
  | hardirq
  | nmi
  deriving DecidableEq, Repr

/-- Unique disjoint pool location of an object across arbitrary `N` CPUs. -/
inductive PoolLoc (CPU : Type) where
  | perCpuMain  (c : CPU)
  | perCpuSpare (c : CPU)
  | rcuSheaf
  | barn
  | deferred
  | live
  deriving DecidableEq, Repr

/-- Parameterized allocator state over arbitrary `CPU` and `Obj` types. -/
structure AllocState (CPU Obj : Type) where
  loc       : Obj → PoolLoc CPU
  lockOwner : CPU → Option Ctx
  cpuOnline : CPU → Bool
  users     : CPU → List Ctx

/-- Well-formedness invariant across arbitrary `N` CPUs and `M` objects. -/
structure WellFormed {CPU Obj : Type} (s : AllocState CPU Obj) : Prop where
  /-- Every per-CPU critical section has at most one active context (`users c`). -/
  singleOwnerLock : ∀ c : CPU,
    match s.lockOwner c with
    | none     => s.users c = []
    | some ctx => s.users c = [ctx]
  /-- No offline CPU retains objects in its per-CPU main/spare sheaf or holds its lock. -/
  hotplugDrained : ∀ c : CPU, s.cpuOnline c = false →
    s.lockOwner c = none ∧
    ∀ o : Obj, s.loc o ≠ .perCpuMain c ∧ s.loc o ≠ .perCpuSpare c

/--
  Functional representation `loc : Obj → PoolLoc CPU` directly witnesses that
  every object `o : Obj` is in EXACTLY ONE pool (disjointness + conservation).
-/
theorem unique_pool_conservation {CPU Obj : Type} (s : AllocState CPU Obj)
    (o : Obj) (p₁ p₂ : PoolLoc CPU)
    (h1 : s.loc o = p₁) (h2 : s.loc o = p₂) : p₁ = p₂ :=
  h1.symm.trans h2

/-- Helper updating a single key in a function. -/
def update [DecidableEq α] (f : α → β) (k : α) (v : β) : α → β :=
  fun x => if x = k then v else f x

private theorem update_eq [DecidableEq α] (f : α → β) (k : α) (v : β) :
    update f k v k = v := by
  simp [update]

private theorem update_ne [DecidableEq α] (f : α → β) {k x : α} (v : β) (h : x ≠ k) :
    update f k v x = f x := by
  simp [update, h]

/-- Drain helper used by CPU hotplug teardown on offline CPU `c`. -/
def drainCpuLoc {CPU : Type} [DecidableEq CPU] (c : CPU) : PoolLoc CPU → PoolLoc CPU
  | .perCpuMain d  => if d = c then .barn else .perCpuMain d
  | .perCpuSpare d => if d = c then .barn else .perCpuSpare d
  | other          => other

/-- Parameterized allocator protocol transitions over arbitrary `CPU` and `Obj`. -/
inductive Step {CPU Obj : Type} [DecidableEq CPU] [DecidableEq Obj] :
    AllocState CPU Obj → AllocState CPU Obj → Prop where

  | tryAcquire {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx)
      (hOnline : s.cpuOnline c = true)
      (hFree   : s.lockOwner c = none) :
      Step s { s with
        lockOwner := update s.lockOwner c (some ctx)
        users     := update s.users c [ctx] }

  | release {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx)
      (hHeld : s.lockOwner c = some ctx) :
      Step s { s with
        lockOwner := update s.lockOwner c none
        users     := update s.users c [] }

  | allocFromMain {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx) (o : Obj)
      (hHeld : s.lockOwner c = some ctx)
      (hIn   : s.loc o = .perCpuMain c) :
      Step s { s with
        loc       := update s.loc o .live
        lockOwner := update s.lockOwner c none
        users     := update s.users c [] }

  | freeToMain {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx) (o : Obj)
      (hOnline : s.cpuOnline c = true)
      (hHeld   : s.lockOwner c = some ctx)
      (hLive   : s.loc o = .live) :
      Step s { s with
        loc       := update s.loc o (.perCpuMain c)
        lockOwner := update s.lockOwner c none
        users     := update s.users c [] }

  | freeDefer {s : AllocState CPU Obj} (o : Obj)
      (hLive : s.loc o = .live) :
      Step s { s with loc := update s.loc o .deferred }

  | refillFromBarn {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx) (o : Obj)
      (hOnline : s.cpuOnline c = true)
      (hHeld   : s.lockOwner c = some ctx)
      (hBarn   : s.loc o = .barn) :
      Step s { s with loc := update s.loc o (.perCpuMain c) }

  | spillToSpare {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx) (o : Obj)
      (hOnline : s.cpuOnline c = true)
      (hHeld   : s.lockOwner c = some ctx)
      (hMain   : s.loc o = .perCpuMain c) :
      Step s { s with loc := update s.loc o (.perCpuSpare c) }

  | retireSpareToRcu {s : AllocState CPU Obj} (c : CPU) (ctx : Ctx) (o : Obj)
      (hHeld  : s.lockOwner c = some ctx)
      (hSpare : s.loc o = .perCpuSpare c) :
      Step s { s with loc := update s.loc o .rcuSheaf }

  | completeRcu {s : AllocState CPU Obj} (o : Obj)
      (hRcu : s.loc o = .rcuSheaf) :
      Step s { s with loc := update s.loc o .barn }

  | drainDeferred {s : AllocState CPU Obj} (o : Obj)
      (hDef : s.loc o = .deferred) :
      Step s { s with loc := update s.loc o .barn }

  | hotplugOffline {s : AllocState CPU Obj} (c : CPU)
      (hOnline  : s.cpuOnline c = true)
      (hNoLock  : s.lockOwner c = none) :
      Step s { s with
        cpuOnline := update s.cpuOnline c false
        loc       := fun o => drainCpuLoc c (s.loc o) }

inductive Steps {CPU Obj : Type} [DecidableEq CPU] [DecidableEq Obj] :
    AllocState CPU Obj → AllocState CPU Obj → Prop where
  | refl (s : AllocState CPU Obj) : Steps s s
  | step {s₁ s₂ s₃ : AllocState CPU Obj} : Step s₁ s₂ → Steps s₂ s₃ → Steps s₁ s₃

private theorem drainCpuLoc_not_on_self {CPU : Type} [DecidableEq CPU] (c : CPU) (p : PoolLoc CPU) :
    drainCpuLoc c p ≠ .perCpuMain c ∧ drainCpuLoc c p ≠ .perCpuSpare c := by
  cases p with
  | perCpuMain e =>
    by_cases h : e = c
    · subst h; simp [drainCpuLoc]
    · simp only [drainCpuLoc, h, ↓reduceIte]
      exact ⟨(fun heq => by injection heq with he; exact h he), (fun heq => by cases heq)⟩
  | perCpuSpare e =>
    by_cases h : e = c
    · subst h; simp [drainCpuLoc]
    · simp only [drainCpuLoc, h, ↓reduceIte]
      exact ⟨(fun heq => by cases heq), (fun heq => by injection heq with he; exact h he)⟩
  | rcuSheaf => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
  | barn     => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
  | deferred => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
  | live     => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩

private theorem drainCpuLoc_preserves_other_drained {CPU : Type} [DecidableEq CPU]
    (c d : CPU) (p : PoolLoc CPU)
    (hNM : p ≠ .perCpuMain d) (hNS : p ≠ .perCpuSpare d) :
    drainCpuLoc c p ≠ .perCpuMain d ∧ drainCpuLoc c p ≠ .perCpuSpare d := by
  cases p with
  | perCpuMain e =>
    by_cases h : e = c
    · subst h; simp [drainCpuLoc]
    · simp only [drainCpuLoc, h, ↓reduceIte]
      exact ⟨hNM, (fun heq => by cases heq)⟩
  | perCpuSpare e =>
    by_cases h : e = c
    · subst h; simp [drainCpuLoc]
    · simp only [drainCpuLoc, h, ↓reduceIte]
      exact ⟨(fun heq => by cases heq), hNS⟩
  | rcuSheaf => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
  | barn     => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
  | deferred => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
  | live     => exact ⟨(fun h => by cases h), (fun h => by cases h)⟩

/-- **Theorem 1:** Every parameterized allocator step preserves `WellFormed`
    for ARBITRARY `N` CPUs and `M` objects. -/
theorem step_preserves_wellFormed {CPU Obj : Type} [DecidableEq CPU] [DecidableEq Obj]
    {s₁ s₂ : AllocState CPU Obj}
    (hWf   : WellFormed s₁)
    (hStep : Step s₁ s₂) :
    WellFormed s₂ := by
  cases hStep with
  | tryAcquire c ctx hOnline _ =>
    refine ⟨?_, ?_⟩
    · intro d; dsimp only
      by_cases hdc : d = c
      · subst hdc; simp [update_eq]
      · simp only [update_ne _ _ hdc]; exact hWf.singleOwnerLock d
    · intro d hOff; dsimp only at hOff ⊢
      have hdc : d ≠ c := by intro h; subst h; rw [hOnline] at hOff; cases hOff
      have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
      exact ⟨(by rw [update_ne _ _ hdc]; exact hL), hO⟩

  | release c _ _ =>
    refine ⟨?_, ?_⟩
    · intro d; dsimp only
      by_cases hdc : d = c
      · subst hdc; simp [update_eq]
      · simp only [update_ne _ _ hdc]; exact hWf.singleOwnerLock d
    · intro d hOff; dsimp only at hOff ⊢
      have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
      refine ⟨?_, hO⟩
      by_cases hdc : d = c
      · subst hdc; exact update_eq _ _ _
      · rw [update_ne _ _ hdc]; exact hL

  | allocFromMain c _ o _ _ =>
    refine ⟨?_, ?_⟩
    · intro d; dsimp only
      by_cases hdc : d = c
      · subst hdc; simp [update_eq]
      · simp only [update_ne _ _ hdc]; exact hWf.singleOwnerLock d
    · intro d hOff; dsimp only at hOff ⊢
      have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
      refine ⟨?_, ?_⟩
      · by_cases hdc : d = c
        · subst hdc; exact update_eq _ _ _
        · rw [update_ne _ _ hdc]; exact hL
      · intro x
        by_cases hxo : x = o
        · subst hxo; rw [update_eq]; exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
        · rw [update_ne _ _ hxo]; exact hO x

  | freeToMain c _ o hOnline _ _ =>
    refine ⟨?_, ?_⟩
    · intro d; dsimp only
      by_cases hdc : d = c
      · subst hdc; simp [update_eq]
      · simp only [update_ne _ _ hdc]; exact hWf.singleOwnerLock d
    · intro d hOff; dsimp only at hOff ⊢
      have hdc : d ≠ c := by intro h; subst h; rw [hOnline] at hOff; cases hOff
      have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
      refine ⟨(by rw [update_ne _ _ hdc]; exact hL), ?_⟩
      intro x
      by_cases hxo : x = o
      · subst hxo; rw [update_eq]
        exact ⟨(fun h => by injection h with hc; exact hdc hc.symm), (fun h => by cases h)⟩
      · rw [update_ne _ _ hxo]; exact hO x

  | freeDefer o _ =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
    refine ⟨hL, ?_⟩
    intro x
    by_cases hxo : x = o
    · subst hxo; rw [update_eq]; exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
    · rw [update_ne _ _ hxo]; exact hO x

  | refillFromBarn c _ o hOnline _ _ =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    have hdc : d ≠ c := by intro h; subst h; rw [hOnline] at hOff; cases hOff
    have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
    refine ⟨hL, ?_⟩
    intro x
    by_cases hxo : x = o
    · subst hxo; rw [update_eq]
      exact ⟨(fun h => by injection h with hc; exact hdc hc.symm), (fun h => by cases h)⟩
    · rw [update_ne _ _ hxo]; exact hO x

  | spillToSpare c _ o hOnline _ _ =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    have hdc : d ≠ c := by intro h; subst h; rw [hOnline] at hOff; cases hOff
    have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
    refine ⟨hL, ?_⟩
    intro x
    by_cases hxo : x = o
    · subst hxo; rw [update_eq]
      exact ⟨(fun h => by cases h), (fun h => by injection h with hc; exact hdc hc.symm)⟩
    · rw [update_ne _ _ hxo]; exact hO x

  | retireSpareToRcu _ _ o _ _ =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
    refine ⟨hL, ?_⟩
    intro x
    by_cases hxo : x = o
    · subst hxo; rw [update_eq]; exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
    · rw [update_ne _ _ hxo]; exact hO x

  | completeRcu o _ =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
    refine ⟨hL, ?_⟩
    intro x
    by_cases hxo : x = o
    · subst hxo; rw [update_eq]; exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
    · rw [update_ne _ _ hxo]; exact hO x

  | drainDeferred o _ =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
    refine ⟨hL, ?_⟩
    intro x
    by_cases hxo : x = o
    · subst hxo; rw [update_eq]; exact ⟨(fun h => by cases h), (fun h => by cases h)⟩
    · rw [update_ne _ _ hxo]; exact hO x

  | hotplugOffline c _ hNoLock =>
    refine ⟨hWf.singleOwnerLock, ?_⟩
    intro d hOff; dsimp only at hOff ⊢
    by_cases hdc : d = c
    · subst hdc
      exact ⟨hNoLock, fun x => drainCpuLoc_not_on_self d (s₁.loc x)⟩
    · rw [update_ne _ _ hdc] at hOff
      have ⟨hL, hO⟩ := hWf.hotplugDrained d hOff
      exact ⟨hL, fun x => drainCpuLoc_preserves_other_drained c d (s₁.loc x) (hO x).1 (hO x).2⟩

/-- **Theorem 2 (Multi-Step Parameterized Safety):**
    Arbitrary-length executions over arbitrary `N` CPUs and `M` objects
    preserve `WellFormed` and mutual exclusion (`(s.users c).length ≤ 1`). -/
theorem steps_preserve_wellFormed {CPU Obj : Type} [DecidableEq CPU] [DecidableEq Obj]
    {s₁ s₂ : AllocState CPU Obj}
    (hWf : WellFormed s₁) (hSteps : Steps s₁ s₂) :
    WellFormed s₂ := by
  induction hSteps with
  | refl _ => exact hWf
  | step h1 _ ih => exact ih (step_preserves_wellFormed hWf h1)

theorem wellFormed_implies_mutex {CPU Obj : Type} {s : AllocState CPU Obj}
    (hWf : WellFormed s) (c : CPU) :
    (s.users c).length ≤ 1 := by
  have h := hWf.singleOwnerLock c
  cases hOwn : s.lockOwner c with
  | none =>
    rw [hOwn] at h
    simp [h]
  | some ctx =>
    rw [hOwn] at h
    simp [h]

/-- **Theorem 3 (Parameterized Alloc Linearization Point):**
    `allocFromMain` strictly transitions `o` from non-live (`perCpuMain c`) to `live`,
    and preserves `loc x` for all `x ≠ o`. -/
theorem alloc_linearizes_fresh {CPU Obj : Type} [DecidableEq CPU] [DecidableEq Obj]
    (s : AllocState CPU Obj) (c : CPU) (o : Obj)
    (hIn : s.loc o = .perCpuMain c) :
    let s' : AllocState CPU Obj :=
      { s with loc := update s.loc o .live
               lockOwner := update s.lockOwner c none
               users := update s.users c [] }
    s.loc o ≠ .live ∧ s'.loc o = .live ∧ ∀ x, x ≠ o → s'.loc x = s.loc x := by
  dsimp only
  refine ⟨?_, ?_, ?_⟩
  · rw [hIn]; intro h; cases h
  · exact update_eq s.loc o .live
  · intro x hne; exact update_ne s.loc .live hne

/-- **Theorem 4 (Parameterized Free Linearization Point):**
    `freeDefer` requires `s.loc o = .live` before the step and produces
    `s'.loc o ≠ .live` after, leaving every `x ≠ o` untouched. -/
theorem free_defer_linearizes_live {CPU Obj : Type} [DecidableEq CPU] [DecidableEq Obj]
    (s : AllocState CPU Obj) (o : Obj)
    (hLive : s.loc o = .live) :
    let s' : AllocState CPU Obj := { s with loc := update s.loc o .deferred }
    s.loc o = .live ∧ s'.loc o ≠ .live ∧ ∀ x, x ≠ o → s'.loc x = s.loc x := by
  dsimp only
  refine ⟨hLive, ?_, ?_⟩
  · rw [update_eq]; intro h; cases h
  · intro x hne; exact update_ne s.loc .deferred hne

end ParameterizedAllocator
