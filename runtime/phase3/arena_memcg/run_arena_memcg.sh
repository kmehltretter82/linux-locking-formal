#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# usage: run_arena_memcg.sh <name> <variant: lockdep|prod> <runs>
set -uo pipefail
W=$HOME/p3
name=$1 variant=$2 runs=$3
A=$W/art/$name
R=$W/results/p3.3/$name/$variant
mkdir -p "$R"
I=$W/art/arena_memcg/initramfs-arena-memcg.cpio.gz
if [[ ! -f $I ]]; then
	B=$W/art/arena_memcg/root
	mkdir -p "$B/bin" "$B/dev" "$B/proc" "$B/sys" "$B/tmp" "$B/mnt"
	cp /bin/busybox "$B/bin/"; ln -sf busybox "$B/bin/sh"
	cp "$W/harness/arena_memcg/init_arena_memcg.sh" "$B/init"; chmod 755 "$B/init"
	(cd "$B" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$I")
fi
sha256sum "$A/bzImage-$variant" "$I" > "$R/inputs.sha256"
for i in $(seq 1 "$runs"); do
	cp --reflink=auto "$W/disk/$name.img" "$R/disk.img"
	timeout 300 qemu-system-x86_64 -machine q35 -accel kvm -cpu host -smp 4 -m 2048M \
		-kernel "$A/bzImage-$variant" -initrd "$I" \
		-append "console=ttyS0,115200 nokaslr rdinit=/init panic=-1" \
		-drive file="$R/disk.img",if=virtio,format=raw \
		-display none -monitor none -serial stdio -no-reboot > "$R/run-$i.log" 2>&1
	rc=$?
	rm -f "$R/disk.img"
	echo "$name $variant run $i qemu_rc=$rc $(grep -a -o 'Summary: [^,]*, [0-9]* SKIPPED, [0-9]* FAILED' "$R/run-$i.log" | tail -1) $(grep -a -o '#[0-9]* *arena_memcg:[A-Z]*' "$R/run-$i.log" | tail -1) alerts=$(sed -n '/DMESG_ALERTS_BEGIN/,/DMESG_ALERTS_END/p' "$R/run-$i.log" | grep -a -c -E 'BUG:|WARNING:|circular locking|inconsistent lock state|Invalid wait context|Call Trace:|Out of memory|oom-kill')"
done
