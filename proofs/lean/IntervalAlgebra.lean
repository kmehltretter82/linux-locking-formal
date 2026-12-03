/-
  IntervalAlgebra.lean — Mechanized interval-tree theorems for kernel/bpf/range_tree.c (P4.1).

  Proves unbounded mathematical properties complementing bounded CBMC verification:
    1. `clear_at_interval_start_no_split`:
         When `range_tree_clear(rt, start, len)` is called with `start = rn.start`
         (the exact value returned by `range_tree_find(rt, len)`), the split
         condition `rn.start < start ∧ last < rn.last` is ALWAYS FALSE.
         Therefore the `uaddr == 0` path NEVER calls `kmalloc_nolock()` and
         NEVER fails with `-ENOMEM` (explaining the RFC v3 Patch 1 `!RT` regression).
    2. `clear_split_requires_strict_interior`:
         An interval `[rn.start, rn.last]` is split iff `rn.start < start ∧ last < rn.last`,
         which implies `rn.size ≥ len + 2`.
    3. `u32_adj_no_wraparound_under_arena_bound`:
         Under `arena.c:302-304`'s precondition (`rn.last < 2^32 - 1` for all nodes),
         the unguarded `u32` probes `start - 1` and `last + 1` in
         `range_tree_set()` (`kernel/bpf/range_tree.c:212-213`) NEVER falsely match
         a wrapped-around interval.
    4. `u32_adj_wraparound_witness`:
         Without that precondition (when an interval contains `2^32 - 1`),
         `0 - 1` wraps to `2^32 - 1` and matches `[2^32 - 1, 2^32 - 1]`.
-/

namespace IntervalAlgebra

/-- Closed non-empty interval `[start, last]` over natural numbers (or `UInt32` values). -/
structure Interval where
  start : Nat
  last  : Nat
  valid : start ≤ last
  deriving DecidableEq, Repr

def Interval.size (rn : Interval) : Nat :=
  rn.last - rn.start + 1

def Interval.contains (rn : Interval) (x : Nat) : Prop :=
  rn.start ≤ x ∧ x ≤ rn.last

/-- Two intervals overlap iff they share at least one slot. -/
def Interval.overlaps (a b : Interval) : Prop :=
  a.start ≤ b.last ∧ b.start ≤ a.last

/-- The split predicate of `kernel/bpf/range_tree.c:143`:
    `if (rn->rn_start < start && rn->rn_last > last)` -/
def triggersSplit (rn : Interval) (start last : Nat) : Prop :=
  rn.start < start ∧ last < rn.last

/--
  **Zero-Allocation Theorem for `range_tree_find()` + `range_tree_clear()` (`uaddr == 0`):**
  If `start = rn.start`, then `range_tree_clear(rt, start, len)` NEVER triggers a
  split on `rn` (nor on any disjoint interval `rn'` overlapping `[start, start + len - 1]`!).
-/
theorem clear_at_interval_start_no_split (rn : Interval) (len : Nat) :
    ¬ triggersSplit rn rn.start (rn.start + len - 1) := by
  intro ⟨hlt, _⟩
  exact Nat.lt_irrefl rn.start hlt

/-- Even stronger: if `rn` is a fitting interval (`rn.size ≥ len`, `len ≥ 1`),
    then `[rn.start, rn.start + len - 1]` is contained in `rn`, so NO disjoint
    interval `other` can overlap `[rn.start, rn.start + len - 1]` at all! -/
theorem clear_find_hits_no_other_disjoint (rn other : Interval) (len : Nat)
    (hlen : 1 ≤ len)
    (hfit : len ≤ rn.size)
    (hdisj : ∀ x, rn.contains x → ¬ other.contains x) :
    ¬ other.overlaps ⟨rn.start, rn.start + len - 1, by omega⟩ := by
  intro ⟨h1, h2⟩
  dsimp only at h1 h2
  -- Witness point: `max rn.start other.start` lies in both `rn` and `other`!
  let x := max rn.start other.start
  have hSize : rn.start + len - 1 ≤ rn.last := by
    unfold Interval.size at hfit
    have := rn.valid
    omega
  have hInRn : rn.contains x := by
    constructor
    · exact Nat.le_max_left _ _
    · exact Nat.le_trans (Nat.max_le.2 ⟨by omega, h1⟩) hSize
  have hInOther : other.contains x := by
    constructor
    · exact Nat.le_max_right _ _
    · exact Nat.max_le.2 ⟨h2, other.valid⟩
  exact hdisj x hInRn hInOther

/-- Splitting strictly requires `rn.size ≥ len + 2`. -/
theorem clear_split_requires_strict_interior (rn : Interval) (start len : Nat)
    (hlen : 1 ≤ len)
    (hsplit : triggersSplit rn start (start + len - 1)) :
    len + 2 ≤ rn.size := by
  obtain ⟨h1, h2⟩ := hsplit
  unfold Interval.size
  have := rn.valid
  omega

/--
  **`u32` Boundary Precondition Theorem (`kernel/bpf/range_tree.c:212-213` vs `arena.c:302-304`):**
  Let `u32Max = 2^32 - 1`. If all intervals in the tree satisfy `rn.last < u32Max`
  (guaranteed by `arena.c:302-304`, where `max_entries ≤ SZ_4G / PAGE_SIZE = 2^20`),
  then for `start = 0`, the wrapping `UInt32` probe `(0 : UInt32) - 1 = u32Max`
  NEVER lies inside any interval `rn`.
-/
def u32Max : Nat := UInt32.size - 1

theorem u32_adj_zero_no_wraparound_under_arena_bound (rn : Interval)
    (hArenaBound : rn.last < u32Max) :
    ¬ rn.contains (((0 : UInt32) - 1).toNat) := by
  intro ⟨_, hle⟩
  have hval : ((0 : UInt32) - 1).toNat = u32Max := by decide
  rw [hval] at hle
  omega

/-- For `last < u32Max`, `(UInt32.ofNat last + 1).toNat = last + 1` (no overflow wrap to 0). -/
theorem u32_adj_last_no_wraparound_under_arena_bound (last : Nat)
    (hBound : last < u32Max) :
    (UInt32.ofNat last + 1).toNat = last + 1 := by
  simp only [u32Max, UInt32.size] at hBound
  rw [UInt32.toNat_add, UInt32.toNat_ofNat]
  change (last % 2 ^ 32 + 1) % 2 ^ 32 = last + 1
  omega

/-- Constructive wraparound witness when `arena.c:302-304`'s precondition is violated:
    an interval `[u32Max, u32Max]` IS spuriously matched by `(0 : UInt32) - 1`. -/
theorem u32_adj_wraparound_witness :
    let rn : Interval := ⟨u32Max, u32Max, Nat.le_refl _⟩
    rn.contains (((0 : UInt32) - 1).toNat) := by
  have hval : ((0 : UInt32) - 1).toNat = u32Max := by decide
  change u32Max ≤ ((0 : UInt32) - 1).toNat ∧ ((0 : UInt32) - 1).toNat ≤ u32Max
  rw [hval]
  exact ⟨Nat.le_refl _, Nat.le_refl _⟩

end IntervalAlgebra
