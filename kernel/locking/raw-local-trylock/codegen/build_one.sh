#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# build_one.sh <arch> <toolchain> <config> <debug|nodebug>
#   arch x86_64|arm64; toolchain gcc-13|gcc-14|clang-NN; config defconfig|distro
# Builds mm/slub.o and mm/memcontrol.o of ~/w/linux into ~/w/b/<arch>-<toolchain>-<config>-<debug>.
set -euo pipefail
arch=$1 tc=$2 cfg=$3 dbg=$4
src=~/w/linux out=~/w/b/$arch-$tc-$cfg-$dbg
karch=$([ "$arch" = x86_64 ] && echo x86 || echo arm64)
args=(ARCH=$karch KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm)
case $tc in
gcc-13) [ "$arch" = arm64 ] && args+=(CROSS_COMPILE=aarch64-linux-gnu-) ;;
gcc-14) if [ "$arch" = arm64 ]; then args+=(CROSS_COMPILE=aarch64-linux-gnu- CC=aarch64-linux-gnu-gcc-14)
        else args+=(CC=gcc-14); fi ;;
clang-*) args+=(LLVM=-${tc#clang-}) ;;
esac
mk() { make -s -C "$src" O="$out" "${args[@]}" "$@"; }
rm -rf "$out"; mkdir -p "$out"
if [ "$cfg" = distro ]; then
    cp /boot/config-"$(uname -r)" "$out/.config"
    mk olddefconfig
else
    mk defconfig
fi
sc() { "$src/scripts/config" --file "$out/.config" "$@"; }
sc -d PREEMPT_RT -d DEBUG_LOCK_ALLOC -d PROVE_LOCKING -d DEBUG_LOCKDEP -d LOCK_STAT \
   -d DEBUG_SPINLOCK -d DEBUG_ATOMIC_SLEEP -e MEMCG -d SLUB_TINY -d GCC_PLUGINS \
   -d SYSTEM_TRUSTED_KEYRING -d MODULE_SIG -d DEBUG_INFO_BTF -d GENDWARFKSYMS -d MODVERSIONS
if [ "$dbg" = debug ]; then
    sc -d DEBUG_INFO_NONE -e DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT
else
    sc -e DEBUG_INFO_NONE -d DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT -d DEBUG_INFO_DWARF4 -d DEBUG_INFO_DWARF5
fi
mk olddefconfig
for o in PREEMPT_RT DEBUG_LOCK_ALLOC PREEMPT_COUNT PREEMPT_DYNAMIC PREEMPT PREEMPT_VOLUNTARY PREEMPT_NONE \
         PREEMPT_LAZY MEMCG SLUB_TINY DEBUG_INFO_NONE KASAN; do
    printf '%s=%s\n' "$o" "$(sc -s $o)"
done > "$out/config-summary.txt"
mk -j"$(nproc)" mm/slub.o mm/memcontrol.o
echo "built $out"
