# Push-Stopper `select_fallback_rq()` / `migrate_disable()` ABA Window

Source points:
- Linux `v7.4-rc5` (`fe6ff8d5d675`)
- `peterz/queue.git sched/urgent` at `22bdf9cf90ec` ("sched: Plug hole in
  set_cpus_allowed_ptr()"), four commits on `v7.4-rc5`:
  `3cc5c627fe9e`, `c84e634589c8`, `2369378f7c6a`, `22bdf9cf90ec`

Artifacts:
- TLA+/TLC model, eight configurations:
  [models/scheduler/SchedHotplugPush.tla](../models/scheduler/SchedHotplugPush.tla)
- TLC counterexamples:
  [tlc_sched_hp_cfg2_npc_aba](../evidence/traces/tlc_sched_hp_cfg2_npc_aba.trace.txt),
  [tlc_sched_hp_cfg6_unbound_kthread_aba](../evidence/traces/tlc_sched_hp_cfg6_unbound_kthread_aba.trace.txt)
- Lean 4: [proofs/lean/FieldStabilization.lean](../proofs/lean/FieldStabilization.lean)
  (see section 6 for what it does and does not show)
- Reproduction with injected delays (QEMU/KVM, section 9):
  [runtime/sched-npc-repro/](../runtime/sched-npc-repro/README.md)
- Mail draft answering Peter Zijlstra's "Draw me a picture?"
  (`<20261203130519.GC677025@noisy.programming.kicks-ass.net>`):
  `linux-work/swamped/hotplug-review/reply-peterz-picture.txt` (not sent;
  the mail swaps the names B and C: B is unplugged there)

Status on 2026-12-04: the window is permitted by the locking in
`22bdf9cf90ec`, closed in `v7.4-rc5`, and closed by selecting under
`rq_lock()`. It needs several long stalls (section 4). It was reproduced in
QEMU with injected busy-waits and steered balance passes (section 9): 5 of 5
runs warned and left the offline hung, and with the fix 3 of 3 runs moved p
to an active CPU. It has not been seen without injected delays.

---

## 1. Question

`22bdf9cf90ec` removes `__migrate_task()` and its `is_cpu_allowed()`
recheck, on the grounds that the result of `select_fallback_rq()` is
allowed "per construction". That holds for `migration_cpu_stop()`, which
now selects under the rq lock. Both push stoppers still select before
`rq_lock()`:

```c
scoped_guard (raw_spinlock_irq, &p->pi_lock) {
	cpu = select_fallback_rq(rq->cpu, p);   /* __task_rq_lock(p) inside */
	rq_lock(rq, &rf);
	...
	if (task_rq(p) == rq && task_on_rq_queued(p) &&
	    !is_migration_disabled(p))
		move_queued_task(rq, &rf, p, cpu);
```

`is_cpu_allowed()` returns `cpu_online(cpu)` for a migration-disabled task
(`core.c:2574-2575`). The question is whether p can be migration-disabled
during selection and back on `rq`, queued and migration-enabled, at
`rq_lock()`.

## 2. What `p->pi_lock` serializes

Taking `p->pi_lock` blocks wakeups, affinity changes,
`sched_setscheduler()`, `migrate_swap()`, `migration_cpu_stop()` and the
slow `___migrate_enable()` path. It does not block:

- the `__migrate_disable()` / `__migrate_enable()` fast paths
  (`include/linux/sched.h:2444-2497`), which take no lock when p did not
  schedule while migration was disabled;
- load-balance pulls (`detach_tasks()` / `attach_tasks()`, rq locks only);
- `__active_load_balance_cpu_stop()` (`fair.c:14087-14160`), which checks
  only `cpu_active()` of both CPUs.

## 3. Interleaving

The events of the Cfg2 counterexample (20 states), in the order the mail
uses. TLC's shortest trace has D pull p before A's stopper takes
`p->pi_lock`, which is also allowed.

Actors: A is non-preferred and runs `sched_non_preferred_cpu_push_stop(p)`.
C is being unplugged. B and D are each in a periodic softirq balance pass
that began while A was still preferred. A queued active balance work on B
(`push_cpu = A`) at that time.

| # | CPU | Event | Why it is allowed |
|---|---|---|---|
| 0 | C | `_cpu_down()` takes `cpus_write_lock()` without a grace period | `cpu_hotplug_lock`'s rcu_sync is still in `GP_EXIT`: the grace period G1 requested by a preceding hotplug operation's `rcu_sync_exit()` has not ended, and it does not wait for B's and D's passes (section 4) |
| 1 | C | `sched_cpu_deactivate()`, `synchronize_rcu()` starts; its grace period G2 starts when G1 ends | B's and D's passes are readers G2 must wait for |
| 2 | A | stopper preempts p, takes `p->pi_lock` | A reported its quiescent state for this grace period before entering the stopper, so the grace period does not wait for it |
| 3 | D | pass pulls p from A, returns | this `sched_balance_rq()` call computed `env->cpus` while A was preferred (`fair.c:13770`) |
| 4 | D | p runs, `migrate_disable()` | lockless fast path |
| 5 | A | `select_fallback_rq()` returns C | `is_cpu_allowed(p, C)` is `cpu_online(C)` |
| 6 | D | p `migrate_enable()`, preempted | lockless, `cpus_ptr` still `&cpus_mask` |
| 7 | B | pass pulls p from D, returns | the queued stop work cannot run before this |
| 8 | C | grace period ends, rq offline, `sched_cpu_wait_empty()`, `stop_machine()` queued | no reader left |
| 9 | B | active balance moves p to A | checks `cpu_active()` of A and B only |
| 10 | A | `rq_lock()`, p queued on A, migration enabled: `move_queued_task(p, C)` | no recheck in `22bdf9cf90ec` |
| 11 | C | `sched_cpu_dying()` warns "Dying CPU not properly vacated!" | `migration/C` runs `multi_cpu_stop`, so `balance_push()` has not run; afterwards C's stopper is disabled and `balance_push()` cannot queue its stop work (section 9) |

If step 10 happened before step 8's `stop_machine()`, p would run on C
and `balance_push()` would move it away. The model includes that
eviction (`BalancePush_EvictFromHotplugCpu`).

## 4. Conditions and timing

The model has no time. A real execution also needs:

- **A stalls** between `select_fallback_rq()` and `rq_lock()`, with IRQs
  disabled, for the rest of C's grace period and its teardown up to
  `stop_machine()`. That is milliseconds. Only vCPU preemption by the host
  explains it. The steal governor marks a vCPU non-preferred precisely
  when steal time is high, so this is the environment the code runs in.
  It is still a stall at one exact instruction.
- **B and D stall.** B stays non-preemptible from before A queued the
  active balance work (A was still preferred) until B pulls p. D pulls p
  inside the same `sched_balance_rq()` call that computed `env->cpus`
  before the steal governor marked A non-preferred. The mask is recomputed
  per call, so a later domain level of the same pass would skip A. The
  governor runs every `interval_ms` (default 1 s, minimum 100 ms) under
  `cpus_read_lock()`, so it cannot flip A during the hotplug operation
  itself.
- **!PREEMPT_RT.** On PREEMPT_RT the softirq pass is preemptible, so the
  queued active balance runs on B before B can pull p. A newidle pass
  cannot be B either: active balance is not queued while `busiest->curr`
  is dequeued (`fair.c:13972`).
- **Preemption model.** On 7.4 the only options on x86 and arm64 are FULL
  and LAZY. With either, p is still queued on A when the stopper starts, so
  D's pass is the only way off A.
- **Selection order.** C must be the first online CPU in A's node that
  `p->cpus_mask` allows. The model lets selection pick any allowed CPU.
- **Config.** `CONFIG_STEAL_GOVERNOR` (selects `PREFERRED_CPU`, `default m`)
  must be enabled. The Phase 3 x86 configs did not enable it.

- **A preceding hotplug operation and its grace period.** The steal
  governor clears A's preferred bit under `cpus_read_lock()` after D's pass
  computed `env->cpus`, so before the offline of C takes
  `cpus_write_lock()` (`cpu.c:1415`). `percpu_down_write()` calls
  `rcu_sync_enter()`, which runs `synchronize_rcu()` when
  `cpu_hotplug_lock`'s rcu_sync is idle (`rcu/sync.c:105-142`). That grace
  period would wait for D's pass. The write lock is taken only by
  `_cpu_down()`, `_cpu_up()` and ACPI processor hot-add/eject
  (`drivers/acpi/acpi_processor.c:236, 499`), so a preceding hotplug
  operation must have left rcu_sync in `GP_EXIT`: the grace period G1 that
  its `rcu_sync_exit()` requested has not ended (`rcu_sync_func()` has not
  run). Cfg7 (no such operation) passes. A vCPU hot-remove runs two write
  sections back to back (offline, then eject).
- **G1 must not wait for the passes, and G2 must come right after it.**
  Tree RCU runs one grace period at a time, so C's `synchronize_rcu()` in
  `sched_cpu_deactivate()` gets a later grace period G2. If G1 waits for B's
  or D's pass (the pass began before G1, or before its CPU reported a
  quiescent state for G1), G2 starts only after both passes, by which time
  A's stopper holds `p->pi_lock`. G2 then waits for A, and the move happens
  before `sched_cpu_wait_empty()` (Cfg8, PASS). The same happens if any
  other grace period starts between G1's end and C's request, since it
  also waits for the passes. So the trace needs: G1 starts; B and D report
  their quiescent states for it; their passes begin; some other CPU keeps
  G1 from ending (a preempted vCPU, for example) past C's
  `cpus_write_lock()`, ideally until C's `synchronize_rcu()` has requested
  G2; and G2 starts, and A reports its quiescent state for it, before A's
  stopper takes `p->pi_lock`. The model has only G1 and G2, and lets G1 end
  before `sched_cpu_deactivate()`.
