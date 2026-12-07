#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.6 on a GCP VM (Ubuntu 24.04, booted from its own disk): the measurement
# patch, the patched P3.2.2 QEMU kernels for the functional check, four host
# kernels for the timing, perf, hackbench and the boot chain.
# Run after qemu/vm_setup.sh, with qemu/ copied to ~/p3/harness and this
# directory to ~/p3/harness/mark-cost.
# usage: vm_p3_6_prepare.sh patch|qemu|host|tools|chain
set -uo pipefail
export KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm
W=$HOME/p3
H=$W/harness
M=$H/mark-cost
R=$W/results/p3.6
V74_REV=fe6ff8d5d675c01793b9f051d16055dd4aa75244
BASE=$W/src-v74rc5
MARK=$W/src-v74rc5mark
mkdir -p "$R"
die() { echo "FAILED: $*"; exit 1; }

case $1 in
patch)
	# The patch on the full tree: the script checks its site counts there.
	[[ -d $MARK ]] || git -C "$W/linux" worktree add -q --detach "$MARK" "$V74_REV"
	git -C "$MARK" checkout -q -- . && git -C "$MARK" clean -qfd
	python3 "$M/make_mark_patch.py" "$MARK" > "$R/make-mark-patch.log" 2>&1 || {
		cat "$R/make-mark-patch.log"; die patch; }
	git -C "$MARK" add -N include/linux/nolock_mark.h
	git -C "$MARK" diff --full-index > "$R/nolock-mark.patch"
	cat "$R/make-mark-patch.log"
	if cmp -s "$R/nolock-mark.patch" "$M/nolock-mark-v7.4-rc5.patch"; then
		echo "PATCH_SAME_AS_COMMITTED"
	else
		echo "PATCH_DIFFERS_FROM_COMMITTED"
	fi
	sha256sum "$R/nolock-mark.patch"
	;;
qemu)
	# The P3.2.2 lockdep and production configurations with the patch.
	for v in lockdep prod; do
		/usr/bin/time -v bash "$H/vm_build.sh" v74rc5mark "$v" > "$R/build-qemu-$v.log" 2>&1
		grep BUILT "$R/build-qemu-$v.log" || { grep -E "error|Error" "$R/build-qemu-$v.log" | head -30; die "qemu $v"; }
		diff <(grep -v "^CONFIG_CC_VERSION_TEXT\|^CONFIG_GCC_VERSION\|^# Linux" "$H/results-20261205/p3.5/kernels/config-v74rc5-$v") \
		     <(grep -v "^CONFIG_CC_VERSION_TEXT\|^CONFIG_GCC_VERSION\|^# Linux" "$W/art/v74rc5mark/config-$v") \
			> "$R/config-qemu-$v.diff" && echo "config-qemu-$v same as P3.5" || echo "config-qemu-$v DIFFERS"
	done
	;;
host)
	# One configuration from the running Ubuntu kernel's, reduced to its
	# loaded modules, without debug info and Canonical's keys: !RT as Ubuntu
	# has it, RT with only the preemption model changed.  base and mark use
	# the same .config; only CONFIG_LOCALVERSION differs.
	lsmod > "$R/lsmod.txt"
	cp "/boot/config-$(uname -r)" "$R/config-ubuntu-$(uname -r)"
	c=$W/build/host-config
	rm -rf "$c"; mkdir -p "$c"
	cp "/boot/config-$(uname -r)" "$c/.config"
	"$BASE/scripts/config" --file "$c/.config" --set-str SYSTEM_TRUSTED_KEYS "" \
		--set-str SYSTEM_REVOCATION_KEYS "" --set-str LOCALVERSION "" --disable LOCALVERSION_AUTO
	make -C "$BASE" O="$c" olddefconfig > /dev/null
	yes '' | make -C "$BASE" O="$c" LSMOD="$R/lsmod.txt" localmodconfig > "$R/localmodconfig.log" 2>&1
	"$BASE/scripts/config" --file "$c/.config" --disable DEBUG_INFO_BTF --disable DEBUG_INFO_DWARF5 \
		--disable DEBUG_INFO_DWARF4 --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT --enable DEBUG_INFO_NONE
	make -C "$BASE" O="$c" olddefconfig > /dev/null
	cp "$c/.config" "$R/config-host-nrt"
	cp "$c/.config" "$c/rt.config"
	"$BASE/scripts/config" --file "$c/rt.config" --enable EXPERT --disable PREEMPT_NONE \
		--disable PREEMPT_VOLUNTARY --disable PREEMPT --disable PREEMPT_LAZY --enable PREEMPT_RT
	cp "$c/rt.config" "$c/.config"
	make -C "$BASE" O="$c" olddefconfig > /dev/null
	cp "$c/.config" "$R/config-host-rt"
	grep -q '^CONFIG_PREEMPT_RT=y' "$R/config-host-rt" || die "RT config without PREEMPT_RT"
	! grep -q '^CONFIG_PREEMPT_RT=y' "$R/config-host-nrt" || die "!RT config with PREEMPT_RT"
	# The N2 VM: virtio-net, virtio-scsi.
	for o in VIRTIO_PCI VIRTIO_NET SCSI_VIRTIO EXT4_FS; do
		grep -Eq "^CONFIG_$o=(y|m)" "$R/config-host-nrt" || die "CONFIG_$o missing"
	done
	diff "$R/config-host-nrt" "$R/config-host-rt" > "$R/config-host-nrt-rt.diff"
	for k in nrt-base nrt-mark rt-base rt-mark; do
		src=$BASE; [[ $k == *-mark ]] && src=$MARK
		b=$W/build/host-$k
		rm -rf "$b"; mkdir -p "$b"
		cp "$R/config-host-${k%-*}" "$b/.config"
		"$BASE/scripts/config" --file "$b/.config" --set-str LOCALVERSION "-p36-$k"
		make -C "$src" O="$b" LOCALVERSION= olddefconfig > /dev/null
		echo "=== START host-$k $(date -u +%FT%TZ) ==="
		/usr/bin/time -v make -C "$src" O="$b" LOCALVERSION= -j"$(nproc)" bzImage modules \
			> "$R/build-host-$k.log" 2>&1 || { grep -E "error" "$R/build-host-$k.log" | head -30; die "host $k"; }
		sudo make -C "$src" O="$b" LOCALVERSION= INSTALL_MOD_STRIP=1 modules_install install \
			> "$R/install-host-$k.log" 2>&1 || { tail -20 "$R/install-host-$k.log"; die "install $k"; }
		cp "$b/.config" "$R/config-host-$k"
		cp "$b/include/config/kernel.release" "$R/release-$k.txt"
		sha256sum "$b/arch/x86/boot/bzImage" "$b/vmlinux" > "$R/sha256-host-$k.txt"
		echo "=== BUILT host-$k $(cat "$R/release-$k.txt") $(date -u +%FT%TZ) ==="
	done
	;;
