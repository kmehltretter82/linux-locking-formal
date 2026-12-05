#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# Build the P3.2 initramfs: vmlinux.h from a built kernel, the BPF object, the
# static runner and busybox.  usage: build_initramfs.sh <vmlinux> <outdir>
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd)
SW=$H/../sched_waking
VMLINUX=$1 OUT=$2
B=$OUT/build
mkdir -p "$B/root/bin" "$B/root/dev" "$B/root/proc" "$B/root/sys" "$B/root/tmp"
gcc -O2 -Wall "$SW/dump_vmlinux_h.c" -o "$B/dump_vmlinux_h" $(pkg-config --cflags --libs libbpf)
"$B/dump_vmlinux_h" "$VMLINUX" > "$B/vmlinux.h"
clang -O2 -g -Wall -target bpf -D__TARGET_ARCH_x86 -I"$B" \
	-c "$H/hrtimer_start_repro.bpf.c" -o "$OUT/hrtimer_start_repro.bpf.o"
gcc -O2 -Wall -pthread -static "$H/repro_runner_hrtimer.c" -o "$OUT/repro_runner_hrtimer" \
	$(pkg-config --cflags --static --libs libbpf) 2>/dev/null || \
gcc -O2 -Wall -pthread -static "$H/repro_runner_hrtimer.c" -o "$OUT/repro_runner_hrtimer" \
	-lbpf -lelf -lz -lzstd -lpthread
cp /bin/busybox "$B/root/bin/busybox"
cp "$OUT/repro_runner_hrtimer" "$OUT/hrtimer_start_repro.bpf.o" "$B/root/bin/"
cp "$H/init_hrtimer.sh" "$B/root/init"
chmod 0755 "$B/root/init" "$B/root/bin/busybox" "$B/root/bin/repro_runner_hrtimer"
ln -sf busybox "$B/root/bin/sh"
(cd "$B/root" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$OUT/initramfs-hrtimer.cpio.gz")
sha256sum "$OUT/initramfs-hrtimer.cpio.gz" "$OUT/hrtimer_start_repro.bpf.o" "$OUT/repro_runner_hrtimer"
