// SPDX-License-Identifier: GPL-2.0
/*
 * npcr: debug-only test of the window in sched_non_preferred_cpu_push_stop()
 * between select_fallback_rq() and rq_lock().  Not for merging.
 *
 * The test drives the interleaving from the TLA+ model with waits that stand
 * in for vCPU preemption, and with steering of three balance passes:
 *
 *   A  non-preferred CPU, runs the npc push stopper for p
 *   B  CPU being unplugged
 *   C  balance pass held on top of a migration-disabled "bait" task; A queues
 *      active balance work on C while A is still preferred
 *   D  idle CPU, balance pass held while A is still preferred
 *   X  spare CPU, onlined just before B's offline so that cpu_hotplug_lock's
 *      rcu_sync is still in GP_EXIT when B's offline takes cpus_write_lock()
 *   E  CPU that stays non-preemptible from before X's cpus_write_unlock()
 *      until just after sched_cpu_deactivate(B) calls synchronize_rcu().  It
 *      holds up the grace period G1 that is running meanwhile (E has not
 *      reported its quiescent state for it), so that
 *      cpu_hotplug_lock's rcu_sync is still in GP_EXIT at B's
 *      cpus_write_lock().  D's and C's passes start after G1 started and
 *      after D and C reported their quiescent states for it, so G1 does not
 *      wait for them, and no other grace period starts between
 *      their start and B's synchronize_rcu(): B's grace period G2 is the
 *      next one, and it starts before A's stopper.
 *
 * Waits (each with a timeout; on timeout the run is aborted and nothing is
 * held any more):
 *   - E, preempt disabled: from the end of _cpu_up(X) until 2 ms after
 *     sched_cpu_deactivate(B) reached synchronize_rcu()
 *   - D's pass, after env->cpus: until A's stopper holds p->pi_lock
 *   - C's pass, after env->cpus: until p is queued on D, migration enabled,
 *     not running, and A has selected a CPU
 *   - A's stopper under p->pi_lock, before select_fallback_rq(): until p runs
 *     migration-disabled on D
 *   - A's stopper after select_fallback_rq(), before rq_lock(): until p is
 *     queued on A with migration enabled and B runs multi_cpu_stop()
 *   - p's migrate_disable() section on D: until A has selected a CPU
 *   - A's tick does not queue the npc push for p until B's grace period is
 *     running and A has reported its quiescent state for it
 *
 * Steering: the held passes on D and C, and one pass on A, skip
 * should_we_balance() and the busiest-group/queue search and use a fixed
 * source CPU, which must still be in env->cpus.  A's pass then queues active
 * balance on C even if need_active_balance() says no.  Everything else
 * (can_migrate_task(), detach/attach, the active balance checks, pi_lock,
 * RCU, hotplug, stop_machine) is unchanged.
 */
#include <linux/debugfs.h>
#include <linux/delay.h>
#include <linux/kthread.h>
#include <linux/sched/clock.h>
#include "sched.h"

void npcr_cpu_up_hook(unsigned int cpu);
void npcr_cpu_down_locked(unsigned int cpu);
void npcr_cpu_down_prelock(unsigned int cpu, int rss_state);

struct npcr_state npcr;

#define NPCR_TIMEOUT_NS		(10ULL * NSEC_PER_SEC)

static void npcr_abort(const char *what)
{
	if (!READ_ONCE(npcr.abort)) {
		strscpy(npcr.abort_what, what, sizeof(npcr.abort_what));
		WRITE_ONCE(npcr.abort, 1);
		pr_warn("npcr: wait '%s' timed out on CPU%d\n", what,
			raw_smp_processor_id());
	}
}

/* Busy wait, any context.  Returns false on timeout or abort. */
#define NPCR_WAIT(what, cond)						\
({									\
	u64 __end = local_clock() + NPCR_TIMEOUT_NS;			\
	bool __ok = true;						\
	while (!(cond)) {						\
		if (READ_ONCE(npcr.abort) || local_clock() > __end) {	\
			npcr_abort(what);				\
			__ok = false;					\
			break;						\
		}							\
		cpu_relax();						\
	}								\
	__ok;								\
})

