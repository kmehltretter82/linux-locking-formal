#!/bin/bash
# Run one bisect boot from the Mac:
#   run-one.sh <test-dir-on-pi> [timeout-seconds]
# Stages ~/rfc4/bisect/<test-dir> on the Pi, starts a netconsole listener,
# tryboots, and waits for ssh to answer with the test release (BOOTS).
# Otherwise power cycles through the Delock plug and waits for the vendor
# kernel (HANGS). Results in results/<n>-<test>/.
set -euo pipefail
cd "$(dirname "$0")"
t=$1; limit=${2:-360}
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=5 -o HostKeyAlias=pi500plus.local)
pi() { local ip; for ip in 192.168.1.201 192.168.1.13; do "${SSH[@]}" karl@$ip "$@" 2>/dev/null && return 0; done; return 1; }
n=$(printf '%02d' $(( $(ls -d results/[0-9]* 2>/dev/null | wc -l) + 1 )))
out=results/$n-$t; mkdir -p "$out"
rel=$(pi cat "rfc4/bisect/$t/release")
pi uname -r | grep -q 'rpt-rpi-2712$'   # start from the vendor kernel
pi "cd rfc4/bisect && ./pi-stage.sh $t && cat $t/staged.sha256 $t/cmdline.txt" > "$out/staged.txt"
python3 /Users/kmehltretter/codex/linux-work/pi500/p13/netcon-listen.py "$out/netconsole.log" 6666 >/dev/null 2>&1 &
lis=$!
trap 'kill $lis 2>/dev/null || true' EXIT
start=$(date +%s); date -u +%FT%TZ > "$out/start"
pi 'sudo -n systemctl reboot --reboot-argument="0 tryboot"' || true
sleep 30
verdict=HANGS
while (( $(date +%s) - start < limit )); do
    r=$(pi uname -r || true)
    if [[ $r == "$rel" ]]; then verdict=BOOTS; break; fi
    if [[ $r == *rpt-rpi-2712 ]]; then verdict=FELL-BACK; break; fi
    sleep 10
done
echo "$verdict $(( $(date +%s) - start ))s" > "$out/verdict"
if [[ $verdict == BOOTS ]]; then
    pi 'dmesg' > "$out/dmesg.txt" || true
    pi 'sudo -n systemctl reboot' || true
    sleep 30
else
    ./power.sh cycle > "$out/power.txt"
fi
for i in $(seq 1 30); do
    r=$(pi uname -r || true); [[ $r == *rpt-rpi-2712 ]] && break; sleep 10
done
[[ $r == *rpt-rpi-2712 ]] || { echo "vendor kernel not back" >> "$out/verdict"; cat "$out/verdict"; exit 1; }
pi 'sudo -n journalctl -b -1 -k --no-pager 2>/dev/null | tail -5' > "$out/prev-boot.txt" || true
echo "$t: $(cat "$out/verdict")"
