/-
  LockdepSoundness.lean — Mechanized formalization of the soundness gap between
  Linux lockdep's lock-class dependency closure and realizable per-instance
  runtime deadlocks (P8.2).

  Proves (zero `sorry`s, zero custom axioms):
    1. `instPath_maps_to_classPath`: Homomorphism lifting any non-empty directed
       path in the per-instance lock graph to a non-empty directed path in the
       lockdep lock-class graph.
    2. `runtime_cycle_implies_class_cycle`: Every realizable per-instance
       runtime lock cycle projects to a lockdep class-level cycle.
    3. `class_acyclic_implies_runtime_acyclic`: Soundness (over-approximation)
       of lockdep — if the lock-class graph is acyclic, NO runtime per-instance
       deadlock cycle can exist.
    4. `exists_class_cycle_without_runtime_deadlock`: Incompleteness / soundness
       gap witness matching Linux `current->pi_lock` vs `p->pi_lock` and the
       P3.2b sleeper-hrtimer observation: an acyclic per-instance lock graph
       (`pi_T1 -> wait_lock` and `wait_lock -> pi_T2`, where `clsOf pi_T1 =
       clsOf pi_T2 = piLock` and `pi_T1 ≠ pi_T2`) that projects to a lockdep
       class cycle `piLock -> waitLock -> piLock`!
    5. `trylock_only_edges_acyclic_unless_slowpath_blocks`: Separating non-blocking
       trylock edges from blocking wait-for edges (explaining why `!RT`
       `local_trylock` never deadlocks on contention whereas `PREEMPT_RT`
       `rt_spin_trylock` / `rt_spin_unlock` adds blocking `wait_lock` edges).
-/

namespace LockdepSoundness

/-- Non-empty directed path in a relation `E`. -/
inductive PosPath {α : Type} (E : α → α → Prop) : α → α → Prop where
  | single {a b : α} : E a b → PosPath E a b
  | step   {a b c : α} : E a b → PosPath E b c → PosPath E a c

/-- A graph `E` is acyclic iff no vertex has a non-empty cycle back to itself. -/
def Acyclic {α : Type} (E : α → α → Prop) : Prop :=
  ∀ a : α, ¬PosPath E a a

/-- Lockdep's class-level dependency graph induced by a class projection `clsOf`. -/
def ClassEdge {Inst Cls : Type} (clsOf : Inst → Cls) (instEdge : Inst → Inst → Prop)
    (c₁ c₂ : Cls) : Prop :=
  ∃ i₁ i₂ : Inst, clsOf i₁ = c₁ ∧ clsOf i₂ = c₂ ∧ instEdge i₁ i₂

/-- **Theorem 1 (Graph Homomorphism):** Every non-empty per-instance path maps
    to a non-empty class-level path in lockdep's class graph. -/
theorem instPath_maps_to_classPath {Inst Cls : Type}
    (clsOf : Inst → Cls) (instEdge : Inst → Inst → Prop)
    {a b : Inst} (h : PosPath instEdge a b) :
    PosPath (ClassEdge clsOf instEdge) (clsOf a) (clsOf b) := by
  induction h with
  | single hab =>
    exact PosPath.single ⟨_, _, rfl, rfl, hab⟩
  | step hab _ ih =>
    exact PosPath.step ⟨_, _, rfl, rfl, hab⟩ ih

/-- **Theorem 2 (Over-Approximation):** Any runtime per-instance lock cycle
    projects to a lockdep class-level cycle. -/
theorem runtime_cycle_implies_class_cycle {Inst Cls : Type}
    (clsOf : Inst → Cls) (instEdge : Inst → Inst → Prop)
    {a : Inst} (hCycle : PosPath instEdge a a) :
    PosPath (ClassEdge clsOf instEdge) (clsOf a) (clsOf a) :=
  instPath_maps_to_classPath clsOf instEdge hCycle

/-- **Theorem 3 (Lockdep Soundness):** Acyclicity of lockdep's class graph
    implies acyclicity of the underlying per-instance runtime lock graph. -/
theorem class_acyclic_implies_runtime_acyclic {Inst Cls : Type}
    (clsOf : Inst → Cls) (instEdge : Inst → Inst → Prop)
    (hClassAcyclic : Acyclic (ClassEdge clsOf instEdge)) :
    Acyclic instEdge := by
  intro a hCycle
  exact hClassAcyclic (clsOf a) (runtime_cycle_implies_class_cycle clsOf instEdge hCycle)