- **RCU ordering.** `synchronize_rcu()` must wait for pre-existing
  readers and may also wait for later ones: a CPU can notice a new grace
  period late. The trace needs A to have reported its quiescent state for
  C's grace period (for example at the switch to the stopper, after A
  noticed the grace period) before the stopper's IRQ-off section. If it
  has not, the grace period waits for A and the move happens before
  `sched_cpu_wait_empty()`, which is harmless.

Without a hotplug operation the window is harmless. A move to an active C
is legal, and a move to an inactive C before `stop_machine()` is undone by
`balance_push()`.

## 5. Model results

| Config | Variant | Result | Distinct states |
|---|---|---|---|
| Cfg1 | no `migrate_disable()` | PASS | 45,564 |
| Cfg2 | user task, `22bdf9cf90ec` stopper, preceding hotplug operation, G1 does not wait for the passes | `NoStrandedTaskOnDyingCpu` violated | 20-state trace |
| Cfg3 | `__select_fallback_rq()` under `rq_lock()` | PASS | 41,994 |
| Cfg4 | `v7.4-rc5` `__migrate_task()` recheck | PASS | 62,224 |
| Cfg5 | `__balance_push_cpu_stop()`, `22bdf9cf90ec` | PASS | 13,408 |
| Cfg6 | unbound FAIR kthread, `22bdf9cf90ec` stopper | `NoStrandedTaskOnDyingCpu` violated | 20-state trace |
| Cfg7 | as Cfg2, no preceding hotplug operation | PASS | 34,530 |
| Cfg8 | as Cfg2, G1 waits for the passes | PASS | 45,632 |

