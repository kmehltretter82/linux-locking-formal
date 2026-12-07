#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.6 functional check: does the measured patch do what DETECTION.md (a)
# says?  The patched P3.2.2 kernels (vm_p3_6_prepare.sh qemu) under the
# P3.2.2 Cfg10 workload and under perf record --off-cpu (P3.5), with the
# same harness, run counts, lengths and timeouts as there.  The lockdep
# kernel also warns if the count is not zero on return to user space.
# usage: vm_p3_6_functional.sh cfg10|offcpu
set -uo pipefail
W=$HOME/p3
H=$W/harness
R=$W/results/p3.6/qemu
A=$W/art/v74rc5mark
mkdir -p "$R"
run() {	# <runner dir> <initrd> <outdir> <variant> <mode> <runs> <parallel> <dur> <timeout> <stall>
	python3 "$H/$1/run_x86_qemu.py" --accel kvm --variant "$4" --mode "$5" --runs "$6" --parallel "$7" \
		--dur "$8" --timeout "$9" --stall-timeout "${10}" --artifacts "$A" \
		--initrd "$2" --outdir "$R/$3" > "$R/$3.out" 2>&1
	grep CAMPAIGN_SUMMARY "$R/$3.out"
}
case $1 in
cfg10)
	I=$W/art/sched-switch-mark
	if [[ ! -f $I/initramfs-sched-switch.cpio.gz ]]; then
		bash "$H/sched_switch/build_initramfs.sh" "$A/vmlinux-lockdep" "$I" > "$R/initramfs-sched-switch.log" 2>&1 || {
			tail -20 "$R/initramfs-sched-switch.log"; exit 1; }
	fi
	sha256sum "$A"/bzImage-* "$I/initramfs-sched-switch.cpio.gz" > "$R/inputs-cfg10.sha256"
	run sched_switch "$I/initramfs-sched-switch.cpio.gz" lockdep-sched-switch-mark lockdep sched-switch 3 3 20 150 12
	run sched_switch "$I/initramfs-sched-switch.cpio.gz" prod-sched-switch-mark-24 prod sched-switch 24 3 40 100 12
	;;
offcpu)
	P=$W/art/perf-tools
	if [[ ! -f $P/initramfs-perf-tools.cpio.gz ]]; then
		bash "$H/perf_tools/build_initramfs.sh" "$P/perf" "$P" > "$R/initramfs-perf-tools.log" 2>&1 || {
			tail -20 "$R/initramfs-perf-tools.log"; exit 1; }
	fi
	sha256sum "$A"/bzImage-* "$P/initramfs-perf-tools.cpio.gz" > "$R/inputs-offcpu.sha256"
	run perf_tools "$P/initramfs-perf-tools.cpio.gz" lockdep-offcpu-mark-3 lockdep perf-offcpu 3 3 120 220 12
	run perf_tools "$P/initramfs-perf-tools.cpio.gz" prod-offcpu-mark-24 prod perf-offcpu 24 3 120 200 12
	;;
*)
	echo "unknown stage $1"; exit 2 ;;
esac
echo "=== P3_6_FUNCTIONAL_DONE $1 ==="