static bool npcr_p_runs_md_on_d(void)
{
	struct task_struct *p = npcr.p;

	return task_cpu(p) == npcr.d && is_migration_disabled(p) &&
	       task_on_cpu(cpu_rq(npcr.d), p);
}

static bool npcr_p_preempted_on_d(void)
{
	struct task_struct *p = npcr.p;

	return READ_ONCE(npcr.a_selected) && task_cpu(p) == npcr.d &&
	       task_on_rq_queued(p) && !is_migration_disabled(p) &&
	       !task_on_cpu(cpu_rq(npcr.d), p);
}

static bool npcr_p_back_on_a_and_b_stopped(void)
{
	struct task_struct *p = npcr.p;

	return task_cpu(p) == npcr.a && task_on_rq_queued(p) &&
	       !is_migration_disabled(p) &&
	       test_bit(npcr.b, &npcr_msc_cpus);
}

/* sched_balance_rq(), after env->cpus.  Returns a source CPU or -1. */
int npcr_lb_steer(int this_cpu, struct sched_domain *sd,
		  enum cpu_idle_type idle)
{
	const struct cpumask *span = sched_domain_span(sd);

	if (idle == CPU_NEWLY_IDLE || !READ_ONCE(npcr.x_done) ||
	    READ_ONCE(npcr.abort))
		return -1;
	/*
	 * G1 does not wait for D's and C's passes: it is running, cannot end
	 * while E spins, and this CPU has already reported its quiescent state
	 * for it.
	 */
	if (!READ_ONCE(npcr.d_held) || !READ_ONCE(npcr.c_held)) {
		if (!READ_ONCE(npcr.e_spinning) || !npcr_rcu_gp_waits_for(npcr.e) ||
		    npcr_rcu_gp_waits_for(this_cpu))
			return -1;
	}
	if (this_cpu != smp_processor_id())
		return -1;
	if (!cpumask_test_cpu(npcr.a, span) || !cpumask_test_cpu(npcr.c, span) ||
	    !cpumask_test_cpu(npcr.d, span))
		return -1;

	if (this_cpu == npcr.d && !READ_ONCE(npcr.d_held)) {
		WRITE_ONCE(npcr.d_held, 1);
		npcr.d_held_ns = local_clock();
		if (!NPCR_WAIT("d_hold", READ_ONCE(npcr.a_pilock)))
			return -1;
		WRITE_ONCE(npcr.d_steered, 1);
		trace_printk("npcr: D pass released, steer src=A p@%d\n", task_cpu(npcr.p));
		return npcr.a;
	}

	if (this_cpu == npcr.c && !READ_ONCE(npcr.c_held) &&
	    cpu_rq(npcr.c)->curr == npcr.bait &&
	    is_migration_disabled(npcr.bait)) {
		WRITE_ONCE(npcr.c_held, 1);
		npcr.c_held_ns = local_clock();
		if (!NPCR_WAIT("c_hold", npcr_p_preempted_on_d()))
			return -1;
		WRITE_ONCE(npcr.c_steered, 1);
		trace_printk("npcr: C pass released, steer src=D p@%d\n", task_cpu(npcr.p));
		return npcr.d;
	}

	if (this_cpu == npcr.a && READ_ONCE(npcr.c_held) &&
	    READ_ONCE(npcr.d_held) && !READ_ONCE(npcr.a_alb_pass)) {
		WRITE_ONCE(npcr.a_alb_pass, 1);
		return npcr.c;
	}

	return -1;
}

bool npcr_force_alb(int this_cpu, int src_cpu)
{
	return READ_ONCE(npcr.armed) && !READ_ONCE(npcr.abort) &&
	       this_cpu == npcr.a && src_cpu == npcr.c &&
	       READ_ONCE(npcr.a_alb_pass) && !READ_ONCE(npcr.alb_queued);
}

void npcr_alb_queued(int this_cpu, int src_cpu)
{
	if (READ_ONCE(npcr.armed) && this_cpu == npcr.a && src_cpu == npcr.c) {
		WRITE_ONCE(npcr.alb_queued, 1);
		trace_printk("npcr: A queued active balance on C\n");
	}
}

