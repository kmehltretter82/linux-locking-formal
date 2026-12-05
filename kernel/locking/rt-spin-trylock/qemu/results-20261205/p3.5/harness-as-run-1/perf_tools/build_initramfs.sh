#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Build the P3.5 initramfs: busybox, the static workload runner, and perf with
# the shared libraries it links against, at the paths ldd names.
# usage: build_initramfs.sh <perf binary> <outdir>
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd)
PERF=$1 OUT=$2
B=$OUT/build
rm -rf "$B"
mkdir -p "$B/root/bin" "$B/root/dev" "$B/root/proc" "$B/root/sys" "$B/root/tmp"
gcc -O2 -Wall -pthread -static "$H/repro_runner_perf.c" -o "$OUT/repro_runner_perf"
cp /bin/busybox "$B/root/bin/busybox"
cp "$OUT/repro_runner_perf" "$B/root/bin/"
# A stripped copy of perf; the symbols of perf itself are not needed.
strip -o "$B/root/bin/perf" "$PERF"
ldd "$PERF" | tee "$OUT/perf-ldd.txt"
ldd "$PERF" | awk '$2 == "=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' | sort -u |
while read -r lib; do
	cp -L --parents "$lib" "$B/root/"
done
if grep -q "not found" "$OUT/perf-ldd.txt"; then
	echo "perf has unresolved libraries"; exit 1
fi
cp "$H/init_perf_tools.sh" "$B/root/init"
chmod 0755 "$B/root/init" "$B/root/bin/busybox" "$B/root/bin/repro_runner_perf" "$B/root/bin/perf"
ln -sf busybox "$B/root/bin/sh"
(cd "$B/root" && find . | sort > "$OUT/initramfs-files.txt" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$OUT/initramfs-perf-tools.cpio.gz")
sha256sum "$OUT/initramfs-perf-tools.cpio.gz" "$OUT/repro_runner_perf" "$PERF" "$B/root/bin/perf"
