#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.1: sched_waking -> kmalloc_nolock() reproducer on one pinned revision.
# usage: vm_p3_1_campaign.sh <name: v74rc5|slab94fa> [prod_runs]
# Same workloads as the v7.4-rc3 campaign (REPORT.md there): lockdep
# "targeted" and "rfc-v1", prod "rfc-v1" with cross-CPU kmalloc-cg-192 churn.
set -uo pipefail
W=$HOME/p3
name=$1 prod_runs=${2:-24}
A=$W/art/$name
R=$W/results/p3.1/$name
H=$W/harness/sched_waking/run_x86_qemu.py
mkdir -p "$R"
cp "$W/harness/initramfs.cpio.gz" "$A/initramfs.cpio.gz"
sha256sum "$A"/bzImage-* "$A/initramfs.cpio.gz" > "$R/inputs.sha256"
cat "$A"/release-*.txt > "$R/releases.txt"
run() {
	python3 "$H" --accel kvm --variant "$2" --mode "$3" --runs "$4" --parallel "$5" \
		--dur "$6" --timeout "$7" --artifacts "$A" --outdir "$R/$1" > "$R/$1.out" 2>&1
	grep CAMPAIGN_SUMMARY "$R/$1.out"
}
run lockdep-targeted-kvm lockdep targeted 3 3 20 120
run lockdep-rfcv1-kvm lockdep rfc-v1 2 2 15 120
run prod-kmalloc192-kvm-$prod_runs prod rfc-v1 "$prod_runs" 3 40 100
echo "=== P3_1_DONE $name ==="
