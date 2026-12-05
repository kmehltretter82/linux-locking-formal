#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.2.2 on v74rc5: the /proc/lockdep capture and Cfg10
# (tp_btf/sched_switch -> bpf_task_storage_get(F_CREATE), rq->__lock held).
# usage: vm_p3_2_2_campaign.sh graph
#        vm_p3_2_2_campaign.sh cfg10 [prod_runs]
set -uo pipefail
W=$HOME/p3
stage=$1 prod_runs=${2:-24}
A=$W/art/v74rc5
R=$W/results/p3.2.2
H=$W/harness/sched_switch
I=$W/art/sched-switch
mkdir -p "$R"
if [[ ! -f $I/initramfs-sched-switch.cpio.gz ]]; then
	# BTF from the lockdep vmlinux; the program reads no struct field.
	bash "$H/build_initramfs.sh" "$A/vmlinux-lockdep" "$I" > "$R/initramfs-build.log" 2>&1 || {
		echo "initramfs build failed"; tail -20 "$R/initramfs-build.log"; exit 1; }
fi
run() {	# <outdir> <variant> <mode> <runs> <parallel> <dur> <timeout> <stall> [append]
	python3 "$H/run_x86_qemu.py" --accel kvm --variant "$2" --mode "$3" --runs "$4" --parallel "$5" \
		--dur "$6" --timeout "$7" --stall-timeout "$8" --artifacts "$A" \
		--initrd "$I/initramfs-sched-switch.cpio.gz" --outdir "$R/$1" \
		${9:+--append-extra "$9"} > "$R/$1.out" 2>&1
	grep CAMPAIGN_SUMMARY "$R/$1.out"
}
case $stage in
graph)
	sha256sum "$A"/bzImage-lockdep "$I/initramfs-sched-switch.cpio.gz" > "$R/inputs-graph.sha256"
	# Separate boots from the Cfg10 runs: the program does not allocate,
	# so no BPF-made dependency turns lockdep off before the dump.
	run lockdep-graph lockdep lockdep-graph 2 2 30 600 60 no_hash_pointers
	;;
cfg10)
	sha256sum "$A"/bzImage-* "$I/initramfs-sched-switch.cpio.gz" > "$R/inputs-cfg10.sha256"
	run lockdep-sched-switch-kvm lockdep sched-switch 3 3 20 150 12
	run prod-sched-switch-kvm-$prod_runs prod sched-switch "$prod_runs" 3 40 100 12
	;;
*)
	echo "unknown stage $stage"; exit 2 ;;
esac
echo "=== P3_2_2_DONE $stage ==="
