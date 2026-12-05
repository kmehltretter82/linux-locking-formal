#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# Ubuntu 24.04: compilers for x86-64 and arm64, and Linux v7.4-rc5.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -q
sudo -E apt-get install -y -q build-essential flex bison bc libelf-dev libssl-dev git python3 \
    gcc-14 clang-18 lld-18 llvm-18 \
    gcc-aarch64-linux-gnu gcc-14-aarch64-linux-gnu binutils-aarch64-linux-gnu
for v in 19 20; do
    sudo -E apt-get install -y -q clang-$v lld-$v llvm-$v || echo "clang-$v: not available"
done
mkdir -p ~/w && cd ~/w
[ -d linux ] || git clone -q --depth 1 --branch v7.4-rc5 \
    https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git
test "$(git -C linux rev-parse HEAD)" = fe6ff8d5d675c01793b9f051d16055dd4aa75244
{ uname -a | sed "s/$(hostname)/vm/g"; lsb_release -ds; gcc --version | head -1; gcc-14 --version | head -1
  aarch64-linux-gnu-gcc --version | head -1; aarch64-linux-gnu-gcc-14 --version | head -1
  for v in 18 19 20; do command -v clang-$v >/dev/null && clang-$v --version | head -1; done
  objdump --version | head -1; aarch64-linux-gnu-objdump --version | head -1
  echo "linux $(git -C linux rev-parse HEAD) $(git -C linux describe --tags)"; } > ~/w/vm-env.txt
cat ~/w/vm-env.txt
