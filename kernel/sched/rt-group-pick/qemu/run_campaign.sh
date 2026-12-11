#!/bin/bash
# Boot every kernel/trigger cell of the A/B matrix and record the verdicts.
#
#   run_campaign.sh <artifacts-dir> <initramfs.cpio.gz> <results-dir> <boots> <seconds> [cell...]
#
# <artifacts-dir>/<kernel>/Image is booted; a cell is "<kernel>:<mode>",
# with <kernel> like rc6-rt-fixA and <mode> nice|preempt|setsched.
# Writes <results-dir>/<kernel>/<mode>/boot-NN.log and appends one line per
# boot to <results-dir>/summary.tsv:
#   kernel mode boot verdict seconds triggers boosted probe_max
set -u
art=$1 initrd=$2 res=$3 boots=$4 secs=$5
shift 5
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$res"
[ -f "$res/summary.tsv" ] ||
	printf 'kernel\tmode\tboot\tverdict\tseconds\ttriggers\tboosted\tprobe_max\n' > "$res/summary.tsv"
for cell in "$@"; do
	k=${cell%%:*} m=${cell##*:}
	mkdir -p "$res/$k/$m"
	for n in $(seq -w 1 "$boots"); do
		log=$res/$k/$m/boot-$n.log
		line=$("$here/run_repro.sh" "$art/$k/Image" "$initrd" "$log" -m "$m" -t "$secs")
		verdict=$(echo "$line" | awk '{print $2}')
		t=$(echo "$line" | awk '{print $3}')
		res_line=$(grep -h '^RESULT: no crash' "$log" | head -1)
		trig=$(echo "$res_line" | sed -n 's/.*: \([0-9]*\) triggers, \([0-9]*\) with.*/\1/p')
		boo=$(echo "$res_line" | sed -n 's/.*triggers, \([0-9]*\) with.*/\1/p')
		probe=$(sed -n 's/.*rtg-probe: .*count \([0-9]*\).*/\1/p' "$log" | tail -1)
		printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$k" "$m" "$n" "$verdict" "${t%s}" \
			"${trig:--}" "${boo:--}" "${probe:--}" >> "$res/summary.tsv"
		echo "$k $m $n $verdict $t"
	done
done
