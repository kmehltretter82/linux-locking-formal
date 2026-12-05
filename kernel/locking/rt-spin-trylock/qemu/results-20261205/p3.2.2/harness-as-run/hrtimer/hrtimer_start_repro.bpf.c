// SPDX-License-Identifier: GPL-2.0
/*
 * P3.2: task storage allocation from tp_btf/hrtimer_start on PREEMPT_RT.
 *
 * trace_hrtimer_start() runs from debug_activate() with
 * hrtimer_cpu_base->lock (raw) held and interrupts disabled.  From task
 * context can_spin_trylock() allows kmalloc_nolock() on v7.4-rc5, so the
 * allocation can take rt_mutex-based locks under the raw hrtimer lock.
 * Same state layout as sched_waking_repro.bpf.c, so repro_runner can read it.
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
	__u64 same_task;
	__u64 different_task;
	__u64 target_pair;
	__u64 target_pair_get_succeeded;
	__u64 target_pair_get_failed;
	__u64 attempted;
	__u64 get_succeeded;
	__u64 get_failed;
	__u64 delete_errors;
};

struct repro_state state;

static __always_inline int alloc_once(void)
{
	struct task_struct *cur = bpf_get_current_task_btf();
	long *v;

	__sync_fetch_and_add(&state.attempted, 1);
	v = bpf_task_storage_get(&per_task, cur, 0,
				 BPF_LOCAL_STORAGE_GET_F_CREATE);
	if (!v) {
		__sync_fetch_and_add(&state.get_failed, 1);
		return 0;
	}
	__sync_fetch_and_add(&state.get_succeeded, 1);
	if (bpf_task_storage_delete(&per_task, cur))
		__sync_fetch_and_add(&state.delete_errors, 1);
	return 0;
}

static __always_inline bool tgid_filtered(void)
{
	__u32 tgid = *(const volatile __u32 *)&state.target_tgid;

	return tgid && (bpf_get_current_pid_tgid() >> 32) != tgid;
}

/* Every hrtimer_start(), whatever else the caller holds. */
SEC("tp_btf/hrtimer_start")
int BPF_PROG(on_hrtimer_start, struct hrtimer *timer)
{
	if (tgid_filtered())
		return 0;
	__sync_fetch_and_add(&state.seen, 1);
	return alloc_once();
}

/* The callback of every hrtimer_sleeper (kernel/time/hrtimer.c). */
extern const void hrtimer_wakeup __ksym;

/*
 * Only sleeper timers, as started by hrtimer_sleeper_start_expires() from
 * task context (clock_nanosleep(), schedule_hrtimeout()). There the raw
 * hrtimer_cpu_base->lock is the only lock held, which is the premise of
 * RtSpinTrylockDeadlock Cfg2/Cfg3 (OuterLock = "hrtimer_lock"). Scheduler
 * callers such as hrtick_start() and start_dl_timer() also hold rq->__lock
 * and are left out.
 */
SEC("tp_btf/hrtimer_start")
int BPF_PROG(on_hrtimer_start_sleeper, struct hrtimer *timer)
{
	if ((unsigned long)timer->function != (unsigned long)&hrtimer_wakeup)
		return 0;
	if (tgid_filtered())
		return 0;
	__sync_fetch_and_add(&state.seen, 1);
	return alloc_once();
}