void npcr_lb_steer_refused(int this_cpu, int src)
{
	pr_warn("npcr: CPU%d pass: CPU%d not in env->cpus\n", this_cpu, src);
	npcr_abort("steer_refused");
}

/* sched_push_current_non_preferred_cpu(): true means do not queue now. */
bool npcr_npc_gate(struct rq *rq)
{
	if (rq->cpu != npcr.a || READ_ONCE(npcr.abort))
		return false;
	if (READ_ONCE(npcr.a_pilock))
		return false;
	if (!READ_ONCE(npcr.b_deact))
		return true;
	/* The trace needs A's QS for B's grace period before A's stopper. */
	if (!npcr_rcu_qs_reported(npcr.a, READ_ONCE(npcr.gp_snap)))
		return true;
	if (!npcr.qs_ok_ns)
		npcr.qs_ok_ns = local_clock();
	return rq->curr != npcr.p;
}

/* npc stopper, p->pi_lock held, before select_fallback_rq(). */
void npcr_npc_before_select(struct task_struct *p, int cpu)
{
	if (p != npcr.p || cpu != npcr.a || READ_ONCE(npcr.abort))
		return;
	WRITE_ONCE(npcr.a_pilock, 1);
	npcr.a_pilock_ns = local_clock();
	trace_printk("npcr: A stopper holds p->pi_lock, p@%d, A reported QS for B's GP: %d\n",
		     task_cpu(p), npcr_rcu_qs_reported(cpu, READ_ONCE(npcr.gp_snap)));
	NPCR_WAIT("a_wait_p_md_on_d", npcr_p_runs_md_on_d());
}

/* npc stopper, after select_fallback_rq(), before rq_lock(). */
void npcr_npc_after_select(struct task_struct *p, int cpu, int sel)
{
	if (p != npcr.p || cpu != npcr.a)
		return;
	WRITE_ONCE(npcr.a_selected, sel + 1);
	npcr.a_selected_md = is_migration_disabled(p);
	trace_printk("npcr: A selected CPU%d, p@%d md=%d\n", sel, task_cpu(p),
		     npcr.a_selected_md);
	if (READ_ONCE(npcr.abort))
		return;
	NPCR_WAIT("a_wait_p_back_and_msc", npcr_p_back_on_a_and_b_stopped());
	npcr.a_release_ns = local_clock();
	trace_printk("npcr: A released before rq_lock, p@%d msc=%#lx\n",
		     task_cpu(p), npcr_msc_cpus);
}

/* npc stopper, under rq lock, after the task_rq/queued/migration checks. */
void npcr_npc_checked(struct task_struct *p, int cpu, int dest, int moved)
{
	if (p != npcr.p || cpu != npcr.a)
		return;
	WRITE_ONCE(npcr.a_dest, dest + 1);
	WRITE_ONCE(npcr.a_moved, moved);
	trace_printk("npcr: A under rq_lock: move=%d dest=CPU%d p@%d\n",
		     moved, dest, task_cpu(p));
	WRITE_ONCE(npcr.a_done, 1);
}

/* sched_cpu_deactivate(), just before synchronize_rcu(). */
void npcr_deactivate_hook(unsigned int cpu)
{
	if (!READ_ONCE(npcr.armed) || cpu != npcr.b)
		return;
	/* Earlier stop_machine() users (e.g. MTRR setup on CPU online) set bits. */
	npcr_msc_cpus = 0;
	WRITE_ONCE(npcr.gp_snap, npcr_rcu_snap());
	WRITE_ONCE(npcr.b_sync_soon, 1);
	WRITE_ONCE(npcr.b_deact_jiffies, jiffies);
	smp_wmb();
	WRITE_ONCE(npcr.b_deact, 1);
	trace_printk("npcr: sched_cpu_deactivate(B) before synchronize_rcu()\n");
}

