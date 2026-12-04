# npc push stopper race: reproduction with injected delays

Debug-only harness for the interleaving in
[docs/SCHED-HOTPLUG-ABA-ANALYSIS.md](../../docs/SCHED-HOTPLUG-ABA-ANALYSIS.md)
(model `Cfg2`). Not for merging. It runs on `v7.4-rc5` plus
`peterz/queue.git sched/urgent` (`sched-urgent-patches/`, head
`22bdf9cf90ec`).

What is injected (`npcr.c`, hooks from `apply_hooks.py`):

- Busy-waits at fixed points that stand in for vCPU preemption: A's npc
  stopper (under `p->pi_lock`, before and after `select_fallback_rq()`), D's
  and C's softirq balance passes (after `env->cpus` is computed), p's
  `migrate_disable()` section on D, and a non-preemptible spin on E that
  holds up the grace period G1 of the preceding online of X.
- Steering: the held passes on D and C, and one pass on A, use a fixed
  source CPU instead of the busiest-group search, and A's pass queues active
  balance on C regardless of `need_active_balance()`.
- Everything else is the kernel's own code: `can_migrate_task()`, the
  active balance checks, `pi_lock`, RCU, hotplug, `stop_machine()`.

CPU names follow the mail (A source, B unplugged, C and D balance passes):
A=2, B=1, C=3, D=4, X=5, E=6. CPU0 runs init and `rcu_preempt`.

`apply_fix.py` adds the candidate fix on top of the hooks: select with
`__select_fallback_rq()` under `rq_lock()` after the checks. The waits stay
at the same places.

## Running

On an x86-64 host with KVM (an `n2-standard-16` Spot VM was used):

    ~/w/patches/  <- sched-urgent-patches/*.patch
    ~/w/npcr/     <- npcr.c apply_hooks.py apply_fix.py build.sh run.sh init
    bash ~/w/npcr/setup.sh   # deps, v7.4-rc5 clone, git am
    cd ~/w && bash npcr/build.sh base && bash npcr/build.sh fix fix
    bash npcr/run.sh base 5; bash npcr/run.sh fix 3

`init` sets up the threads, onlines X, flips A to non-preferred, starts the
offline of B in the background, and dumps the npcr state, the trace and
dmesg 5 s later. It then crashes the guest on purpose (`sysrq c`), because
`poweroff` would wait for the hung offline.

## Results (2026-12-04)

`results-20261204/run-b/` (final harness):

| Kernel | Runs | `sched_cpu_dying()` warning | Offline of B returns | A's stopper moves p to |
|---|---|---|---|---|
| base (`22bdf9cf90ec` + hooks) | 5 | 5 | 0 | CPU1 (B) |
| fix (+ `__select_fallback_rq()` under `rq_lock()`) | 3 | 0 | 3 | CPU3 (C) |

Every run went through the whole interleaving (A holds `p->pi_lock` after
reporting its quiescent state for B's grace period, D pulls p, p is
migration-disabled on D, C pulls p, C's active balance moves p back to A,
B runs `multi_cpu_stop()`).

On the base kernel `sched_cpu_dying()` warns "Dying CPU not properly
vacated!" with p queued on CPU1. p then runs on the offline CPU1;
`balance_push()` cannot queue its stop work there
(`WARNING: kernel/stop_machine.c:391 at stop_one_cpu_nowait`). Because p
never blocks, CPU1 never reaches the idle loop, `_cpu_down()` does not
return, and RCU reports "Offline CPU 1 blocking current GP" (seen in the
runs with the 120 s timeout, `run-a/res/base/run-3.log`).

`results-20261204/run-a/` is from the previous harness, whose hold gate did
not require D and C to have reported their quiescent states for G1. In two
of three base runs A's stopper never got past its gate, because B's grace
period did not start while the passes were held. The likely cause is that G1
waited for the passes, which is the harmless case of model `Cfg8`. The third
run hit the warning. Both fix runs moved p to CPU3.
