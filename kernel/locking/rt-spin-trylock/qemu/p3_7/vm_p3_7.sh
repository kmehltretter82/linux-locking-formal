#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# P3.7 on v74rc5: the P3.2.2 /proc/lockdep capture again, on the P3.2.2
# lockdep configuration plus RT group scheduling, sched_ext and
# acpi-cpufreq with schedutil (p3_7/kernel-options.txt), with one more
# workload per boot (p3_7/init_p3_7.sh).
# usage: vm_p3_7.sh kernel | tools | smoke | graph | post
set -uo pipefail
W=$HOME/p3
H=$W/harness
P=$H/p3_7
A=$W/art/v74rc5p37
R=$W/results/p3.7
I=$W/art/p3-7
mkdir -p "$R"
die() { echo "=== P3_7_FAILED $* ==="; exit 1; }
run() {	# <outdir> <p37 workload> <runs> <qemu extra>
	python3 "$H/sched_switch/run_x86_qemu.py" --accel kvm --variant lockdep --mode lockdep-graph \
		--runs "$3" --parallel "$3" --dur 30 --timeout 600 --stall-timeout 60 --artifacts "$A" \
		--initrd "$I/initramfs-p3-7.cpio.gz" --outdir "$R/$1" \
		--append-extra "no_hash_pointers p37=$2" ${4:+--qemu-extra "$4"} > "$R/$1.out" 2>&1
	grep CAMPAIGN_SUMMARY "$R/$1.out"
}
case $1 in
kernel)
	# The unpatched v7.4-rc5 tree of P3.2.2 under its own name, so that
	# vm_build.sh puts the kernel in art/v74rc5p37.
	ln -sfn src-v74rc5 "$W/src-v74rc5p37"
	[[ $(git -C "$W/src-v74rc5p37" rev-parse HEAD) == fe6ff8d5d675c01793b9f051d16055dd4aa75244 ]] || die "tree"
	git -C "$W/src-v74rc5p37" status --porcelain > "$R/src-status.txt"
	/usr/bin/time -v bash "$H/vm_build.sh" v74rc5p37 lockdep "$P/kernel-options.txt" > "$R/build-kernel.log" 2>&1
	grep BUILT "$R/build-kernel.log" || { tail -30 "$R/build-kernel.log"; die kernel; }
	diff <(grep -v "^CONFIG_CC_VERSION_TEXT\|^CONFIG_GCC_VERSION\|^# Linux\|^CONFIG_LOCALVERSION=" "$H/results-20261205/p3.5/kernels/config-v74rc5-lockdep") \
	     <(grep -v "^CONFIG_CC_VERSION_TEXT\|^CONFIG_GCC_VERSION\|^# Linux\|^CONFIG_LOCALVERSION=" "$A/config-lockdep") \
		> "$R/config-vs-p3.2.2.diff"
	echo "config lines changed against P3.2.2: $(grep -c '^[<>]' "$R/config-vs-p3.2.2.diff")"
	;;
tools)
	sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends acpica-tools > /dev/null || die apt
	mkdir -p "$I"
	cp "$P/cpufreq-ssdt.dsl" "$I/"
	(cd "$I" && iasl cpufreq-ssdt.dsl > iasl.log 2>&1) || { cat "$I/iasl.log"; die iasl; }
	rm -rf "$W/build/scx"
	mkdir -p "$W/build/scx"
	make -C "$W/src-v74rc5/tools/sched_ext" O="$W/build/scx" VMLINUX_BTF="$A/vmlinux-lockdep" \
		-j"$(nproc)" scx_simple > "$R/build-scx.log" 2>&1 || { tail -30 "$R/build-scx.log"; die scx; }
	bash "$P/build_initramfs.sh" "$A/vmlinux-lockdep" "$W/build/scx/build/bin/scx_simple" "$I" \
		> "$R/build-initramfs.log" 2>&1 || { tail -30 "$R/build-initramfs.log"; die initramfs; }
	tail -6 "$R/build-initramfs.log"
	{ iasl -v | head -2; clang --version | head -1; busybox | head -1; } > "$R/tools-versions.txt" 2>&1
	;;
smoke)
	# One short boot per workload: does each one do what it should?  Not counted.
	for w in rtg scx sugov; do
		x=""; [[ $w == sugov ]] && x="-acpitable file=$I/cpufreq-ssdt.aml"
		run "smoke-$w" "$w" 1 "$x"
		grep -h "^P37\|CPU_MAX\|FAILED" "$R/smoke-$w/boot-01.log" | head -20
	done
	;;
graph)
	sha256sum "$A/bzImage-lockdep" "$I/initramfs-p3-7.cpio.gz" "$I/cpufreq-ssdt.aml" > "$R/inputs-graph.sha256"
	run graph-base base 2 ""
	run graph-rtg rtg 2 ""
	run graph-scx scx 2 ""
	run graph-sugov sugov 2 "-acpitable file=$I/cpufreq-ssdt.aml"
	;;
post)
	for d in "$R"/graph-*/; do
		for log in "$d"boot-*.log; do
			b=${log%.log}
			mkdir -p "$b"
			python3 "$H/extract_serial_files.py" "$log" "$b" > "$b/extract.log" 2>&1
			python3 "$H/lockdep_keymap.py" "$A/vmlinux-lockdep" "$b/proc-lockdep.raw" "$b/keymap.tsv" \
				> "$b/keymap.log" 2>&1
			python3 "$H/lockdep_closure.py" --lockdep "$b/proc-lockdep.raw" --keymap "$b/keymap.tsv" \
				--chains "$b/proc-lockdep_chains.raw" --outdir "$b/closure" > "$b/closure.log" 2>&1
			echo "$b: $(grep -h "^reflexive closure from the seeds" "$b/closure/summary.txt")"
		done
	done
	;;
*)
	die "unknown step $1" ;;
esac
echo "=== P3_7_DONE $1 ==="
