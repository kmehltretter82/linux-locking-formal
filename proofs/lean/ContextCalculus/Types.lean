/-
  ContextCalculus/Types.lean — Core types for the Linux Kernel Execution-Context
  Type-and-Effect Calculus (P5.2).

  Models execution state:
    C = (cpu, task, ctx, cfg, irqOff, preemptDepth, migrateDepth, rcuDepth,
         heldLocks, policy, gfpCap)

  Explicitly covers:
    - Context levels: Task, SoftIRQ, HardIRQ, NMI
    - Kernel configs: PREEMPT_RT vs !RT, SMP vs UP
    - Lock classes: raw leaf (e.g., arena->spinlock), raw scheduler/hrtimer,
      raw pi_lock, raw rq_lock, PREEMPT_RT rt_mutex-backed spinlock_t,
      local_lock_t, and Option (e) raw_local_trylock_t
    - Scheduling policies: NORMAL, FIFO, RR, DL
    - GFP allocation capabilities: AtomicOnly, Nowait, SleepableKernel
-/

namespace ContextCalculus

/-- Execution context hierarchy on a CPU. -/
inductive ExecCtx where
  | task
  | softirq
  | hardirq
  | nmi
  deriving DecidableEq, Repr

/-- Compile-time kernel configuration axes (`!RT`/`PREEMPT_RT`, `UP`/`SMP`). -/
structure KernelConfig where
  preemptRt : Bool
  smp       : Bool
  deriving DecidableEq, Repr

/-- Linux scheduling policy classes (`kernel/sched/`). -/
inductive SchedPolicy where
  | normal
  | fifo
  | rr
  | dl
  deriving DecidableEq, Repr

/-- GFP reclaim / blocking capability permitted in a context. -/
inductive GfpCap where
  | atomicOnly   -- GFP_ATOMIC / GFP_NOWAIT / kmalloc_nolock only
  | kernelSleep  -- GFP_KERNEL (direct reclaim / sleep allowed)
  deriving DecidableEq, Repr

/-- Raw spinlock rank classes matching P3.2–P3.7 lock-closure stratification. -/
inductive RawClass where
  | leaf       -- Leaf raw_spinlock_t (e.g., bpf_arena->spinlock): never calls into rtmutex/sched
  | hrtimer    -- hrtimer_cpu_base->lock
  | piLock     -- task_struct->pi_lock
  | rqLock     -- rq->__lock
  | waitLock   -- rt_mutex_base->wait_lock
  deriving DecidableEq, Repr

/-- Lock acquisition rank for strict raw-lock ordering (prevents raw ABBA cycles). -/
def RawClass.rank : RawClass → Nat
  | .leaf     => 10
  | .waitLock => 20
  | .piLock   => 30
  | .rqLock   => 40
  | .hrtimer  => 50

/-- Whether a raw lock class lies in the reflexive closure of `wait_lock` (P3.2.2/P3.7). -/
def RawClass.inSchedClosure : RawClass → Bool
  | .leaf     => false
  | .waitLock => true
  | .piLock   => true
  | .rqLock   => true
  | .hrtimer  => true

/-- Unified lock token held by the current execution context. -/
inductive HeldLock where
  | raw (cls : RawClass)
  | rtSpin                -- spinlock_t: rt_mutex on PREEMPT_RT, raw spin on !RT
  | localLock             -- local_lock_t: rt_mutex on PREEMPT_RT, preempt_disable on !RT
  | rawLocalTrylock       -- Option (e) per-CPU non-sleeping cmpxchg trylock
  deriving DecidableEq, Repr

/-- Allocator mode for `kmalloc_nolock()` / `kfree_nolock()`. -/
inductive NolockMode where
  | optionCMarked    -- Refuses when holding any RawClass with `inSchedClosure = true`, or HardIRQ/NMI
  | optionERawLocal  -- Uses `raw_local_trylock_t` + O(1) raw `barn->lock`: safe in all contexts
  deriving DecidableEq, Repr

/-- Kernel execution-context state C. -/
structure ExecState where
  cpu          : Nat
  task         : Nat
  ctx          : ExecCtx
  cfg          : KernelConfig
  irqOff       : Bool
  preemptDepth : Nat
  migrateDepth : Nat
  rcuDepth     : Nat
  heldLocks    : List HeldLock
  policy       : SchedPolicy
  deriving DecidableEq, Repr

/-- Static context environment Γ (allows parameterizing architecture/verifier rules). -/
structure CtxEnv where
  strictMark : Bool := true
  deriving DecidableEq, Repr

/-- Predicates over `heldLocks`. -/
def isRawLock : HeldLock → Bool
  | .raw _           => true
  | .rawLocalTrylock => true
  | _                => false

