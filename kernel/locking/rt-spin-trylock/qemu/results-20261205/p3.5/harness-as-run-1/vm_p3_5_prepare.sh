#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.5 on v74rc5: the two PREEMPT_RT kernels of P3.2.2 (vm_build.sh, same
# options), perf from the same tree (perf_tools/build_perf.sh), the P3.5
# initramfs, the struct offsets for classify_hangs.py, and the host tools.
# Run after vm_setup.sh, with this directory copied to ~/p3/harness.
set -uo pipefail
export KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm
W=$HOME/p3
H=$W/harness
R=$W/results/p3.5
A=$W/art/v74rc5
P=$W/art/perf-tools
mkdir -p "$R"
for v in lockdep prod; do
	# Rerun after a later step failed: keep a kernel that was built.
	if [[ -f $A/bzImage-$v ]] && grep -q "BUILT v74rc5-$v" "$R/build-v74rc5-$v.log" 2>/dev/null; then
		echo "=== KEEP v74rc5-$v $(cat "$A/release-$v.txt") ==="
		continue
	fi
	echo "=== START v74rc5-$v $(date -u +%FT%TZ) ==="
	/usr/bin/time -v bash "$H/vm_build.sh" v74rc5 "$v" > "$R/build-v74rc5-$v.log" 2>&1
	echo "rc=$? v74rc5-$v $(date -u +%FT%TZ)"
	grep BUILT "$R/build-v74rc5-$v.log" || { echo "build v74rc5-$v failed"; exit 1; }
done
for v in lockdep prod; do
	echo "$v $(gdb -q -batch "$A/vmlinux-$v" \
		-ex 'p/x &((struct task_struct *)0)->pi_lock' \
		-ex 'p/x &((struct rq *)0)->__lock' | tr '\n' ' ')"
done > "$R/struct-offsets.txt"
cat "$R/struct-offsets.txt"
echo "=== START perf $(date -u +%FT%TZ) ==="
bash "$H/perf_tools/build_perf.sh" "$P" > "$R/perf-build-driver.log" 2>&1 || {
	tail -30 "$R/perf-build-driver.log"; exit 1; }
tail -1 "$R/perf-build-driver.log"
bash "$H/perf_tools/build_initramfs.sh" "$P/perf" "$P" > "$R/initramfs-build.log" 2>&1 || {
	tail -30 "$R/initramfs-build.log"; exit 1; }
tail -4 "$R/initramfs-build.log"
{
	echo "== $(date -u +%FT%TZ)"
	uname -r
	grep PRETTY_NAME /etc/os-release | cut -d'"' -f2
	qemu-system-x86_64 --version | head -1
	gcc --version | head -1
	clang --version | head -1
	gdb --version | head -1
	busybox | head -1
	pahole --version
	"$P/perf" version
} > "$R/vm-env.txt" 2>&1
cat "$R/vm-env.txt"
echo "=== P3_5_PREPARED ==="
