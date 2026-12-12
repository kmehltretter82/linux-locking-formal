#!/bin/bash
# Phase 2a: make a test dir on the Pi from t4-stockk-74dtb (RFC v4 stock
# kernel, 7.4 DTB) with the given DTB nodes set to status = "disabled".
#   make-dtb-variant.sh <name> <node-path>...
set -euo pipefail
name=$1; shift
SSH=(ssh -o BatchMode=yes -o HostKeyAlias=pi500plus.local karl@192.168.1.201)
"${SSH[@]}" bash -s -- "$name" "$@" <<'EOF'
set -euo pipefail
cd ~/rfc4/bisect
name=$1; shift
rm -rf "$name"; mkdir "$name"
cp t4-stockk-74dtb/Image t4-stockk-74dtb/release "$name/"
cp t4-stockk-74dtb/board.dtb "$name/board.dtb"
for node in "$@"; do
    fdtget -l "$name/board.dtb" "$node" >/dev/null   # node exists
    fdtput -t s "$name/board.dtb" "$node" status disabled
    printf '%s %s\n' "$node" "$(fdtget "$name/board.dtb" "$node" status)"
done | tee "$name/disabled-nodes.txt"
echo "$name dtb $(sha256sum "$name/board.dtb" | cut -c1-8)"
EOF