Cfg3 had 38,766 states until 2026-12-05, when its stopper's select and move
became two steps (section 10). Cfg9-19 are in section 10.

`__balance_push_cpu_stop()` is immune because only one CPU is unplugged at
a time (`cpus_write_lock`) and active balance towards the inactive CPU is
refused.

Abstractions are listed in the module header. The most important: the
steal governor toggle on B is over-approximated, preemption of p inside a
migrate-disabled section is omitted, and each balance pass is one boolean
that may end when it pulls p.

## 6. Corrections to the earlier analysis

The earlier version of this document and model (before 2026-12-03 21:00)
claimed a three-CPU trace and called it "genuinely reachable" with "severe
kernel consequences". Three steps of that trace were wrong:

1. p ran on B while active balance work was already queued on B. The
   stop-class work would preempt p. Fixed with a fourth CPU D.
2. B pulled p from non-preferred A with a fresh balance pass. A new pass
   masks `env->cpus` with `cpu_preferred_mask` (`fair.c:13770`) and newidle
   balance bails on a non-preferred CPU (`fair.c:14896`). The pull now
   comes from D's pass that began while A was preferred.
3. `synchronize_rcu()` in `sched_cpu_deactivate(C)` could finish while B's
   pass was still running. Both passes now block the grace period.

