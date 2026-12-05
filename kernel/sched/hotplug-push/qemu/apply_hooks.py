#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Insert the npcr debug hooks into a v7.4-rc5 + sched/urgent tree (argv[1])."""
import sys
from pathlib import Path
T = Path(sys.argv[1])

def edit(rel, pairs):
    p = T / rel
    s = p.read_text()
    for old, new in pairs:
        n = s.count(old)
        if n != 1:
            sys.exit(f"{rel}: anchor found {n} times: {old[:70]!r}")
        s = s.replace(old, new)
    p.write_text(s)

SCHED_H_DECL = r'''
/* npcr: debug-only test of the npc push stopper window (kernel/sched/npcr.c) */
struct npcr_state {
	int armed, abort, done;
	char abort_what[32];
	int a, b, c, d, x, e;
	struct task_struct *p, *hog, *bait, *blocker;
	int e_go, e_spinning, b_locked, x_done, rss_state_before_b_lock, b_sync_soon;
	unsigned long e_seq;
	int x_ready, d_held, c_held, a_alb_pass, alb_queued, flipped;
	int b_deact;
	unsigned long b_deact_jiffies, gp_snap;
	u64 qs_ok_ns;
	int a_pilock, d_steered, c_steered, p_md_done, bait_md_done, hog_go;
	int a_selected, a_selected_md, a_done, a_dest, a_moved;
	unsigned long p_loops, bait_loops;
	int p_last_cpu;
	u64 d_held_ns, c_held_ns, x_unlock_ns, flip_ns, a_pilock_ns, a_release_ns;
};
extern struct npcr_state npcr;
extern unsigned long npcr_msc_cpus;
int npcr_lb_steer(int this_cpu, struct sched_domain *sd, enum cpu_idle_type idle);
void npcr_lb_steer_refused(int this_cpu, int src);
bool npcr_force_alb(int this_cpu, int src_cpu);
void npcr_alb_queued(int this_cpu, int src_cpu);
bool npcr_npc_gate(struct rq *rq);
void npcr_npc_before_select(struct task_struct *p, int cpu);
void npcr_npc_after_select(struct task_struct *p, int cpu, int sel);
void npcr_npc_checked(struct task_struct *p, int cpu, int dest, int moved);
void npcr_deactivate_hook(unsigned int cpu);
unsigned long npcr_rcu_snap(void);
bool npcr_rcu_qs_reported(int cpu, unsigned long snap);
bool npcr_rcu_gp_waits_for(int cpu);
unsigned long npcr_rcu_gp_seq(void);

#endif /* _KERNEL_SCHED_SCHED_H */
'''
s = (T / "kernel/sched/sched.h").read_text()
end = "#endif /* _KERNEL_SCHED_SCHED_H */\n"
assert s.endswith(end), "sched.h tail"
(T / "kernel/sched/sched.h").write_text(s[: -len(end)] + SCHED_H_DECL)

edit("kernel/sched/fair.c", [
    ("\tcpumask_and(cpus, sched_domain_span(sd), cpu_preferred_mask);\n\n\tschedstat_inc(sd->lb_count[idle]);\n",
     "\tcpumask_and(cpus, sched_domain_span(sd), cpu_preferred_mask);\n\n"
     "\tif (unlikely(READ_ONCE(npcr.armed))) {\n"
     "\t\tint npcr_src = npcr_lb_steer(this_cpu, sd, idle);\n\n"
     "\t\tif (npcr_src >= 0) {\n"
     "\t\t\tif (!cpumask_test_cpu(npcr_src, cpus)) {\n"
     "\t\t\t\tnpcr_lb_steer_refused(this_cpu, npcr_src);\n"
     "\t\t\t\tgoto out_balanced;\n"
     "\t\t\t}\n"
     "\t\t\tbusiest = cpu_rq(npcr_src);\n"
     "\t\t\tenv.migration_type = migrate_task;\n"
     "\t\t\tenv.imbalance = 1;\n"
     "\t\t\tgoto npcr_steered;\n"
     "\t\t}\n"
     "\t}\n\n"
     "\tschedstat_inc(sd->lb_count[idle]);\n"),
    ("\tWARN_ON_ONCE(busiest == env.dst_rq);\n\n\tupdate_lb_imbalance_stat(&env, sd, idle);\n",
     "npcr_steered:\n\tWARN_ON_ONCE(busiest == env.dst_rq);\n\n\tupdate_lb_imbalance_stat(&env, sd, idle);\n"),
    ("\tif (!need_active_balance(&env))\n\t\tgoto out_unbalanced;\n",
     "\tif (!need_active_balance(&env) &&\n\t    !npcr_force_alb(this_cpu, cpu_of(busiest)))\n\t\tgoto out_unbalanced;\n"),
    ("\t\t\t\t    &busiest->active_balance_work);\n\t}\n\tpreempt_enable();\n",
     "\t\t\t\t    &busiest->active_balance_work);\n\t\tnpcr_alb_queued(this_cpu, cpu_of(busiest));\n\t}\n\tpreempt_enable();\n"),
])

