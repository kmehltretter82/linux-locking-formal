#!/bin/bash
# Stage a single Pi 500+ tryboot. The reboot itself is separate:
#   sudo systemctl reboot --reboot-argument="0 tryboot"
# (systemd 257 ignores the positional `reboot '0 tryboot'` form.)
# EXTRA_CMDLINE is appended to the test cmdline (e.g. initcall_blacklist=...).
# NO_L2INTC_7D517000=1 stages the DTB with the bcm7271 L2 interrupt controller
# at 0x107d517000 disabled, as in the vendor tree: the QEMU model's lead
# suspect for the silent hang (qemu-pi5 docs/system/arm/raspi5-fidelity-plan.md).
set -euo pipefail
cd "$(dirname "$0")"
case ${1:-} in stock|cand) variant=$1 ;; *) exit 2 ;; esac
boot=/boot/firmware
mountpoint -q "$boot"
grep -q 'Raspberry Pi 500' /proc/device-tree/model
[[ $(uname -r) == *rpt-rpi-2712 ]]
[[ $(findmnt -no SOURCE /) == /dev/nvme0n1p2 ]]
[[ $(findmnt -no SOURCE "$boot") == /dev/nvme0n1p1 ]]
# A tryboot.txt left by an earlier run of this script may be removed;
# anything else is someone else's and stops the script.
if [[ -e $boot/tryboot.txt ]]; then
    for v in stock cand; do
        if [[ -f $v/tryboot.txt ]] && cmp -s "$v/tryboot.txt" "$boot/tryboot.txt"; then
            sudo -n rm "$boot/tryboot.txt"
            break
        fi
    done
fi
[[ ! -e $boot/tryboot.txt ]]
(cd "$variant" && sha256sum -c SHA256SUMS)
grep -qx 'CONFIG_PREEMPT_RT=y' "$variant/config"
grep -q -- "-rfc4-pi-$variant$" "$variant/kernel.release"
prefix=rfc4-pi-$variant
dtb=bcm2712-d-rpi-5-b.dtb
# Files from an earlier staging of this variant are ours and are replaced.
sudo -n rm -f "$boot/$prefix.img" "$boot/$prefix.dtb" "$boot/$prefix.txt"
root=$(tr ' ' '\n' < "$boot/cmdline.txt" | grep '^root=PARTUUID=')
test "$root" = "root=PARTUUID=$(lsblk -no PARTUUID /dev/nvme0n1p2)"
sha256sum "$boot/config.txt" "$boot/cmdline.txt" > "$variant/vendor.sha256"
# Cmdline as in the P13 RT boots that worked on this board, plus memcg and the
# built-in netconsole to the Mac (no serial console on this board). It starts
# before DHCP, so it needs the local address; without it netpoll setup aborts
# ("no IP address for eth0"), as the BCM2712 QEMU model showed on 2026-12-12.
printf 'console=tty1 %s rootfstype=ext4 fsck.repair=yes rootwait=60 oops=panic panic=10 loglevel=7 ignore_loglevel log_buf_len=8M sysrq_always_enabled=1 cfg80211.ieee80211_regdom=DE cgroup_enable=memory netconsole=6666@192.168.1.201/eth0,6666@192.168.1.128/%s\n' "$root" "${EXTRA_CMDLINE:+ $EXTRA_CMDLINE}" > "$variant/cmdline.txt"
# One-shot config derived from the live config.txt minus overlays and
# display settings, as in the P13, v3 and P3-E2 harnesses.
{
    grep -vE '^(kernel=|dtoverlay=|dtparam=|camera_auto_detect|display_auto_detect|max_framebuffers|disable_fw_kms_setup|auto_initramfs)' "$boot/config.txt"
    printf '\n# RFC v4 one-shot boot: %s\nkernel=%s.img\ndevice_tree=%s.dtb\ncmdline=%s.txt\n' \
        "$(cat "$variant/kernel.release")" "$prefix" "$prefix" "$prefix"
} > "$variant/tryboot.txt"
# Modules go into their own release directory, never over an existing one.
rel=$(cat "$variant/kernel.release")
case $rel in *-rfc4-pi-stock|*-rfc4-pi-cand) sudo -n rm -rf "/lib/modules/$rel" ;; *) exit 1 ;; esac
mods=$(mktemp -d)
tar -xzf "$variant/modules.tar.gz" -C "$mods"
test -d "$mods/lib/modules/$rel"
sudo -n cp -a "$mods/lib/modules/$rel" /lib/modules/
diff -rq --no-dereference "$mods/lib/modules/$rel" "/lib/modules/$rel"
rm -rf "$mods"
copy_new() {
    sudo -n cp -n "$1" "$2"
    cmp "$1" "$2"
}
copy_new "$variant/Image" "$boot/$prefix.img"
# The Pi 500+ firmware (2026-05-26) never starts a kernel whose DTB root
# compatible lacks "brcm,bcm2712"; the 7.4 bcm2712-d-rpi-5-b.dtb has only
# "brcm,bcm2712-d0" (pi500/bisect/RESULTS.md). Stage it with the compatible
# that booted there (test v5); nothing else in the DTB changes.
cp "$variant/$dtb" "$variant/$dtb.fwcompat"
fdtput -t s "$variant/$dtb.fwcompat" / compatible raspberrypi,5-model-b-d0 brcm,bcm2712
test "$(fdtget "$variant/$dtb.fwcompat" / compatible)" = "raspberrypi,5-model-b-d0 brcm,bcm2712"
dtb=$dtb.fwcompat
if [[ ${NO_L2INTC_7D517000:-} == 1 ]]; then
    node=/soc@107c000000/interrupt-controller@7d517000
    test "$(fdtget "$variant/$dtb" $node compatible)" = brcm,bcm7271-l2-intc
    cp "$variant/$dtb" "$variant/$dtb.no-l2intc"
    fdtput -t s "$variant/$dtb.no-l2intc" $node status disabled
    dtb=$dtb.no-l2intc
fi
copy_new "$variant/$dtb" "$boot/$prefix.dtb"
copy_new "$variant/cmdline.txt" "$boot/$prefix.txt"
copy_new "$variant/tryboot.txt" "$boot/tryboot.txt"
sync
sha256sum -c "$variant/vendor.sha256"
