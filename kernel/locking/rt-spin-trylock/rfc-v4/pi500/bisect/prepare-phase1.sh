#!/bin/bash
# Copy the P13 base kernel to the Pi and make the four phase 1 test dirs
# (BISECT-PLAN.md): kernel x DTB for P13 base and RFC v4 stock.
set -euo pipefail
B=$HOME/codex/linux-work/pi500/p13/kernels/base
(cd "$B" && shasum -a 256 -c MANIFEST.sha256 | grep -E 'img|dtb|modules')
SSH=(ssh -o BatchMode=yes -o HostKeyAlias=pi500plus.local karl@192.168.1.201)
SCP=(scp -q -o BatchMode=yes -o HostKeyAlias=pi500plus.local)
"${SSH[@]}" 'mkdir -p ~/rfc4/bisect/p13base-files'
"${SCP[@]}" "$B/kernel-p13base.img" "$B/bcm2712-d-rpi-5-b-p13base.dtb" \
    "$B/modules-p13base.tar.gz" karl@192.168.1.201:rfc4/bisect/p13base-files/
"${SCP[@]}" "$(dirname "$0")/pi-stage.sh" karl@192.168.1.201:rfc4/bisect/
"${SSH[@]}" bash -s <<'EOF'
set -euo pipefail
cd ~/rfc4/bisect
chmod +x pi-stage.sh
P=p13base-files; S=~/rfc4/pi-1212b/stock
tar -tzf $P/modules-p13base.tar.gz | head -2 || true
PR=7.3.0-rc3-p13base-g40288c9206c1; SR=$(cat $S/kernel.release)
mk() {
    rm -rf "$1"; mkdir -p "$1"
    cp "$2" "$1/Image"; cp "$3" "$1/board.dtb"; echo "$4" > "$1/release"
    if [ -n "${5:-}" ]; then cp "$5" "$1/modules.tar.gz"; fi
}
mk t1-p13k-p13dtb   $P/kernel-p13base.img $P/bcm2712-d-rpi-5-b-p13base.dtb $PR $P/modules-p13base.tar.gz
mk t2-stockk-p13dtb $S/Image $P/bcm2712-d-rpi-5-b-p13base.dtb "$SR"
mk t3-p13k-74dtb    $P/kernel-p13base.img $S/bcm2712-d-rpi-5-b.dtb $PR $P/modules-p13base.tar.gz
mk t4-stockk-74dtb  $S/Image $S/bcm2712-d-rpi-5-b.dtb "$SR"
for t in t?-*; do echo "$t $(cat $t/release) dtb $(sha256sum $t/board.dtb | cut -c1-8) img $(sha256sum $t/Image | cut -c1-8)"; done
ls -d /lib/modules/$SR
EOF
