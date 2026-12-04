#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.3: a vmlinux with the in-tree BPF selftests config, used only as the BTF
# source for building test_progs (vmlinux.h must declare every kfunc that any
# selftest program calls; the RT kernels under test lack some of them). This
# kernel is never booted.
# usage: build_btf_kernel.sh <name: v74rc5|slab94fa>
set -euo pipefail
W=$HOME/p3
name=$1
KSRC=$W/src-$name
KB=$W/build/$name-btf
mkdir -p "$KB"
make -C "$KSRC" O="$KB" ARCH=x86_64 defconfig >/dev/null
make -C "$KSRC" O="$KB" ARCH=x86_64 kvm_guest.config >/dev/null
"$KSRC/scripts/kconfig/merge_config.sh" -m -O "$KB" "$KB/.config" \
	"$KSRC/tools/testing/selftests/bpf/config" \
	"$KSRC/tools/testing/selftests/bpf/config.x86_64" >/dev/null
make -C "$KSRC" O="$KB" ARCH=x86_64 olddefconfig >/dev/null
make -C "$KSRC" O="$KB" ARCH=x86_64 -j"$(nproc)" vmlinux >/dev/null
make -C "$KSRC" O="$KB" ARCH=x86_64 headers >/dev/null
sha256sum "$KB/vmlinux" "$KB/.config"
echo "=== BTF_KERNEL_BUILT $name ==="