/* _cpu_up(), before cpus_write_unlock(). */
void npcr_cpu_up_hook(unsigned int cpu)
{
	unsigned long end;

	if (!READ_ONCE(npcr.armed) || cpu != npcr.x)
		return;
	WRITE_ONCE(npcr.x_ready, 1);
	WRITE_ONCE(npcr.e_go, 1);
	wake_up_process(npcr.blocker);
	end = jiffies + 10 * HZ;
	while (!READ_ONCE(npcr.e_spinning)) {
		if (READ_ONCE(npcr.abort) || time_after(jiffies, end)) {
			npcr_abort("x_wait_e");
			break;
		}
		msleep(1);
	}
	npcr.x_unlock_ns = local_clock();
	WRITE_ONCE(npcr.x_done, 1);
	trace_printk("npcr: X write unlock next, E spinning\n");
}

/* _cpu_down(), before cpus_write_lock(): rcu_sync state (3 = GP_EXIT). */
void npcr_cpu_down_prelock(unsigned int cpu, int rss_state)
{
	if (!READ_ONCE(npcr.armed) || cpu != npcr.b)
		return;
	npcr.rss_state_before_b_lock = rss_state;
	trace_printk("npcr: B before cpus_write_lock(), rcu_sync gp_state=%d\n",
		     rss_state);
}

/* _cpu_down(), right after cpus_write_lock(). */
void npcr_cpu_down_locked(unsigned int cpu)
{
	if (!READ_ONCE(npcr.armed) || cpu != npcr.b)
		return;
	trace_printk("npcr: B cpus_write_lock() taken\n");
	WRITE_ONCE(npcr.b_locked, 1);
}

static int npcr_blocker_fn(void *arg)
{
	while (!kthread_should_stop()) {
		set_current_state(TASK_INTERRUPTIBLE);
		if (!READ_ONCE(npcr.e_go) || READ_ONCE(npcr.e_spinning)) {
			schedule();
			continue;
		}
		__set_current_state(TASK_RUNNING);
		preempt_disable();
		WRITE_ONCE(npcr.e_seq, npcr_rcu_gp_seq());
		WRITE_ONCE(npcr.e_spinning, 1);
		if (NPCR_WAIT("e_block", READ_ONCE(npcr.b_sync_soon))) {
			u64 t = local_clock() + 2 * NSEC_PER_MSEC;

			while (local_clock() < t)
				cpu_relax();
		}
		preempt_enable();
		trace_printk("npcr: E released\n");
	}
	__set_current_state(TASK_RUNNING);
	return 0;
}

/* ------------------------------------------------------------------ */
/* Test tasks */

static int npcr_p_fn(void *arg)
{
	while (!kthread_should_stop()) {
		WRITE_ONCE(npcr.p_loops, npcr.p_loops + 1);
		WRITE_ONCE(npcr.p_last_cpu, raw_smp_processor_id());
		if (READ_ONCE(npcr.x_done) && !READ_ONCE(npcr.p_md_done) &&
		    raw_smp_processor_id() == npcr.d) {
			migrate_disable();
			if (smp_processor_id() == npcr.d) {
				WRITE_ONCE(npcr.p_md_done, 1);
				NPCR_WAIT("p_wait_selected",
					  READ_ONCE(npcr.a_selected));
			}
			migrate_enable();
			WRITE_ONCE(npcr.hog_go, 1);
			wake_up_process(npcr.hog);
			continue;
		}
		cpu_relax();
		cond_resched();
	}
	return 0;
}

static int npcr_hog_fn(void *arg)
{
	while (!kthread_should_stop()) {
		set_current_state(TASK_INTERRUPTIBLE);
		if (!READ_ONCE(npcr.hog_go)) {
			schedule();
			continue;
		}
		__set_current_state(TASK_RUNNING);
		/* Keep D busy so that D does not newidle-pull p back from C. */
		NPCR_WAIT("hog", READ_ONCE(npcr.a_done) || READ_ONCE(npcr.done));
		WRITE_ONCE(npcr.hog_go, 0);
	}
	__set_current_state(TASK_RUNNING);
	return 0;
}

