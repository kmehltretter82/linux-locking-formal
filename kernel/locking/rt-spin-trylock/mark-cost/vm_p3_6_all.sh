#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.6 in order on a fresh VM, under nohup: setup, patch, the patched QEMU
# kernels, perf and hackbench, the four host kernels, the functional check
# in QEMU, then the boot chain, which reboots the VM 12 times.
set -uo pipefail
H=$HOME/p3/harness
M=$H/mark-cost
mkdir -p "$HOME/p3/results/p3.6"
L=$HOME/p3/results/p3.6/all.log
# usage: vm_p3_6_all.sh [first step: setup|patch|qemu|tools|host|cfg10|offcpu|chain]
first=${1:-setup}
on=0
step() {	# <name> <command...>
	[[ $1 == "$first" ]] && on=1
	[[ $on == 1 ]] || return 0
	shift
	echo "=== STEP $* $(date -u +%FT%TZ) ===" >> "$L"
	"$@" >> "$L" 2>&1
}
step setup bash "$H/vm_setup.sh" || exit 1
for s in patch qemu tools host; do
	step "$s" bash "$M/vm_p3_6_prepare.sh" "$s" || exit 1
done
step cfg10 bash "$M/vm_p3_6_functional.sh" cfg10
step offcpu bash "$M/vm_p3_6_functional.sh" offcpu
step chain bash "$M/vm_p3_6_prepare.sh" chain || exit 1
echo "=== START_CHAIN $(date -u +%FT%TZ) ===" >> "$L"
sudo bash "$M/p36_step.sh" start "$HOME/p3"
