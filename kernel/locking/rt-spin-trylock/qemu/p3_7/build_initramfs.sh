#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.7 initramfs: the P3.2.2 one (../sched_switch/build_initramfs.sh) with
# init_p3_7.sh as init, rt_hog, and scx_simple with the shared libraries it
# needs.  usage: build_initramfs.sh <vmlinux> <scx_simple> <outdir>
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd)
VMLINUX=$1 SCX=$2 OUT=$3
bash "$H/../sched_switch/build_initramfs.sh" "$VMLINUX" "$OUT"
R=$OUT/build/root
cp "$H/init_p3_7.sh" "$R/init"
gcc -O2 -Wall -static "$H/rt_hog.c" -o "$R/bin/rt_hog"
cp "$SCX" "$R/bin/scx_simple"
chmod 0755 "$R/init" "$R/bin/rt_hog" "$R/bin/scx_simple"
for l in $(ldd "$SCX" | grep -o '/[^ ]*'); do
	mkdir -p "$R$(dirname "$l")"
	cp -L "$l" "$R$l"
done
(cd "$R" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$OUT/initramfs-p3-7.cpio.gz")
ldd "$SCX"
sha256sum "$OUT/initramfs-p3-7.cpio.gz" "$R/bin/scx_simple" "$R/bin/rt_hog" "$R/init"
