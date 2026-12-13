#!/bin/bash
# Native measurements on the one-shot images only. Keep the existing host
# mounts and global page cache intact. No guest init or poweroff actions.
set -euo pipefail
cd "$(dirname "$0")"
case $(uname -r) in
    *-rfc4-pi-stock) variant=stock; modes=(stock) ;;
    *-rfc4-pi-cand) variant=cand; modes=(cached refusal) ;;
    *) echo "Unexpected kernel" >&2; exit 1 ;;
esac
test "$(cat "$variant/kernel.release")" = "$(uname -r)"
uname -v | grep -q PREEMPT_RT  # 7.4 has no /sys/kernel/realtime
test -s /sys/kernel/btf/vmlinux
test "$(cat /sys/devices/system/cpu/online)" = 0-3
test "$(cat /sys/kernel/tracing/current_tracer)" = nop
grep -qw memory /sys/fs/cgroup/cgroup.subtree_control
sha256sum -c "$variant/vendor.sha256"
P=/sys/module/slub/parameters
if [[ $variant == cand ]]; then
    test "$(cat "$P/nolock_restrict")" = 1
    original=$(cat "$P/nolock_cached")
    trap 'echo "$original" > "$P/nolock_cached"' EXIT
fi
out="$variant/storage-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir "$out"
# Build the BPF object against the BTF of the kernel that is running now.
./dump_vmlinux_h /sys/kernel/btf/vmlinux > "$out/vmlinux.h"
clang -O2 -g -target bpf -D__TARGET_ARCH_arm64 -I"$out" -c waking_storage.bpf.c -o "$out/waking_storage.bpf.o"
uname -a > "$out/env"
cat /proc/cmdline >> "$out/env"
sha256sum waking_storage "$out/waking_storage.bpf.o" /sys/kernel/btf/vmlinux >> "$out/env"
clang --version | head -1 >> "$out/env"
sample() {
    local tag=$1
    printf 'RFC4_%s current=%s ' "$tag" "$(cat "$cg/memory.current")"
    awk '$1=="slab_unreclaimable" || $1=="slab_reclaimable" || $1=="kernel" {printf "%s=%s ",$1,$2} END {print ""}' "$cg/memory.stat"
}
measure() (
    set -e
    local cg=/sys/fs/cgroup/rfc4-pi-$$-$mode-$rep-$n
    mkdir "$cg"
    trap 'rmdir "$cg"' EXIT
    printf 'RFC4_SETUP mode=%s replenish=%s secs=30\n' "$mode" "$rep"
    if [[ $variant == cand ]]; then
        if [[ $mode == cached ]]; then echo Y > "$P/nolock_cached"; else echo N > "$P/nolock_cached"; fi
        printf 'RFC4_KNOBS restrict=%s cached=%s\n' "$(cat "$P/nolock_restrict")" "$(cat "$P/nolock_cached")"
    fi
    sample BASELINE
    (
        echo "$BASHPID" > "$cg/cgroup.procs"
        exec ./waking_storage --obj "$out/waking_storage.bpf.o" --secs 30 --pairs 4 --delete-every 16 \
            --replenish "$rep" --replenish-us 2000 --sleepers 4 --sleep-us 1000
    )
    sleep 1
    sample BEFORE
    echo 0 > "$cg/memory.high"
    echo max > "$cg/memory.high"
    sleep 10
    sample FINAL
    echo RFC4_PI_DONE
)
for n in 1 2 3; do
    for rep in 0 1; do
        for mode in "${modes[@]}"; do
            log=$out/$mode-$rep-$n.log
            echo "$log"
            measure > "$log" 2>&1
        done
    done
done
