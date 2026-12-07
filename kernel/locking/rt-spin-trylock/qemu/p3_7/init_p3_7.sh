#!/bin/busybox sh
# P3.7 guest init: the P3.2.2 lockdep-graph boot (init_sched_switch.sh, mode
# lockdep-graph: the P3.2 workload, a PI-futex chain and a sched_switch
# program that does not allocate), plus one more workload chosen by p37= on
# the kernel command line:
#   base   nothing more, on the P3.7 kernel
#   rtg    two SCHED_FIFO busy loops in a cgroup v1 cpu group with 5% RT
#          runtime, so the group runs out of it every period
#          (rt_rq->rt_runtime_lock)
#   scx    the sched_ext scheduler scx_simple runs during the workload
#          (dsq->lock)
#   sugov  nothing more in the guest; QEMU passes cpufreq-ssdt.aml, so
#          acpi-cpufreq and schedutil run (sg_policy->update_lock)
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

P37=base
for tok in $(cat /proc/cmdline); do
    case "$tok" in
        p37=*) P37="${tok#p37=}" ;;
    esac
done

if [ "$P37" = rtg ]; then
    # rt_runtime_us exists only on cgroup v1 (core.c, rt_group_files), so the
    # cpu controller goes to a v1 hierarchy; memory stays on v2.
    mount -t cgroup2 none /sys/fs/cgroup
    echo "+memory" > /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || true
    mkdir -p /sys/fs/cgroup/work
    echo $$ > /sys/fs/cgroup/work/cgroup.procs 2>/dev/null || true
    mkdir -p /tmp/cpu
    mount -t cgroup -o cpu none /tmp/cpu || echo "P37_V1_CPU_MOUNT_FAILED"
    mkdir -p /tmp/cpu/work /tmp/cpu/rtg
    # The same CFS bandwidth as P3.2.2; RT runtime for the runner's
    # SCHED_FIFO PI-futex threads.
    echo 100000 > /tmp/cpu/work/cpu.cfs_period_us
    echo 250000 > /tmp/cpu/work/cpu.cfs_quota_us || echo "CPU_MAX_FAILED"
    echo 300000 > /tmp/cpu/work/cpu.rt_runtime_us || echo "P37_RT_RUNTIME_WORK_FAILED"
    echo 50000 > /tmp/cpu/rtg/cpu.rt_runtime_us || echo "P37_RT_RUNTIME_RTG_FAILED"
    echo "P37_RTG: root $(cat /tmp/cpu/cpu.rt_runtime_us) work $(cat /tmp/cpu/work/cpu.rt_runtime_us) rtg $(cat /tmp/cpu/rtg/cpu.rt_runtime_us)/$(cat /tmp/cpu/rtg/cpu.rt_period_us)"
    echo $$ > /tmp/cpu/work/tasks
    for c in 1 2; do
        /bin/rt_hog /tmp/cpu/rtg/tasks $c 5 &
        echo $! >> /tmp/rtg.pids
    done
    sleep 1
    for p in $(cat /tmp/rtg.pids); do
        echo "P37_RTG_HOG_CGROUP pid=$p $(grep cpu: /proc/$p/cgroup)"
    done
elif mount -t cgroup2 none /sys/fs/cgroup 2>/dev/null; then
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
echo "P37: $P37"
for d in /sys/bus/acpi/devices/ACPI0007:*; do
    [ -e "$d/path" ] && echo "P37_ACPI_CPU: $(cat $d/path)"
done
f=/sys/devices/system/cpu/cpufreq/policy0
echo "P37_CPUFREQ: driver=$(cat $f/scaling_driver 2>/dev/null || echo none) governor=$(cat $f/scaling_governor 2>/dev/null || echo none) cpus=$(cat $f/related_cpus 2>/dev/null || echo none) freqs=$(cat $f/scaling_available_frequencies 2>/dev/null | tr ' ' ,)"

if [ "$P37" = scx ]; then
    /bin/scx_simple > /tmp/scx.log 2>&1 &
    SCX=$!
    sleep 3
    echo "P37_SCX: pid=$SCX state=$(cat /sys/kernel/sched_ext/state 2>/dev/null || echo missing) ops=$(cat /sys/kernel/sched_ext/root/ops 2>/dev/null || echo none)"
fi

MODE=lockdep-graph
ITERS=10000
DUR=30
for tok in $(cat /proc/cmdline); do
    case "$tok" in
        repro_iters=*) ITERS="${tok#repro_iters=}" ;;
        repro_dur=*) DUR="${tok#repro_dur=}" ;;
    esac
done
PROG=on_sched_switch_noalloc
echo "=== RUNNING_REPRO mode=$MODE prog=$PROG iters=$ITERS dur=$DUR ==="
/bin/repro_runner_sched_switch --bpf /bin/sched_switch_repro.bpf.o --prog "$PROG" \
    --mode "$MODE" --iterations "$ITERS" --duration "$DUR"
RC=$?
echo "=== REPRO_EXIT rc=$RC ==="

if [ "$P37" = scx ]; then
    echo "P37_SCX_AFTER: state=$(cat /sys/kernel/sched_ext/state 2>/dev/null || echo missing)"
    kill -INT $SCX 2>/dev/null
    sleep 2
    echo "P37_SCX_STOPPED: state=$(cat /sys/kernel/sched_ext/state 2>/dev/null || echo missing)"
    tail -5 /tmp/scx.log
fi
if [ "$P37" = rtg ]; then
    kill $(cat /tmp/rtg.pids) 2>/dev/null
    echo "P37_RTG_THROTTLED: $(dmesg | grep -c 'RT throttling activated')"
fi
f=/sys/devices/system/cpu/cpufreq/policy0
[ -e $f/stats/total_trans ] && echo "P37_CPUFREQ_TRANSITIONS: $(cat $f/stats/total_trans)"
[ -e $f/scaling_cur_freq ] && echo "P37_CPUFREQ_CUR: $(cat $f/scaling_cur_freq)"

if [ -e /proc/lockdep_stats ]; then
    echo "=== LOCKDEP_STATS_BEGIN ==="
    cat /proc/lockdep_stats
    echo "=== LOCKDEP_STATS_END ==="
fi

if [ -e /proc/lockdep ]; then
    # Keep printk off the console while the files go out over it.
    dmesg -n 1
    cat /proc/lockdep_stats > /tmp/lockdep_stats-before.txt
    cat /proc/lockdep > /tmp/proc-lockdep.raw
    cat /proc/lockdep_stats > /tmp/lockdep_stats-after.txt
    cat /proc/lockdep_chains > /tmp/proc-lockdep_chains.raw
    for f in proc-lockdep.raw lockdep_stats-before.txt lockdep_stats-after.txt proc-lockdep_chains.raw; do
        echo "=== P322_FILE_BEGIN name=$f bytes=$(wc -c < /tmp/$f) sha256=$(sha256sum /tmp/$f | cut -d' ' -f1) ==="
        cat /tmp/$f
        echo "=== P322_FILE_END name=$f ==="
    done
    dmesg -n 7
fi

echo "=== DMESG_ALERTS_BEGIN ==="
dmesg | grep -E "(BUG:|WARNING:|circular locking|inconsistent lock state|Invalid wait context|Call trace:|lockdep|sched_ext|cpufreq|RT throttling)" || true
echo "=== DMESG_ALERTS_END ==="

echo "=== GUEST_DONE ==="
sync
sleep 20
poweroff -f || reboot -f
sleep 2
