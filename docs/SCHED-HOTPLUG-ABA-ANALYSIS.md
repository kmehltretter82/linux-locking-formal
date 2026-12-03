# Formal Analysis: Scheduler Push-Stopper `is_cpu_allowed()` / `migrate_disable()` ABA Window

Pinned Kernel Reference: **Linux `v7.4-rc5` (`fe6ff8d5d67`)**
Mechanized Artifacts:
- TLA+/TLC model (6 configs): [models/scheduler/SchedHotplugPush.tla](../models/scheduler/SchedHotplugPush.tla)
- Lean 4 proofs (8 theorems, zero `sorry`): [proofs/lean/FieldStabilization.lean](../proofs/lean/FieldStabilization.lean)
- Saved TLC counterexample traces:
  - [evidence/traces/tlc_sched_hp_cfg2_npc_aba.trace.txt](../evidence/traces/tlc_sched_hp_cfg2_npc_aba.trace.txt)
  - [evidence/traces/tlc_sched_hp_cfg6_unbound_kthread_aba.trace.txt](../evidence/traces/tlc_sched_hp_cfg6_unbound_kthread_aba.trace.txt)

---

## 1. Executive Summary

When replacing `__migrate_task(rq, &rf, p, cpu)` (which re-checked `is_cpu_allowed(p, dest_cpu)` under `rq->lock`) with direct `move_queued_task(rq, &rf, p, cpu)` in `__balance_push_cpu_stop()` (`kernel/sched/core.c:8455-8475`) and `sched_non_preferred_cpu_push_stop()` (`kernel/sched/core.c:11355-11395`):

1. **Peter Zijlstra's `p->pi_lock` + `synchronize_rcu()` argument is formally sound for normal affinity changes and CPU hotplug** — verified in both TLC (`Cfg1_NormalHotplugSafe`: 3,296 states) and Lean 4 (`pi_lock_rcu_stabilizes_user_task`, `pi_lock_rcu_stabilizes_unbound_kthread`).
2. **Unsynchronized `steal_governor.c` `set_cpu_preferred()` updates are benign** for offline-rq safety (`steal_governor_preferred_flip_preserves_rqOnline`).
3. **`__balance_push_cpu_stop()` is immune** (`Cfg5_BalancePush_DirectMoveSafe`: 1,288 states), because `rq->cpu` is already `!cpu_active` (blocking `__active_load_balance_cpu_stop()` from pushing `p` back to `A`) and `cpus_write_lock` prevents a second CPU `C` from offlining concurrently.
4. **`sched_non_preferred_cpu_push_stop()` has a genuinely reachable ABA race when `select_fallback_rq()` runs before `rq_lock(rq)`**, affecting **both** regular user FAIR tasks (`Cfg2`) and unbound FAIR kthreads (`Cfg6`), with **severe kernel consequences**:
   - `move_queued_task(rqA, &rf, p, C)` enqueues `p` onto a dying CPU `C` that already passed `sched_cpu_deactivate(C)`'s `synchronize_rcu()` AND `sched_cpu_wait_empty(C)` (while `cpu_online(C)` is still `true` during `takedown_cpu()` -> `stop_machine(take_cpu_down)`).
   - Because `migration/C` (`SCHED_STOP`) preempts FAIR `p` and never yields back to `balance_push()`, `take_cpu_down(C)` -> `sched_cpu_dying(C)` (`kernel/sched/core.c:8884-8900`) fires **`WARN(true, "Dying CPU not properly vacated!")`** and strands `p` permanently on dead CPU `C`.
5. **Moving `__select_fallback_rq()` inside `rq_lock(rq)` eliminates the race completely** (`Cfg3_NpcPush_UnderRqLockSafe`: 3,024 states; Lean 4 `pi_lock_and_rqlock_stabilizes_mig_disabled`).
6. **Critical implementation pitfall to check in Peter's upcoming `__select_fallback_rq()` patch:**
   Both `select_fallback_rq()`'s `case possible:` (`core.c:3666`) **AND** `case cpuset:` (`cpuset_cpus_allowed_fallback()` at `kernel/cgroup/cpuset.c:4308`) call **`set_cpus_allowed_force()`** (`core.c:2877`), which takes **`scoped_guard(__task_rq_lock, p)`** (`core.c:2889`)! Calling either under an already-held `rq->lock` will **self-deadlock on `rq->lock`** unless both branches use a locked `__set_cpus_allowed_force()` / `do_set_cpus_allowed()` path.

---

## 2. Field-by-Field Stabilization Matrix for `is_cpu_allowed(p, cpu)` (`kernel/sched/core.c:2543-2595`)

