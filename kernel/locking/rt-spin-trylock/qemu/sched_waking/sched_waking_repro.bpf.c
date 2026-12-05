// SPDX-License-Identifier: GPL-2.0
/*
 * Reproducer for BPF task_storage allocation from tp_btf/sched_waking
 * under wakee->pi_lock on PREEMPT_RT (RFC v1 <20260919171443.90512-1-kmehltretter@gmail.com>).
 */

#include "vmlinux.h"
#include <bpf/bpf_core_read.h>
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

SEC("tp_btf/sched_waking")
int BPF_PROG(on_waking, struct task_struct *p)
{
	struct task_struct *cur = bpf_get_current_task_btf();
	__u64 pid_tgid = bpf_get_current_pid_tgid();
	__u32 tgid = *(const volatile __u32 *)&state.target_tgid;
	bool is_target_pair = false;
	long *v;

	if (tgid && (pid_tgid >> 32) != tgid)
		return 0;

	__sync_fetch_and_add(&state.seen, 1);
	if (p == cur)
		__sync_fetch_and_add(&state.same_task, 1);
	else
		__sync_fetch_and_add(&state.different_task, 1);

	if (tgid) {
		__u32 waker = *(const volatile __u32 *)&state.target_waker_tid;
		__u32 wakee = *(const volatile __u32 *)&state.target_wakee_tid;
		is_target_pair = p != cur &&
				 (__u32)pid_tgid == waker &&
				 (__u32)BPF_CORE_READ(p, pid) == wakee;
		if (is_target_pair)
			__sync_fetch_and_add(&state.target_pair, 1);
	}

	__sync_fetch_and_add(&state.attempted, 1);
	v = bpf_task_storage_get(&per_task, cur, 0,
				 BPF_LOCAL_STORAGE_GET_F_CREATE);
	if (!v) {
		__sync_fetch_and_add(&state.get_failed, 1);
		if (is_target_pair)
			__sync_fetch_and_add(&state.target_pair_get_failed, 1);
		return 0;
	}

	__sync_fetch_and_add(&state.get_succeeded, 1);
	if (is_target_pair)
		__sync_fetch_and_add(&state.target_pair_get_succeeded, 1);
	if (bpf_task_storage_delete(&per_task, cur))
		__sync_fetch_and_add(&state.delete_errors, 1);

	return 0;
}
