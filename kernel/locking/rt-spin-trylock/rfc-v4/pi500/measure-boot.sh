#!/bin/bash
# One measured Pi 500+ boot, driven from the Mac:
#   measure-boot.sh stock|cand <boot-number>
# Stages the variant with stage.sh, tryboots it, runs latency.sh and then
# storage.sh as root, copies the results here, and reboots into the vendor
# kernel. A boot that does not come up within 6 minutes is power cycled
# through the Delock plug (bisect/power.sh) and recorded as failed.
set -euo pipefail
cd "$(dirname "$0")"
variant=$1; n=$2
case $variant in stock|cand) ;; *) exit 2 ;; esac
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15 -o HostKeyAlias=pi500plus.local)
# Try Wi-Fi only if ssh itself fails (255), never rerun a command that ran.
pi() { local ip rc=255; for ip in 192.168.1.201 192.168.1.13; do "${SSH[@]}" karl@$ip "$@"; rc=$?; [ $rc -ne 255 ] && return $rc; done; return $rc; }
W=rfc4/pi-1212b
out=results-20261213/boot-$n-$variant
mkdir -p "$out"
rel=$(pi cat "$W/$variant/kernel.release")
pi uname -r | grep -q 'rpt-rpi-2712$'
pi "cd $W && ./stage.sh $variant" > "$out/stage.txt" 2>&1
python3 /Users/kmehltretter/codex/linux-work/pi500/p13/netcon-listen.py "$out/netconsole.log" 6666 >/dev/null 2>&1 &
lis=$!
trap 'kill $lis 2>/dev/null || true' EXIT
date -u +%FT%TZ > "$out/start"
pi 'sudo -n systemctl reboot --reboot-argument="0 tryboot"' || true
sleep 30
start=$(date +%s); up=
while (( $(date +%s) - start < 360 )); do
    r=$(pi uname -r 2>/dev/null || true)
    if [[ $r == "$rel" ]]; then up=1; break; fi
    if [[ $r == *rpt-rpi-2712 ]]; then break; fi
    sleep 10
done
if [[ -z $up ]]; then
    echo "FAILED: test kernel did not come up (last: ${r:-none})" | tee "$out/verdict"
    [[ $r == *rpt-rpi-2712 ]] || ./bisect/power.sh cycle > "$out/power.txt"
    exit 1
fi
# Let boot-time services settle before measuring.
sleep 60
pi "dmesg" > "$out/dmesg.txt"
pi "cd $W && sudo -n ./latency.sh" > "$out/latency.log" 2>&1 || echo "latency.sh failed: $?" >> "$out/verdict"
pi "cd $W && sudo -n ./storage.sh" > "$out/storage.log" 2>&1 || echo "storage.sh failed: $?" >> "$out/verdict"
# Bring the run directories back (newest of each kind for this variant).
for kind in run storage; do
    d=$(pi "cd $W/$variant && ls -dt $kind-* | head -1")
    pi "cd $W/$variant && tar -cz $d" | tar -xz -C "$out"
done
pi 'sudo -n systemctl reboot' || true
sleep 45
for i in $(seq 1 30); do
    r=$(pi uname -r 2>/dev/null || true); [[ $r == *rpt-rpi-2712 ]] && break; sleep 10
done
[[ $r == *rpt-rpi-2712 ]] || { ./bisect/power.sh cycle > "$out/power.txt"; sleep 60; }
echo "OK $(date -u +%FT%TZ)" >> "$out/verdict"
echo "boot $n $variant: $(tr '\n' ' ' < "$out/verdict")"
