#!/bin/bash
# Build the reproducer against the kernel's nolibc and pack it as /init.
#
#   build_initramfs.sh <kernel-source> <kernel-build-dir> <out-dir>
#
# <kernel-build-dir> must have run "make ARCH=arm64 headers".  Needs clang
# with the aarch64 target, ld.lld and the kernel's usr/gen_init_cpio (or
# GEN_INIT_CPIO pointing at a built copy).
set -eu
src=$1 build=$2 out=$3
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
clang --target=aarch64-linux-gnu -fuse-ld=lld -O2 -Wall -Wextra -Werror \
	-nostdlib -nostdinc -static -fno-stack-protector -fno-builtin \
	-isystem "$src/tools/include/nolibc" -isystem "$build/usr/include" \
	-include nolibc.h -o "$out/rtg_pi_requeue" "$here/../repro/rtg_pi_requeue.c"
cat > "$out/initramfs.list" <<EOF
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
dir /proc 0755 0 0
dir /sys 0755 0 0
file /init $out/rtg_pi_requeue 0755 0 0
EOF
"${GEN_INIT_CPIO:-gen_init_cpio}" "$out/initramfs.list" | gzip -9n > "$out/initramfs.cpio.gz"
shasum -a 256 "$out/rtg_pi_requeue" "$out/initramfs.cpio.gz"
