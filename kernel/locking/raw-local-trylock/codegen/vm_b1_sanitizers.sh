#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# B1 sanitizer builds: check flag_window.py on KASAN (inline/outline) and KCSAN
# builds of mm/slub.o and mm/memcontrol.o on v7.4-rc5 x86-64 (!PREEMPT_RT,
# DEBUG_LOCK_ALLOC=n).
# usage: vm_b1_sanitizers.sh [case...]
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
src=$HOME/p3/src-v74rc5
Rbase=$HOME/p3/results/b1-sanitizers
mkdir -p "$Rbase"
[ "$(git -C "$src" rev-parse HEAD)" = fe6ff8d5d675c01793b9f051d16055dd4aa75244 ] || { echo "bad rev"; exit 1; }

cases=("${@}")
if [ ${#cases[@]} -eq 0 ]; then
	cases=(gcc13-kasan-inline clang18-kasan-inline clang18-kasan-outline clang18-kcsan)
fi

for c in "${cases[@]}"; do
	out=$HOME/p3/build/b1-san-$c
	R=$Rbase/$c
	mkdir -p "$R"
	echo "=== B1_SAN_START $c $(date -u +%FT%TZ) ===" | tee -a "$Rbase/all.log"
	args=(KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm)
	case $c in
		clang18-*) args+=(LLVM=1) ;;
	esac
	mk() { make -s -C "$src" O="$out" "${args[@]}" "$@"; }
	rm -rf "$out"; mkdir -p "$out"
	mk defconfig
	sc() { "$src/scripts/config" --file "$out/.config" "$@"; }
	sc -d PREEMPT_RT -d DEBUG_LOCK_ALLOC -d PROVE_LOCKING -d DEBUG_LOCKDEP -d LOCK_STAT \
	   -d DEBUG_SPINLOCK -d DEBUG_ATOMIC_SLEEP -e MEMCG -d SLUB_TINY -d GCC_PLUGINS \
	   -d SYSTEM_TRUSTED_KEYRING -d MODULE_SIG -d DEBUG_INFO_BTF -d GENDWARFKSYMS -d MODVERSIONS \
	   -d DEBUG_INFO_NONE -e DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT
	case $c in
		*-kasan-inline)
			sc -e KASAN -e KASAN_GENERIC -e KASAN_INLINE -d KASAN_OUTLINE -d KCSAN ;;
		*-kasan-outline)
			sc -e KASAN -e KASAN_GENERIC -d KASAN_INLINE -e KASAN_OUTLINE -d KCSAN ;;
		*-kcsan)
			sc -d KASAN -e KCSAN ;;
		*)
			echo "unknown sanitizer case: $c" >&2; exit 2 ;;
	esac
	mk olddefconfig
	for o in PREEMPT_RT DEBUG_LOCK_ALLOC PREEMPT_COUNT PREEMPT_DYNAMIC PREEMPT PREEMPT_VOLUNTARY PREEMPT_NONE \
		 PREEMPT_LAZY MEMCG SLUB_TINY DEBUG_INFO_NONE KASAN KASAN_GENERIC KASAN_INLINE KASAN_OUTLINE KCSAN; do
		printf '%s=%s\n' "$o" "$(sc -s $o)"
	done > "$R/config-summary.txt"
	gzip -c "$out/.config" > "$R/config.gz"
	{ gcc --version | head -1; clang --version | head -1; objdump --version | head -1; } > "$R/vm-env.txt"
	/usr/bin/time -v make -C "$src" O="$out" "${args[@]}" -j"$(nproc)" mm/slub.o mm/memcontrol.o > "$R/build.log" 2>&1 || {
		echo "=== B1_SAN_BUILD_FAILED $c ===" | tee -a "$Rbase/all.log"
		continue
	}
	sha256sum "$out/mm/slub.o" "$out/mm/memcontrol.o" > "$R/objects.sha256"
	rc=0
	for s in mm/slub.c mm/memcontrol.c; do
		b=$(basename "$s" .c)
		obj="$out/mm/$b.o"
		objdump -d -l -r --no-show-raw-insn "$obj" > "$out/$b.lst"
		objdump -r -j __jump_table "$obj" > "$out/$b.jumps.txt" 2>/dev/null || true
		python3 "$H/flag_window.py" "$obj" --arch x86_64 --srcroot "$src" --source "$s" \
			--disasm "$out/$b.lst" --jumps "$out/$b.jumps.txt" > "$R/$b.tsv"
		frc=$?
		[ "$frc" -ne 0 ] && rc=$frc
		echo "$s: flag_window exit $frc" | tee -a "$R/summary.txt"
		mkdir -p "$out/nc-$b"
		python3 "$H/negative_control.py" "$out/$b.lst" --arch x86_64 --srcroot "$src" --source "$s" \
			--workdir "$out/nc-$b" --jumps "$out/$b.jumps.txt" > "$R/$b.negative-control.txt" 2>&1 ||
			echo "$s: negative control FAILED" | tee -a "$R/summary.txt"
	done
	rm -rf "$out"
	echo "=== B1_SAN_DONE $c rc=$rc $(date -u +%FT%TZ) ===" | tee -a "$Rbase/all.log"
done
echo "=== B1_SAN_ALL_DONE $(date -u +%FT%TZ) ===" | tee -a "$Rbase/all.log"
