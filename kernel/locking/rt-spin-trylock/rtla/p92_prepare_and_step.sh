#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P9.2 Bare-VM rtla timerlat & osnoise profiling driver for v7.4-rc5 PREEMPT_RT
# (base vs P3.6 marked kernel, 2 boots each -> base-1 vs base-2 noise baseline +
# marked comparison, matching P3.6 bare-VM GRUB chain methodology).
#
# usage: p92_prepare_and_step.sh prepare|start|boot
set -uo pipefail
export KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm

W=${2:-/home/kmehltretter/p92}
R=$W/results
Q=$R/queue.txt
LOG=$R/steps.log
BASE=/home/kmehltretter/src-v74rc5
MARK=$W/src-mark
RTLA=$W/rtla-bin/rtla
SELF=$(readlink -f "$0")

mkdir -p "$R"
log() { echo "$(date -u +%FT%TZ) $*" >> "$LOG"; }
die() { echo "FAILED: $*" | tee -a "$LOG"; exit 1; }

next_boot() {
	read -r round kname < "$Q"
	rel=$(cat "$R/release-$kname.txt")
	id=$(grep -o "gnulinux-$rel-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1)
	[[ -n $id ]] || { log "NO_GRUB_ENTRY $kname $rel"; exit 1; }
	grub-reboot "$id"
	log "REBOOT_TO $round $kname $id"
	sync
	systemctl reboot
}

case "${1:-}" in
prepare)
	# 1. Build rtla from v7.4-rc5 tools/tracing/rtla
	mkdir -p "$W/rtla-bin"
	make -C "$BASE/tools/tracing/rtla" clean >/dev/null 2>&1 || true
	make -C "$BASE/tools/tracing/rtla" -j"$(nproc)" > "$R/build-rtla.log" 2>&1 || { tail -30 "$R/build-rtla.log"; die "build rtla"; }
	cp "$BASE/tools/tracing/rtla/rtla" "$RTLA"
	"$RTLA" --version > "$R/rtla-version.txt" 2>&1 || true
	cat "$R/rtla-version.txt"

	# 2. Ensure BASE is pristine v7.4-rc5 and make a non-hardlinked copy for MARK
	git -C "$BASE" checkout -- . && git -C "$BASE" clean -fd
	git -C "$BASE" diff --quiet || die "BASE tree is dirty"
	rm -rf "$MARK"
	cp -a "$BASE" "$MARK"
	python3 /home/kmehltretter/p10/harness/make_mark_patch.py "$MARK" > "$R/make-mark-patch.log" 2>&1 || { cat "$R/make-mark-patch.log"; die "make_mark_patch"; }
	git -C "$BASE" diff --quiet || die "BASE tree became dirty after make_mark_patch"

	# 3. Derive minimal localmodconfig host PREEMPT_RT + TIMERLAT + OSNOISE config
	lsmod > "$R/lsmod.txt"
	cp "/boot/config-$(uname -r)" "$R/config-ubuntu-$(uname -r)"
	c=$W/build/host-cfg
	rm -rf "$c"; mkdir -p "$c"
	cp "/boot/config-$(uname -r)" "$c/.config"
	"$BASE/scripts/config" --file "$c/.config" \
		--set-str SYSTEM_TRUSTED_KEYS "" \
		--set-str SYSTEM_REVOCATION_KEYS "" \
		--disable SYSTEM_REVOCATION_LIST \
		--set-str LOCALVERSION "" --disable LOCALVERSION_AUTO
	make -C "$BASE" O="$c" olddefconfig >/dev/null
	yes '' | make -C "$BASE" O="$c" LSMOD="$R/lsmod.txt" localmodconfig > "$R/localmodconfig.log" 2>&1
	"$BASE/scripts/config" --file "$c/.config" \
		--disable DEBUG_INFO_BTF --disable DEBUG_INFO_DWARF5 \
		--disable DEBUG_INFO_DWARF4 --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT \
		--enable DEBUG_INFO_NONE \
		--enable EXPERT --disable PREEMPT_NONE --disable PREEMPT_VOLUNTARY \
		--disable PREEMPT --disable PREEMPT_LAZY --disable PREEMPT_DYNAMIC --enable PREEMPT_RT \
		--enable FTRACE --enable TRACING --enable TRACER_MAX_TRACE \
		--enable OSNOISE_TRACER --enable TIMERLAT_TRACER --enable HIST_TRIGGERS
	make -C "$BASE" O="$c" olddefconfig >/dev/null
	cp "$c/.config" "$R/config-host-rt"
	for o in PREEMPT_RT OSNOISE_TRACER TIMERLAT_TRACER EXT4_FS; do
		grep -Eq "^CONFIG_$o=(y|m)" "$R/config-host-rt" || die "CONFIG_$o missing"
	done

	# 4. Build & install rt-base and rt-mark host kernels
	for k in rt-base rt-mark; do
		src=$BASE; [[ $k == rt-mark ]] && src=$MARK
		b=$W/build/host-$k
		rm -rf "$b"; mkdir -p "$b"
		cp "$R/config-host-rt" "$b/.config"
		"$BASE/scripts/config" --file "$b/.config" --set-str LOCALVERSION "-p92-$k"
		make -C "$src" O="$b" LOCALVERSION= olddefconfig >/dev/null
		echo "=== Building host-$k $(date -u +%FT%TZ) ==="
		make -C "$src" O="$b" LOCALVERSION= -j"$(nproc)" bzImage modules > "$R/build-host-$k.log" 2>&1 || { tail -30 "$R/build-host-$k.log"; die "build $k"; }
		sudo make -C "$src" O="$b" LOCALVERSION= INSTALL_MOD_STRIP=1 modules_install install > "$R/install-host-$k.log" 2>&1 || { tail -20 "$R/install-host-$k.log"; die "install $k"; }
		cp "$b/.config" "$R/config-host-$k"
		cp "$b/include/config/kernel.release" "$R/release-$k.txt"
		sha256sum "$b/arch/x86/boot/bzImage" "$b/vmlinux" > "$R/sha256-host-$k.txt"
		echo "=== Installed host-$k $(cat "$R/release-$k.txt") ==="
	done

	# 5. Record host environment & configure GRUB safe fallback + 4-boot queue
	{
		echo "date=$(date -u +%FT%TZ)"
		echo "ubuntu_uname=$(uname -a)"
		grep PRETTY_NAME /etc/os-release
		echo "gcc=$(gcc --version | head -1)"
		"$RTLA" --version 2>&1 || true
		lscpu
	} > "$R/vm-env.txt"

	sudo rm -f /etc/default/grub.d/40-force-partuuid.cfg
	printf 'GRUB_DEFAULT=saved\nGRUB_RECORDFAIL_TIMEOUT=0\nGRUB_DISABLE_SUBMENU=y\n' | \
		sudo tee /etc/default/grub.d/99-p92.cfg >/dev/null
	sudo update-grub > "$R/update-grub.log" 2>&1
	ubuntu_id=$(sudo grep -o "gnulinux-$(uname -r)-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1)
	[[ -n $ubuntu_id ]] || die "no grub entry for Ubuntu kernel"
	sudo grub-set-default "$ubuntu_id"

	# 4 bare-VM boots: interleaved base/mark to measure base-to-base noise & mark delta
	printf '%s\n' "1 rt-base" "1 rt-mark" "2 rt-base" "2 rt-mark" > "$Q"
	cp "$Q" "$R/queue-planned.txt"

	sudo tee /etc/systemd/system/p92-step.service >/dev/null <<UNIT
[Unit]
Description=P9.2 Bare-VM rtla profiling step
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/bash $SELF boot $W
TimeoutStartSec=infinity

[Install]
WantedBy=multi-user.target
UNIT
	sudo systemctl daemon-reload
	sudo systemctl enable p92-step.service
	echo "=== P92_CHAIN_READY $(wc -l < "$Q") boots ==="
	;;

start)
	next_boot
	;;

