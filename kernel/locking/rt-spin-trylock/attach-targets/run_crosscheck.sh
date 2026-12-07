#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.8 cross-check against every recorded boot log and GDB capture of the
# v7.4-rc5 PREEMPT_RT runs (P3.2, P3.2b, P3.2.2, P3.5).
# usage: run_crosscheck.sh <attach_closure.py outdir>
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
Q=$D/../qemu
dirs=("$Q"/results-20261204/p3.2 "$Q"/results-20261204/p3.2b "$Q"/results-20261205/p3.2.2
      "$Q"/results-20261205/p3.5/run)
logs=$(find "${dirs[@]}" -name 'boot-*.log' | sort)
gdbs=$(find "${dirs[@]}" -name 'boot-*.gdb.txt' | sort)
echo "boot logs: $(echo "$logs" | wc -l | tr -d ' '); GDB captures: $(echo "$gdbs" | wc -l | tr -d ' ')"
# shellcheck disable=SC2086  # the paths have no spaces
python3 "$D/crosscheck.py" "$1" --logs $logs --gdb $gdbs
