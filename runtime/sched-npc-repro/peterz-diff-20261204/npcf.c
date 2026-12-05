// SPDX-License-Identifier: GPL-2.0
/*
 * npcf: debug-only test of __select_fallback_rq() called from the npc push
 * stopper after p has left the stopper's runqueue.  Not for merging.
 *
 *   A  non-preferred CPU, runs the npc push stopper for p
 *   Y  CPU being unplugged
 *   Z  preferred CPU in p's mask, so that A's tick queues the npc push
 *
 * Sequence (each wait has a 10 s timeout, then the run is aborted):
 *   1. "arm": A is made non-preferred, p (busy kthread on A) gets {A,Z}.
 *      A's tick does not queue the npc push for p yet.
 *   2. Offlining Y takes cpus_write_lock().  Only now A's tick may queue the
 *      push.  A's stopper enters and spins before p->pi_lock until Y is
 *      !active and p is on Y.
 *   3. The offline path, right after cpus_write_lock(), sets p's affinity
 *      to {Y}.  p is queued on A but not running (A runs its stopper), so
 *      affine_move_task() moves it to Y directly.
 *   4. sched_cpu_deactivate(Y) clears Y from cpu_active_mask, then waits
 *      before synchronize_rcu() until A's stopper has finished, so that Y's
 *      own balance_push() cannot move p first.
 *   5. A's stopper continues: p is on Y, p's mask is {Y}, Y is dying, so
 *      there is no allowed CPU and __select_fallback_rq() takes the
 *      cpuset fallback, __set_cpus_allowed_force() -> do_set_cpus_allowed(),
 *      which asserts the lock of task_rq(p) == Y.
 *
 * The waits stand in for a long vCPU preemption of A between the tick that
 * queued the push and the stopper taking p->pi_lock.
 */
#include <linux/debugfs.h>
#include <linux/delay.h>
#include <linux/kthread.h>
#include <linux/sched/clock.h>
#include "sched.h"

void npcf_cpu_down_locked(unsigned int cpu);

struct npcf_state npcf;

#define NPCF_TIMEOUT_NS		(10ULL * NSEC_PER_SEC)

static void npcf_abort(const char *what)
{
	if (!READ_ONCE(npcf.abort)) {
		strscpy(npcf.abort_what, what, sizeof(npcf.abort_what));
		WRITE_ONCE(npcf.abort, 1);
		pr_warn("npcf: wait '%s' timed out on CPU%d\n", what,
			raw_smp_processor_id());
	}
}

/* Busy wait, any context.  Returns false on timeout or abort. */
#define NPCF_WAIT(what, cond)						\
({									\
	u64 __end = local_clock() + NPCF_TIMEOUT_NS;			\
	bool __ok = true;						\
	while (!(cond)) {						\
		if (READ_ONCE(npcf.abort) || local_clock() > __end) {	\
			npcf_abort(what);				\
			__ok = false;					\
			break;						\
		}							\
		cpu_relax();						\
	}								\
	__ok;								\
})

/* sched_push_current_non_preferred_cpu(): true means do not queue now. */
bool npcf_npc_gate(struct rq *rq)
{
	if (rq->cpu != npcf.a || READ_ONCE(npcf.abort) ||
	    READ_ONCE(npcf.a_entered))
		return false;
	return !READ_ONCE(npcf.y_locked) || rq->curr != npcf.p;
}

/* npc push stopper, before p->pi_lock. */
void npcf_npc_enter(struct task_struct *p, int cpu)
{
	if (!READ_ONCE(npcf.armed) || p != npcf.p || cpu != npcf.a ||
	    READ_ONCE(npcf.a_entered))
		return;
	WRITE_ONCE(npcf.a_entered, 1);
	WRITE_ONCE(npcf.a_spinning, 1);
	if (!NPCF_WAIT("a_wait_p_on_inactive_y",
		       !cpu_active(npcf.y) && task_cpu(p) == npcf.y))
		return;
	WRITE_ONCE(npcf.a_released, 1);
	pr_info("npcf: A=CPU%d stopper continues: p on CPU%d, CPU%d active=%d dying=%d, p mask %*pbl\n",
		cpu, task_cpu(p), npcf.y, cpu_active(npcf.y), cpu_dying(npcf.y),
		cpumask_pr_args(p->cpus_ptr));
}

/* npc push stopper, after p->pi_lock is dropped. */
void npcf_npc_exit(struct task_struct *p, int cpu)
{
	if (p != npcf.p || cpu != npcf.a || !READ_ONCE(npcf.a_entered) ||
	    READ_ONCE(npcf.a_done))
		return;
	pr_info("npcf: A=CPU%d stopper done: p on CPU%d, p mask %*pbl\n",
		cpu, task_cpu(p), cpumask_pr_args(p->cpus_ptr));
	WRITE_ONCE(npcf.a_done, 1);
}

