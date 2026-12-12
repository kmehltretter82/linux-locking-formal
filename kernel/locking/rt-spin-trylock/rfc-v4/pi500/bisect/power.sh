#!/bin/bash
# Delock 11826 (Tasmota) plug that powers the Pi 500+.
#   power.sh state|on|off|cycle
# The plug's DHCP address changes; it is found by MAC. See ~/codex/delock/README.md.
set -euo pipefail
MAC=d8:f1:5b:d9:41:15
find_plug() {
    local ip
    for ip in ${PLUG_IP:-} $(arp -an | awk -v m="$MAC" 'tolower($4)==m {gsub(/[()]/,"",$2); print $2}'); do
        if curl -s -m4 "http://$ip/cm?cmnd=Status%205" | grep -qi "\"Mac\":\"$MAC\""; then
            echo "$ip"; return 0
        fi
    done
    for n in $(seq 2 254); do ping -c1 -t1 192.168.1.$n >/dev/null 2>&1 & done; wait
    for ip in $(arp -an | awk -v m="$MAC" 'tolower($4)==m {gsub(/[()]/,"",$2); print $2}'); do
        if curl -s -m4 "http://$ip/cm?cmnd=Status%205" | grep -qi "\"Mac\":\"$MAC\""; then
            echo "$ip"; return 0
        fi
    done
    echo "plug not found" >&2; return 1
}
P=$(find_plug)
cmd() { curl -s -m8 "http://$P/cm?cmnd=$1"; echo; }
case ${1:-state} in
    state) cmd Power ;;
    on)    cmd Power%20On ;;
    off)   cmd Power%20Off ;;
    cycle) cmd Power%20Off; sleep 10; cmd Power%20On ;;
    *) echo "usage: $0 state|on|off|cycle" >&2; exit 2 ;;
esac
