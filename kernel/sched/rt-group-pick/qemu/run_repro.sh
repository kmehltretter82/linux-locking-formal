#!/bin/bash
# Boot one arm64 kernel in QEMU (HVF or KVM when available, else TCG)
# with the reproducer as /init and record the serial console.
#
#   run_repro.sh <Image> <initramfs.cpio.gz> <log> [reproducer args...]
#
# The guest powers off when the reproducer survives.  A BUG panics the
# kernel (CONFIG_PANIC_ON_OOPS=y, panic=-1) and -no-reboot ends QEMU.
# Prints one line: <log> PASS|BUG|WARN|HANG|OTHER <seconds>
set -u
image=$1 initrd=$2 log=$3
shift 3
accel=tcg,thread=multi cpu=max,pauth-impdef=on
if [ "$(uname -m)" = arm64 ] && qemu-system-aarch64 -accel help | grep -qx hvf; then
	accel=hvf cpu=host
elif [ "$(uname -m)" = aarch64 ] && [ -w /dev/kvm ]; then
	accel=kvm cpu=host
fi
start=$(date +%s)
timeout 300 qemu-system-aarch64 -M virt -accel "$accel" -cpu "$cpu" -smp 4 -m 512 \
	-nographic -no-reboot -kernel "$image" -initrd "$initrd" \
	-append "console=ttyAMA0 panic=-1 -- $*" > "$log" 2>&1
rc=$?
secs=$(( $(date +%s) - start ))
if grep -q 'kernel BUG at' "$log"; then
	verdict=BUG
elif grep -q '^WARNING:' "$log"; then
	verdict=WARN
elif grep -q '^RESULT: no crash' "$log" && ! grep -q 'WARNING:\|Oops\|BUG:' "$log"; then
	verdict=PASS
elif [ $rc -eq 124 ]; then
	verdict=HANG
else
	verdict=OTHER
fi
echo "$log $verdict ${secs}s"