`v7.4-rc5` itself was never exposed. Cfg2 models the stopper as changed by
`22bdf9cf90ec`, and Cfg4 (the `rc5` code) passes.

The Lean theorems `exists_pre_rqlock_aba_violation` and
`exists_unbound_kthread_aba_violation` still use the three-CPU step
relation of item 1 and 2. They show reachability in that coarser
abstraction only. Theorems 1-4 (stabilization under `pi_lock`, and under
`pi_lock` + `rq->lock`) are about an over-approximating step relation and
are unaffected.

## 7. Field stabilization for `is_cpu_allowed(p, cpu)` (`core.c:2567-2598`)

| Field | Writer synchronization | Stable under `p->pi_lock` alone? | Stable under `p->pi_lock` + `rq->lock`, p queued on rq? |
|---|---|---|---|
| `p->cpus_ptr`, `p->cpus_mask` | `p->pi_lock` | yes | yes |
| `p->migration_disabled` | lockless fast paths while p runs elsewhere | **no** | yes: p is queued, not running |
| `cpu_active()`, `cpu_dying()`, `rq->online` | `sched_cpu_deactivate()` + `synchronize_rcu()` | only for CPUs seen active by a migration-enabled task | yes |
| `cpu_online()` | cleared in `take_cpu_down()` inside `stop_machine()` | no: stays true after `rq->online = 0` | not consulted for a migration-enabled task |
| `cpu_preferred()` | steal governor under `cpus_read_lock()` | no, but a soft hint only | no, soft hint only |
| `task_cpu(p)` | `rq->lock` | no, hint only | yes |

## 8. Review of the `sched/urgent` series against the earlier checklist

1. **`__select_fallback_rq()` under `rq_lock()` in the push stoppers:** not
   done. `select_fallback_rq()` now takes `__task_rq_lock(p)` itself, so the
   comment's reason for selecting before `rq_lock()` ("may acquire the rq
   lock in case of fallback") no longer applies.
2. **`rq->lock` self-deadlock through `set_cpus_allowed_force()`:** fixed.
   `3cc5c627fe9e` adds `__set_cpus_allowed_force()`, and `c84e634589c8`
   uses it in `__select_fallback_rq()` and `cpuset_cpus_allowed_fallback()`.
3. **`migration_cpu_stop()`:** `22bdf9cf90ec` checks
   `is_cpu_allowed(p, arg->dest_cpu)` under the rq lock and falls back to
   `__select_fallback_rq()`.

Possible hardening for the npc stopper (tested only in the reproduction
harness, section 9):

```c
scoped_guard (raw_spinlock_irq, &p->pi_lock) {
	rq_lock(rq, &rf);
	rq->npc_push_work_pending = false;
	update_rq_clock(rq);

	if (task_rq(p) == rq && task_on_rq_queued(p) &&
	    !is_migration_disabled(p)) {
		int cpu = __select_fallback_rq(rq->cpu, p);
		struct rq *dest_rq = move_queued_task(rq, &rf, p, cpu);
		...
```

Cfg3 models this variant. Its cpuset fallback updates the rq clock a second
time; section 10 adds `rq_clock_start_loop_update()` around the select.

## 9. Reproduction with injected delays (2026-12-04)

Harness: [runtime/sched-npc-repro/](../runtime/sched-npc-repro/README.md),
on `v7.4-rc5` + `sched/urgent` (`22bdf9cf90ec`), x86-64 QEMU/KVM guest with
7 vCPUs, `PREEMPT_LAZY`, `HZ=1000`, `CONFIG_STEAL_GOVERNOR=m`. CPU names as
in the mail (A source, B unplugged, C and D balance passes), so B and C are
swapped relative to sections 3-5.

Injected: busy-waits at the points of section 4 (A's stopper before and
after `select_fallback_rq()`, D's and C's passes after `env->cpus`, p's
`migrate_disable()` section, and a CPU E that holds up the preceding online's
grace period G1). The held passes, and one pass on A, use a fixed source
CPU instead of the busiest-group search, and A's pass queues active balance
on C even if `need_active_balance()` says no. The rest is the kernel's own
code.

