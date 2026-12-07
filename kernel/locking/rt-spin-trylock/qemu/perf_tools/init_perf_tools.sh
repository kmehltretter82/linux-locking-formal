#!/bin/busybox sh
# P3.5 guest /init: the P3.2 workload plus children that sleep once
# (repro_runner_perf), and one unmodified perf tool built from v7.4-rc5:
#   perf-offcpu  perf record --off-cpu -a (off_cpu.bpf.c, tp_btf/sched_switch)
#   perf-kwork   perf kwork top -b        (kwork_top.bpf.c, tp_btf/sched_switch)
#   perf-none    no perf: the workload alone, as a control
# The mounts and the cgroup are those of the P3.2.2 init.
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
export LD_LIBRARY_PATH=/lib/x86_64-linux-gnu:/usr/lib/x86_64-linux-gnu
export HOME=/tmp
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
echo "PERF_VERSION: $(perf version 2>&1)"

MODE="perf-none"
DUR="120"
for tok in $(cat /proc/cmdline); do
    case "$tok" in
        repro_mode=*) MODE="${tok#repro_mode=}" ;;
        repro_dur=*) DUR="${tok#repro_dur=}" ;;
    esac
done
# perf starts 3 s after the workload and stops 7 s before it ends.
PERF_DUR=$((DUR - 10))

# Lines on the console after the workload has stopped printing heartbeats,
# while perf writes, reads or reports its data.  perf record has detached
# its programs by then.  perf kwork top keeps them attached until it exits
# and may report for tens of seconds after SIGINT (2026-12-05, first
# kwork campaign: 22 of 24 boots were stopped for 12 s of silence there,
# all with the workload done and perf in user space); a deadlock in that
# phase is caught by the wall timeout instead, with its GDB capture.
tick_start() { ( while :; do sleep 2; echo "POST_TICK"; done ) & TICK=$!; }
tick_stop() { kill "$TICK" 2>/dev/null; wait "$TICK" 2>/dev/null; }

echo "=== RUNNING_REPRO mode=$MODE dur=$DUR perf_dur=$PERF_DUR ==="
/bin/repro_runner_perf --mode perf-tools --duration "$DUR" &
RUNNER=$!
sleep 3

case "$MODE" in
perf-offcpu)
    echo "=== PERF_START tool=offcpu cmd=perf record --off-cpu -a -F 100 -N -B -o /tmp/perf.data -- sleep $PERF_DUR ==="
    perf record --off-cpu -a -F 100 -N -B -o /tmp/perf.data -- sleep "$PERF_DUR" > /tmp/perf.out 2>&1
    echo "=== PERF_EXIT tool=offcpu rc=$? ==="
    wait "$RUNNER"; echo "=== REPRO_EXIT rc=$? ==="
    tick_start
    tail -5 /tmp/perf.out
    perf script -i /tmp/perf.data -F pid,event 2>/tmp/script.err | grep 'offcpu-time' > /tmp/offcpu.txt
    echo "PERF_OFFCPU samples=$(wc -l < /tmp/offcpu.txt) distinct_pids=$(awk '{print $1}' /tmp/offcpu.txt | sort -u | wc -l) data_bytes=$(wc -c < /tmp/perf.data)"
    tail -3 /tmp/script.err
    tick_stop
    ;;
perf-kwork)
    echo "=== PERF_START tool=kwork cmd=timeout -s INT $PERF_DUR perf kwork top -b ==="
    timeout -s INT "$PERF_DUR" perf kwork top -b > /tmp/kwork.txt 2>&1 &
    PERF=$!
    wait "$RUNNER"; echo "=== REPRO_EXIT rc=$? ==="
    tick_start
    wait "$PERF"; echo "=== PERF_EXIT tool=kwork rc=$? ==="
    echo "PERF_KWORK lines=$(wc -l < /tmp/kwork.txt)"
    head -30 /tmp/kwork.txt
    tick_stop
    ;;
*)
    echo "=== PERF_START tool=none ==="
    wait "$RUNNER"; echo "=== REPRO_EXIT rc=$? ==="
    ;;
esac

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