/* _cpu_down(), right after cpus_write_lock(). */
void npcf_cpu_down_locked(unsigned int cpu)
{
	unsigned long end = jiffies + 10 * HZ;
	int ret;

	if (!READ_ONCE(npcf.armed) || cpu != npcf.y || READ_ONCE(npcf.y_locked))
		return;
	WRITE_ONCE(npcf.y_locked, 1);
	while (!READ_ONCE(npcf.a_spinning)) {
		if (READ_ONCE(npcf.abort) || time_after(jiffies, end)) {
			npcf_abort("y_wait_a_stopper");
			return;
		}
		msleep(1);
	}
	ret = set_cpus_allowed_ptr(npcf.p, cpumask_of(cpu));
	pr_info("npcf: offline of CPU%u holds cpus_write_lock; set p mask to %u: ret=%d, p on CPU%d, on_cpu=%d\n",
		cpu, cpu, ret, task_cpu(npcf.p), READ_ONCE(npcf.p->on_cpu));
	WRITE_ONCE(npcf.p_moved, 1);
}

/* sched_cpu_deactivate(), just before synchronize_rcu(). */
void npcf_deactivate_hook(unsigned int cpu)
{
	if (!READ_ONCE(npcf.armed) || cpu != npcf.y || !READ_ONCE(npcf.p_moved))
		return;
	preempt_disable();
	NPCF_WAIT("y_wait_a_done", READ_ONCE(npcf.a_done));
	preempt_enable();
	pr_info("npcf: sched_cpu_deactivate(%u) continues to synchronize_rcu()\n", cpu);
}

static int npcf_p_fn(void *arg)
{
	while (!kthread_should_stop()) {
		WRITE_ONCE(npcf.p_loops, npcf.p_loops + 1);
		cpu_relax();
		cond_resched();
	}
	return 0;
}

static int npcf_setup(int a, int y, int z)
{
	int i;

	if (npcf.p)
		return -EBUSY;
	npcf.a = a; npcf.y = y; npcf.z = z;
	npcf.p = kthread_create(npcf_p_fn, NULL, "npcf_p");
	if (IS_ERR(npcf.p)) {
		npcf.p = NULL;
		return -ENOMEM;
	}
	get_task_struct(npcf.p);
	wake_up_process(npcf.p);
	/* kthread() applies the housekeeping affinity when it first runs. */
	for (i = 0; i < 100 && !READ_ONCE(npcf.p_loops); i++)
		msleep(10);
	set_cpus_allowed_ptr(npcf.p, cpumask_of(a));
	for (i = 0; i < 100 && task_cpu(npcf.p) != a; i++)
		msleep(10);
	return task_cpu(npcf.p) == a ? 0 : -EAGAIN;
}

static int npcf_arm(void)
{
	struct cpumask *m;

	if (!npcf.p)
		return -EINVAL;
	m = kzalloc(cpumask_size(), GFP_KERNEL);
	if (!m)
		return -ENOMEM;
	cpus_read_lock();
	set_cpu_preferred(npcf.a, false);
	cpus_read_unlock();
	cpumask_set_cpu(npcf.a, m);
	cpumask_set_cpu(npcf.z, m);
	WRITE_ONCE(npcf.armed, 1);
	set_cpus_allowed_ptr(npcf.p, m);
	kfree(m);
	return 0;
}

static ssize_t npcf_write(struct file *f, const char __user *ubuf,
			  size_t cnt, loff_t *ppos)
{
	char buf[64];
	int a, y, z, ret = 0;

	if (cnt >= sizeof(buf))
		return -EINVAL;
	if (copy_from_user(buf, ubuf, cnt))
		return -EFAULT;
	buf[cnt] = 0;

	if (sscanf(buf, "setup %d %d %d", &a, &y, &z) == 3)
		ret = npcf_setup(a, y, z);
	else if (!strncmp(buf, "arm", 3))
		ret = npcf_arm();
	else if (!strncmp(buf, "done", 4))
		WRITE_ONCE(npcf.armed, 0);
	else
		ret = -EINVAL;
	return ret ? ret : cnt;
}

static int npcf_show(struct seq_file *m, void *v)
{
	struct task_struct *p = npcf.p;

	seq_printf(m, "A=%d Y=%d Z=%d armed=%d abort=%d(%s)\n", npcf.a, npcf.y,
		   npcf.z, npcf.armed, npcf.abort, npcf.abort_what);
	seq_printf(m, "y_locked=%d a_entered=%d a_spinning=%d p_moved=%d a_released=%d a_done=%d\n",
		   npcf.y_locked, npcf.a_entered, npcf.a_spinning, npcf.p_moved,
		   npcf.a_released, npcf.a_done);
	if (p)
		seq_printf(m, "p: pid=%d cpu=%d on_rq=%d mask=%*pbl loops=%lu\n",
			   p->pid, task_cpu(p), p->on_rq,
			   cpumask_pr_args(p->cpus_ptr), READ_ONCE(npcf.p_loops));
	seq_printf(m, "preferred=%*pbl active=%*pbl online=%*pbl\n",
		   cpumask_pr_args(cpu_preferred_mask),
		   cpumask_pr_args(cpu_active_mask),
		   cpumask_pr_args(cpu_online_mask));
	return 0;
}

static int npcf_open(struct inode *inode, struct file *file)
{
	return single_open(file, npcf_show, NULL);
}

static const struct file_operations npcf_fops = {
	.open		= npcf_open,
	.read		= seq_read,
	.write		= npcf_write,
	.llseek		= seq_lseek,
	.release	= single_release,
};

static __init int npcf_init(void)
{
	debugfs_create_file("npcf", 0644, NULL, NULL, &npcf_fops);
	return 0;
}
late_initcall(npcf_init);
