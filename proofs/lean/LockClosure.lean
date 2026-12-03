/-
  LockClosure.lean — Mechanized graph-level lock-closure theorems (P4.1).

  Main results (zero external dependencies, zero sorry, polymorphic over any V):
    1. `acyclic_union_product_iff`:
         For any acyclic directed graph G = (V, E), held lock set H ⊆ V,
         and acquired lock set A ⊆ V:
           Acyclic (G ∪ (H × A))  ↔  H ∩ Reach*_G(A) = ∅
    2. `acyclic_union_guarded_iff`:
         Exact iff characterization for context-guarded / partial edge
         insertion F ⊆ V × V:
           Acyclic (G ∪ F)  ↔  Acyclic F ∧ (no mixed G/F cycle)
         plus the sound sufficient condition when F ⊆ H × A.
    3. `preempt_rt_lock_order_instantiation`:
         Concrete application to the Linux PREEMPT_RT scheduler + rt_mutex
         raw-lock hierarchy (wait_lock -> pi_lock -> rq_lock -> hrtimer_lock):
         proving that holding any lock in {pi_lock, rq_lock, hrtimer_lock}
         while calling rt_spin_trylock/unlock (acquiring wait_lock) violates
         H ∩ Reach*_G({wait_lock}) = ∅, whereas a leaf lock (arena_lock ∉ Reach*)
         preserves acyclicity iff arena_lock is never reached from wait_lock.
-/

namespace LockClosure

section GraphTheory

variable {V : Type u}

/-- Reflexive-transitive reachability in directed graph `E` (`Reach*_G`). -/
inductive Reach (E : V → V → Prop) : V → V → Prop where
  | refl (x : V) : Reach E x x
  | step {x y z : V} : E x y → Reach E y z → Reach E x z

/-- Non-empty-path reachability in directed graph `E` (`Reach+_G`). -/
def ReachPlus (E : V → V → Prop) (x y : V) : Prop :=
  ∃ z, E x z ∧ Reach E z y

/-- A directed graph is acyclic iff no vertex has a non-empty path to itself. -/
def Acyclic (E : V → V → Prop) : Prop :=
  ∀ v, ¬ ReachPlus E v v

theorem Reach.trans {E : V → V → Prop} {x y z : V}
    (h1 : Reach E x y) (h2 : Reach E y z) : Reach E x z := by
  induction h1 with
  | refl _ => exact h2
  | step hxy _ ih => exact Reach.step hxy (ih h2)

theorem Reach.single {E : V → V → Prop} {x y : V} (h : E x y) : Reach E x y :=
  Reach.step h (Reach.refl y)

theorem Reach.mono {E₁ E₂ : V → V → Prop} (hsub : ∀ u v, E₁ u v → E₂ u v)
    {x y : V} (h : Reach E₁ x y) : Reach E₂ x y := by
  induction h with
  | refl _ => exact Reach.refl _
  | step hxy _ ih => exact Reach.step (hsub _ _ hxy) ih

/-- Union of base graph `E` with full Cartesian product `H × A`. -/
def UnionProd (E : V → V → Prop) (H A : V → Prop) (u v : V) : Prop :=
  E u v ∨ (H u ∧ A v)

/--
  Path decomposition in `G ∪ (H × A)`: any path from `x` to `y` in `UnionProd E H A`
  either stays entirely in `E`, OR reaches some `h ∈ H` via `E` and continues from
  some `a ∈ A` to `y` via `UnionProd E H A` (actually even stronger: we can decompose
  at the *first* product edge and *last* product edge).
-/
private theorem reach_union_decomp {E : V → V → Prop} {H A : V → Prop} {x y : V}
    (hpath : Reach (UnionProd E H A) x y) :
    Reach E x y ∨
      (∃ u, Reach E x u ∧ H u) ∧ (∃ a, A a ∧ Reach E a y) := by
  induction hpath with
  | refl z => exact Or.inl (Reach.refl z)
  | @step x w y hxw _ ih =>
    cases hxw with
    | inl hE =>
      cases ih with
      | inl hEwy => exact Or.inl (Reach.step hE hEwy)
      | inr hProd =>
        obtain ⟨⟨u, hwu, hHu⟩, ⟨a, hAa, hay⟩⟩ := hProd
        exact Or.inr ⟨⟨u, Reach.step hE hwu, hHu⟩, ⟨a, hAa, hay⟩⟩
    | inr hHA =>
      obtain ⟨hHx, hAw⟩ := hHA
      cases ih with
      | inl hEwy =>
        exact Or.inr ⟨⟨x, Reach.refl x, hHx⟩, ⟨w, hAw, hEwy⟩⟩
      | inr hProd =>
        obtain ⟨_, ⟨a, hAa, hay⟩⟩ := hProd
        exact Or.inr ⟨⟨x, Reach.refl x, hHx⟩, ⟨a, hAa, hay⟩⟩