| Field / predicate read | Source location | Writer synchronization | Stabilized by `raw_spin_lock_irq(&p->pi_lock)` alone? | Stabilized by `p->pi_lock` + `rq->lock` (with `p` queued on `rq`)? |
|---|---|---|---|---|
| `p->cpus_ptr` / `p->cpus_mask` | `core.c:2570` | `p->pi_lock` (`__set_cpus_allowed_ptr_locked`, `set_cpus_allowed_force`, `migrate_disable_switch`) | **Yes** | **Yes** |
| `task_cpu_possible_mask(p)` | `core.c:2570` | Immutable arch property of `p` | **Yes** | **Yes** |
| `p->migration_disabled` | **`core.c:2574`** | **Lockless fast path** (`migrate_disable()` / `migrate_enable()` while `p` runs on another CPU with `p->cpus_ptr == &p->cpus_mask`) | **NO** — `p` can run on CPU `B` while CPU `A` holds `p->pi_lock` without `rq->lock`! | **Yes** — `p` is queued on `rq`, cannot be running (`!p->on_cpu`), and cannot be pulled off `rq` while `rq->lock` is held |
| `cpu_active(c)` / `cpu_dying(c)` / `rq(c)->online` | `core.c:2581, 2585` | `sched_cpu_deactivate(c)` clears `cpu_active`/`cpu_preferred`, sets `cpu_dying`/`balance_push`, then waits `synchronize_rcu()` before `sched_set_rq_offline()` | **Conditional**: **Yes** *only* for CPUs observed `cpu_active` / `!cpu_dying` while holding `pi_lock` (IRQs/preempt off => non-preemptible RCU read-side section, even on `PREEMPT_RT`). **No** if `is_migration_disabled(p)` bypassed `cpu_active`/`cpu_dying`! | **Yes** (unconditionally, because `is_migration_disabled(p)` is stabilized false) |
| `cpu_online(c)` | `core.c:2575, 2583, 2594` | Cleared in `__cpu_disable()` inside `stop_machine(take_cpu_down)` (`kernel/cpu.c:1282, 1316`) — **AFTER** `sched_cpu_deactivate()`, `synchronize_rcu()`, `sched_set_rq_offline()`, and `sched_cpu_wait_empty()`! | **No** for `rq->online`: `cpu_online(C)` remains `true` while `rq(C)->online == 0`! | N/A for non-pinned FAIR tasks (`!is_migration_disabled(p)` never takes the `cpu_online` fast path) |
| `cpu_preferred(c)` | `core.c:2546` | `steal_governor.c` (`decrease_preferred_cpus()`) without `pi_lock` or `synchronize_rcu()` | **No**, but **benign**: losing `cpu_preferred` leaves `cpu_active(c) == true` and `rq(c)->online == true` | **No**, still benign (soft hint only) |
| `task_cpu(p)` in `task_can_migrate_to_preferred()` | `core.c:2555` | `rq->lock` (`set_task_cpu()`) | **No** (racy if `p` migrates to `B`), benign hint only | **Yes** |

---

## 3. Exact Kernel Interleaving & Consequences (`Cfg2` & `Cfg6`)

Verified step-by-step against `v7.4-rc5` (`fe6ff8d5d67`):

1. **Hotplug teardown on CPU `C` (`core.c:8749-8845`, `kernel/cpu.c:1304-1316`):**
   - `sched_cpu_deactivate(C)` sets `cpu_dying(C) = true`, `cpu_preferred(C) = false`, `cpu_active(C) = false`, `balance_push_set(C, true)`, completes `synchronize_rcu()`, and calls `sched_set_rq_offline(rqC, C)` (`rqC->online = 0`).
   - `sched_cpu_wait_empty(C)` sees `rqC` empty and returns.
   - `takedown_cpu(C)` parks `cpuhp/C`, takes `irq_lock_sparse()`, and invokes `stop_machine_cpuslocked(take_cpu_down, NULL, cpumask_of(C))`. At this point **`cpu_online(C)` is still `true`**, `migration/C` (`SCHED_STOP`) is running `multi_cpu_stop` waiting on CPU `A`, and CPU `A`'s `multi_cpu_stop` work is queued **behind** the already-running `sched_non_preferred_cpu_push_stop(p)`.
2. **Stopper on CPU `A` acquires `p->pi_lock` (`core.c:11365`):**
   - CPU `A` is `cpu_active(A) == true` and `cpu_preferred(A) == false`.
   - `sched_non_preferred_cpu_push_stop(p)` takes `raw_spin_lock_irq(&p->pi_lock)` (without `rqA->lock`).
3. **Load balancer pulls `p` from `A` to `B` and `p` runs lockless `migrate_disable()`:**
   - CPU `B` pulls queued `p` from `rqA` via `sched_balance_rq()` / `sched_balance_newidle()` (takes `rq` locks only, never `p->pi_lock`).
   - `p` runs on `B` and executes lockless `migrate_disable()` (`p->migration_disabled = 1`, while `p->cpus_ptr` lazily remains `&p->cpus_mask`).
