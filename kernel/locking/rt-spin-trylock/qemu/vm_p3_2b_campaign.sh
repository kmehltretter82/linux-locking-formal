#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.2b: as P3.2, but the BPF program allocates only from sleeper timers
# (hrtimer_cpu_base->lock is then the only lock its caller holds: the
# Cfg2/Cfg3 premise). usage: vm_p3_2b_campaign.sh <name> [prod_runs]
set -uo pipefail
W=$HOME/p3
name=$1 prod_runs=${2:-24}
A=$W/art/$name
R=$W/results/p3.2b/$name
H=$W/harness/hrtimer
I=$W/art/hrtimer-v2
mkdir -p "$R"
if [[ ! -f $I/initramfs-hrtimer.cpio.gz ]]; then
	bash "$H/build_initramfs.sh" "$W/art/v74rc5/vmlinux-prod" "$I" > "$W/results/p3.2b/initramfs-build.log" 2>&1 || {
		echo "initramfs build failed"; tail -20 "$W/results/p3.2b/initramfs-build.log"; exit 1; }
fi
sha256sum "$A"/bzImage-* "$I/initramfs-hrtimer.cpio.gz" > "$R/inputs.sha256"
run() {
	python3 "$H/run_x86_qemu.py" --accel kvm --variant "$2" --mode hrtimer-sleeper --runs "$3" --parallel "$4" \
		--dur "$5" --timeout "$6" --artifacts "$A" --initrd "$I/initramfs-hrtimer.cpio.gz" \
		--outdir "$R/$1" > "$R/$1.out" 2>&1
	grep CAMPAIGN_SUMMARY "$R/$1.out"
}
run lockdep-sleeper-kvm lockdep 3 3 20 150
run prod-sleeper-kvm-$prod_runs prod "$prod_runs" 3 40 100
echo "=== P3_2B_DONE $name ==="