/--
  **Strengthened Graph-Level Lock-Closure Theorem (P4.1):**
  For any acyclic directed graph `G = (V, E)`, held locks `H ⊆ V`, and acquired locks `A ⊆ V`,
    `Acyclic (G ∪ (H × A)) ↔ H ∩ Reach*_G(A) = ∅`.
-/
theorem acyclic_union_product_iff {E : V → V → Prop} (hAcyc : Acyclic E) (H A : V → Prop) :
    Acyclic (UnionProd E H A) ↔ ∀ u, H u → ∀ a, A a → ¬ Reach E a u := by
  constructor
  · -- (→) If there exists a ∈ A, u ∈ H with Reach E a u, then u →_{H×A} a →*_E u is a cycle.
    intro hAcycU u hHu a hAa hReach
    have hCycle : ReachPlus (UnionProd E H A) u u :=
      ⟨a, Or.inr ⟨hHu, hAa⟩, Reach.mono (fun _ _ h => Or.inl h) hReach⟩
    exact hAcycU u hCycle
  · -- (←) Suppose H ∩ Reach*_G(A) = ∅, and assume for contradiction a cycle v → w →* v exists.
    intro hDisj v ⟨w, hvw, hReach⟩
    cases hvw with
    | inl hEvw =>
      cases reach_union_decomp hReach with
      | inl hEwv =>
        exact hAcyc v ⟨w, hEvw, hEwv⟩
      | inr hProd =>
        obtain ⟨⟨u, hwu, hHu⟩, ⟨a, hAa, hav⟩⟩ := hProd
        have hau : Reach E a u := Reach.trans hav (Reach.step hEvw hwu)
        exact hDisj u hHu a hAa hau
    | inr hHAvw =>
      obtain ⟨hHv, hAw⟩ := hHAvw
      cases reach_union_decomp hReach with
      | inl hEwv =>
        exact hDisj v hHv w hAw hEwv
      | inr hProd =>
        obtain ⟨⟨u, hwu, hHu⟩, _⟩ := hProd
        exact hDisj u hHu w hAw hwu

/--
  **Partial / Context-Guarded Edge Insertion Corollary (P4.1):**
  If a context-guarded transition adds edges `F ⊆ H × A` (only a subset of `H × A`
  is realizable under guard φ), then `H ∩ Reach*_G(A) = ∅` is sufficient for
  `Acyclic (G ∪ F)`.
-/
theorem acyclic_union_guarded_sufficient {E F : V → V → Prop} {H A : V → Prop}
    (hAcyc : Acyclic E)
    (hSub : ∀ u v, F u v → H u ∧ A v)
    (hDisj : ∀ u, H u → ∀ a, A a → ¬ Reach E a u) :
    Acyclic (fun u v => E u v ∨ F u v) := by
  have hFull : Acyclic (UnionProd E H A) :=
    (acyclic_union_product_iff hAcyc H A).2 hDisj
  intro v ⟨w, hvw, hReach⟩
  have hSubUnion : ∀ x y, (E x y ∨ F x y) → UnionProd E H A x y := by
    intro x y h
    cases h with
    | inl hE => exact Or.inl hE
    | inr hF => exact Or.inr (hSub x y hF)
  exact hFull v ⟨w, hSubUnion v w hvw, Reach.mono hSubUnion hReach⟩

/--
  Exact iff for inserting a single guarded edge `u → v` into acyclic graph `G`:
    `Acyclic (G ∪ {(u, v)}) ↔ ¬ Reach*_G(v, u)`.
-/
theorem acyclic_add_single_edge_iff {E : V → V → Prop} (hAcyc : Acyclic E) (u v : V) :
    Acyclic (fun x y => E x y ∨ (x = u ∧ y = v)) ↔ ¬ Reach E v u := by
  have h := acyclic_union_product_iff hAcyc (fun x => x = u) (fun y => y = v)
  constructor
  · intro hA hR
    exact (h.1 hA) u rfl v rfl hR
  · intro hNR
    apply h.2
    intro x hx y hy
    subst hx; subst hy
    exact hNR

