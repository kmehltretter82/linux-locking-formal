#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.6: one boot's measurements, run as root by p36_step.sh.
# Fixed before the first run: SMT off (8 CPUs, one per core), one warm-up round (i=0, recorded, not
# counted) and N=10 counted rounds, each round the three workloads in this
# order; then 3 runs of each workload under perf stat.
#   pipe       taskset -c 2 perf bench sched pipe -l 1000000   (both tasks on CPU 2)
#   hackbench  hackbench -g 10 -l 1000                          (rt-tests, processes, sockets)
#   lockpi     perf bench futex lock-pi -r 5 -t 8 -s           (8 threads, one PI futex)
# usage: bench.sh <outdir> <perf binary>
set -uo pipefail
OUT=$1 PERF=$2
N=10
mkdir -p "$OUT/raw"
# The VM has 8 cores with 2 threads each: measure on one thread per core.
# First move every IRQ to the first thread of each core, the serial port's
# to CPU 0 (away from the pipe benchmark's CPU 2), so that switching the
# other threads off moves none.  In the first attempt the serial IRQ sat on
# CPU 8; moved while the port was sending, it stopped the serial console, and
# systemd then hung in the next reboot (README, "The first attempt").
prim=$(for f in /sys/devices/system/cpu/cpu[0-9]*/topology/thread_siblings_list; do
	sed 's/[,-].*//' "$f"; done | sort -un | paste -sd, -)
for d in /proc/irq/[0-9]*; do
	echo "$prim" > "$d/smp_affinity_list" 2>/dev/null
done
ser=$(awk '/ttyS0/ { sub(":", "", $1); print $1 }' /proc/interrupts)
[[ -n $ser ]] && echo 0 > "/proc/irq/$ser/smp_affinity_list"
echo off > /sys/devices/system/cpu/smt/control 2>/dev/null
T=$OUT/times.tsv
{
	echo "date $(date -u +%FT%TZ)"
	echo "uname $(uname -a)"
	echo "cmdline $(cat /proc/cmdline)"
	echo "realtime $(cat /sys/kernel/realtime 2>/dev/null || echo 0)"
	echo "preempt $(cat /sys/kernel/debug/sched/preempt 2>/dev/null || echo unknown)"
	echo "nproc $(nproc)"
	echo "smt $(cat /sys/devices/system/cpu/smt/control) active=$(cat /sys/devices/system/cpu/smt/active)"
	echo "online $(cat /sys/devices/system/cpu/online)"
	echo "nolock_mark $(grep -c ' nolock_mark$' /proc/kallsyms)"
	echo "perf $("$PERF" version)"
	echo "hackbench $(dpkg-query -W -f='${Package} ${Version}' rt-tests)"
	echo "loadavg $(cat /proc/loadavg)"
	lscpu | grep -E "Model name|^CPU\(s\)|Thread|MHz"
	echo "primary threads $prim; serial irq $ser"
	for d in /proc/irq/[0-9]*; do
		echo "irq ${d#/proc/irq/} effective $(cat "$d/effective_affinity_list" 2>/dev/null)"
	done
} > "$OUT/env.txt" 2>&1
printf "round\tworkload\tmetric\tvalue\n" > "$T"
pipe() { taskset -c 2 "$PERF" bench sched pipe -l 1000000; }
hack() { hackbench -g 10 -l 1000; }
lockpi() { "$PERF" bench futex lock-pi -r 5 -t 8 -s; }
for i in $(seq 0 $N); do
	pipe > "$OUT/raw/pipe-$i.txt" 2>&1
	printf "%d\tpipe\tusecs_per_op\t%s\n" "$i" "$(awk '/usecs\/op/ {print $1}' "$OUT/raw/pipe-$i.txt")" >> "$T"
	hack > "$OUT/raw/hackbench-$i.txt" 2>&1
	printf "%d\thackbench\tsec\t%s\n" "$i" "$(awk '/^Time:/ {print $2}' "$OUT/raw/hackbench-$i.txt")" >> "$T"
	lockpi > "$OUT/raw/lockpi-$i.txt" 2>&1
	printf "%d\tlockpi\tops_per_sec\t%s\n" "$i" "$(awk '/Averaged/ {print $2}' "$OUT/raw/lockpi-$i.txt")" >> "$T"
done
# Instructions and cycles in kernel and user mode, counted per task and
# inherited by the benchmark's children and threads.
EV=instructions:k,instructions:u,cycles:k,cycles:u
for i in 1 2 3; do
	"$PERF" stat -x, -e "$EV" -o "$OUT/raw/stat-pipe-$i.csv" -- \
		taskset -c 2 "$PERF" bench sched pipe -l 1000000 > "$OUT/raw/stat-pipe-$i.txt" 2>&1
	"$PERF" stat -x, -e "$EV" -o "$OUT/raw/stat-hackbench-$i.csv" -- \
		hackbench -g 10 -l 1000 > "$OUT/raw/stat-hackbench-$i.txt" 2>&1
	"$PERF" stat -x, -e "$EV" -o "$OUT/raw/stat-lockpi-$i.csv" -- \
		"$PERF" bench futex lock-pi -r 5 -t 8 -s > "$OUT/raw/stat-lockpi-$i.txt" 2>&1
done
dmesg > "$OUT/dmesg.txt"
grep -E "BUG:|WARNING:|nolock_mark" "$OUT/dmesg.txt" > "$OUT/dmesg-alerts.txt" || true
echo "loadavg_end $(cat /proc/loadavg)" >> "$OUT/env.txt"
echo "=== BENCH_DONE $OUT $(date -u +%FT%TZ) ==="