static int npcr_bait_fn(void *arg)
{
	while (!kthread_should_stop()) {
		WRITE_ONCE(npcr.bait_loops, npcr.bait_loops + 1);
		if (READ_ONCE(npcr.x_done) && !READ_ONCE(npcr.bait_md_done)) {
			migrate_disable();
			WRITE_ONCE(npcr.bait_md_done, 1);
			NPCR_WAIT("bait", READ_ONCE(npcr.done) ||
					  READ_ONCE(npcr.a_done));
			migrate_enable();
			continue;
		}
		if (READ_ONCE(npcr.done)) {
			msleep(10);
			continue;
		}
		cpu_relax();
		cond_resched();
	}
	return 0;
}

static int npcr_setup(int a, int b, int c, int d, int x, int e)
{
	struct cpumask *m;
	int i;

	if (npcr.p)
		return -EBUSY;
	m = kzalloc(cpumask_size(), GFP_KERNEL);
	if (!m)
		return -ENOMEM;

	npcr.a = a; npcr.b = b; npcr.c = c; npcr.d = d; npcr.x = x; npcr.e = e;

	npcr.blocker = kthread_create(npcr_blocker_fn, NULL, "npcr_blocker");
	if (IS_ERR(npcr.blocker)) {
		kfree(m);
		return -ENOMEM;
	}
	kthread_bind(npcr.blocker, e);
	wake_up_process(npcr.blocker);

	npcr.hog = kthread_create(npcr_hog_fn, NULL, "npcr_hog");
	npcr.bait = kthread_create(npcr_bait_fn, NULL, "npcr_bait");
	npcr.p = kthread_create(npcr_p_fn, NULL, "npcr_p");
	if (IS_ERR(npcr.hog) || IS_ERR(npcr.bait) || IS_ERR(npcr.p)) {
		kfree(m);
		return -ENOMEM;
	}
	get_task_struct(npcr.p);

	kthread_bind(npcr.hog, d);
	sched_set_fifo_low(npcr.hog);

	wake_up_process(npcr.hog);
	wake_up_process(npcr.bait);
	wake_up_process(npcr.p);

	/* kthread() applies the housekeeping affinity when it first runs. */
	for (i = 0; i < 100 && (!READ_ONCE(npcr.p_loops) ||
				!READ_ONCE(npcr.bait_loops)); i++)
		msleep(10);

	cpumask_clear(m); cpumask_set_cpu(c, m);
	set_cpus_allowed_ptr(npcr.bait, m);
	cpumask_clear(m); cpumask_set_cpu(a, m);
	set_cpus_allowed_ptr(npcr.p, m);

	for (i = 0; i < 100 && (task_cpu(npcr.p) != a ||
				task_cpu(npcr.bait) != c); i++)
		msleep(10);

	/*
	 * p stays bound to A until "flip"; the bait may run on A and C, so
	 * that A's balance pass can queue active balance work for it.
	 */
	cpumask_clear(m); cpumask_set_cpu(a, m); cpumask_set_cpu(c, m);
	set_cpus_allowed_ptr(npcr.bait, m);
	kfree(m);
	return 0;
}