tools)
	sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends rt-tests > /dev/null
	bash "$H/perf_tools/build_perf.sh" "$W/art/perf-tools" > "$R/perf-build-driver.log" 2>&1 || {
		tail -30 "$R/perf-build-driver.log"; die perf; }
	tail -1 "$R/perf-build-driver.log"
	{
		echo "== $(date -u +%FT%TZ)"
		uname -r
		grep PRETTY_NAME /etc/os-release | cut -d'"' -f2
		gcc --version | head -1
		qemu-system-x86_64 --version | head -1
		"$W/art/perf-tools/perf" version
		dpkg-query -W -f='${Package} ${Version}\n' rt-tests grub-efi-amd64-signed grub-pc 2>/dev/null
		lscpu
	} > "$R/vm-env.txt" 2>&1
	;;
chain)
	# GRUB: the Ubuntu kernel stays the saved default, so a kernel that does
	# not come up falls back to it on the next reset; each test kernel is
	# booted once with grub-reboot.  No initrd-less first boot.
	sudo rm -f /etc/default/grub.d/40-force-partuuid.cfg
	printf 'GRUB_DEFAULT=saved\nGRUB_RECORDFAIL_TIMEOUT=0\nGRUB_DISABLE_SUBMENU=y\n' |
		sudo tee /etc/default/grub.d/99-p36.cfg > /dev/null
	sudo update-grub > "$R/update-grub.log" 2>&1
	# grub.cfg is readable by root only.
	id=$(sudo grep -o "gnulinux-$(uname -r)-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1)
	[[ -n $id ]] || die "no grub entry for $(uname -r)"
	for k in nrt-base nrt-mark rt-base rt-mark; do
		sudo grep -q "gnulinux-$(cat "$R/release-$k.txt")-advanced-" /boot/grub/grub.cfg ||
			die "no grub entry for $k"
	done
	sudo grub-set-default "$id"
	sudo grep -o "menuentry '[^']*'" /boot/grub/grub.cfg > "$R/grub-entries.txt"
	sudo grub-editenv list > "$R/grubenv.txt"
	# Services that wake up on their own: off for the measurements.
	for u in unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer man-db.timer \
		 fwupd-refresh.timer motd-news.timer snapd.service snapd.socket \
		 google-osconfig-agent.service update-notifier-download.timer; do
		sudo systemctl disable --now "$u" > /dev/null 2>&1 && echo "disabled $u"
	done > "$R/services-disabled.txt"
	# The boot order, fixed before the first boot: three rounds, each kernel
	# once per round, in a different position each round.
	printf '%s\n' "1 nrt-base" "1 nrt-mark" "1 rt-base" "1 rt-mark" \
		      "2 rt-mark" "2 rt-base" "2 nrt-mark" "2 nrt-base" \
		      "3 nrt-mark" "3 nrt-base" "3 rt-mark" "3 rt-base" > "$R/queue.txt"
	cp "$R/queue.txt" "$R/queue-planned.txt"
	sudo tee /etc/systemd/system/p36-step.service > /dev/null <<UNIT
[Unit]
Description=P3.6 boot chain step
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/bash $M/p36_step.sh boot $W
TimeoutStartSec=infinity

[Install]
WantedBy=multi-user.target
UNIT
	sudo systemctl daemon-reload
	sudo systemctl enable p36-step.service
	echo "=== CHAIN_READY $(wc -l < "$R/queue.txt") boots ==="
	;;
*)
	die "unknown step $1" ;;
esac
echo "=== P3_6_PREPARED $1 ==="
