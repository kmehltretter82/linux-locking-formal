#!/bin/bash
# Native arm64 build. Run inside a fresh directory with src/ from git archive
# c6e6bf9b097d69a06974b2f8b5400b33e1faeb31 and the Pi's known boot config.
set -euo pipefail
cd "$(dirname "$0")"
W=$PWD
test "$(uname -m)" = aarch64
test -f src/Makefile
(cd patches && sha256sum -c SHA256SUMS)
export ARCH=arm64 KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=pi500
dtb=broadcom/bcm2712-d-rpi-5-b.dtb
for variant in stock cand; do
    mkdir "$variant"
    if [[ $variant == stock ]]; then
        mkdir out
        cp config out/.config
        # Keep the modules: under mainline the Pi 500+ has no eth0 (rp1_pci
        # fails MSI-X), so the board is reachable only over brcmfmac Wi-Fi.
    else
        (cd src && git apply -R ../patches/0005-*.diff && git apply ../patches/combined.diff)
    fi
    (cd src && git apply ../patches/0005-*.diff)
    src/scripts/config --file out/.config --set-str LOCALVERSION "-rfc4-pi-$variant" \
        -d LOCALVERSION_AUTO -e ZRAM -e ZSMALLOC -e ZRAM_BACKEND_LZO \
        -e BCM2711_THERMAL -e ARM_RASPBERRYPI_CPUFREQ -e IRQSOFF_TRACER \
        -e PREEMPT_RT -e MEMCG -e CGROUP_BPF -e DEBUG_INFO_BTF -e DEBUG_FS \
        -e BPF_SYSCALL -e BPF_EVENTS -e SLUB_STATS -e IKCONFIG -e IKCONFIG_PROC \
        -d PROVE_LOCKING -d DEBUG_RT_MUTEXES -d TEST_LOCKUP
    make -C src O="$W/out" olddefconfig
    for s in PREEMPT_RT BPF_SYSCALL BPF_JIT BPF_EVENTS DEBUG_INFO_BTF MEMCG CGROUP_BPF \
             PCIE_BRCMSTB BCM2712_MIP BLK_DEV_NVME MISC_RP1 PINCTRL_RP1 COMMON_CLK_RP1 \
             BCM2711_THERMAL ARM_RASPBERRYPI_CPUFREQ IRQSOFF_TRACER MACB BROADCOM_PHY EXT4_FS BCM2835_WDT ZRAM DEBUG_FS; do
        grep -qx "CONFIG_$s=y" out/.config || { echo "missing built-in $s"; exit 1; }
    done
    for s in CFG80211 BRCMFMAC; do
        grep -qx "CONFIG_$s=m" out/.config || { echo "missing module $s"; exit 1; }
    done
    cp out/.config "$variant/config"
    date -u
    make -C src O="$W/out" -j4 Image modules "$dtb"
    rel=$(cat out/include/config/kernel.release)
    rm -rf modinstall
    make -C src O="$W/out" INSTALL_MOD_PATH="$W/modinstall" INSTALL_MOD_STRIP=1 modules_install
    test -f "modinstall/lib/modules/$rel/kernel/drivers/net/wireless/broadcom/brcm80211/brcmfmac/brcmfmac.ko"
    tar -C modinstall -czf "$variant/modules.tar.gz" "lib/modules/$rel"
    cp out/arch/arm64/boot/Image out/arch/arm64/boot/dts/"$dtb" out/include/config/kernel.release "$variant/"
    (cd "$variant" && sha256sum Image *.dtb config kernel.release modules.tar.gz > SHA256SUMS)
    echo "completed $variant"
    date -u
done