4. **`select_fallback_rq(A, p)` picks dying CPU `C` (`core.c:3640, 2574-2575`):**
   - `select_fallback_rq()` iterates `cpumask_of_node(nid)` (then `p->cpus_ptr`) — **not** `cpu_active_mask`.
   - When `C` is checked first, `is_cpu_allowed(p, C)` hits `if (is_migration_disabled(p)) return cpu_online(C);` -> returns **`true`**, bypassing both `cpu_active(C)` (for user tasks) and `cpu_dying(C)` (for unbound kthreads)!
   - `select_fallback_rq()` returns `cpu = C`.
5. **Lockless `migrate_enable()` + in-flight `__active_load_balance_cpu_stop()` returns `p` to `A` (`fair.c:14090-14165`, `11133-11220`):**
   - `p` executes the lockless `migrate_enable()` fast path (`p->migration_disabled = 0`, zero `pi_lock`).
   - An in-flight `__active_load_balance_cpu_stop()` on `migration/B` with `busiest_rq->push_cpu == A` (queued before `A` lost `cpu_preferred`):
     - Preempts `p` on `B` (automatically satisfying `!task_on_cpu(p)` and `busiest_rq->nr_running > 1`).
     - Checks only `if (!cpu_active(busiest_cpu) || !cpu_active(target_cpu))` (`fair.c:14103`) — **not** `cpu_preferred(target_cpu)` and never takes `p->pi_lock`.
     - Calls `detach_one_task()` -> `can_migrate_task()` (`fair.c:11133`, which does not check `cpu_preferred`; `task_is_ineligible_on_dst_cpu()` checks EEVDF `PLACE_LAG` only and is skipped when `nr_balance_failed > 0` or `dst_cfs_rq` is empty).
     - Calls `attach_one_task(rqA, p)` while CPU `A` still has not taken `rqA->lock`.
6. **Direct `move_queued_task()` strands `p` on dead CPU `C` (`core.c:11378-11385`, `2620-2638`, `8884-8900`):**
   - CPU `A` acquires `rq_lock(rqA)`, sees `task_rq(p) == rqA && task_on_rq_queued(p) && !is_migration_disabled(p)`, and calls `move_queued_task(rqA, &rf, p, C)` -> `activate_task(rqC, p, 0)`.
   - CPU `A` exits `sched_non_preferred_cpu_push_stop()` and enters `multi_cpu_stop`.
   - `migration/C` (`SCHED_STOP`) runs `take_cpu_down(C)` -> `__cpu_disable()` (`cpu_online(C) = false`) -> `sched_cpu_dying(C)` without ever yielding to `balance_push()`.
   - `sched_cpu_dying(C)` sees `rqC->nr_running == 2 != 1`, fires **`WARN(true, "Dying CPU not properly vacated!")`** + `dump_rq_tasks(rqC)`, and takes CPU `C` offline with FAIR task `p` permanently stranded on `rqC`.

---

## 4. Review Checklist for Peter's Upcoming `__select_fallback_rq()` Patch

When reviewing the revised patch series:
1. **Call site placement:** Check that `__select_fallback_rq()` is called **inside `rq_lock(rq, &rf)`** after verifying `task_rq(p) == rq && task_on_rq_queued(p)` (and `&& !is_migration_disabled(p)` in `sched_non_preferred_cpu_push_stop()`). This both avoids wasted `select_fallback_rq()` work when `p` already migrated away and closes the `Cfg2`/`Cfg6` ABA window (`Cfg3`).
2. **`cpuset_cpus_allowed_fallback()` `rq->lock` self-deadlock trap (`kernel/cgroup/cpuset.c:4299-4312`):**
   Verify that **both** fallback branches inside `__select_fallback_rq()`:
   - `case cpuset:` -> `cpuset_cpus_allowed_fallback(p)` -> `set_cpus_allowed_force()` (`cpuset.c:4308`)
   - `case possible:` -> `set_cpus_allowed_force(p, task_cpu_fallback_mask(p))` (`core.c:3666`)
   do **NOT** call `set_cpus_allowed_force()` (which takes `scoped_guard(__task_rq_lock, p)` at `core.c:2889` and would self-deadlock on `rq->lock`!), and instead call a locked `__set_cpus_allowed_force()` / `do_set_cpus_allowed()` variant directly while `rq->lock` is already held (keeping `kfree_rcu()` for `ac.user_mask`).
3. **`migration_cpu_stop()` consistency (`core.c:2685-2750`):** Confirm that any caller still receiving a pre-computed `arg->dest_cpu` (such as `migration_cpu_stop()` from `set_cpus_allowed_ptr()`) continues to recheck `is_cpu_allowed(p, dest_cpu)` or falls back to `__select_fallback_rq()` under `rq->lock`.
