#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# Build mm/slub.o and mm/memcontrol.o for every combination, with and without
# debug info.  Run flag_window.py on the object with debug info, and on the
# one without through the lines transfer_lines.py carries over; run the
# negative controls.  Results in ~/w/results/.  SKIP_BUILT=1 keeps builds
# whose two objects exist, to rerun the analysis only.
set -uo pipefail
cd ~/w
combos=("x86_64 gcc-13 defconfig" "x86_64 gcc-14 defconfig" "x86_64 clang-18 defconfig"
        "x86_64 gcc-13 distro" "x86_64 clang-18 distro"
        "arm64 gcc-13 defconfig" "arm64 gcc-14 defconfig" "arm64 clang-18 defconfig")
for v in 19 20; do
    command -v clang-$v >/dev/null && combos+=("x86_64 clang-$v defconfig" "arm64 clang-$v defconfig")
done
mkdir -p results
rm -f results/objects.sha256 results/summary.txt
for c in "${combos[@]}"; do
    read -r arch tc cfg <<< "$c"; name=$arch-$tc-$cfg
    for d in debug nodebug; do
        [ "${SKIP_BUILT:-0}" = 1 ] && [ -f "b/$name-$d/mm/slub.o" ] && [ -f "b/$name-$d/mm/memcontrol.o" ] && continue
        ./build_one.sh "$arch" "$tc" "$cfg" "$d" > "results/$name-$d.build.log" 2>&1 ||
            { echo "$name $d BUILD_FAILED" | tee -a results/summary.txt; continue 2; }
    done
    cp "b/$name-nodebug/config-summary.txt" "results/$name.config-summary.txt"
    cp "b/$name-nodebug/.config" "results/$name.config"
    od=objdump; [ "$arch" = arm64 ] && od=aarch64-linux-gnu-objdump
    for o in slub memcontrol; do
        D=b/$name-debug/mm N=b/$name-nodebug/mm
        "$od" -d --no-show-raw-insn "$D/$o.o" | tail -n +3 > "$D/$o.plain.dis"
        "$od" -d --no-show-raw-insn "$N/$o.o" | tail -n +3 > "$N/$o.plain.dis"
        cmp -s "$D/$o.plain.dis" "$N/$o.plain.dis" && same=yes || same=NO
        "$od" -d -l -r --no-show-raw-insn "$D/$o.o" > "$D/$o.dis"
        "$od" -d -r --no-show-raw-insn "$N/$o.o" > "$N/$o.dis"
        "$od" -r -j __jump_table "$D/$o.o" > "$D/$o.jumps"
        "$od" -r -j __jump_table "$N/$o.o" > "$N/$o.jumps"
        python3 transfer_lines.py "$D/$o.dis" "$N/$o.dis" > "$N/$o.lines.dis" 2> "results/$name-$o.transfer.txt"
        tr=$?
        python3 flag_window.py "$D/$o.o" --arch "$arch" --srcroot ~/w/linux --source "mm/$o.c" \
            --disasm "$D/$o.dis" --jumps "$D/$o.jumps" > "results/$name-$o.debug.tsv"
        rd=$?
        python3 flag_window.py "$N/$o.o" --arch "$arch" --srcroot ~/w/linux --source "mm/$o.c" \
            --disasm "$N/$o.lines.dis" --jumps "$N/$o.jumps" > "results/$name-$o.nodebug.tsv"
        rn=$?
        python3 negative_control.py "$D/$o.dis" --arch "$arch" --srcroot ~/w/linux \
            --source "mm/$o.c" --workdir "$D/nc" --jumps "$D/$o.jumps" > "results/$name-$o.negative-control.txt"
        nc=$?
        for x in "$D/$o.o:debug" "$N/$o.o:nodebug"; do
            sha256sum "${x%%:*}" | sed "s|  .*|  $name-${x##*:}-$o.o|" >> results/objects.sha256
        done
        echo "$name $o same_code=$same transfer=$tr debug=$rd nodebug=$rn negctl=$nc" \
             "| debug $(grep '^# windows' "results/$name-$o.debug.tsv" | cut -c3-)" \
             "| nodebug $(grep '^# windows' "results/$name-$o.nodebug.tsv" | cut -c3-)" \
             "| by address $(grep '^# per-CPU' "results/$name-$o.debug.tsv" | sed 's/.*: \([0-9]*\) (value.*line but not by address: \([0-9]*\); .*not found by line: \([0-9]*\)/\1, by line only \2, not by line \3/')" \
             "/ $(grep '^# per-CPU' "results/$name-$o.nodebug.tsv" | sed 's/.*: \([0-9]*\) (value.*line but not by address: \([0-9]*\); .*not found by line: \([0-9]*\)/\1, by line only \2, not by line \3/')" \
             | tee -a results/summary.txt
    done
done
