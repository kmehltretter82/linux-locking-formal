#!/usr/bin/env bash
# VM setup: build deps and a v7.4-rc5 tree with peterz sched/urgent (22bdf9cf90ec).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
W=$HOME/w; mkdir -p "$W"; cd "$W"
sudo apt-get update -qq
sudo apt-get install -y -qq --no-install-recommends build-essential git ca-certificates \
	bc flex bison libssl-dev libelf-dev dwarves pkg-config zlib1g-dev libzstd-dev \
	qemu-system-x86 busybox-static cpio python3 >/dev/null
sudo chmod 666 /dev/kvm
if [ ! -d linux/.git ]; then
	git clone -q --depth=1 --branch v7.4-rc5 \
		https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git linux
fi
cd linux
git config user.name vmtest; git config user.email vmtest@localhost
test "$(git rev-parse --short=12 HEAD)" = fe6ff8d5d675
git am -q "$W"/patches/000*.patch
git log --oneline -5
echo "=== SETUP_DONE ==="
