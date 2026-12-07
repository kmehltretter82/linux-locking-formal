#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# E1 on v74rc5: the production QEMU kernel of P3.2.2 with the mark of all
# P3.2.2 classes (make_mark_patch.py --all-classes, as P3.8) and the counts
# of make_count_patch.py, under the workloads of P3.1, P3.2, P3.2.2 and P3.5.
# Runs on the P3 VM; the harness is the qemu/ directory at ~/p3/harness, this
# directory at ~/p3/harness/e1.
# usage: vm_e1.sh kernel | initramfs | runs | post
set -uo pipefail
W=$HOME/p3
H=$W/harness
E=$H/e1
A=$W/art/v74rc5e1
R=$W/results/e1
I=$W/art/e1
V74_REV=fe6ff8d5d675c01793b9f051d16055dd4aa75244
mkdir -p "$R" "$I"
die() { echo "=== E1_FAILED $* ==="; exit 1; }
case $1 in
kernel)
	S=$W/src-v74rc5e1
	[[ -d $S ]] || git -C "$W/linux" worktree add -q --detach "$S" "$V74_REV" || die worktree
	[[ $(git -C "$S" rev-parse HEAD) == "$V74_REV" ]] || die rev
	git -C "$S" checkout -q -- . && git -C "$S" clean -qfd
	git -C "$S" apply "$H/nolock-mark-all-classes-v7.4-rc5.patch" || die mark
	python3 "$E/make_count_patch.py" "$S" || die count
	git -C "$S" diff -- mm/slab.h mm/slub.c mm/memcontrol.c > "$R/e1-tree-mm.diff"
	git -C "$S" diff > "$R/e1-tree.diff"
	sha256sum "$H/nolock-mark-all-classes-v7.4-rc5.patch" "$E/make_count_patch.py" "$R/e1-tree.diff" > "$R/patch.sha256"
	/usr/bin/time -v bash "$H/vm_build.sh" v74rc5e1 prod > "$R/build-kernel.log" 2>&1
	grep BUILT "$R/build-kernel.log" || { grep -E "error" "$R/build-kernel.log" | head -20; die kernel; }
	grep -q " e1_count$" "$A/System.map-prod" && grep -q " nolock_mark$" "$A/System.map-prod" || die symbols
	;;
initramfs)
	v=$A/vmlinux-prod
	bash "$H/sched_switch/build_initramfs.sh" "$v" "$I/sched-switch" > "$R/initramfs-sched-switch.log" 2>&1 || die sched-switch
	bash "$H/sched_waking/build_initramfs.sh" "$v" "$I/sched-waking" > "$R/initramfs-sched-waking.log" 2>&1 || die sched-waking
	bash "$H/hrtimer/build_initramfs.sh" "$v" "$I/hrtimer" > "$R/initramfs-hrtimer.log" 2>&1 || die hrtimer
	bash "$H/perf_tools/build_initramfs.sh" "$W/art/perf-tools/perf" "$I/perf-tools" > "$R/initramfs-perf-tools.log" 2>&1 || die perf-tools
	sha256sum "$I"/*/initramfs-*.cpio.gz | tee "$R/initramfs.sha256"
	;;
runs)
	n=${2:-3}
	sha256sum "$A/bzImage-prod" "$I"/*/initramfs-*.cpio.gz > "$R/inputs-runs.sha256"
	run() {	# <outdir> <harness> <mode> <initrd> <dur> <timeout>
		python3 "$H/$2/run_x86_qemu.py" --accel kvm --variant prod --mode "$3" --runs "$n" --parallel "$n" \
			--dur "$5" --timeout "$6" --stall-timeout 30 --artifacts "$A" --initrd "$4" \
			--outdir "$R/$1" > "$R/$1.out" 2>&1
		grep CAMPAIGN_SUMMARY "$R/$1.out"
	}
	# The programs and workloads of P3.1 (sched_waking, rfc-v1), P3.2
	# (hrtimer_start), P3.2.2 (sched_switch) and P3.5 (perf --off-cpu).
	run sched-waking sched_waking rfc-v1 "$I/sched-waking/initramfs-sched-waking.cpio.gz" 60 200
	run hrtimer hrtimer hrtimer "$I/hrtimer/initramfs-hrtimer.cpio.gz" 60 200
	run sched-switch sched_switch sched-switch "$I/sched-switch/initramfs-sched-switch.cpio.gz" 60 200
	run perf-offcpu perf_tools perf-offcpu "$I/perf-tools/initramfs-perf-tools.cpio.gz" 120 300
	;;
post)
	python3 "$E/e1_table.py" "$R"/*/boot-*.log | tee "$R/e1-table.txt"
	;;
*)
	die "unknown step $1" ;;
esac
echo "=== E1_DONE $1 ==="
