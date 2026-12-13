#!/bin/bash
# Run as root only after booting one of the isolated RT images.
set -euo pipefail
cd "$(dirname "$0")"
case $(uname -r) in
    *-rfc4-pi-stock) variant=stock ;;
    *-rfc4-pi-cand) variant=cand ;;
    *) echo "Unexpected kernel" >&2; exit 1 ;;
esac
test "$(cat "$variant/kernel.release")" = "$(uname -r)"
uname -v | grep -q PREEMPT_RT  # 7.4 has no /sys/kernel/realtime
test -s /sys/kernel/btf/vmlinux
grep -qw memory /sys/fs/cgroup/cgroup.controllers
test "$(cat /sys/devices/system/cpu/online)" = 0-3
sha256sum -c "$variant/vendor.sha256"
out="$variant/run-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir "$out"
exec > >(tee "$out/console.log") 2>&1
uname -a
cat /proc/cmdline
getconf PAGE_SIZE
cat /sys/fs/cgroup/cgroup.controllers
sha256sum /sys/kernel/btf/vmlinux
zcat /proc/config.gz > "$out/running.config"
diff -u "$variant/config" "$out/running.config"
T=/sys/kernel/tracing
grep -qw irqsoff "$T/available_tracers"
test "$(cat "$T/current_tracer")" = nop
test "$(cat "$T/tracing_on")" = 1
telemetry() {
    date -u
    cat /proc/loadavg
    for f in /sys/class/thermal/thermal_zone*/temp /sys/devices/system/cpu/cpufreq/policy*/scaling_{governor,cur_freq}; do
        if test -r "$f"; then echo "$f=$(cat "$f")"; fi
    done
}
run() {
    telemetry
    cyclictest --default-system -q -m -a 0-3 -t4 -p50 -i1000 -d0 -D30 --json="$out/$1.json" > "$out/$1.txt"
    cat "$out/$1.txt"
}
telemetry
sleep 30
for n in 1 2 3; do run "idle-$n"; done
# Separate measurements keep tracer overhead out of the idle results.
trap 'echo nop > "$T/current_tracer"' EXIT
for n in 1 2 3; do
    echo irqsoff > "$T/current_tracer"
    echo 0 > "$T/tracing_max_latency"
    run "traced-$n"
    cat "$T/tracing_max_latency" | tee "$out/irqsoff-$n.us"
    echo nop > "$T/current_tracer"
done
telemetry
echo "Done $out"
