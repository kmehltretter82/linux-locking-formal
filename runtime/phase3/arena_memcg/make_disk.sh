#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Put test_progs, its fixtures and its shared libraries on an ext4 image.
# usage: make_disk.sh <name>
set -euo pipefail
W=$HOME/p3
name=$1
OUT=$W/selftests/$name
D=$W/disk/$name
IMG=$W/disk/$name.img
rm -rf "$D" "$IMG"; mkdir -p "$D/sys/lib" "$D/sys/lib64"
cp -a "$OUT" "$D/bpf"
for l in $(ldd "$OUT/test_progs" | awk '/=>/ { print $3 } /ld-linux/ { print $1 }'); do
	case $l in
	*ld-linux*) cp -L "$l" "$D/sys/lib64/" ;;
	/*) cp -L "$l" "$D/sys/lib/" ;;
	esac
done
truncate -s 4G "$IMG"
mkfs.ext4 -q -F -d "$D" "$IMG"
echo "=== DISK_READY $IMG ==="
