#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# B1: the check of flag_window.py on a Clang LTO build of v7.4-rc5 x86-64.
# Under LTO, mm/slub.o and mm/memcontrol.o are bitcode; the code is
# generated at the vmlinux.o link (ld.lld -r), may be inlined across files,
# and vmlinux.o keeps relocations and the line table.  So the listing is that
# of vmlinux.o, cut down to the functions with code of each file.
# usage: vm_b1_lto.sh <defconfig|distro> <thin|full>
set -euo pipefail
cfg=$1 lto=$2
H=$(cd "$(dirname "$0")" && pwd)
src=$HOME/p3/src-v74rc5
out=$HOME/p3/build/b1-$cfg-$lto
R=$HOME/p3/results/b1/$cfg-$lto
mkdir -p "$R"
[ "$(git -C "$src" rev-parse HEAD)" = fe6ff8d5d675c01793b9f051d16055dd4aa75244 ]
args=(LLVM=1 KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm)
mk() { make -s -C "$src" O="$out" "${args[@]}" "$@"; }
rm -rf "$out"; mkdir -p "$out"
if [ "$cfg" = distro ]; then
	cp "$(ls /boot/config-*-gcp | sort -V | tail -1)" "$out/.config"
	mk olddefconfig
else
	mk defconfig
fi
sc() { "$src/scripts/config" --file "$out/.config" "$@"; }
# As build_one.sh, with debug info, plus LTO.
sc -d PREEMPT_RT -d DEBUG_LOCK_ALLOC -d PROVE_LOCKING -d DEBUG_LOCKDEP -d LOCK_STAT \
   -d DEBUG_SPINLOCK -d DEBUG_ATOMIC_SLEEP -e MEMCG -d SLUB_TINY -d GCC_PLUGINS \
   -d SYSTEM_TRUSTED_KEYRING -d SYSTEM_REVOCATION_LIST \
   --set-str SYSTEM_TRUSTED_KEYS "" --set-str SYSTEM_REVOCATION_KEYS "" \
   -d MODULE_SIG -d DEBUG_INFO_BTF -d GENDWARFKSYMS -d MODVERSIONS \
   -d DEBUG_INFO_NONE -e DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT \
   -d LTO_NONE -e LTO_CLANG
if [ "$lto" = thin ]; then sc -e LTO_CLANG_THIN -d LTO_CLANG_FULL; else sc -d LTO_CLANG_THIN -e LTO_CLANG_FULL; fi
mk olddefconfig
for o in PREEMPT_RT DEBUG_LOCK_ALLOC PREEMPT_COUNT PREEMPT_DYNAMIC PREEMPT PREEMPT_VOLUNTARY PREEMPT_NONE \
	 PREEMPT_LAZY MEMCG SLUB_TINY DEBUG_INFO_NONE KASAN LTO_NONE LTO_CLANG LTO_CLANG_THIN LTO_CLANG_FULL; do
	printf '%s=%s\n' "$o" "$(sc -s $o)"
done > "$R/config-summary.txt"
grep -q "^LTO_CLANG_$( [ "$lto" = thin ] && echo THIN || echo FULL)=y$" "$R/config-summary.txt" ||
	{ echo "LTO not set"; cat "$R/config-summary.txt"; exit 1; }
gzip -c "$out/.config" > "$R/config.gz"
/usr/bin/time -v make -C "$src" O="$out" "${args[@]}" -j"$(nproc)" vmlinux > "$R/build.log" 2>&1
# mm/slub.o must be bitcode, else this is no LTO build of it.
file "$out/mm/slub.o" "$out/mm/memcontrol.o" | tee "$R/objects.txt"
grep -q "LLVM IR bitcode" "$R/objects.txt"
sha256sum "$out/vmlinux.o" "$out/vmlinux" > "$R/objects.sha256"
{ clang --version | head -1; ld.lld --version; llvm-objdump --version | head -2; objdump --version | head -1; } > "$R/vm-env.txt"
llvm-objdump -d -l --no-show-raw-insn "$out/vmlinux" > "$out/vmlinux.dl.lst"
llvm-objdump -d -r --no-show-raw-insn "$out/vmlinux.o" > "$out/vmlinux.o.dr.lst"
objdump -r -j __jump_table "$out/vmlinux.o" > "$out/jumps.txt"
rc=0
rm -f "$R/summary.txt"
for s in mm/slub.c mm/memcontrol.c; do
	b=$(basename "$s" .c)
	python3 "$H/merge_lto_disasm.py" --vmlinux-dl "$out/vmlinux.dl.lst" \
		--vmlinuxo-dr "$out/vmlinux.o.dr.lst" --source "$s" \
		--out-funcs "$R/$b.functions.txt" > "$out/$b.lst"
	frc=0
	python3 "$H/flag_window.py" "$out/vmlinux.o" --arch x86_64 --srcroot "$src" --source "$s" \
		--disasm "$out/$b.lst" --jumps "$out/jumps.txt" > "$R/$b.tsv" || frc=$?
	[ "$frc" -ne 0 ] && rc=$frc
	echo "$s: flag_window exit $frc" | tee -a "$R/summary.txt"
	mkdir -p "$out/nc-$b"
	ncrc=0
	python3 "$H/negative_control.py" "$out/$b.lst" --arch x86_64 --srcroot "$src" --source "$s" \
		--workdir "$out/nc-$b" --jumps "$out/jumps.txt" > "$R/$b.negative-control.txt" 2>&1 || ncrc=$?
	echo "$s: negative_control exit $ncrc" | tee -a "$R/summary.txt"
	[ "$ncrc" -ne 0 ] && echo "$s: negative control FAILED" | tee -a "$R/summary.txt"
done
rm -rf "$out"
echo "=== B1_DONE $cfg $lto rc=$rc ==="