edit("kernel/sched/core.c", [
    ("\tstruct task_struct *push_task = rq->curr;\n\n\tscoped_guard(rq_lock, rq) {\n",
     "\tstruct task_struct *push_task = rq->curr;\n\n"
     "\tif (unlikely(READ_ONCE(npcr.armed)) && npcr_npc_gate(rq))\n\t\treturn;\n\n"
     "\tscoped_guard(rq_lock, rq) {\n"),
    ("\t\tcpu = select_fallback_rq(rq->cpu, p);\n\t\tcontext_unsafe_alias(rq);\n",
     "\t\tnpcr_npc_before_select(p, rq->cpu);\n"
     "\t\tcpu = select_fallback_rq(rq->cpu, p);\n"
     "\t\tnpcr_npc_after_select(p, rq->cpu, cpu);\n"
     "\t\tcontext_unsafe_alias(rq);\n"),
    ("\t\trq->npc_push_work_pending = false;\n\t\tupdate_rq_clock(rq);\n",
     "\t\trq->npc_push_work_pending = false;\n\t\tupdate_rq_clock(rq);\n"
     "\t\tnpcr_npc_checked(p, rq->cpu, cpu, task_rq(p) == rq &&\n"
     "\t\t\t\t task_on_rq_queued(p) && !is_migration_disabled(p));\n"),
    ("\t * Do sync before park smpboot threads to take care the RCU boost case.\n\t */\n\tsynchronize_rcu();\n",
     "\t * Do sync before park smpboot threads to take care the RCU boost case.\n\t */\n"
     "\tnpcr_deactivate_hook(cpu);\n\tsynchronize_rcu();\n"),
])

edit("kernel/stop_machine.c", [
    ("struct cpu_stop_done {",
     "/* npcr debug test: CPUs that entered multi_cpu_stop() */\nunsigned long npcr_msc_cpus;\n\nstruct cpu_stop_done {"),
    ("\tlocal_save_flags(flags);\n\n\tif (!msdata->active_cpus) {",
     "\tset_bit(cpu, &npcr_msc_cpus);\n\tlocal_save_flags(flags);\n\n\tif (!msdata->active_cpus) {"),
])

edit("kernel/cpu.c", [
    ("static int __ref _cpu_down(unsigned int cpu, int tasks_frozen,\n",
     "void npcr_cpu_down_locked(unsigned int cpu);\nvoid npcr_cpu_down_prelock(unsigned int cpu, int rss_state);\n\nstatic int __ref _cpu_down(unsigned int cpu, int tasks_frozen,\n"),
    ("\tif (!cpu_present(cpu))\n\t\treturn -EINVAL;\n\n\tcpus_write_lock();\n\n\t/*\n\t * Keep at least one housekeeping cpu onlined",
     "\tif (!cpu_present(cpu))\n\t\treturn -EINVAL;\n\n\tnpcr_cpu_down_prelock(cpu, READ_ONCE(cpu_hotplug_lock.rss.gp_state));\n\tcpus_write_lock();\n\tnpcr_cpu_down_locked(cpu);\n\n\t/*\n\t * Keep at least one housekeeping cpu onlined"),
    ("static int _cpu_up(unsigned int cpu, int tasks_frozen, enum cpuhp_state target)\n{",
     "void npcr_cpu_up_hook(unsigned int cpu);\n\n"
     "static int _cpu_up(unsigned int cpu, int tasks_frozen, enum cpuhp_state target)\n{"),
    ("\tret = cpuhp_up_callbacks(cpu, st, target);\nout:\n\tcpus_write_unlock();\n",
     "\tret = cpuhp_up_callbacks(cpu, st, target);\nout:\n\tnpcr_cpu_up_hook(cpu);\n\tcpus_write_unlock();\n"),
])

RCU_HELPER = r"""

/*
 * npcr debug test: snapshot for a full grace period starting after now, and
 * whether the grace period that completes @snap is running and @cpu has
 * already reported its quiescent state for it to its leaf rcu_node.
 */
unsigned long npcr_rcu_snap(void);
bool npcr_rcu_qs_reported(int cpu, unsigned long snap);
bool npcr_rcu_gp_waits_for(int cpu);
unsigned long npcr_rcu_gp_seq(void);

unsigned long npcr_rcu_snap(void)
{
	return rcu_seq_snap(&rcu_state.gp_seq);
}

bool npcr_rcu_qs_reported(int cpu, unsigned long snap)
{
	struct rcu_data *rdp = per_cpu_ptr(&rcu_data, cpu);
	struct rcu_node *rnp = rdp->mynode;
	unsigned long gs = READ_ONCE(rcu_state.gp_seq);

	if (!rcu_seq_state(gs) || (gs | RCU_SEQ_STATE_MASK) + 1 != snap)
		return false;
	if (READ_ONCE(rnp->gp_seq) != gs)
		return false;
	return !(READ_ONCE(rnp->qsmask) & rdp->grpmask);
}

unsigned long npcr_rcu_gp_seq(void)
{
	return READ_ONCE(rcu_state.gp_seq);
}

/* A grace period is running and @cpu has not reported its QS for it yet. */
bool npcr_rcu_gp_waits_for(int cpu)
{
	struct rcu_data *rdp = per_cpu_ptr(&rcu_data, cpu);
	struct rcu_node *rnp = rdp->mynode;
	unsigned long gs = READ_ONCE(rcu_state.gp_seq);

	if (!rcu_seq_state(gs) || READ_ONCE(rnp->gp_seq) != gs)
		return false;
	return READ_ONCE(rnp->qsmask) & rdp->grpmask;
}
"""
tc = T / "kernel/rcu/tree.c"
tcs = tc.read_text()
if "npcr_rcu_snap" not in tcs:
    tc.write_text(tcs.rstrip("\n") + "\n" + RCU_HELPER)

mk = T / "kernel/sched/Makefile"
m = mk.read_text()
if "npcr.o" not in m:
    mk.write_text(m.rstrip("\n") + "\nobj-y += npcr.o\n")
print("hooks applied")
