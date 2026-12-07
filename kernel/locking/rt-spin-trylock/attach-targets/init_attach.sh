#!/bin/busybox sh
# P3.8 guest /init: print the kernel's attach-point lists over the serial
# console between the markers extract_serial_files.py reads, then power off.
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null
mount -t tracefs tracefs /sys/kernel/tracing 2>/dev/null
mkdir -p /tmp && mount -t tmpfs tmpfs /tmp
echo "=== GUEST_BOOT_ALIVE ==="
echo "UNAME: $(uname -a)"
dmesg -n 1
cat /sys/kernel/tracing/available_filter_functions > /tmp/available_filter_functions.txt
cat /sys/kernel/debug/kprobes/blacklist > /tmp/kprobes-blacklist.txt 2>/dev/null
cat /sys/kernel/tracing/available_events > /tmp/available_events.txt
for f in available_filter_functions.txt kprobes-blacklist.txt available_events.txt; do
	echo "=== P322_FILE_BEGIN name=$f bytes=$(wc -c < /tmp/$f) sha256=$(sha256sum /tmp/$f | cut -d' ' -f1) ==="
	cat /tmp/$f
	echo "=== P322_FILE_END name=$f ==="
done
dmesg -n 7
echo "=== GUEST_DONE ==="
# poweroff -f does not wait for the serial port to drain its buffer.
sleep 20
poweroff -f
