# Pi 500+ boot hang: bisect result (2026-12-12/13)

## Finding

With the upstream v7.4-rc3 `bcm2712-d-rpi-5-b.dtb`, the Raspberry Pi 500+
(board revision 0x00e04190, BCM2712 D0) never enters the kernel. Its root
compatible is `"raspberrypi,5-model-b-d0", "brcm,bcm2712-d0"`. The boot
firmware (2026-05-26T15:01:25, revision 0x6a15b5c5, variant start_cd)
does not start any image with such a DTB. The same DTB with
`"brcm,bcm2712"` in the root compatible boots.

The kernel is not involved: an 84-byte image that only calls PSCI
SYSTEM_RESET and a 120-byte image that only resets through the PM
watchdog registers also hang with the `-d0` DTB, and both reset the board
at once with the generic one.

The v7.3-rc3 DTB (P13 base) had `"raspberrypi,5-model-b", "brcm,bcm2712"`
and boots with both the P13 and the RFC v4 kernel.

## Tests

All tests: one-shot tryboot, vendor config.txt/cmdline.txt unchanged and
checksum-verified, 6 minute limit, recovery by Delock power cycle. Kernel
"stock" is 7.4.0-rc3-rfc4-pi-stock, "P13" is 7.3.0-rc3-p13base-g40288c9206c1.

| # | Image | DTB | Result |
|---|---|---|---|
| t1 | P13 | P13 | BOOTS |
| t2 | stock | P13 | BOOTS |
| t3 | P13 | 7.4 | HANGS |
| t4 | stock | 7.4 | HANGS |
| v1 | stock | 7.4, six nodes new since 7.3 disabled | HANGS |
| v2 | stock | 7.4, display pipeline disabled | HANGS |
| v3 | stock | 7.4, all of v1+v2, arm-pmu, /phy, cpu-thermal disabled | HANGS |
| v4 | stock | 7.4, root compatible/model as in P13 | BOOTS |
| v5 | stock | 7.4, compatible `raspberrypi,5-model-b-d0`, `brcm,bcm2712` | BOOTS |
| v6 | stock | 7.4, compatible `raspberrypi,5-model-b`, `brcm,bcm2712-d0` | HANGS |
| v7 | stock | 7.4 + /chosen/bootargs set by us | HANGS |
| v8 | stock | 7.4 + /memreserve/ for the VideoCore 4 MiB | HANGS |
| v9 | stock | v8 + the firmware's 16 GiB memory map | HANGS |
| s1 | stock, forced root panic | v5 | FELL-BACK (kernel ran to root mount) |
| s2 | stock, forced root panic | 7.4 | HANGS (kernel never got there) |
| z1 | PSCI reset image | v5 | FELL-BACK (image ran) |
| z2 | PSCI reset image | 7.4 | HANGS |
| w1 | PM watchdog reset image | v5 | FELL-BACK (image ran) |
| w2 | PM watchdog reset image | 7.4 | HANGS |

Per-test evidence (staged hashes, cmdline, netconsole, dmesg of boots) is
in `results/`. The firmware's changes to a DTB it accepts are in
`results/v5-live.dts` (memreserve, memory map, model, serial, MAC,
clk-uart, vc_mem, /system, /chosen/{bootloader,power}).

## Consequences

* RFC v4 measurements on this board can use the 7.4 DTB with
  `"brcm,bcm2712"` in the root compatible (v5).
* In Linux only `arm_arch_timer.c` (broken EL2 vtimer list, not reached
  with this DTB's timer node) and `firmware/raspberrypi.c` (RTC
  registration) key on `"brcm,bcm2712"`; with a `-d0`-only compatible the
  RTC is not registered. That is a separate, minor kernel issue.
* The BCM2712 QEMU model (qemu-pi5) now refuses such a DTB as the
  firmware does.

## Who to tell (updated 2026-12-13)

* The compatible change is deliberate upstream: Gregor Herburger's
  "arm64: dts: broadcom: bcm2712-d-rpi-5-b: add compatible" v4 (Aug 2026,
  Fixes: 44839e2ac8ec, reviewed by Stefan Wahren and Krzysztof Kozlowski,
  applied by Florian Fainelli). Krzysztof: "Different SoC means different
  SoC-compatible"; a brcm,bcm2712 fallback was rejected. So the DTS is
  not the bug.
* The board's firmware (2026-05-26) predates that change. The 2026-10-30
  EEPROM adds "bcm2712-d processor name in board_info for
  upstream_kernel=1 on D0 devices", and our tryboots never set
  `upstream_kernel=1`. A firmware issue is drafted in
  `reports/02-firmware-issue.md`, gated on testing `upstream_kernel=1` and
  the latest EEPROM first.
* Kernel fallout that is real: `rpi_register_rtc_driver()` checks only
  "brcm,bcm2712", so a -d0 DTB gets no RTC (confirmed in QEMU).
  Patch draft in `reports/01-kernel-rpi-rtc-d0.patch.txt`. The arch timer's
  `broken_el2_vtimer` list has the same blind spot but is not reached with
  current DTs; that is a question, not a patch.

## Firmware gate (2026-12-13)

Unmodified v7.4-rc3 `bcm2712-d-rpi-5-b.dtb` (`raspberrypi,5-model-b-d0`,
`brcm,bcm2712-d0`), stock 7.4 kernel, same harness as above:

| Test | Bootloader | `upstream_kernel=1` | Result |
|---|---|---|---|
| t4 (bisect) | 2026-05-26 | no | hangs |
| u1 | 2026-05-26 | yes | hangs, no netconsole |
| e1 | 2026-12-02 | no | hangs, no netconsole |
| e2 | 2026-12-02 | yes | hangs, no netconsole |
| e3 control (`brcm,bcm2712`, panic-on-purpose) | 2026-12-02 | no | kernel runs (26 KB netconsole), falls back as designed |

The EEPROM was updated with the rpi-eeprom package (28.27-1 -> 28.41-1,
`rpi-eeprom-update -a`, A/B update); `vcgencmd bootloader_version` now
reports 2026/12/02 07:14:07. Backup of the old image and config:
`~/codex/pi500-eeprom-backup-20261213/`. Neither the latest bootloader nor
`upstream_kernel=1` makes the firmware start a kernel with the upstream D0
device tree, so the firmware issue in `reports/02-firmware-issue.md` is no
longer gated.
