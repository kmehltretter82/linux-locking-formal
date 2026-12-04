#!/usr/bin/env bash
# usage: run.sh <kernel-name> <runs>
set -uo pipefail
W=$HOME/w; N=$1; R=${2:-1}
mkdir -p "$W/initramfs/bin" "$W/initramfs/proc" "$W/initramfs/sys" "$W/initramfs/dev" "$W/initramfs/tmp" "$W/res/$N"
cp /bin/busybox "$W/initramfs/bin/busybox"; cp "$W/npcr/init" "$W/initramfs/init"; chmod +x "$W/initramfs/init"
(cd "$W/initramfs" && find . | cpio -o -H newc 2>/dev/null | gzip > "$W/initramfs.cpio.gz")
for i in $(seq 1 "$R"); do
	timeout 120 qemu-system-x86_64 -enable-kvm -cpu host -smp 7 -m 2G \
		-kernel "$W/art/$N/bzImage" -initrd "$W/initramfs.cpio.gz" \
		-append "console=ttyS0 nohz=off panic=-1 loglevel=4 rcupdate.rcu_cpu_stall_timeout=60" \
		-nographic -no-reboot -nic none > "$W/res/$N/run-$i.log" 2>&1
	echo "$N run $i exit=$? dying=$(grep -c 'Dying CPU not properly vacated' "$W/res/$N/run-$i.log") abort=$(grep -o 'abort=[0-9]([a-z_]*)' "$W/res/$N/run-$i.log" | tail -1)"
done
