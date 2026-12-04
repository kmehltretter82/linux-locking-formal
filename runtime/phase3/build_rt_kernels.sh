#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Build-only Phase 3 helper. It does not boot a kernel or run a reproducer.
set -euo pipefail

readonly KERNEL_REPO=/home/kmehltretter/linux
readonly ARTIFACT_ROOT=/home/kmehltretter/phase3
readonly V74_REV=fe6ff8d5d675c01793b9f051d16055dd4aa75244
readonly SLAB_REV=94fa741f6811adb21ed611c31ba5d1fe24435eca
readonly JOBS=16

mode=${1:-all}
case "$mode" in
	configure|build|all) ;;
	*) echo "usage: $0 [configure|build|all]" >&2; exit 2 ;;
esac

mkdir -p "$ARTIFACT_ROOT/logs"

prepare_source()
{
	local name=$1 rev=$2 src="$ARTIFACT_ROOT/src-$1"

	if [[ ! -e "$src/.git" ]]; then
		git -C "$KERNEL_REPO" worktree add --detach "$src" "$rev"
	fi
	[[ $(git -C "$src" rev-parse HEAD) == "$rev" ]]
}

configure_one()
{
	local name=$1 rev=$2
	local src="$ARTIFACT_ROOT/src-$name" out="$ARTIFACT_ROOT/out-$name"
	local log="$ARTIFACT_ROOT/logs/$name-config.log"

	mkdir -p "$out"
	{
		echo "revision=$rev"
		git -C "$src" show -s --format='commit=%H%nparents=%P%nauthor_date=%aI%nsubject=%s' HEAD
		make -C "$src" O="$out" x86_64_defconfig
		"$src/scripts/config" --file "$out/.config" \
			-e EXPERT \
			-e PREEMPT_RT \
			-e DEBUG_KERNEL \
			-e DEBUG_PREEMPT \
			-e DEBUG_ATOMIC_SLEEP \
			-e PROVE_LOCKING \
			-e PROVE_RAW_LOCK_NESTING \
			-e LOCK_STAT \
			-e DETECT_HUNG_TASK \
			-e WQ_WATCHDOG \
			-e BPF_SYSCALL \
			-e BPF_JIT \
			-e BPF_EVENTS \
			-e CGROUPS \
			-e MEMCG \
			-e CGROUP_BPF \
			-e FUNCTION_TRACER \
			-e FTRACE_SYSCALLS \
			-e KPROBE_EVENTS \
			-e UPROBE_EVENTS \
			-e DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT \
			-e DEBUG_INFO_BTF \
			-e KUNIT \
			-e SHUFFLE_PAGE_ALLOCATOR \
			-e PAGE_REPORTING \
			-e VIRTIO \
			-e VIRTIO_PCI \
			-e VIRTIO_BLK \
			-e VIRTIO_NET \
			-e VIRTIO_BALLOON \
			-e SERIAL_8250 \
			-e SERIAL_8250_CONSOLE \
			-e DEVTMPFS \
			-e DEVTMPFS_MOUNT \
			-e EXT4_FS \
			-e TMPFS \
			--set-str LOCALVERSION "-p3-$name" \
			--set-str SYSTEM_TRUSTED_KEYS "" \
			--set-str SYSTEM_REVOCATION_KEYS ""
		make -C "$src" O="$out" olddefconfig
		grep -E '^(CONFIG_PREEMPT_RT|CONFIG_PROVE_LOCKING|CONFIG_PROVE_RAW_LOCK_NESTING|CONFIG_DEBUG_ATOMIC_SLEEP|CONFIG_BPF_SYSCALL|CONFIG_BPF_EVENTS|CONFIG_MEMCG|CONFIG_CGROUP_BPF|CONFIG_FUNCTION_TRACER|CONFIG_KPROBE_EVENTS|CONFIG_DEBUG_INFO_BTF|CONFIG_KUNIT|CONFIG_SHUFFLE_PAGE_ALLOCATOR|CONFIG_PAGE_REPORTING)=y$' "$out/.config"
		sha256sum "$out/.config"
	} 2>&1 | tee "$log"
}

build_one()
{
	local name=$1 rev=$2
	local src="$ARTIFACT_ROOT/src-$name" out="$ARTIFACT_ROOT/out-$name"
	local log="$ARTIFACT_ROOT/logs/$name-build.log"

	[[ $(git -C "$src" rev-parse HEAD) == "$rev" ]]
	[[ -f "$out/.config" ]]
	{
		echo "revision=$rev"
		make -C "$src" O="$out" -j"$JOBS" bzImage
		sha256sum "$out/.config" "$out/arch/x86/boot/bzImage" "$out/vmlinux"
		file "$out/arch/x86/boot/bzImage" "$out/vmlinux"
	} 2>&1 | tee "$log"
}

prepare_source v74rc5 "$V74_REV"
prepare_source slab94fa "$SLAB_REV"

if [[ "$mode" == configure || "$mode" == all ]]; then
	configure_one v74rc5 "$V74_REV"
	configure_one slab94fa "$SLAB_REV"
fi

if [[ "$mode" == build || "$mode" == all ]]; then
	build_one v74rc5 "$V74_REV"
	build_one slab94fa "$SLAB_REV"
fi
