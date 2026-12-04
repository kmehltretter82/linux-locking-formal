#!/usr/bin/env bash
# usage: build.sh <name> [fix]   (fix: also apply the candidate fix)
set -euo pipefail
W=$HOME/w; N=$1; FIX=${2:-}
cd "$W"
rm -rf "t-$N"; git -C linux worktree prune
git -C linux worktree add -q --detach "../t-$N" HEAD
cd "t-$N"
cp "$W/npcr/npcr.c" kernel/sched/npcr.c
python3 "$W/npcr/apply_hooks.py" .
if [ "$FIX" = fix ]; then python3 "$W/npcr/apply_fix.py" .; fi
make -s x86_64_defconfig
make -s kvm_guest.config
./scripts/config -e PARAVIRT -e KVM_GUEST -e VIRT_DRIVERS -m STEAL_GOVERNOR -e PREEMPT_LAZY \
	-d PREEMPT_NONE -d PREEMPT_VOLUNTARY -d PREEMPT -e HZ_1000 -d HZ_250 \
	-e DEBUG_FS -e HOTPLUG_CPU -d SCHED_CACHE -e IKCONFIG -e IKCONFIG_PROC \
	-d DEBUG_INFO -e DEBUG_INFO_NONE -e BUG_ON_DATA_CORRUPTION
make -s olddefconfig
grep -q "^CONFIG_PREFERRED_CPU=y" .config || { echo "PREFERRED_CPU missing"; exit 1; }
grep -E "^CONFIG_(VIRT_DRIVERS|PREFERRED_CPU|STEAL_GOVERNOR|PREEMPT_LAZY|PREEMPT_RT|HZ|SCHED_CACHE|PREEMPT_RCU)=" .config || true
make -s -j"$(nproc)" bzImage 2>&1 | grep -E "error|warning" || true
mkdir -p "$W/art/$N"; cp arch/x86/boot/bzImage "$W/art/$N/"
git diff --stat | tail -3
echo "=== BUILD_DONE $N ==="
