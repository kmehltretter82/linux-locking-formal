# Detecting the contexts kmalloc_nolock() has to refuse on PREEMPT_RT

Two ways to find these contexts came up on the lists. Alexei asked for a
check in mm/ that refuses pi_lock and rq lock contexts and nothing else.
Vlastimil asked how that detection would work. Peter suggested explicit
classes of tracepoints where allocation is allowed, with the same rules
on RT and !RT. [`docs/DESIGN-SPACE.md`](../../../docs/DESIGN-SPACE.md) has
the mails. This note works out what each way has to cover, from the model
and from v7.4-rc5 (fe6ff8d5d675). There is no patch.

## What has to be detected

The model's results for each lock that a BPF program can hold when it
calls kmalloc_nolock(), with no check beyond v7.4-rc5's:

| Lock held by the program | Model | Where a program runs with it held | Running kernel |
|---|---|---|---|
| the wakee's p->pi_lock | deadlock, Cfg1 | tp_btf/sched_waking | lockdep in 10 of 10 runs, 9 production runs hung |
| its CPU's rq->__lock | deadlock, Cfg10 | tp_btf/sched_switch, as `perf record --off-cpu` and `perf kwork top` do | lockdep in 3 of 3 runs, 24 of 24 production runs hung; with the unmodified perf tools, lockdep in 6 of 6 runs and 10 of 72 production runs hung (P3.5) |
| rq->__lock and hrtimer_cpu_base->lock | deadlock, Cfg8 | tp_btf/hrtimer_start from hrtick_start() or start_dl_timer() | 54 of 54 runs hung |
| hrtimer_cpu_base->lock | deadlock, Cfg2, Cfg3, Cfg7 | tp_btf/hrtimer_start from tick_nohz_restart_sched_tick() and other callers without the rq lock | lockdep reports the order; 0 of 48 production runs hung |
| arena->spinlock | no deadlock with every path of the model on, Cfg5; the program does allocate, Cfg11 | bpf_arena_alloc_pages() | arena_memcg selftest, 12 of 12 runs |

The rule behind the table: the rt_mutex slow paths take wait_lock, then
pi_locks, then rq locks, then what the scheduler takes under those. In the
ownerless `RT_MUTEX_HAS_WAITERS` handoff window, rt_spin_trylock() takes and
can spin on wait_lock (rtmutex.c:1397-1404). After a successful trylock,
rt_spin_unlock() also takes wait_lock when a waiter has arrived and wakes
that waiter with try_to_wake_up(), which takes its p->pi_lock and an rq
lock. A waiter's PI boost holds wait_lock and the owner's p->pi_lock and
takes the owner's rq lock in rt_mutex_setprio() (core.c:7821). So a held
raw lock is unsafe exactly when it can be taken while wait_lock, a pi_lock
or an rq lock is held, that is, when it is reachable from wait_lock in the
lock graph. Reachability here is reflexive, so wait_lock itself is in the
set. [`LockClosure.lean`](../../../proofs/lean/LockClosure.lean) proves this
for a general graph (`acyclic_union_product_iff`).
arena->spinlock is not reachable from wait_lock, the hrtimer lock is.
Lockdep found the chain `wait_lock --> &rq->__lock --> hrtimer_bases.lock`
in all six P3.2 lockdep runs ([`qemu/results-20261204/p3.2/lockdep-summary.txt`](qemu/results-20261204/p3.2/lockdep-summary.txt)).

Cfg10 on the running kernel ([`qemu/results-20261205/p3.2.2/`](qemu/results-20261205/p3.2.2/README.md)):
a tp_btf/sched_switch program that creates task storage for `prev`, as
off_cpu.bpf.c does, and deletes it again so that every switch allocates.
Under the P3.2 slab churn, lockdep reported `wait_lock --> &p->pi_lock -->
&rq->__lock` with the rq lock taken in __schedule() in 3 of 3 runs, and 24
of 24 production runs hung. All 27 GDB captures show one cycle: the BPF
CPU spins in rt_mutex_slowunlock() on the wait_lock of a SLUB lock it took
with a trylock, and the CPU holding that wait_lock boosts the owner in
rt_mutex_setprio() and spins on the BPF CPU's rq lock. No hrtimer lock is
involved. That is the Cfg10 trace.

