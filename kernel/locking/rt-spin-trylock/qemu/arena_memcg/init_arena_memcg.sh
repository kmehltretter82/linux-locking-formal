#!/bin/busybox sh
# P3.3 guest init: run the in-tree arena_memcg test from an ext4 disk, so the
# test's O_TMPFILE page cache is reclaimable (it skips itself on tmpfs).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || mdev -s
mkdir -p /sys/kernel/debug /sys/kernel/tracing /sys/fs/bpf /tmp /data /mnt  # cgroup_helpers mounts cgroup2 on /mnt
mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
mount -t tracefs tracefs /sys/kernel/tracing 2>/dev/null || true
mount -t bpf bpf /sys/fs/bpf 2>/dev/null || true
mount -t tmpfs tmpfs /tmp
echo "=== GUEST_BOOT_ALIVE ==="
echo "UNAME: $(uname -a)"
echo "PREEMPT_RT: $(cat /sys/kernel/realtime 2>/dev/null || echo missing)"
mount -t ext4 /dev/vda /data || { echo "=== DISK_MOUNT_FAILED ==="; poweroff -f; }
mkdir -p /lib64 /lib/x86_64-linux-gnu
cp /data/sys/lib64/* /lib64/
cp /data/sys/lib/* /lib/x86_64-linux-gnu/
cd /data/bpf
echo "=== RUNNING_ARENA_MEMCG ==="
./test_progs -v -t arena_memcg
echo "=== TEST_PROGS_EXIT rc=$? ==="
echo "=== DMESG_ALERTS_BEGIN ==="
dmesg | grep -E "(BUG:|WARNING:|circular locking|inconsistent lock state|Invalid wait context|Call trace:|lockdep|oom)" || true
echo "=== DMESG_ALERTS_END ==="
echo "=== GUEST_DONE ==="
sync
poweroff -f || reboot -f
