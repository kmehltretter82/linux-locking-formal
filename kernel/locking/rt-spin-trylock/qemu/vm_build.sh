#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Build one PREEMPT_RT QEMU kernel for P3.
# usage: vm_build.sh <name: v74rc5|slab94fa> <variant: lockdep|prod> [options file]
# The options file (P3.7) holds more scripts/config arguments, one per line;
# every "-e X" in it must be =y after olddefconfig.
# The configuration is the one used for the v7.4-rc3 sched_waking campaign
# (linux-work dmabug2/v7.4-rc3-sched-waking-retest-20261120/gcp_setup_and_build.sh).
set -euo pipefail
readonly W=$HOME/p3
name=$1 variant=$2 extra=${3:-}
KSRC=$W/src-$name
b=$W/build/$name-$variant
OUT=$W/art/$name
mkdir -p "$OUT"
rm -rf "$b"; mkdir -p "$b"

make -C "$KSRC" O="$b" ARCH=x86_64 x86_64_defconfig >/dev/null
make -C "$KSRC" O="$b" ARCH=x86_64 kvm_guest.config >/dev/null || true
"$KSRC/scripts/config" --file "$b/.config" \
	-d MODULES \
	-d DRM -d SOUND -d USB_SUPPORT -d WLAN -d WIRELESS -d AGP \
	-d INFINIBAND -d MEDIA_SUPPORT -d PCMCIA -d YENTA \
	-e SMP --set-val NR_CPUS 16 \
	-e HYPERVISOR_GUEST -e KVM_GUEST -e PARAVIRT \
	-e SERIAL_8250 -e SERIAL_8250_CONSOLE \
	-e BLK_DEV_INITRD -e RD_GZIP \
	-e DEVTMPFS -e DEVTMPFS_MOUNT -e TMPFS -e PROC_FS -e SYSFS -e DEBUG_FS \
	-e NET -e INET -e UNIX -e NETDEVICES -d ETHERNET \
	-e EVENTFD -e EPOLL -e ANON_INODES -e HIGH_RES_TIMERS \
	-e CGROUPS -e MEMCG -e CGROUP_BPF -e CGROUP_SCHED -e FAIR_GROUP_SCHED -e CFS_BANDWIDTH \
	-e SLUB -d SLUB_TINY \
	-e BPF -e BPF_SYSCALL -e BPF_JIT -e BPF_EVENTS -e KPROBE_EVENTS -e PERF_EVENTS \
	-e FTRACE -e TRACING -e TRACEPOINTS -e FUNCTION_TRACER \
	-e DEBUG_INFO -e DEBUG_INFO_DWARF5 -e DEBUG_INFO_BTF \
	-e FRAME_POINTER -d UNWINDER_ORC -e UNWINDER_FRAME_POINTER \
	-e EXPERT -e PREEMPT_RT -d PREEMPT_DYNAMIC \
	-e VIRTIO_BLK -e EXT4_FS \
	--set-str LOCALVERSION "-rt-$variant-$name" -d LOCALVERSION_AUTO
if [[ $variant == lockdep ]]; then
	"$KSRC/scripts/config" --file "$b/.config" \
		-e DEBUG_KERNEL -e LOCKDEP -e PROVE_LOCKING -e PROVE_RAW_LOCK_NESTING \
		-e DEBUG_RT_MUTEXES -e DEBUG_ATOMIC_SLEEP -e DEBUG_PREEMPT \
		-e DETECT_HUNG_TASK -d PANIC_ON_WARN
else
	"$KSRC/scripts/config" --file "$b/.config" \
		-d PROVE_LOCKING -d LOCKDEP -d PROVE_RAW_LOCK_NESTING \
		-d DEBUG_RT_MUTEXES -d DEBUG_ATOMIC_SLEEP -d DEBUG_PREEMPT \
		-d SLUB_DEBUG_ON
fi
if [[ -n $extra ]]; then
	grep -v '^#' "$extra" | xargs "$KSRC/scripts/config" --file "$b/.config"
fi
make -C "$KSRC" O="$b" ARCH=x86_64 olddefconfig >/dev/null
if [[ -n $extra ]]; then
	for o in $(grep -v '^#' "$extra" | grep -o -- '-e [A-Z0-9_]*' | cut -c4-); do
		grep -q "^CONFIG_$o=y$" "$b/.config" || { echo "CONFIG_$o missing"; exit 1; }
	done
fi
for o in PREEMPT_RT DEBUG_INFO_BTF BPF_SYSCALL BPF_JIT SMP MEMCG CFS_BANDWIDTH VIRTIO_BLK EXT4_FS; do
	grep -q "^CONFIG_$o=y$" "$b/.config" || { echo "CONFIG_$o missing"; exit 1; }
done
if [[ $variant == lockdep ]]; then
	grep -q '^CONFIG_PROVE_LOCKING=y$' "$b/.config"
	grep -q '^CONFIG_DEBUG_RT_MUTEXES=y$' "$b/.config"
else
	! grep -q '^CONFIG_PROVE_LOCKING=y$' "$b/.config"
fi
make -C "$KSRC" O="$b" ARCH=x86_64 -j"$(nproc)" bzImage 2>&1 | grep -E "error|warning:" || true
cp "$b/arch/x86/boot/bzImage" "$OUT/bzImage-$variant"
cp "$b/vmlinux" "$OUT/vmlinux-$variant"
cp "$b/.config" "$OUT/config-$variant"
cp "$b/System.map" "$OUT/System.map-$variant"
cp "$b/include/config/kernel.release" "$OUT/release-$variant.txt"
(cd "$OUT" && sha256sum "bzImage-$variant" "vmlinux-$variant" "config-$variant" > "sha256-$variant.txt")
echo "=== BUILT $name-$variant $(cat "$OUT/release-$variant.txt") ==="