| Kernel | Runs | Warning | Offline of B returns | A's stopper moves p to |
|---|---|---|---|---|
| `22bdf9cf90ec` + hooks | 5 | 5 | 0 | B |
| + `__select_fallback_rq()` under `rq_lock()` | 3 | 0 | 3 | C |

Each run checked that A reported its quiescent state for B's grace period
before taking `p->pi_lock`, and that rcu_sync was in `GP_EXIT` (3) before
B's `cpus_write_lock()`. In the traces, C's active balance moved p back to
A before B's grace period ended (steps 9 and 8 swapped); both orders reach
step 10.

Consequence beyond the model's invariant: after the warning, p runs on the
offline B. `balance_push()` cannot queue its stop work there
(`stop_one_cpu_nowait()` warns at `stop_machine.c:391`). Since the test task
never blocks, B never reaches the idle loop, `_cpu_down()` does not return,
and RCU reports "Offline CPU 1 blocking current GP". A task that blocks
would let B finish going offline.

An earlier harness version only required G1 to be running when the passes
were held. In two of its three base runs A's stopper never got past its
gate. The likely cause is that G1 waited for the held passes (the Cfg8
case). Runs like these showed the G1 conditions in section 4.

## 10. Where to call `__select_fallback_rq()` (2026-12-05)

Peter's reply of 2026-12-04
([lore](https://lore.kernel.org/all/20261204124434.GT2668804@noisy.programming.kicks-ass.net/))
moves `__select_fallback_rq()` right after `rq_lock()` in both push
stoppers, before the `task_rq()`/queued checks. The model covers it with
`ModelFallback = TRUE` on tip `sched/urgent` `6b4390894767`: a cpuset
fallback when p has no allowed CPU, a check that it holds the lock of
`task_rq(p)` (`do_set_cpus_allowed()` asserts it), and a check for two
`update_rq_clock()` calls in one `rq_lock()` section (`WARN_DOUBLE_CLOCK`).
The QEMU/KVM tests and the diffs are in
[runtime/sched-npc-repro/peterz-diff-20261204/](../runtime/sched-npc-repro/peterz-diff-20261204/README.md).

| Variant | Lock of `task_rq(p)` | Clock | Original race | QEMU: test A, test B |
|---|---|---|---|---|
| tip | Cfg18 PASS | Cfg18 PASS | Cfg17 violated, 20 states | 0/2, 0/3 |
| Peter's diff (`peter-1344.diff`) | Cfg9 violated, 7 states | Cfg11 violated, 4 states | Cfg10 PASS | 2/2, 3/3 |
| select in the checks (`select-in-checks.diff`) | | Cfg12 violated, 4 states | Cfg3 PASS | 2/2, 0/3 |
| same with `rq_clock_start/stop_loop_update()` (`select-in-checks-skipclock.diff`) | Cfg13-15 PASS | Cfg13-15 PASS | Cfg13-15 PASS | 0/2, 0/3 |

- Cfg9 is test B: C's offline takes the write lock, p's mask becomes C
  only and p moves to C, C goes inactive. A's stopper then takes
  `p->pi_lock` and rq A's lock, and the fallback changes p on C.
- Cfg11 and Cfg12 are test A, a task pinned to the CPU being unplugged.
  `sched_change_begin()` in the fallback updates the clock. With Peter's
  diff `update_rq_clock()` follows, with the select in the checks it came
  first.
- Cfg16 shows that the stopper of Cfg14 does run the fallback, under its own
  rq lock. In the npc configurations the fallback runs in `balance_push()`
  on C. The npc stopper never needs it there, since with p still queued on A
  either A or a preferred CPU is allowed.
- Cfg15 has the same state space as Cfg13: in this model a dying CPU is
  always inactive too.
- Not modelled: `migration_cpu_stop()`, which in tip also calls
  `__select_fallback_rq()` before `update_rq_clock()`.

| Config | Distinct states |
|---|---|
| Cfg10 | 85,520 |
| Cfg13, Cfg15 | 63,840 |
| Cfg14 | 11,312 |
| Cfg18 | 97,746 |
| Cfg19 | 15,532 |
