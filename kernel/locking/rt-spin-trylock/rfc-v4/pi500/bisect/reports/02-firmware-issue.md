<!--
DRAFT for github.com/raspberrypi/firmware (or rpi-eeprom). DO NOT FILE YET.

Gate before filing, on the Pi 500+ (one tryboot each, Delock recovery):
  1. Note the EEPROM version: `vcgencmd bootloader_version`, `rpi-eeprom-update`.
  2. Current EEPROM firmware, unchanged config: does the -d0 DTB still hang?
  3. With `upstream_kernel=1` in the tryboot config (the 2026-10-30 EEPROM
     notes: "Use bcm2712-d processor name in board_info for
     upstream_kernel=1 on D0 devices"; we never set it).
  4. Update to the latest EEPROM (2026-12-02 or newer) only with Karl's OK,
     then repeat 2 and 3.
File only if it still hangs with the latest EEPROM, with and without
upstream_kernel=1. If upstream_kernel=1 fixes it, there is no firmware
bug: document it in our harness instead.
Related, closed: raspberrypi/firmware#2044 (wrong DTB picked on D0, fixed
in EEPROM 2026-10-21).
-->

# Pi 500+ (BCM2712 D0): firmware never starts the kernel when the DTB root compatible is "brcm,bcm2712-d0"

## Summary

On a Raspberry Pi 500+ (revision 0x00e04190, BCM2712 D0), the boot
firmware does not start any kernel image when the device tree passed with
`device_tree=` has the root compatible
`"raspberrypi,5-model-b-d0", "brcm,bcm2712-d0"`. This is the compatible
of the upstream Linux `bcm2712-d-rpi-5-b.dtb` since v7.4 (commit
"arm64: dts: broadcom: bcm2712-d-rpi-5-b: add compatible"). The same DTB
with the root compatible changed to
`"raspberrypi,5-model-b-d0", "brcm,bcm2712"` boots normally.

## Versions

- Board: Raspberry Pi 500+, revision 0x00e04190, BCM2712 D0, 16 GB, NVMe boot
- Firmware: 2026-05-26T15:01:25, variant start_cd, hash 086b83e3
- EEPROM: TODO (`vcgencmd bootloader_version`)
- config: one-shot `tryboot.txt` = the stock config.txt without
  `dtoverlay=`/`dtparam=`/display lines, plus `kernel=`, `device_tree=`,
  `cmdline=`. `upstream_kernel=` not set. TODO: result with `upstream_kernel=1`.

## Steps

1. Take `bcm2712-d-rpi-5-b.dtb` from Linux v7.4-rc3 unchanged.
2. Boot it with `tryboot`, with either the v7.4-rc3 kernel or a v7.3-rc3
   kernel that boots fine with the v7.3-rc3 DTB.
3. The board stays dark: no console output, no network, no netconsole,
   and `panic=` never reboots it.

To show that the kernel never runs, I booted two minimal images instead
of Linux (Linux arm64 Image header, then):

- an 84-byte image that only calls PSCI SYSTEM_RESET;
- a 120-byte image that only resets through the PM watchdog
  (PM_WDOG/PM_RSTC at 0x107d200000, as bcm2835_wdt does).

| DTB root compatible | Linux | PSCI reset image | watchdog reset image |
|---|---|---|---|
| `raspberrypi,5-model-b-d0`, `brcm,bcm2712-d0` (upstream) | hangs | hangs | hangs |
| `raspberrypi,5-model-b-d0`, `brcm,bcm2712` | boots | resets | resets |
| `raspberrypi,5-model-b`, `brcm,bcm2712-d0` | hangs | | |

Only the root compatible differs; every node and property is unchanged.
Adding our own `/chosen/bootargs`, the 16 GB memory map or the
`/memreserve/` the firmware normally adds did not help.

## Expected

Either boot the DTB (the board is a BCM2712 D0, and `brcm,bcm2712-d0` is
now the upstream SoC compatible for it), or report why it is rejected
(on HDMI or the UART) instead of hanging silently.

## Notes

The upstream change is deliberate: the DT maintainers consider D0 a
different SoC and rejected a `brcm,bcm2712` fallback. Upstream kernels on
D0 boards therefore depend on the firmware accepting `brcm,bcm2712-d0`.
