// SPDX-License-Identifier: GPL-2.0
/*
 * P3.2.2: task storage allocation from tp_btf/sched_switch on PREEMPT_RT,
 * the RtSpinTrylockDeadlock Cfg10 situation.
 *
 * trace_sched_switch() runs in __schedule() with the CPU's rq->__lock (raw)
 * held and interrupts disabled, and without any hrtimer lock.  From task
 * context can_spin_trylock() allows kmalloc_nolock() on v7.4-rc5.  This
 * program does what tools/perf/util/bpf_skel/off_cpu.bpf.c does for
 * `perf record --off-cpu`: bpf_task_storage_get(..., prev, ...,
 * BPF_LOCAL_STORAGE_GET_F_CREATE) on the task that is switched out (which
 * is current).  It deletes the entry again after each successful creation,
 * so that every switch allocates.
 *
 * Same state layout as sched_waking_repro.bpf.c and
 * hrtimer_start_repro.bpf.c, so the runner reads it unchanged.
 */

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

char _license[] SEC("license") = "GPL";

struct {
	__uint(type, BPF_MAP_TYPE_TASK_STORAGE);
	__uint(map_flags, BPF_F_NO_PREALLOC);
	__type(key, int);
	__type(value, long);
} per_task SEC(".maps");

struct repro_state {
	__u32 target_tgid;
	__u32 target_waker_tid;
	__u32 target_wakee_tid;
	__u32 _pad;
	__u64 seen;
	__u64 same_task;	/* prev == current, as expected */
	__u64 different_task;	/* prev != current: should stay 0 */
	__u64 target_pair;
	__u64 target_pair_get_succeeded;
	__u64 target_pair_get_failed;
	__u64 attempted;
	__u64 get_succeeded;
	__u64 get_failed;
	__u64 delete_errors;
};

struct repro_state state;

static __always_inline void count_prev(struct task_struct *prev)
{
	__sync_fetch_and_add(&state.seen, 1);
	if (prev == bpf_get_current_task_btf())
		__sync_fetch_and_add(&state.same_task, 1);
	else
		__sync_fetch_and_add(&state.different_task, 1);
}

/* Every context switch on every CPU, as `perf record --off-cpu -a` would. */
SEC("tp_btf/sched_switch")
int BPF_PROG(on_sched_switch, bool preempt, struct task_struct *prev,
	     struct task_struct *next, unsigned int prev_state)
{
	long *v;

	count_prev(prev);
	__sync_fetch_and_add(&state.attempted, 1);
	v = bpf_task_storage_get(&per_task, prev, 0,
				 BPF_LOCAL_STORAGE_GET_F_CREATE);
	if (!v) {
		__sync_fetch_and_add(&state.get_failed, 1);
		return 0;
	}
	__sync_fetch_and_add(&state.get_succeeded, 1);
	if (bpf_task_storage_delete(&per_task, prev))
		__sync_fetch_and_add(&state.delete_errors, 1);
	return 0;
}

/*
 * Same attach point, no allocation: used for the /proc/lockdep capture, so
 * that the BPF-made rq->__lock -> wait_lock dependency (and the lockdep
 * report that turns lockdep off) stays out of the recorded graph.
 */
SEC("tp_btf/sched_switch")
int BPF_PROG(on_sched_switch_noalloc, bool preempt, struct task_struct *prev,
	     struct task_struct *next, unsigned int prev_state)
{
	count_prev(prev);
	return 0;
}
