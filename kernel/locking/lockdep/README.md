# Lockdep Semantics & Soundness Gap (`kernel/locking/lockdep.c`) — P8.2

Formalizes the exact relationship between Linux lockdep's lock-class dependency graph and realizable per-instance runtime deadlocks:

- **Lean 4 ([LockdepSoundness.lean](../../../proofs/lean/LockdepSoundness.lean)):**
  - `runtime_cycle_implies_class_cycle` & `class_acyclic_implies_runtime_acyclic`: Soundness (over-approximation) theorem proving any runtime per-instance lock cycle projects to a lockdep class cycle.
  - `exists_class_cycle_without_runtime_deadlock`: Constructive soundness-gap witness (`pi_T1 -> wait_lock` and `wait_lock -> pi_T2`, where `pi_T1 ≠ pi_T2` share class `pi_lock`) mirroring P3.2b sleeper-hrtimer / distinct-task `pi_lock` class false positives.
  - `pure_trylock_waitfor_acyclic`: Separating non-blocking trylock acquisitions from blocking wait-for edges.
- **TLA+ ([LockdepSemantics.tla](tla/LockdepSemantics.tla)):**
  - `Cfg_LockdepInstanceSafe.cfg` (`pass`): `T2TargetPi = "pi_T2"` has zero runtime deadlocks.
  - `Cfg_LockdepClassFalsePositiveProbe.cfg` (`violation NoClassCycle`): same configuration triggers lockdep's class-level cycle (`pi_lock -> wait_lock -> pi_lock`).
  - `Cfg_LockdepTrueInstanceDeadlock.cfg` (`violation NoInstanceDeadlock`): `T2TargetPi = "pi_T1"` triggers true runtime ABBA deadlock.
