#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# Run the four B1 Clang-LTO code-generation checks after the boot campaigns.
# Each build has a separate output directory, so a failed/preempted run can be
# resumed by passing the first configuration as "defconfig-thin", etc.
set -euo pipefail
H=$HOME/p3/harness/codegen
R=$HOME/p3/results/b1
mkdir -p "$R"
L=$R/all.log
cases=(defconfig-thin defconfig-full distro-thin distro-full)
start=${1:-defconfig-thin}
case " ${cases[*]} " in
*" $start "*) ;;
*) echo "unknown starting configuration: $start" >&2; exit 2 ;;
esac
run=false
for c in "${cases[@]}"; do
	[[ $c == "$start" ]] && run=true
	$run || continue
	cfg=${c%-*}
	lto=${c#*-}
	echo "=== B1_START $cfg $lto $(date -u +%FT%TZ) ===" >> "$L"
	bash "$H/vm_b1_lto.sh" "$cfg" "$lto" >> "$L" 2>&1
done
echo "=== B1_ALL_DONE $(date -u +%FT%TZ) ===" >> "$L"
