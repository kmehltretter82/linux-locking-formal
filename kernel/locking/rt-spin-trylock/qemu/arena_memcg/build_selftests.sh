#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.3: build the in-tree BPF test_progs of one revision, with vmlinux.h from
# that revision's selftests-config build (build_btf_kernel.sh) and without the
# test kernel modules (the RT kernels have CONFIG_MODULES=n; arena_memcg does
# not use them). The test then runs on the RT kernels.
# usage: build_selftests.sh <name: v74rc5|slab94fa>
set -euo pipefail
W=$HOME/p3
name=$1
KSRC=$W/src-$name
KB=$W/build/$name-btf
OUT=$W/selftests/$name
mkdir -p "$OUT"
make -C "$KSRC/tools/testing/selftests/bpf" -j"$(nproc)" \
	OUTPUT="$OUT" VMLINUX_BTF="$KB/vmlinux" \
	KHDR_INCLUDES="-isystem $KB/usr/include" \
	CLANG=clang-20 LLC=llc-20 LLVM_STRIP=llvm-strip-20 LLVM_CONFIG=llvm-config-20 \
	TEST_KMODS= "$OUT/test_progs"
ls -la "$OUT/test_progs"
# Not "test_progs --list": it first adds a signing key to the session
# keyring, which fails in a detached job.
nm "$OUT/test_progs" | grep -qw serial_test_arena_memcg || { echo "arena_memcg not in test_progs"; exit 1; }
echo "=== SELFTESTS_BUILT $name ==="
