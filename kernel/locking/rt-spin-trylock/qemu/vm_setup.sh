#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Phase 3 VM setup: packages and the two pinned kernel source points.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
readonly W=$HOME/p3
readonly V74_REV=fe6ff8d5d675c01793b9f051d16055dd4aa75244
readonly SLAB_REV=94fa741f6811adb21ed611c31ba5d1fe24435eca

sudo apt-get update -qq
sudo apt-get install -y -qq --no-install-recommends \
	build-essential git ca-certificates curl bc flex bison libssl-dev \
	libelf-dev dwarves clang llvm lld pkg-config libbpf-dev zlib1g-dev \
	libzstd-dev libcap-dev qemu-system-x86 qemu-utils gdb busybox-static \
	cpio python3 zstd e2fsprogs >/dev/null
sudo chmod 666 /dev/kvm
ls -la /dev/kvm

mkdir -p "$W"
cd "$W"
if [[ ! -d linux/.git ]]; then
	git init -q linux
	git -C linux remote add torvalds https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git
	git -C linux remote add slab https://git.kernel.org/pub/scm/linux/kernel/git/vbabka/slab.git
fi
git -C linux fetch -q --depth=1 torvalds refs/tags/v7.4-rc5:refs/tags/v7.4-rc5
git -C linux fetch -q --depth=1 slab "$SLAB_REV"
for p in "v74rc5 $V74_REV" "slab94fa $SLAB_REV"; do
	set -- $p
	[[ -d src-$1 ]] || git -C linux worktree add -q --detach "../src-$1" "$2"
	got=$(git -C "src-$1" rev-parse HEAD)
	[[ $got == "$2" ]] || { echo "src-$1 at $got, want $2"; exit 1; }
	echo "src-$1: $(git -C "src-$1" log -1 --format='%H %s')"
done
echo "=== SETUP_DONE ==="
