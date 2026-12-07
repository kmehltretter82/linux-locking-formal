#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# P4.2: Apalache unbounded inductive-invariant proof for RtSpinTrylockDeadlock.tla.
#
# Checks three obligations on each passing configuration (Cfg4, Cfg5, Cfg6, Cfg9)
# against apalache/RtSpinTrylockIndInv.tla (which extends RtSpinTrylockDeadlock
# without altering Init, Next, or Safety):
#   1. Initiation : Init => IndInv         (--length=0)
#   2. Consecution: IndInv /\ Next => IndInv' (--length=1)
#   3. Safety     : IndInv => Safety       (--length=0)
#
# Also checks as negative controls that consecution FAILS on every unsafe
# deadlock configuration (Cfg1, Cfg2, Cfg3, Cfg7, Cfg8, Cfg10).
#
# usage: ./apalache_inductive.sh   (APALACHE=path/to/apalache-mc)
set -euo pipefail
cd "$(dirname "$0")"
APA=${APALACHE:-apalache-mc}
out=apalache
mkdir -p "$out"
results=${APALACHE_IND_RESULTS:-$out/INDUCTIVE_RESULTS.txt}
mod=$out/RtSpinTrylockIndInv.tla

run_one() {
	local cfg=$1 tag=$2 init=$3 inv=$4 len=$5
	local gen="$out/ind-$cfg-$tag.cfg"
	local log="$out/ind-$cfg-$tag.log"
	{
		echo "INIT $init"
		echo "NEXT Next"
		echo "INVARIANT $inv"
		grep -v '^SPECIFICATION\|^PROPERTY\|^INVARIANT\|^\\\*' "$cfg.cfg"
	} > "$gen"
	local t0=$(date +%s)
	TLA_PATH="$(pwd)" "$APA" check --config="$gen" --length="$len" --no-deadlock \
		--tuning-options=search.invariant.mode=after \
		--out-dir="$out/run-ind-$cfg-$tag" --write-intermediate=false \
		"$mod" > "$log" 2>&1 || true
	local secs=$(( $(date +%s) - t0 ))
	local outcome=ERROR
	if grep -q 'The outcome is: NoError' "$log"; then
		outcome=NoError
	elif grep -q 'The outcome is: Error' "$log"; then
		outcome=Error
	fi
	echo "$outcome $secs"
}

printf "%-38s %-14s %-10s %-10s %6s  %s\n" config obligation expected result time check > "$results"

rc=0
for cfg in Cfg4_NoRtMutexUnderRaw Cfg5_OptionC_ArenaLockSafe Cfg6_RT_EqualPrioNoLateralSteal Cfg9_OptionC_RqHrtimerRefused; do
	for spec in "init:Init:IndInv:0" "consec:IndInv:IndInv:1" "safe:IndInv:Safety:0"; do
		IFS=: read -r tag init inv len <<< "$spec"
		read -r outcome secs <<< "$(run_one "$cfg" "$tag" "$init" "$inv" "$len")"
		chk=ok
		[ "$outcome" = NoError ] || { chk=MISMATCH; rc=1; }
		printf "%-38s %-14s %-10s %-10s %5ss  %s\n" "$cfg" "$tag" "NoError" "$outcome" "$secs" "$chk" | tee -a "$results"
	done
done

for cfg in Cfg1_V74rc5_PiLock Cfg2_OptionC_HrtimerSelfDeadlock Cfg3_OptionC_SlowTrylock3CPU Cfg7_RT_HigherPrioStealDeadlock Cfg8_V74rc5_RqHrtimerPiBoost Cfg10_V74rc5_RqLockPiBoost; do
	read -r outcome secs <<< "$(run_one "$cfg" "neg_consec" "IndInv" "IndInv" "1")"
	chk=ok
	[ "$outcome" = Error ] || { chk=MISMATCH; rc=1; }
	printf "%-38s %-14s %-10s %-10s %5ss  %s\n" "$cfg" "neg_consec" "Error" "$outcome" "$secs" "$chk" | tee -a "$results"
done

exit "$rc"
