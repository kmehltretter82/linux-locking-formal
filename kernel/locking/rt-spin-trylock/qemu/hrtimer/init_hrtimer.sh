#!/bin/busybox sh
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
/bin/busybox --install -s /bin

mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || mdev -s
mkdir -p /sys/kernel/debug /sys/kernel/tracing /tmp /sys/fs/cgroup
mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
mount -t tracefs tracefs /sys/kernel/tracing 2>/dev/null || true
mount -t tmpfs tmpfs /tmp
echo 0 > /proc/sys/fs/pipe-user-pages-soft 2>/dev/null || true
if mount -t cgroup2 none /sys/fs/cgroup 2>/dev/null; then
    echo "+memory" > /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || true
    echo "+cpu" > /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || echo "CPU_CONTROLLER_FAILED"
    mkdir -p /sys/fs/cgroup/work
    # CFS bandwidth: 2.5 CPUs per 100 ms period, so period and slack timers run.
    echo "250000 100000" > /sys/fs/cgroup/work/cpu.max 2>/dev/null || echo "CPU_MAX_FAILED"
    echo "CPU_MAX: $(cat /sys/fs/cgroup/work/cpu.max 2>/dev/null || echo missing)"
    echo $$ > /sys/fs/cgroup/work/cgroup.procs 2>/dev/null || true
fi

ifconfig lo 127.0.0.1 up 2>/dev/null || ip link set lo up 2>/dev/null || true

echo "=== GUEST_BOOT_ALIVE ==="
echo "UNAME: $(uname -a)"
echo "CMDLINE: $(cat /proc/cmdline)"
echo "PREEMPT_RT: $(cat /sys/kernel/realtime 2>/dev/null || echo missing)"
echo "LOCKDEP: $( [ -e /proc/lockdep ] && echo present || echo absent )"
echo "BTF_VMLINUX_SIZE: $(wc -c < /sys/kernel/btf/vmlinux 2>/dev/null || echo missing)"
echo "ONLINE_CPUS: $(cat /sys/devices/system/cpu/online 2>/dev/null || echo unknown)"

MODE="hrtimer"
ITERS="10000"
DUR="20"
for tok in $(cat /proc/cmdline); do
    case "$tok" in
        repro_mode=*) MODE="${tok#repro_mode=}" ;;
        repro_iters=*) ITERS="${tok#repro_iters=}" ;;
        repro_dur=*) DUR="${tok#repro_dur=}" ;;
    esac
done

# hrtimer-sleeper: same workload, but allocate only from sleeper timers
# (see on_hrtimer_start_sleeper in hrtimer_start_repro.bpf.c).
PROG=on_hrtimer_start
RMODE=$MODE
case "$MODE" in
    hrtimer-sleeper) PROG=on_hrtimer_start_sleeper; RMODE=hrtimer ;;
esac
echo "=== RUNNING_REPRO mode=$MODE prog=$PROG iters=$ITERS dur=$DUR ==="
/bin/repro_runner_hrtimer --bpf /bin/hrtimer_start_repro.bpf.o --prog "$PROG" \
    --mode "$RMODE" --iterations "$ITERS" --duration "$DUR"
RC=$?
echo "=== REPRO_EXIT rc=$RC ==="

if [ -e /proc/lockdep_stats ]; then
    echo "=== LOCKDEP_STATS_BEGIN ==="
    cat /proc/lockdep_stats
    echo "=== LOCKDEP_STATS_END ==="
fi

# E1 counting kernel only (raw-local-trylock/e1/): the fast-path counts.
if [ -e /proc/e1_nolock ]; then
    echo "=== E1_BEGIN ==="
    cat /proc/e1_nolock
    echo "=== E1_END ==="
fi
echo "=== DMESG_ALERTS_BEGIN ==="
dmesg | grep -E "(BUG:|WARNING:|circular locking|inconsistent lock state|Invalid wait context|Call trace:|lockdep)" || true
echo "=== DMESG_ALERTS_END ==="

echo "=== GUEST_DONE ==="
sync
poweroff -f || reboot -f
sleep 2
