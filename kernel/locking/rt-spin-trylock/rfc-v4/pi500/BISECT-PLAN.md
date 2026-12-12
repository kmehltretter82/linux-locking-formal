# Pi 500+ boot-hang bisect plan

Written 2026-12-12. Not started: it waits for the Delock 11826 power plug
and for Karl's go-ahead to use the board again.

## The problem

`7.4.0-rc3-rfc4-pi-stock` hangs silently on the Pi 500+ (no ping, no
netconsole, nothing persistent) in every tryboot so far, also with the
0x107d517000 L2 interrupt controller disabled. The same Image, DTB and
cmdline boot to userspace in the BCM2712 QEMU model.

Known good on this board: the P13 base kernel,
`7.3.0-rc3-p13base-g40288c9206c1` (`~/codex/linux-work/pi500/p13/kernels/base/`:
Image, its own DTB, config, modules), booted repeatedly in September 2026.

## What differs between good and bad

| Axis | P13 base (boots) | RFC v4 stock (hangs) |
|---|---|---|
| DTB | `bcm2712-d-rpi-5-b-p13base.dtb` (26848 B) | 7.4 `bcm2712-d-rpi-5-b.dtb` (33212 B, adds DWC2, L2 intc, AVS, IOMMU, HVS, RP1 PWM/SPI ...) |
| Source | v7.3-rc3 40288c9206c1 | v7.4-rc3 c6e6bf9b097d + patch 0005 (TEST-ONLY memcg park counters) |
| Config | defconfig + rt + p13-pi + bpf + nolockdep | Pi boot config, plus built-in (`=y`, P13 has `=m`) ARM_RASPBERRYPI_CPUFREQ, BCM2711_THERMAL, ZRAM; IRQSOFF_TRACER, SLUB_STATS, IKCONFIG |
| Compiler | cross GCC 15.2 (Ubuntu) | native GCC on the Pi (Debian) |
| Cmdline / tryboot.txt | P13 form | same form since 2026-12-12 (plus memcg, fixed netconsole) |

Built-in cpufreq and thermal stand out: both run before netconsole, and
`raspberrypi-cpufreq` changes the ARM clock through the firmware at boot,
which QEMU only pretends to do.

## Test harness (phase 0, once the plug is ready)

1. `pi500/power.sh on|off|cycle|state`: Tasmota HTTP on the plug's LAN
   address (`/cm?cmnd=Power%20Off` etc.). No cloud account.
2. Once, with Karl watching: power off 10 s, on; the Pi 500+ must boot the
   vendor kernel by itself without a key press. If it does not, stop.
3. `pi500/run-one.sh <label>`: stage a kernel+DTB pair with stage.sh
   (vendor config.txt/cmdline.txt untouched and checksum-verified), start a
   netconsole listener, `systemctl reboot --reboot-argument="0 tryboot"`,
   then poll ssh for up to 6 minutes.
   * BOOTS: ssh answers and `uname -r` is the test release. Record dmesg,
     then reboot normally into the vendor kernel.
   * HANGS: no ssh after 6 minutes: power cycle through the plug, wait for
     the vendor kernel, record.
   * Every result goes to `results-bisect/<n>-<label>/` (staged hashes,
     netconsole log, verdict, dmesg if booted).
   One test takes about 10 minutes. No test runs without a fresh vendor
   boot in between.
4. Optional progress probe for hangs: a hardware watchdog plus ramoops
   console capture, if the firmware keeps RAM across a watchdog reset
   (checked once with the good kernel first). That would show where the
   hang is, not just that it happens.

## Phase 1: split the axes with existing builds (3-4 boots, no builds)

| Test | Kernel | DTB | Tells |
|---|---|---|---|
| T1 | P13 base | P13 | control: is "good" still good on today's firmware and board? |
| T2 | RFC v4 stock | P13 | DTB axis: boots means the 7.4 DTB is the trigger |
| T3 | P13 base | 7.4 | confirms T2 from the other side |
| T4 | RFC v4 stock | 7.4 | control: the bad case still hangs |

## Phase 2a: if the DTB is the trigger (about 5 boots)

List the nodes the 7.4 DTB enables beyond the P13 DTB (and beyond the
vendor tree, already recorded in qemu-pi5
`docs/system/arm/evidence/pi500p-dt-diff-20261212.txt`). Bisect by
setting `status = "disabled"` on halves of that list with `fdtput` on a
copy of the 7.4 DTB (no rebuilds). Confirm the final node twice: disabled
boots, enabled hangs.

## Phase 2b: if the kernel is the trigger (builds on the Pi)

In order of cost, each step a native build in `~/rfc4/bisect/`:

1. Config and patch: v7.4-rc3 with P13's config (only LOCALVERSION
   changed), no patch 0005. Boots: bisect the config delta in halves,
   cpufreq/thermal/zram built-in first (a few incremental builds of 10-30
   min). Hangs: the source is the trigger, go to 3.
2. Compiler, only if 1 is inconclusive: the same tree and config built with
   the P13 compiler (cross GCC 15 in Docker on the Mac, if the disk allows).
3. Source: `git bisect` from 40288c9206c1 (good) to c6e6bf9b097d (bad)
   with the P13 config held fixed. About 14 steps of a build (30-60 min with
   ccache, Image plus the Wi-Fi modules) and a boot (10 min), about 16
   hours, unattended with the plug. Skip commits that do not build.

## Rules

* A HANGS verdict that decides a bisect step is repeated once; the final
  commit, node or option is confirmed with two boots each way.
* Never more than one staged tryboot; `unstage` after each run, and the
  vendor boot files are never edited.
* No /dev/mem register reads (one froze the board on 2026-12-12).
* The board is used only after Karl says so; the plug may then be switched
  without asking each time.

## After the bisect

Reproduce the cause in the BCM2712 QEMU model (qemu-pi5
`docs/system/arm/raspi5-fidelity-plan.md`) so the next kernel can be
checked there first, then resume the RFC v4 measurements with a kernel
that boots.
