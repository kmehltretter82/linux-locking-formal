<!--
DRAFT for github.com/raspberrypi/firmware. Gate passed 2026-12-13: still hangs
with bootloader 2026-12-02, with and without upstream_kernel=1 (RESULTS.md,
"Firmware gate"). Ready for Karl to review and file.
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
- Bootloader/firmware: 2026-12-02 07:14:07 (rpi-eeprom 28.41-1, latest
  release); first seen with 2026-05-26 (hash 086b83e3)
- config: one-shot `tryboot.txt` = the stock config.txt without
  `dtoverlay=`/`dtparam=`/display lines, plus `kernel=`, `device_tree=`,
  `cmdline=`. Same result with and without `upstream_kernel=1`.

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

Results with bootloader 2026-05-26 (Linux also checked on 2026-12-02, with
and without `upstream_kernel=1`: same):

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