The model has only the hrtimer lock below the rq lock. kernel/sched/*.c
takes about 20 more raw lock classes. The set on a running kernel comes
from /proc/lockdep of the v7.4-rc5 lockdep kernel: two boots under the
P3.2 workload plus a PI-futex chain, with a sched_switch program that does
not allocate, so that lockdep stays on
([`qemu/lockdep_closure.py`](qemu/lockdep_closure.py), results as above).
Classes are told apart by key, not by name. The wait_lock class that
__rt_mutex_base_init() gives every rt_mutex, printed `_T->lock`, reaches
12 classes in both boots, itself included:

- wait_lock;
- &p->pi_lock;
- &rq->__lock, its nested subclass &rq->__lock/1 and &cfs_rq->removed.lock;
- hrtimer_bases.lock, &mm->mm_cid.lock, &cfs_b->lock, &dl_b->lock,
  &cp->lock, &rd->rto_lock and one seqcount (`&____s->seqcount`).

Lockdep's own count of that class's forward dependencies is also 12, and
the held-lock order of every recorded chain adds no class. This is
complete for the captured graph only. rt_rq->rt_runtime_lock,
sg_policy->update_lock and sched_ext's dsq->lock do not occur in it at all,
because this configuration and workload never took them.
init_task.pi_lock and the stopper tasks' &stop_pi_lock are classes of
their own, and the closure does not reach them.

The other wait_lock classes are not reachable from it: &pi_futex_key and
the 345 classes of statically initialized rt_mutexes in the capture
(`<lock>.wait_lock`). Each of them reaches only itself and part of the
12. The PI-futex class comes before the generic one (`&pi_futex_key -->
wait_lock`, from the hash-bucket spin_unlock() under the PI wait_lock), so
it reaches all 12. So in this capture the locks that are unsafe to hold
during the allocation are the wait_lock classes the allocation can take,
and the 11 classes from &p->pi_lock down.

## (a) A mark that mm/ checks

A per-CPU count is raised while such a lock is held. can_spin_trylock()
(mm/internal.h:1669) returns false while it is non-zero. kmalloc_nolock()
asks can_spin_trylock() before anything else (slub.c:5577), and so do the
nolock paths of the page allocator (page_alloc.c:1559, 2991, 5412).
kfree_nolock() does not ask it: free_to_pcs() takes the sheaf lock with
local_trylock() (slub.c:6140). There the check has to send the object to
defer_free() instead.

Where the count has to be raised in v7.4-rc5:

- rt_mutex_base->wait_lock: it is reachable from itself. The common
  rt_mutex, rt_mutex API and RT rwlock code has 21 acquisition or
  reacquisition statements, and a direct ww-mutex path adds one. This also
  covers fentry and kprobe programs reached under the lock, not only the
  contention tracepoints listed below. PI futexes give their wait_lock a
  separate lockdep class and have seven more direct acquisition statements.
  In the captured graph that class is not reachable from the generic
  wait_lock. It reaches the generic class instead. Marking every rt_mutex
  wait_lock conservatively would cover it too.
- rq->__lock: every acquisition goes through raw_spin_rq_lock_nested()
  (core.c:697), raw_spin_rq_trylock() (core.c:723) and the
  raw_spin_rq_unlock*() helpers (sched.h:1744-1775), plus the core
  scheduling loop at core.c:441-452. That is a handful of places.
- p->pi_lock: there is no helper. A grep finds 54 acquisition statements
  that name it (one takes two pi_locks): kernel/sched 20, kernel/futex 11,
  kernel/locking 11,
  include/linux/sched.h 3, and 9 in kernel/trace, kernel/task_work.c,
  kernel/rcu, kernel/kthread.c and kernel/freezer.c.
- hrtimer_cpu_base->lock: an SMP build has 16 acquisition or reacquisition
  statements, all in kernel/time/hrtimer.c: one in lock_hrtimer_base(), two
  in switch_hrtimer_base(), and 13 direct statements (including conditional
  debug-locking and CPU-hotplug paths).
- every other lock reachable from wait_lock: in the captured graph,
  &cfs_rq->removed.lock, &mm->mm_cid.lock, &cfs_b->lock, &dl_b->lock,
  &cp->lock, &rd->rto_lock and a seqcount, see above.

The count can mark a region instead of a lock. Raised in the rq lock
helpers, it also covers every lock taken inside that region. That includes
the hrtimer lock when hrtick_start() calls hrtimer_start(), which is Cfg9:
Option (c) refuses the allocation and there is no deadlock. It does not
cover the same locks taken outside the region. tick_nohz_restart_sched_tick()
calls hrtimer_start() with no rq lock held (lockdep saw it in P3.2), and
that is Cfg2 and Cfg3. So a region mark on pi_lock and the rq lock is
Option (c), and it is not complete. The hrtimer lock and every other lock
in the set needs its own mark.

What it costs and gives:

- An increment and decrement around every marked critical section. This
  includes every contended rt_mutex wait-lock path; the rq lock is taken on
  every schedule() and on many wakeup paths. This is the overhead Harry
  asked about.
- It decides per call, so fentry, fexit and kprobe programs on functions
  that run under these locks are covered as well.
- Done only on PREEMPT_RT, !RT does not change, but the allocation then
  fails on RT only. Peter objected to that kind of divergence. Done on both,
  !RT pays for a check that only RT needs, and !RT users lose allocations
  they have today (see below).
- Keeping it complete: in debug builds lockdep could check that the count
  is raised whenever a lock reachable from wait_lock is held. This has not
  been tried.

## (b) Attach points where allocation is allowed

The verifier decides at load time from where a program is attached. BPF
already does this for one helper: bpf_d_path_allowed()
(kernel/trace/bpf_trace.c:983) allows bpf_d_path() only for programs
attached to an allowlist of functions (btf_allowlist_d_path). For
allocation, every helper and kfunc that can reach kmalloc_nolock() would
need such a check:

- local storage create (bpf_local_storage.c:78, 515),
- the arena (arena.c:1036; range_tree.c:151, 215),
- bpf_stream (stream.c:37),
- bpf_timer_start(), bpf_wq_start() and the cancel paths when IRQs are
  disabled: they defer through bpf_async_schedule_op(), which allocates
  (helpers.c:1534, 1576),
- bpf_timer_init() and bpf_wq_init() (__bpf_async_init(), helpers.c:1401),
- bpf_task_work (helpers.c:4722),
- bpf_dynptr_from_file() (make_file_dynptr(), helpers.c:4994).

Tracepoints that fire under one of these locks, each checked in v7.4-rc5:

| Lock | Tracepoints |
|---|---|
| p->pi_lock | sched_waking (core.c:4405); sched_migrate_task (core.c:3462, pi_lock or rq lock); sched_wakeup_new (core.c:5069) and sched_pi_setprio (core.c:7859), both locks |
| rq->__lock | sched_wakeup (core.c:3821); sched_switch (core.c:7434); sched_set_need_resched_tp and sched_wake_idle_without_ipi (core.c:1248-1258, under lockdep_assert_rq_held()) |
| hrtimer_cpu_base->lock | hrtimer_start (hrtimer.c:530 through debug_activate(), and hrtimer.c:1284); hrtimer_cancel (hrtimer.c:1666) |
| an rt_mutex's wait_lock | contention_begin and contention_end with LCB_F_RT (rtmutex.c:1743, 1770, 1876, 1912); contended_release (rtmutex.c:1473) |
| any of them | contention_begin and contention_end from the raw spinlock slow path (qspinlock.c:241, 396), with whatever the spinning CPU already holds, for example the p->pi_lock of try_to_wake_up() while it waits for an rq lock |

Not checked one by one: the other `*_tp` tracepoints of fair.c, pelt.c
and deadline.c (pelt_*_tp, sched_util_est_*_tp, sched_dl_*_tp,
sched_update_nr_running_tp and others).

What it costs and gives:

- Nothing at run time.
- fentry, fexit, kprobe and kprobe_multi programs can attach to any
  function that runs under these locks: select_task_rq_fair(),
  enqueue_task_fair(), update_curr(), the hrtimer and tick code. The
  verifier does not know which locks a function runs under. These attach
  types would have to lose the allocating helpers, or need (a) at run time.
- One class per tracepoint covers all its call sites. sched_waking and
  sched_wakeup also fire for p == current (core.c:4388) with neither lock
  held. contention_begin fires for every contended lock in the kernel, and
  only some of those spinning CPUs hold one of these locks.
- Rejected at load time, programs that load today stop loading (below).
  Refused at run time instead, the helpers fail in a denied class.

## Who loses what

In-tree programs that allocate under these locks today:

- `perf record --off-cpu`: off_cpu.bpf.c creates its task storage in
  tp_btf/sched_switch (`bpf_task_storage_get(..., F_CREATE)`, lines 271-272)
  and nowhere else, under the rq lock. On PREEMPT_RT that is Cfg10. It
  never deletes the entry, so it allocates on the first recorded switch of
  each task that goes to sleep. Refused there, the storage is never
  created and --off-cpu records nothing.
- `perf kwork top` with BPF: kwork_top.bpf.c creates task storage for the
  next task in tp_btf/sched_switch (lines 164-165), on each task's first
  switch-in. Same.

Both tools, built from v7.4-rc5 and unmodified, deadlock the v7.4-rc5
PREEMPT_RT kernel in this cycle
([`qemu/results-20261205/p3.5/`](qemu/results-20261205/p3.5/README.md)).
The workload was the P3.2 slab churn plus loops that fork short-lived tasks
that sleep once:

- `perf record --off-cpu -a`: lockdep reported the chain in 3 of 3 runs,
  and 5 of 24 production runs of 120 s hung, 8 to 53 s in. It created
  about 170 task-storage entries a second; the P3.2.2 program created
  about 40,000.
- `perf kwork top -b`: lockdep reported it in 3 of 3 runs, one of which
  then hung, and 5 of 48 production runs hung.
- The same workload without perf: 0 of 6 runs hung.

All 11 GDB captures of these hangs show the Cfg10 cycle: the BPF vCPU in
the SLUB unlock, spinning on a wait_lock whose holder spins on that vCPU's
rq lock in rt_mutex_setprio(). The workload makes SLUB's locks contended
on purpose, so these runs show that the tools can deadlock the kernel, not
how often they would on other workloads.
- selftests/bpf timer_start_deadlock.c calls bpf_timer_start() from
  tp_btf/hrtimer_start, which allocates since IRQs are disabled.

A check on RT only costs these programs their data on RT. With the same
rules on !RT they lose it there too. Rejected at load time, they do not
load. Only an allocator path that takes no rt_mutex under these locks keeps
them working on RT: the per-CPU fast path with raw_local_trylock_t that
Vlastimil proposed ([`raw-local-trylock/`](../raw-local-trylock/)). Its
slow path, n->list_lock and zone->lock, still takes an rt_mutex and needs
either the detection above or a coarser rule.

## Not done yet

- A lockdep check of the mark in (a).