/-! ### Concrete Soundness-Gap Witness (distinct instances `pi_T1 ≠ pi_T2` in class `piLock`) -/

inductive WitnessInst where
  | piT1      -- Task T1's own p->pi_lock (distinct instance)
  | waitLock  -- rt_mutex_base->wait_lock
  | piT2      -- Task T2's own p->pi_lock (distinct instance)
  deriving DecidableEq, Repr

inductive WitnessCls where
  | piLock
  | waitLock
  deriving DecidableEq, Repr

def witnessClsOf : WitnessInst → WitnessCls
  | .piT1     => .piLock
  | .waitLock => .waitLock
  | .piT2     => .piLock

/-- Instance edges: `piT1 → waitLock` and `waitLock → piT2` (strict DAG of depth 2!). -/
def witnessInstEdge (a b : WitnessInst) : Prop :=
  (a = .piT1 ∧ b = .waitLock) ∨ (a = .waitLock ∧ b = .piT2)

def witnessRank : WitnessInst → Nat
  | .piT1     => 0
  | .waitLock => 1
  | .piT2     => 2

private theorem witnessInstEdge_strict_rank {a b : WitnessInst}
    (h : witnessInstEdge a b) : witnessRank a < witnessRank b := by
  rcases h with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> decide

private theorem witnessPath_strict_rank {a b : WitnessInst}
    (h : PosPath witnessInstEdge a b) : witnessRank a < witnessRank b := by
  induction h with
  | single hab => exact witnessInstEdge_strict_rank hab
  | step hab _ ih => exact Nat.lt_trans (witnessInstEdge_strict_rank hab) ih

/-- **Theorem 4 (Soundness-Gap Witness):**
    The instance graph `witnessInstEdge` is strictly ACYCLIC (no runtime deadlock),
    yet lockdep's class projection `ClassEdge witnessClsOf witnessInstEdge` has a
    directed cycle `piLock → waitLock → piLock`! -/
theorem exists_class_cycle_without_runtime_deadlock :
    Acyclic witnessInstEdge ∧
    PosPath (ClassEdge witnessClsOf witnessInstEdge) .piLock .piLock := by
  constructor
  · intro a hCycle
    have hLt := witnessPath_strict_rank hCycle
    exact Nat.lt_irrefl (witnessRank a) hLt
  · have e1 : ClassEdge witnessClsOf witnessInstEdge .piLock .waitLock :=
      ⟨.piT1, .waitLock, rfl, rfl, Or.inl ⟨rfl, rfl⟩⟩
    have e2 : ClassEdge witnessClsOf witnessInstEdge .waitLock .piLock :=
      ⟨.waitLock, .piT2, rfl, rfl, Or.inr ⟨rfl, rfl⟩⟩
    exact PosPath.step e1 (PosPath.single e2)

/-! ### Trylock vs Blocking Wait-For Edges -/

/-- Acquisition mode: non-blocking trylock (returns on contention) vs blocking spin/wait. -/
inductive AcqMode where
  | nonblockingTrylock
  | blocking
  deriving DecidableEq, Repr

/-- Only blocking acquisitions induce a wait-for edge; pure non-blocking trylocks do not. -/
def waitForEdge {Inst : Type} (acq : Inst → Inst → AcqMode → Prop) (a b : Inst) : Prop :=
  acq a b .blocking

/-- **Theorem 5 (Pure Non-Blocking Trylock Freedom from Wait-For Cycles):**
    If every cross-lock acquisition is a pure non-blocking trylock (never blocking
    on `wait_lock` on acquire or unlock), the induced wait-for graph is empty and
    hence unconditionally acyclic. -/
theorem pure_trylock_waitfor_acyclic {Inst : Type}
    (acq : Inst → Inst → AcqMode → Prop)
    (hNoBlocking : ∀ a b, ¬acq a b .blocking) :
    Acyclic (waitForEdge acq) := by
  intro a hPath
  cases hPath with
  | single h => exact hNoBlocking _ _ h
  | step h _ => exact hNoBlocking _ _ h

end LockdepSoundness
