#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.6 boot chain, run as root.  The queue holds "<round> <kernel>" lines in
# the order fixed in vm_p3_6_prepare.sh.  "start" boots the kernel at the
# head of the queue once (grub-reboot; the saved default stays the Ubuntu
# kernel).  At every boot the p36-step unit runs "boot": if the running
# kernel is the head of the queue, it waits, measures (bench.sh), drops the
# head and boots the next one.  Any other kernel stops the chain.
# usage: p36_step.sh start|boot <work dir>
set -uo pipefail
W=$2
M=$W/harness/mark-cost
R=$W/results/p3.6
Q=$R/queue.txt
LOG=$R/steps.log
log() { echo "$(date -u +%FT%TZ) $*" >> "$LOG"; }
next() {
	read -r round kname < "$Q"
	rel=$(cat "$R/release-$kname.txt")
	id=$(grep -o "gnulinux-$rel-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1)
	[[ -n $id ]] || { log "NO_GRUB_ENTRY $kname $rel"; exit 1; }
	grub-reboot "$id"
	log "REBOOT_TO $round $kname $id"
	sync
	systemctl reboot
}
case $1 in
start)
	next ;;
boot)
	[[ -s $Q ]] || { log "IDLE $(uname -r)"; exit 0; }
	read -r round kname < "$Q"
	rel=$(cat "$R/release-$kname.txt")
	if [[ $(uname -r) != "$rel" ]]; then
		log "BOOT_MISMATCH want $kname $rel got $(uname -r); chain stopped"
		exit 0
	fi
	log "BOOTED $round $kname $(uname -r)"
	# Let boot-time services finish before measuring.
	sleep 120
	bash "$M/bench.sh" "$R/bench/$round-$kname" "$W/art/perf-tools/perf" >> "$LOG" 2>&1
	log "MEASURED $round $kname rc=$?"
	sed -i 1d "$Q"
	if [[ -s $Q ]]; then next; else log "ALL_DONE"; fi ;;
esac