boot)
	[[ -s $Q ]] || { log "IDLE $(uname -r)"; exit 0; }
	read -r round kname < "$Q"
	rel=$(cat "$R/release-$kname.txt")
	if [[ $(uname -r) != "$rel" ]]; then
		log "BOOT_MISMATCH want $kname $rel got $(uname -r); chain stopped"
		exit 0
	fi
	log "BOOTED $round $kname $(uname -r)"
	sleep 20
	out="$R/runs/${round}-${kname}"
	mkdir -p "$out"
	uname -a > "$out/uname.txt"
	cat /proc/cmdline > "$out/cmdline.txt"
	cat /sys/kernel/realtime > "$out/realtime.txt" 2>/dev/null || echo missing > "$out/realtime.txt"

	# Run rtla timerlat hist (30s, kernel-threads, microsecond buckets) + rtla osnoise hist (30s, microsecond buckets)
	"$RTLA" timerlat hist -d 30s -k > "$out/timerlat_hist.txt" 2>&1
	rc_t=$?
	"$RTLA" osnoise hist -d 30s > "$out/osnoise_hist.txt" 2>&1
	rc_o=$?
	log "MEASURED $round $kname timerlat_rc=$rc_t osnoise_rc=$rc_o"

	sed -i 1d "$Q"
	if [[ -s $Q ]]; then
		next_boot
	else
		log "ALL_DONE"
		touch "$R/P92_ALL_DONE"
		# Reboot once more back into default Ubuntu kernel for clean collection
		sync
		systemctl reboot
	fi
	;;
*)
	echo "usage: $0 prepare|start|boot" >&2
	exit 2
	;;
esac