static ssize_t npcr_write(struct file *f, const char __user *ubuf,
			  size_t cnt, loff_t *ppos)
{
	char buf[64];
	int a, b, c, d, x, e, ret = 0;

	if (cnt >= sizeof(buf))
		return -EINVAL;
	if (copy_from_user(buf, ubuf, cnt))
		return -EFAULT;
	buf[cnt] = 0;

	if (sscanf(buf, "setup %d %d %d %d %d %d", &a, &b, &c, &d, &x, &e) == 6) {
		ret = npcr_setup(a, b, c, d, x, e);
	} else if (!strncmp(buf, "wait", 4)) {
		unsigned long end = jiffies + 10 * HZ;

		while (!(READ_ONCE(npcr.d_held) && READ_ONCE(npcr.c_held) &&
			 READ_ONCE(npcr.alb_queued))) {
			if (READ_ONCE(npcr.abort) || time_after(jiffies, end)) {
				npcr_abort("ctl_wait_holds");
				break;
			}
			msleep(1);
		}
	} else if (!strncmp(buf, "arm", 3)) {
		npcr_msc_cpus = 0;
		WRITE_ONCE(npcr.armed, 1);
	} else if (!strncmp(buf, "flip", 4)) {
		struct cpumask *m = kzalloc(cpumask_size(), GFP_KERNEL);

		if (!m)
			return -ENOMEM;
		cpus_read_lock();
		set_cpu_preferred(npcr.a, false);
		cpus_read_unlock();
		/*
		 * Only now let p leave A: new balance passes skip A, so only
		 * D's held pass, which computed env->cpus earlier, can pull it.
		 */
		cpumask_set_cpu(npcr.a, m); cpumask_set_cpu(npcr.b, m);
		cpumask_set_cpu(npcr.c, m); cpumask_set_cpu(npcr.d, m);
		set_cpus_allowed_ptr(npcr.p, m);
		kfree(m);
		npcr.flip_ns = local_clock();
		WRITE_ONCE(npcr.flipped, 1);
	} else if (!strncmp(buf, "done", 4)) {
		WRITE_ONCE(npcr.done, 1);
		WRITE_ONCE(npcr.armed, 0);
	} else {
		ret = -EINVAL;
	}
	return ret ? ret : cnt;
}

static int npcr_show(struct seq_file *m, void *v)
{
	struct task_struct *p = npcr.p;

	seq_printf(m, "cpus A=%d B=%d C=%d D=%d X=%d E=%d armed=%d abort=%d(%s)\n",
		   npcr.a, npcr.b, npcr.c, npcr.d, npcr.x, npcr.e, npcr.armed,
		   npcr.abort, npcr.abort_what);
	seq_printf(m, "e_spinning=%d x_done=%d b_locked=%d rcu_sync_state_before_b_lock=%d\n",
		   npcr.e_spinning, npcr.x_done, npcr.b_locked,
		   npcr.rss_state_before_b_lock);
	seq_printf(m, "x_ready=%d d_held=%d c_held=%d a_alb_pass=%d alb_queued=%d flipped=%d\n",
		   npcr.x_ready, npcr.d_held, npcr.c_held, npcr.a_alb_pass,
		   npcr.alb_queued, npcr.flipped);
	seq_printf(m, "b_deact=%d a_pilock=%d d_steered=%d p_md_done=%d a_selected=%d(md=%d) c_steered=%d\n",
		   npcr.b_deact, npcr.a_pilock, npcr.d_steered, npcr.p_md_done,
		   npcr.a_selected - 1, npcr.a_selected_md, npcr.c_steered);
	seq_printf(m, "msc_cpus=%#lx a_done=%d a_dest=%d a_moved=%d bait_md_done=%d\n",
		   npcr_msc_cpus, npcr.a_done, npcr.a_dest - 1, npcr.a_moved,
		   npcr.bait_md_done);
	if (p)
		seq_printf(m, "p: pid=%d task_cpu=%d on_rq=%d on_cpu=%d state=%#x loops=%lu last_cpu=%d\n",
			   p->pid, task_cpu(p), p->on_rq, p->on_cpu,
			   READ_ONCE(p->__state), READ_ONCE(npcr.p_loops),
			   npcr.p_last_cpu);
	seq_printf(m, "ns: d_held=%llu c_held=%llu x_unlock=%llu flip=%llu a_qs_ok=%llu a_pilock=%llu a_release=%llu\n",
		   npcr.d_held_ns, npcr.c_held_ns, npcr.x_unlock_ns,
		   npcr.flip_ns, npcr.qs_ok_ns, npcr.a_pilock_ns,
		   npcr.a_release_ns);
	return 0;
}

static int npcr_open(struct inode *inode, struct file *file)
{
	return single_open(file, npcr_show, NULL);
}

static const struct file_operations npcr_fops = {
	.open		= npcr_open,
	.read		= seq_read,
	.write		= npcr_write,
	.llseek		= seq_lseek,
	.release	= single_release,
};

static __init int npcr_init(void)
{
	debugfs_create_file("npcr", 0644, NULL, NULL, &npcr_fops);
	return 0;
}
late_initcall(npcr_init);
