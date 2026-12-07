#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# E1 on a prepared P3 VM: build perf if it is not already present, then the
# counting kernel and initramfs images, three boots of each workload, and the
# aggregate table.  Run under nohup; every step is appended to all.log.
set -uo pipefail
W=$HOME/p3
H=$W/harness
E=$H/e1
R=$W/results/e1
mkdir -p "$R"
L=$R/all.log
step() {
	echo "=== STEP $* $(date -u +%FT%TZ) ===" >> "$L"
	"$@" >> "$L" 2>&1
}
if [[ ! -x $W/art/perf-tools/perf ]]; then
	step bash "$H/perf_tools/build_perf.sh" "$W/art/perf-tools" || exit 1
fi
for stage in kernel initramfs runs post; do
	step bash "$E/vm_e1.sh" "$stage" || exit 1
done
echo "=== E1_ALL_DONE $(date -u +%FT%TZ) ===" >> "$L"
