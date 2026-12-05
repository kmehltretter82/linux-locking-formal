#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.5 on v74rc5: the unmodified perf tools that allocate task storage in
# tp_btf/sched_switch (rq->__lock held), under the P3.2 workload plus
# children that sleep once.  Run after vm_p3_5_prepare.sh.
# usage: vm_p3_5_campaign.sh smoke
#        vm_p3_5_campaign.sh lockdep [runs]    (default 3 per tool)
#        vm_p3_5_campaign.sh prod [runs]       (default 24 per tool)
#        vm_p3_5_campaign.sh control [runs]    (default 6, no perf)
#        vm_p3_5_campaign.sh kwork2 [runs]     (default 24: perf kwork top again,
#                                               ticker until perf exits)
set -uo pipefail
W=$HOME/p3
stage=$1
A=$W/art/v74rc5
R=$W/results/p3.5
H=$W/harness/perf_tools
I=$W/art/perf-tools/initramfs-perf-tools.cpio.gz
DUR=120
mkdir -p "$R"
run() {	# <outdir> <variant> <mode> <runs> <parallel> <dur> <timeout> <stall>
	python3 "$H/run_x86_qemu.py" --accel kvm --variant "$2" --mode "$3" --runs "$4" --parallel "$5" \
		--dur "$6" --timeout "$7" --stall-timeout "$8" --artifacts "$A" \
		--initrd "$I" --outdir "$R/$1" > "$R/$1.out" 2>&1
	grep CAMPAIGN_SUMMARY "$R/$1.out"
}
sha256sum "$A"/bzImage-* "$I" > "$R/inputs-$stage.sha256"
case $stage in
smoke)
	# Does each tool start, attach and report in the guest?  Not counted.
	run smoke-prod-offcpu prod perf-offcpu 1 1 30 100 12
	run smoke-prod-kwork prod perf-kwork 1 1 30 100 12
	run smoke-prod-none prod perf-none 1 1 30 100 12
	run smoke-lockdep-offcpu lockdep perf-offcpu 1 1 30 120 12
	;;
lockdep)
	n=${2:-3}
	run lockdep-offcpu-$n lockdep perf-offcpu "$n" 3 $DUR 220 12
	run lockdep-kwork-$n lockdep perf-kwork "$n" 3 $DUR 220 12
	;;
prod)
	n=${2:-24}
	run prod-offcpu-$n prod perf-offcpu "$n" 3 $DUR 200 12
	run prod-kwork-$n prod perf-kwork "$n" 3 $DUR 200 12
	;;
kwork2)
	n=${2:-24}
	run prod-kwork-r2-$n prod perf-kwork "$n" 3 $DUR 400 12
	;;
control)
	n=${2:-6}
	run prod-none-$n prod perf-none "$n" 3 $DUR 200 12
	;;
*)
	echo "unknown stage $stage"; exit 2 ;;
esac
echo "=== P3_5_DONE $stage ==="
