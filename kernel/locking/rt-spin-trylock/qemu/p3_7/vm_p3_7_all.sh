#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.7 on a fresh VM: common setup, widened lockdep kernel, workload tools,
# one smoke boot per workload, two recorded graphs per workload, then closure
# post-processing.  Run under nohup; every step is appended to all.log.  An
# optional stage name resumes at that stage after a transient/setup failure.
set -uo pipefail
H=$HOME/p3/harness
P=$H/p3_7
R=$HOME/p3/results/p3.7
mkdir -p "$R"
L=$R/all.log
step() {
	echo "=== STEP $* $(date -u +%FT%TZ) ===" >> "$L"
	"$@" >> "$L" 2>&1
}
start=${1:-setup}
case $start in
setup|kernel|tools|smoke|graph|post) ;;
*) echo "unknown starting stage: $start" >&2; exit 2 ;;
esac
if [[ $start == setup ]]; then
	step bash "$H/vm_setup.sh" || exit 1
	start=kernel
fi
run=false
for stage in kernel tools smoke graph post; do
	[[ $stage == "$start" ]] && run=true
	$run || continue
	step bash "$P/vm_p3_7.sh" "$stage" || exit 1
done
echo "=== P3_7_ALL_DONE $(date -u +%FT%TZ) ===" >> "$L"
