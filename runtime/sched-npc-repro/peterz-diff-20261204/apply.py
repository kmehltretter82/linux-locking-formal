#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Apply a stopper variant and the npcf debug hooks to a tip sched/urgent tree.

usage: apply.py <tree> <variant>

variants (all change only __balance_push_cpu_stop() and
sched_non_preferred_cpu_push_stop() in kernel/sched/core.c):
  base       tip sched/urgent as is (select_fallback_rq() before rq_lock())
  peter      Peter's 2026-12-04 13:44 diff (__select_fallback_rq() right after
             rq_lock(), before the task_rq()/queued checks); applied with
             git apply from peter-1344.diff
  after      __select_fallback_rq() under rq_lock(), inside the
             task_rq()/queued checks
  afterskip  like after, with the select bracketed by
             rq_clock_start_loop_update()/rq_clock_stop_loop_update()
"""
import subprocess
import sys
from pathlib import Path

T = Path(sys.argv[1])
VARIANT = sys.argv[2]
HERE = Path(__file__).resolve().parent


def edit(rel, pairs):
    p = T / rel
    s = p.read_text()
    for old, new in pairs:
        n = s.count(old)
        if n != 1:
            sys.exit(f"{rel}: anchor found {n} times: {old[:70]!r}")
        s = s.replace(old, new)
    p.write_text(s)


BP_OLD = (
    "\t\tcontext_unsafe_alias(rq);\n\n"
    "\t\tcpu = select_fallback_rq(rq->cpu, p);\n\n"
    "\t\trq_lock(rq, &rf);\n"
    "\t\tupdate_rq_clock(rq);\n"
    "\t\tif (task_rq(p) == rq && task_on_rq_queued(p))\n"
    "\t\t\trq = move_queued_task(rq, &rf, p, cpu);\n"
    "\t\trq_unlock(rq, &rf);\n")
NPC_OLD = (
    "\tscoped_guard (raw_spinlock_irq, &p->pi_lock) {\n"
    "\t\t/*\n"
    "\t\t * select_fallback_rq() may acquire the rq lock in case of\n"
    "\t\t * fallback. So call it before grabbing rq lock. If the task\n"
    "\t\t * migrates to another CPU before the rq lock is acquired,\n"
    "\t\t * subsequent validation of task's current rq will help to\n"
    "\t\t * safely bail out.\n"
    "\t\t */\n"
    "\t\tcpu = select_fallback_rq(rq->cpu, p);\n"
    "\t\tcontext_unsafe_alias(rq);\n"
    "\t\trq_lock(rq, &rf);\n"
    "\t\trq->npc_push_work_pending = false;\n"
    "\t\tupdate_rq_clock(rq);\n\n"
    "\t\tif (task_rq(p) == rq && task_on_rq_queued(p) &&\n"
    "\t\t    !is_migration_disabled(p)) {\n"
    "\t\t\tstruct rq *dest_rq = move_queued_task(rq, &rf, p, cpu);\n")


def select(skip, indent):
    t = "\t" * indent
    if not skip:
        return f"{t}cpu = __select_fallback_rq(rq->cpu, p);\n"
    return (f"{t}rq_clock_start_loop_update(rq);\n"
            f"{t}cpu = __select_fallback_rq(rq->cpu, p);\n"
            f"{t}rq_clock_stop_loop_update(rq);\n")


def after(skip):
    edit("kernel/sched/core.c", [
        (BP_OLD,
         "\t\tcontext_unsafe_alias(rq);\n\n"
         "\t\trq_lock(rq, &rf);\n"
         "\t\tupdate_rq_clock(rq);\n"
         "\t\tif (task_rq(p) == rq && task_on_rq_queued(p)) {\n"
         + select(skip, 3) +
         "\t\t\trq = move_queued_task(rq, &rf, p, cpu);\n"
         "\t\t}\n"
         "\t\trq_unlock(rq, &rf);\n"),
        (NPC_OLD,
         "\tscoped_guard (raw_spinlock_irq, &p->pi_lock) {\n"
         "\t\tcontext_unsafe_alias(rq);\n"
         "\t\trq_lock(rq, &rf);\n"
         "\t\trq->npc_push_work_pending = false;\n"
         "\t\tupdate_rq_clock(rq);\n\n"
         "\t\tif (task_rq(p) == rq && task_on_rq_queued(p) &&\n"
         "\t\t    !is_migration_disabled(p)) {\n"
         "\t\t\tstruct rq *dest_rq;\n\n"
         + select(skip, 3) +
         "\t\t\tdest_rq = move_queued_task(rq, &rf, p, cpu);\n"),
    ])


if VARIANT == "base":
    pass
elif VARIANT == "peter":
    subprocess.run(["git", "-C", str(T), "apply", str(HERE / "peter-1344.diff")],
                   check=True)
elif VARIANT == "after":
    after(False)
elif VARIANT == "afterskip":
    after(True)
else:
    sys.exit(f"unknown variant {VARIANT}")

# ---------------------------------------------------------------- hooks
SCHED_H_DECL = r'''
/* npcf: debug-only test, kernel/sched/npcf.c */
struct npcf_state {
	int armed, abort;
	char abort_what[32];
	int a, y, z;
	struct task_struct *p;
	int y_locked, a_entered, a_spinning, p_moved, a_released, a_done;
	unsigned long p_loops;
};
extern struct npcf_state npcf;
bool npcf_npc_gate(struct rq *rq);
void npcf_npc_enter(struct task_struct *p, int cpu);
void npcf_npc_exit(struct task_struct *p, int cpu);
void npcf_deactivate_hook(unsigned int cpu);
#endif /* _KERNEL_SCHED_SCHED_H */
'''
sh = T / "kernel/sched/sched.h"
s = sh.read_text()
end = "#endif /* _KERNEL_SCHED_SCHED_H */\n"
assert s.endswith(end), "sched.h tail"
sh.write_text(s[: -len(end)] + SCHED_H_DECL)

edit("kernel/sched/core.c", [
    ("\tstruct task_struct *push_task = rq->curr;\n\n\tscoped_guard(rq_lock, rq) {\n",
     "\tstruct task_struct *push_task = rq->curr;\n\n"
     "\tif (unlikely(READ_ONCE(npcf.armed)) && npcf_npc_gate(rq))\n\t\treturn;\n\n"
     "\tscoped_guard(rq_lock, rq) {\n"),
    ("\t\tput_task_struct(p);\n\t\treturn 0;\n\t}\n\n"
     "\tscoped_guard (raw_spinlock_irq, &p->pi_lock) {\n",
     "\t\tput_task_struct(p);\n\t\treturn 0;\n\t}\n\n"
     "\tnpcf_npc_enter(p, rq->cpu);\n"
     "\tscoped_guard (raw_spinlock_irq, &p->pi_lock) {\n"),
    ("\t\trq_unlock(rq, &rf);\n\t}\n\n\tput_task_struct(p);\n\treturn 0;\n}\n\n"
     "/*\n * Push the current task running on non-preferred CPU(npc).\n",
     "\t\trq_unlock(rq, &rf);\n\t}\n\n"
     "\tnpcf_npc_exit(p, smp_processor_id());\n"
     "\tput_task_struct(p);\n\treturn 0;\n}\n\n"
     "/*\n * Push the current task running on non-preferred CPU(npc).\n"),
    ("\t * Do sync before park smpboot threads to take care the RCU boost case.\n"
     "\t */\n\tsynchronize_rcu();\n",
     "\t * Do sync before park smpboot threads to take care the RCU boost case.\n"
     "\t */\n\tnpcf_deactivate_hook(cpu);\n\tsynchronize_rcu();\n"),
])
edit("kernel/cpu.c", [
    ("static int __ref _cpu_down(unsigned int cpu, int tasks_frozen,\n",
     "void npcf_cpu_down_locked(unsigned int cpu);\n\n"
     "static int __ref _cpu_down(unsigned int cpu, int tasks_frozen,\n"),
    ("\tif (!cpu_present(cpu))\n\t\treturn -EINVAL;\n\n\tcpus_write_lock();\n\n"
     "\t/*\n\t * Keep at least one housekeeping cpu onlined",
     "\tif (!cpu_present(cpu))\n\t\treturn -EINVAL;\n\n\tcpus_write_lock();\n"
     "\tnpcf_cpu_down_locked(cpu);\n\n"
     "\t/*\n\t * Keep at least one housekeeping cpu onlined"),
])
(T / "kernel/sched/npcf.c").write_text((HERE / "npcf.c").read_text())
mk = T / "kernel/sched/Makefile"
m = mk.read_text()
if "npcf.o" not in m:
    mk.write_text(m.rstrip("\n") + "\nobj-y += npcf.o\n")
print(f"variant {VARIANT} and npcf hooks applied")
