#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# usage: vm.sh setup | build | run <runs-a> <runs-b>
# Kernels: tip sched/urgent (6b4390894767) with each variant of apply.py.
set -euo pipefail
W=$HOME/w; PD=$W/pd
VARIANTS="base peter after afterskip"
case "$1" in
setup)
	export DEBIAN_FRONTEND=noninteractive
	sudo apt-get update -qq
	sudo apt-get install -y -qq --no-install-recommends build-essential git ca-certificates \
		bc flex bison libssl-dev libelf-dev dwarves pkg-config zlib1g-dev libzstd-dev \
		qemu-system-x86 busybox-static cpio python3 >/dev/null
	sudo chmod 666 /dev/kvm
	cd "$W"
	[ -d tip/.git ] || git clone -q --depth=6 --branch sched/urgent \
		https://git.kernel.org/pub/scm/linux/kernel/git/tip/tip.git tip
	cd tip
	git log --oneline -5
	test "$(git rev-parse HEAD:kernel/sched/core.c)" = 514c4b5290244578b66c0b3e57656a3b26584bfd
	echo "=== SETUP_DONE ==="
	;;
build)
	cd "$W/tip"
	for v in $VARIANTS; do
		git checkout -q -- kernel/ && git clean -fdq kernel/
		python3 "$PD/apply.py" . "$v"
		B=$W/b-$v
		if [ "$v" = base ] && [ ! -f "$B/.config" ]; then
			rm -rf "$B"
			make -s O="$B" x86_64_defconfig
			make -s O="$B" kvm_guest.config
			./scripts/config --file "$B/.config" -e PARAVIRT -e KVM_GUEST -e VIRT_DRIVERS \
				-m STEAL_GOVERNOR -e PREEMPT_LAZY -d PREEMPT_NONE -d PREEMPT_VOLUNTARY \
				-d PREEMPT -e HZ_1000 -d HZ_250 -e DEBUG_FS -e HOTPLUG_CPU -d SCHED_CACHE \
				-e IKCONFIG -e IKCONFIG_PROC -d DEBUG_INFO -e DEBUG_INFO_NONE \
				-e PROVE_LOCKING -e BUG_ON_DATA_CORRUPTION
			make -s O="$B" olddefconfig
			grep -q "^CONFIG_PREFERRED_CPU=y" "$B/.config"
			grep -q "^CONFIG_PROVE_LOCKING=y" "$B/.config"
		elif [ "$v" != base ]; then
			rm -rf "$B"; cp -a "$W/b-base" "$B"
		fi
		make -s -j"$(nproc)" O="$B" bzImage 2>&1 | grep -E "error|warning" || true
		mkdir -p "$W/art/$v"
		cp "$B/arch/x86/boot/bzImage" "$W/art/$v/"
		git diff > "$W/art/$v/tree.diff"; git status --short >> "$W/art/$v/tree.diff"
		cp "$B/.config" "$W/art/$v/config"
		echo "=== BUILD_DONE $v ==="
	done
	git checkout -q -- kernel/ && git clean -fdq kernel/
	;;
run)
	RA=$2; RB=$3
	for t in a b; do
		I=$W/initramfs-$t; rm -rf "$I"
		mkdir -p "$I/bin" "$I/proc" "$I/sys" "$I/dev" "$I/tmp"
		cp /bin/busybox "$I/bin/busybox"
		cp "$PD/init-common" "$I/init-common"
		{ head -1 "$PD/init-common"; cat "$PD/init-$t"; } > "$I/init"
		chmod +x "$I/init"
		(cd "$I" && find . | cpio -o -H newc 2>/dev/null | gzip > "$W/initramfs-$t.cpio.gz")
	done
	one() {	# variant test idx
		local log=$W/res/$1/$2-$3.log
		mkdir -p "$W/res/$1"
		timeout 150 qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 1G \
			-kernel "$W/art/$1/bzImage" -initrd "$W/initramfs-$2.cpio.gz" \
			-append "console=ttyS0 nohz=off panic=-1 loglevel=7 rcupdate.rcu_cpu_stall_timeout=60" \
			-nographic -no-reboot -nic none > "$log" 2>&1
		echo "$1 $2-$3 exit=$? warnings=$(grep -c 'WARNING:' "$log") done=$(grep -c GUEST_DONE "$log")"
	}
	for v in $VARIANTS; do
		( for i in $(seq 1 "$RA"); do one "$v" a "$i"; done
		  for i in $(seq 1 "$RB"); do one "$v" b "$i"; done ) &
	done
	wait
	;;
esac
