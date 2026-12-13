#!/bin/bash
# Runs on the Pi 500+ under the vendor kernel. Stage one bisect tryboot:
#   pi-stage.sh <dir>
# <dir> holds Image, board.dtb, release (kernel release string) and
# optionally modules.tar.gz (lib/modules/<release>/...).
# Boot files go to /boot/firmware/bisect.{img,dtb,txt} plus tryboot.txt;
# the vendor config.txt and cmdline.txt are never written and are checked.
# The reboot is separate: sudo systemctl reboot --reboot-argument="0 tryboot"
set -euo pipefail
d=$(cd "$1" && pwd)
boot=/boot/firmware
grep -q 'Raspberry Pi 500' /proc/device-tree/model
[[ $(uname -r) == *rpt-rpi-2712 ]]
[[ $(findmnt -no SOURCE /) == /dev/nvme0n1p2 ]]
[[ $(findmnt -no SOURCE "$boot") == /dev/nvme0n1p1 ]]
rel=$(cat "$d/release")
test -s "$d/Image" && test -s "$d/board.dtb"
# Our own leftovers only: tryboot.txt written by this script or stage.sh.
if [[ -e $boot/tryboot.txt ]]; then
    grep -qE '^# (bisect|RFC v4) one-shot boot' "$boot/tryboot.txt"
    sudo -n rm "$boot/tryboot.txt"
fi
sum=$(sha256sum "$boot/config.txt" "$boot/cmdline.txt")
# Modules under their own release only, never over the vendor's.
case $rel in *rpt-rpi*) exit 1 ;; esac
if [[ -f $d/modules.tar.gz && ! -d /lib/modules/$rel ]]; then
    m=$(mktemp -d)
    tar -xzf "$d/modules.tar.gz" -C "$m"
    test -d "$m/lib/modules/$rel"
    sudo -n cp -a "$m/lib/modules/$rel" /lib/modules/
    rm -rf "$m"
fi
root=$(tr ' ' '\n' < "$boot/cmdline.txt" | grep '^root=PARTUUID=')
# A test may carry extra arguments (they win: the kernel keeps the last).
if [[ -f $d/extra_cmdline ]]; then EXTRA_CMDLINE="${EXTRA_CMDLINE:+$EXTRA_CMDLINE }$(cat "$d/extra_cmdline")"; fi
# Same cmdline for every test: the P13 form plus memcg and netconsole over
# eth0 from the .201 recovery address.
printf 'console=tty1 %s rootfstype=ext4 fsck.repair=yes rootwait=60 oops=panic panic=10 loglevel=7 ignore_loglevel log_buf_len=8M sysrq_always_enabled=1 cfg80211.ieee80211_regdom=DE cgroup_enable=memory netconsole=6666@192.168.1.201/eth0,6666@192.168.1.128/%s\n' \
    "$root" "${EXTRA_CMDLINE:+ $EXTRA_CMDLINE}" > "$d/cmdline.txt"
{
    grep -vE '^(kernel=|dtoverlay=|dtparam=|camera_auto_detect|display_auto_detect|max_framebuffers|disable_fw_kms_setup|auto_initramfs)' "$boot/config.txt"
    printf '\n# bisect one-shot boot: %s (%s)\nkernel=bisect.img\ndevice_tree=bisect.dtb\ncmdline=bisect.txt\n' "$(basename "$d")" "$rel"
    # A test may add firmware settings, e.g. upstream_kernel=1.
    if [[ -f $d/extra_config ]]; then cat "$d/extra_config"; fi
} > "$d/tryboot.txt"
for f in Image:bisect.img board.dtb:bisect.dtb cmdline.txt:bisect.txt tryboot.txt:tryboot.txt; do
    sudo -n cp "$d/${f%%:*}" "$boot/${f##*:}"
    cmp "$d/${f%%:*}" "$boot/${f##*:}"
done
sync
test "$sum" = "$(sha256sum "$boot/config.txt" "$boot/cmdline.txt")"
(cd "$d" && sha256sum Image board.dtb cmdline.txt tryboot.txt > staged.sha256)
echo "staged $(basename "$d") release $rel"
