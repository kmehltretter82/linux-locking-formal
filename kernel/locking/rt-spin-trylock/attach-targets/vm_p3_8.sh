#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.8 on the VM: the P3.2.2 production configuration built with Clang and
# kCFI, with the mark of every lock class in the P3.2.2 set
# (make_mark_patch.py --all-classes).  kCFI gives every indirect call site
# and every address-taken function a hash of the function type; the mark
# shows in the code where a lock of the set is held.  Then the kernel's
# attach-point lists from a boot in QEMU.  Run after qemu/vm_setup.sh with
# qemu/ in ~/p3/harness, mark-cost/ and attach-targets/ next to it.
# usage: vm_p3_8.sh build|lists
set -uo pipefail
export KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm
W=$HOME/p3
H=$W/harness
R=$W/results/p3.8
V74_REV=fe6ff8d5d675c01793b9f051d16055dd4aa75244
S=$W/src-v74rc5p38
B=$W/build/p38
mkdir -p "$R"
case $1 in
build)
	[[ -d $S ]] || git -C "$W/linux" worktree add -q --detach "$S" "$V74_REV"
	git -C "$S" checkout -q -- . && git -C "$S" clean -qfd
	python3 "$H/mark-cost/make_mark_patch.py" "$S" --all-classes > "$R/make-mark-patch.log" 2>&1 || {
		cat "$R/make-mark-patch.log"; exit 1; }
	git -C "$S" add -N include/linux/nolock_mark.h
	git -C "$S" diff --full-index > "$R/nolock-mark-all-classes.patch"
	cmp -s "$R/nolock-mark-all-classes.patch" "$H/attach-targets/nolock-mark-all-classes-v7.4-rc5.patch" &&
		echo PATCH_SAME_AS_COMMITTED || echo PATCH_DIFFERS_FROM_COMMITTED
	rm -rf "$B"; mkdir -p "$B"
	cp "$H/results-20261205/p3.5/kernels/config-v74rc5-prod" "$B/.config"
	"$S/scripts/config" --file "$B/.config" --set-str LOCALVERSION "-p38" --enable CFI --enable CFI_CLANG
	make -C "$S" O="$B" LLVM=1 LOCALVERSION= olddefconfig > /dev/null
	grep -E "^CONFIG_CFI(_CLANG)?=y" "$B/.config" || { echo "no kCFI in .config"; exit 1; }
	grep -q "^CONFIG_PREEMPT_RT=y" "$B/.config" || { echo "no PREEMPT_RT"; exit 1; }
	nice -n 19 make -C "$S" O="$B" LLVM=1 LOCALVERSION= -j"$(nproc)" bzImage > "$R/build.log" 2>&1 || {
		grep -E "error" "$R/build.log" | head; exit 1; }
	cp "$B/.config" "$R/config-p38"
	cp "$B/System.map" "$R/System.map-p38"
	cp "$B/include/config/kernel.release" "$R/release-p38.txt"
	clang --version | head -1 > "$R/clang-version.txt"
	sha256sum "$B/vmlinux" "$B/arch/x86/boot/bzImage" > "$R/sha256-p38.txt"
	xz -T0 -6 -c "$B/vmlinux" > "$R/vmlinux-p38.xz"
	cp "$B/arch/x86/boot/bzImage" "$R/bzImage-p38"
	echo "=== BUILT p38 $(cat "$R/release-p38.txt") ==="
	;;
lists)
	I=$W/art/attach-initramfs
	rm -rf "$I"; mkdir -p "$I/root/bin" "$I/root/proc" "$I/root/sys" "$I/root/dev"
	cp /bin/busybox "$I/root/bin/busybox"
	cp "$H/attach-targets/init_attach.sh" "$I/root/init"
	chmod +x "$I/root/init"
	(cd "$I/root" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$I/initramfs.cpio.gz")
	timeout 600 qemu-system-x86_64 -enable-kvm -cpu host -smp 2 -m 2G -nographic -no-reboot \
		-kernel "$R/bzImage-p38" -initrd "$I/initramfs.cpio.gz" \
		-append "console=ttyS0 panic=-1" -serial "file:$R/attach-boot.log" -display none \
		-monitor none > /dev/null 2>&1
	python3 "$H/extract_serial_files.py" "$R/attach-boot.log" "$R/lists"
	wc -l "$R/lists"/*
	;;
*)
	echo "unknown step $1"; exit 2 ;;
esac
echo "=== P3_8_DONE $1 ==="