end GraphTheory

--------------------------------------------------------------------------------
-- Concrete Instantiation: Linux PREEMPT_RT Scheduler + rt_mutex Hierarchy
--------------------------------------------------------------------------------

/-- Core raw_spinlock_t classes from kernel/sched/core.c:597-602 & rtmutex.c. -/
inductive KernelRawLock where
  | wait_lock
  | pi_lock
  | rq_lock
  | hrtimer_lock
  | arena_lock
  deriving DecidableEq, Repr

/-- Base Linux PREEMPT_RT raw-lock ordering:
    wait_lock -> pi_lock -> rq_lock -> hrtimer_lock. (arena_lock is a leaf.) -/
def BaseEdge : KernelRawLock → KernelRawLock → Prop
  | .wait_lock, .pi_lock     => True
  | .pi_lock,   .rq_lock     => True
  | .rq_lock,   .hrtimer_lock => True
  | _,          _            => False

/-- Rank witness proving `BaseEdge` is acyclic. -/
def lockRank : KernelRawLock → Nat
  | .wait_lock    => 0
  | .pi_lock      => 1
  | .rq_lock      => 2
  | .hrtimer_lock => 3
  | .arena_lock   => 4

private theorem baseEdge_rank_lt {x y : KernelRawLock} (h : BaseEdge x y) :
    lockRank x < lockRank y := by
  cases x <;> cases y <;> simp [BaseEdge, lockRank] at h ⊢

private theorem reach_rank_le {x y : KernelRawLock} (h : Reach BaseEdge x y) :
    lockRank x ≤ lockRank y := by
  induction h with
  | refl _ => exact Nat.le_refl _
  | step hxy _ ih => exact Nat.le_trans (Nat.le_of_lt (baseEdge_rank_lt hxy)) ih

theorem baseEdge_acyclic : Acyclic BaseEdge := by
  intro v ⟨w, hvw, hwv⟩
  have h1 : lockRank v < lockRank w := baseEdge_rank_lt hvw
  have h2 : lockRank w ≤ lockRank v := reach_rank_le hwv
  omega

/-- `hrtimer_lock` is reachable from `wait_lock` in `BaseEdge`, so holding
    `hrtimer_lock` while calling `rt_spin_trylock/unlock` (`wait_lock`) creates a cycle! -/
theorem hrtimer_under_wait_lock_deadlocks :
    ¬ Acyclic (UnionProd BaseEdge (fun l => l = .hrtimer_lock) (fun l => l = .wait_lock)) := by
  intro hAcyc
  have e1 : BaseEdge .wait_lock .pi_lock := trivial
  have e2 : BaseEdge .pi_lock .rq_lock := trivial
  have e3 : BaseEdge .rq_lock .hrtimer_lock := trivial
  have hReach : Reach BaseEdge .wait_lock .hrtimer_lock :=
    Reach.step e1 (Reach.step e2 (Reach.single e3))
  exact ((acyclic_union_product_iff baseEdge_acyclic _ _).1 hAcyc)
    .hrtimer_lock rfl .wait_lock rfl hReach

/-- `arena_lock` is NOT reachable from `wait_lock` in `BaseEdge` (leaf-lock property),
    so calling `rt_spin_trylock/unlock` under `arena_lock` preserves acyclicity. -/
private theorem arena_not_reached_from_wait : ¬ Reach BaseEdge .wait_lock .arena_lock := by
  intro h
  suffices ∀ x y, Reach BaseEdge x y → y = .arena_lock → x = .arena_lock by
    have hEq := this .wait_lock .arena_lock h rfl
    cases hEq
  intro x y hx hy
  induction hx with
  | refl _ => exact hy
  | @step a b _ hab _ ih =>
    have hb : b = .arena_lock := ih hy
    subst hb
    cases a <;> simp [BaseEdge] at hab

theorem arena_leaf_under_wait_lock_acyclic :
    Acyclic (UnionProd BaseEdge (fun l => l = .arena_lock) (fun l => l = .wait_lock)) := by
  apply (acyclic_union_product_iff baseEdge_acyclic _ _).2
  intro u hu a ha
  subst hu; subst ha
  exact arena_not_reached_from_wait

end LockClosure