def isRtMutexLock (cfg : KernelConfig) : HeldLock → Bool
  | .rtSpin    => cfg.preemptRt
  | .localLock => cfg.preemptRt
  | _          => false

def isSchedClosureRaw : HeldLock → Bool
  | .raw cls => cls.inSchedClosure
  | _        => false

def holdsAnyRaw (s : ExecState) : Bool :=
  s.heldLocks.any isRawLock

def holdsSchedClosureRaw (s : ExecState) : Bool :=
  s.heldLocks.any isSchedClosureRaw

def holdsRtMutex (s : ExecState) : Bool :=
  s.heldLocks.any (isRtMutexLock s.cfg)

def holdsPiLock (s : ExecState) : Bool :=
  s.heldLocks.any (fun l => l == .raw .piLock)

def holdsRqLock (s : ExecState) : Bool :=
  s.heldLocks.any (fun l => l == .raw .rqLock)

def holdsRawLocal (s : ExecState) : Bool :=
  s.heldLocks.any (fun l => l == .rawLocalTrylock)

/-- Can the current execution state legally sleep / invoke `schedule()` / `GFP_KERNEL`? -/
def canSleep (s : ExecState) : Bool :=
  s.ctx == .task &&
  !s.irqOff &&
  s.preemptDepth == 0 &&
  s.rcuDepth == 0 &&
  !holdsAnyRaw s &&
  s.heldLocks.isEmpty

/-- Derived GFP capability of state `s`. -/
def gfpCapOf (s : ExecState) : GfpCap :=
  if canSleep s then .kernelSleep else .atomicOnly

/-- Does the current context guarantee blocking `synchronize_rcu()`? -/
def blocksSyncRcu (s : ExecState) : Bool :=
  s.irqOff || s.preemptDepth > 0 || s.rcuDepth > 0 || holdsAnyRaw s

/--
  No `rt_mutex`-backed lock may ever appear ABOVE (later than) a raw lock
  in the LIFO lock stack `heldLocks` (head = most recently acquired).
-/
def noRtOverRawStack (cfg : KernelConfig) : List HeldLock → Bool
  | []      => true
  | l :: ls =>
      if isRtMutexLock cfg l then
        !(ls.any isRawLock) && noRtOverRawStack cfg ls
      else
        noRtOverRawStack cfg ls

/-- Core validity invariant preserved by every well-typed kernel operation. -/
structure StateValid (s : ExecState) : Prop where
  /-- HardIRQ and NMI always execute with hardware IRQs disabled. -/
  irqCtxImpliesIrqOff : (s.ctx = .hardirq ∨ s.ctx = .nmi) → s.irqOff = true
  /-- On `PREEMPT_RT`, no `rt_mutex`-backed lock may be held inside HardIRQ or NMI. -/
  noRtInHardIrqOrNmi  : (s.ctx = .hardirq ∨ s.ctx = .nmi) → holdsRtMutex s = false
  /-- On `PREEMPT_RT`, no `rt_mutex`-backed lock may be acquired while holding a raw lock. -/
  noRtOverRaw         : noRtOverRawStack s.cfg s.heldLocks = true
  /-- Holding a `PREEMPT_RT` sleeping spinlock implies non-zero `migrateDepth` and `rcuDepth`. -/
  rtLockImpliesMigRcu : holdsRtMutex s = true → s.migrateDepth > 0 ∧ s.rcuDepth > 0
  /-- Holding any raw lock implies non-zero `preemptDepth`. -/
  rawLockImpliesPreempt : holdsAnyRaw s = true → s.preemptDepth > 0

/-- Canonical idle Task state for any configuration `(preemptRt, smp)`. -/
def initState (cpu task : Nat) (cfg : KernelConfig) (policy : SchedPolicy) : ExecState :=
  { cpu := cpu
  , task := task
  , ctx := .task
  , cfg := cfg
  , irqOff := false
  , preemptDepth := 0
  , migrateDepth := 0
  , rcuDepth := 0
  , heldLocks := []
  , policy := policy }

theorem initState_valid (cpu task : Nat) (cfg : KernelConfig) (policy : SchedPolicy) :
    StateValid (initState cpu task cfg policy) where
  irqCtxImpliesIrqOff h := by rcases h with h | h <;> cases h
  noRtInHardIrqOrNmi _ := rfl
  noRtOverRaw := rfl
  rtLockImpliesMigRcu h := by simp [initState, holdsRtMutex] at h
  rawLockImpliesPreempt h := by simp [initState, holdsAnyRaw] at h

end ContextCalculus
