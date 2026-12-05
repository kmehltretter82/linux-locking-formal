# PREEMPT_RT rt_spin_trylock() under raw spinlocks

Status: mainline at v7.4-rc5, as modelled. kmalloc_nolock() from a BPF
program that runs under a wakee's p->pi_lock deadlocks (Cfg1), on running
kernels too. The guards modelled as Option (c) and "no rt_mutex under a
raw lock" are proposals, none is merged ([`docs/DESIGN-SPACE.md`](../../../docs/DESIGN-SPACE.md)
has the timeline of the discussion).

On PREEMPT_RT, kmalloc_nolock() and kfree_nolock() take SLUB's
spinlock_t, an rt_mutex, with a trylock. In v7.4-rc5 can_spin_trylock()
refuses hardirq and NMI context only, so a BPF program on sched_waking
(the wakee's p->pi_lock held) or on hrtimer_start (hrtimer_cpu_base->lock
held) reaches rt_spin_trylock() and rt_spin_unlock() with a scheduler raw
spinlock held. Both take the rt_mutex's wait_lock, the slow paths take
pi_locks, and rt_spin_unlock() wakes a waiter with try_to_wake_up(), which
takes p->pi_lock, an rq lock and possibly an hrtimer lock.

The model has four threads: T1 the BPF caller holding `OuterLock`, and
with `OuterHoldsRq` its own CPU's rq lock outside it, T2 a contending task,
T0 the previous owner, and T3 a scheduler path on a further CPU. It follows
the raw lock order wait_lock, pi_lock, rq lock, hrtimer lock, with one rq
lock per CPU, PI boosting and deboosting through rt_mutex_setprio() and
the owner's rq lock, the RT_MUTEX_HAS_WAITERS bit and rt_mutex_steal().
`GuardMode` is the check in can_spin_trylock().

Tree: v7.4-rc5 (fe6ff8d5d675). The QEMU runs also used the slab merge
point 94fa741f6811 (slab/for-7.5/kmalloc_nolock).

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `RtSpinTrylockDeadlock`, 11 configurations |
| QEMU/KVM | [`qemu/`](qemu/README.md) | PREEMPT_RT kernels of both trees with BPF reproducers on sched_waking and hrtimer_start, and the arena_memcg selftest. On v7.4-rc5 only, a reproducer on sched_switch, the unmodified `perf record --off-cpu` and `perf kwork top`, and the closure of the rt_mutex wait_lock class in /proc/lockdep (phase 3 of [`docs/PLAN.md`](../../../docs/PLAN.md)) |
| Z3 | [`tools/lockclosure/`](../../../tools/lockclosure/analyze_lockclosure.py) | the raw lock dependency graph with guarded edges, and its cycles under each guard |
| Lean 4 | [`LockClosure.lean`](../../../proofs/lean/LockClosure.lean) | adding the edges H × A to an acyclic lock graph keeps it acyclic exactly when no held lock is reachable from an acquired one |

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| kmalloc_nolock() under the wakee's p->pi_lock deadlocks: rt_spin_unlock() wakes the waiter and needs that pi_lock | Cfg1; QEMU: lockdep in 10 of 10 runs, 9 hung production runs, on both trees | open |
| From tp_btf/hrtimer_start the caller also holds rq->__lock, and a waiter's PI boost takes the owner's rq lock in rt_mutex_setprio(). That two-CPU cycle hung 54 of 54 runs on both trees. | Cfg8; QEMU | open |
| The same cycle with the rq lock alone, as from tp_btf/sched_switch, where `perf record --off-cpu` creates its task storage. On v7.4-rc5 lockdep reported it in 3 of 3 runs and 24 of 24 production runs hung, all 27 captures in this cycle. The unmodified perf tools reach it too: lockdep in 6 of 6 runs, and 10 of 72 production runs hung in this cycle (`perf record --off-cpu` 5 of 24, `perf kwork top -b` 5 of 48), none of 6 without perf. | Cfg10; QEMU | open |
| Option (c) refuses the allocation under the rq lock, and with it the cycle above: no deadlock, and T1 and T2 make progress | Cfg9 | model only |
| A guard that only refuses pi_lock and rq locks (Option (c)) still deadlocks under hrtimer_cpu_base->lock, through a wake-time hrtimer_start() or in a three-CPU cycle | Cfg2, Cfg3; not seen on a running kernel with sleeper timers only (0 of 48 production runs) | model only |
| Between SCHED_FIFO tasks of equal priority rt_mutex_steal() refuses the lateral steal and there is no cycle; a higher-priority T1 may steal and deadlocks | Cfg6, Cfg7 | — |
| No rt_mutex operation under any raw lock, or a leaf lock such as arena->spinlock as the outer lock: no cycle, and T1 and T2 make progress. Under arena->spinlock T1 does allocate. | Cfg4, Cfg5, Cfg11; arena_memcg selftest 12 of 12 runs | — |

[`DETECTION.md`](DETECTION.md) works out from these results what a check
has to detect, and what a mark checked in mm/ and classes of attach points
where allocation is allowed would each cover and cost.

## Not modelled

- PI chain walking across several rt_mutexes (rt_mutex_adjust_prio_chain()).
- What rt_mutex_setprio() does under the rq lock besides taking it:
  dequeue, enqueue, a class change, and any hrtimer_start() from there.
- Adaptive spinning, the CONFIG_DEBUG_RT_MUTEXES chain walk, ww_mutex.
- Weak memory: the cmpxchg fast paths are atomic steps.

[`docs/SOURCE-CORRESPONDENCE.md`](../../../docs/SOURCE-CORRESPONDENCE.md)
section 1 maps every action to v7.4-rc5.
