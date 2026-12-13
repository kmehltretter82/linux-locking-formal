#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# RFC v4 on an x86 KVM host (docs/RFC-V4-PLAN.md §4): the parts the local
# arm64 TCG runs cannot measure.
#
#   1. The RFC4 comparison (stock, refusal, cache-only) on rt-lockdep,
#      rt-prod (three repetitions) and nonrt, with the RV control.
#   2. Tail latency: FIFO timer sleepers under sustained consumption, the
#      RV monitor off, rt-prod, three repetitions per mode.
#   3. IRQ-off duration: the irqsoff tracer over the same workload on an
#      rt-prod kernel with CONFIG_IRQSOFF_TRACER (rt-irqsoff).
#   4. Old perf binaries: unmodified perf from the base tree and from v6.12,
#      perf record --off-cpu and perf kwork top -b (both tp_btf/sched_switch),
#      on stock and candidate kernels. The candidate does not mark
#      sched_switch, so this is the check the plan asks for before expanding
#      the scope there.
#
# launch_gcp.sh copies the repository subset to ~/rfc4/repo and runs this
# script; everything lands under ~/rfc4/results. Phases can be skipped with
# RFC4_SKIP="setup source build perf userspace run1 run2 run3 run4 arena";
# RFC4_KERNELS="stock cand" (default) selects which kernels "build" builds.
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm
readonly SLAB_BASE=c6e6bf9b097d69a06974b2f8b5400b33e1faeb31
readonly W=$HOME/rfc4
readonly REPO=$W/repo
readonly R=$REPO/kernel/locking/rt-spin-trylock/rfc-v4
readonly PT=$REPO/kernel/locking/rt-spin-trylock/qemu/perf_tools
readonly RES=$W/results
readonly JOBS=$(nproc)
mkdir -p "$RES"
stamp() { echo "=== $* $(date -u +%FT%TZ) ==="; }
skip() { [[ " ${RFC4_SKIP:-} " == *" $1 "* ]]; }

# RFC v4.1 (13 December): v7.4-rc6 with slab/for-next c6e6bf9b097d merged
# in (patches-v4.1/base-*.diff, a clean merge that brings mainline fixes such
# as "memcg: flush nr_charged_bytes when the obj stock trylock fails"), then
# the series as git-am patches. Stock gets the TEST-ONLY counters only.
GIT_ID=(-c user.name=rfc4 -c user.email=rfc4@localhost)
source_v41()
{
	local P=$R/patches-v4.1 k
	(cd "$P" && sha256sum -c SHA256SUMS) | tee "$RES/patches-sha256-check.txt"
	git -C "$W/linux" fetch -q --depth=1 torvalds tag v7.4-rc6 || { echo "v7.4-rc6 not reachable"; exit 1; }
	for k in stock cand; do
		[[ -d $W/src-$k ]] || git -C "$W/linux" worktree add -q --detach "$W/src-$k" v7.4-rc6
		git -C "$W/src-$k" reset -q --hard v7.4-rc6 && git -C "$W/src-$k" clean -fdq
		git -C "$W/src-$k" apply --index "$P/base-slab-for-next-on-v7.4-rc6.diff" || { echo "base diff fails"; exit 1; }
		git "${GIT_ID[@]}" -C "$W/src-$k" commit -q -m "v7.4-rc6 + slab/for-next c6e6bf9b097d"
		[[ $(git -C "$W/src-$k" rev-parse HEAD^{tree}) == "$(sed -n 's/.*(tree \([0-9a-f]*\)).*/\1/p' "$P/BASE.txt")" ]] ||
			{ echo "base tree mismatch"; exit 1; }
	done
	git -C "$W/src-cand" tag -f v41-base >/dev/null
	git "${GIT_ID[@]}" -C "$W/src-cand" am -q "$P"/000[1-6]-*.patch || { echo "series does not apply"; exit 1; }
	git "${GIT_ID[@]}" -C "$W/src-stock" am -q "$P"/0005-*.patch "$P"/0006-*.patch ||
		{ echo "stock counters do not apply"; exit 1; }
	# Stock has no restricted scope: every no-stock park is "other".
	perl -0pi -e 's/pk\(nolock_restricted\(\) \? PK_NOSTOCK_RESTRICTED :\s*PK_NOSTOCK_OTHER, nr_bytes\);/pk(PK_NOSTOCK_OTHER, nr_bytes);/' \
		"$W/src-stock/mm/memcontrol.c"
	! grep -q nolock_restricted "$W/src-stock/mm/memcontrol.c" || { echo "stock counter edit failed"; exit 1; }
	git "${GIT_ID[@]}" -C "$W/src-stock" commit -qam "stock: no restricted scope in the park counters"
	git -C "$W/src-cand" log --oneline v41-base..HEAD | tee "$RES/source.txt"
	echo "base tree $(git -C "$W/src-stock" rev-parse HEAD~3^{tree})" | tee -a "$RES/source.txt"
}

# R5 of REVIEW-20261213.md: every candidate patch builds on its own, RT
# (lockdep, so the new assertions compile) and non-RT.
bisect_build()
{
	local n c out
	for n in 1 2 3; do
		c=$(git -C "$W/src-cand" rev-list --reverse v41-base..HEAD | sed -n "${n}p")
		git -C "$W/linux" worktree add -q --detach "$W/src-bisect" "$c" 2>/dev/null ||
			git -C "$W/src-bisect" checkout -q --detach "$c"
		for v in rt-lockdep nonrt; do
			out=$W/build/bisect-$v
			mkdir -p "$out"; cp "$(seed_config "$v")" "$out/.config"
			case $v in
			rt-lockdep) "$W/src-bisect/scripts/config" --file "$out/.config" --enable PREEMPT_RT \
				--enable PROVE_LOCKING --enable DEBUG_RT_MUTEXES --enable DEBUG_ATOMIC_SLEEP --enable MEMCG ;;
			nonrt) "$W/src-bisect/scripts/config" --file "$out/.config" --disable PREEMPT_RT --enable MEMCG ;;
			esac
			make -C "$W/src-bisect" O="$out" ARCH=x86 LLVM=1 olddefconfig >/dev/null 2>&1
			if make -C "$W/src-bisect" O="$out" ARCH=x86 LLVM=1 -j"$JOBS" vmlinux >"$out/build.log" 2>&1; then
				echo "BISECT patch $n $v OK warnings=$(grep -c 'warning:' "$out/build.log")"
			else
				echo "BISECT patch $n $v FAILED"; grep -m5 'error:' "$out/build.log"
			fi
		done
	done | tee "$RES/bisect-build.txt"
}

if ! skip setup; then
	stamp SETUP
	sudo apt-get update -qq
	sudo apt-get install -y -qq --no-install-recommends \
		build-essential git ca-certificates curl bc flex bison libssl-dev \
		libelf-dev dwarves clang clang-20 llvm lld pkg-config libbpf-dev zlib1g-dev \
		libzstd-dev libcap-dev qemu-system-x86 qemu-utils gdb busybox-static \
		cpio python3 zstd e2fsprogs \
		libtraceevent-dev libdw-dev libnuma-dev liblzma-dev python3-dev >/dev/null
	sudo chmod 666 /dev/kvm
	{
		uname -a
		grep PRETTY_NAME /etc/os-release | cut -d'"' -f2
		qemu-system-x86_64 --version | head -1
		clang --version | head -1
		gcc --version | head -1
		pahole --version
		dpkg -l libbpf-dev busybox-static | awk '/^ii/ {print $2, $3}'
		echo "nproc=$(nproc)"
		grep -m1 "model name" /proc/cpuinfo
	} > "$RES/vm-env.txt" 2>&1
	cat "$RES/vm-env.txt"
fi

if ! skip source; then
	stamp SOURCE
	if [[ ! -d $W/linux/.git ]]; then
		git init -q "$W/linux"
		git -C "$W/linux" remote add slab https://git.kernel.org/pub/scm/linux/kernel/git/vbabka/slab.git
		git -C "$W/linux" remote add next https://git.kernel.org/pub/scm/linux/kernel/git/next/linux-next.git
		git -C "$W/linux" remote add torvalds https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git
	fi
	if [[ ${RFC4_SERIES:-v4.0} == v4.1 ]]; then
		source_v41
	else
	git -C "$W/linux" fetch -q --depth=1 slab "$SLAB_BASE" ||
		git -C "$W/linux" fetch -q --depth=1 next "$SLAB_BASE" || { echo "base not reachable"; exit 1; }
	for k in stock cand; do
		[[ -d $W/src-$k ]] || git -C "$W/linux" worktree add -q --detach "$W/src-$k" "$SLAB_BASE"
	done
	(cd "$R/patches" && sha256sum -c SHA256SUMS) | tee "$RES/patches-sha256-check.txt"
	# Always start both trees from the base, so a re-copied diff wins. Both
	# get the TEST-ONLY 0005 counters (objcg credit parked when
	# trylock_stock() fails, and pulled back); the candidate also gets the
	# proposal, combined.diff.
	for k in stock cand; do
		git -C "$W/src-$k" reset -q --hard "$SLAB_BASE" && git -C "$W/src-$k" clean -fdq
	done
	git -C "$W/src-cand" apply --index "$R/patches/combined.diff" || { echo "combined.diff does not apply"; exit 1; }
	for k in stock cand; do
		git -C "$W/src-$k" apply --index "$R/patches/0005-TEST-ONLY-memcg-park-counters.diff" ||
			{ echo "0005 does not apply to $k"; exit 1; }
	done
	git -C "$W/src-cand" diff --cached --stat | tail -1 | tee "$RES/source.txt"
	echo "base $(git -C "$W/src-stock" rev-parse HEAD)" | tee -a "$RES/source.txt"
	fi
	# Old perf: an unmodified release whose off-cpu and kwork-top programs
	# create task storage at sched_switch, as users run it today.
	if [[ ! -d $W/src-v612 ]]; then
		git -C "$W/linux" fetch -q --depth=1 torvalds tag v6.12 &&
			git -C "$W/linux" worktree add -q --detach "$W/src-v612" v6.12 ||
			echo "v6.12 not available: old-perf series skipped"
	fi
fi

seed_config()
{
	case $1 in
	rt-lockdep) echo "$REPO/kernel/locking/rt-spin-trylock/qemu/results-20261206/p3.7/kernels/config-v74rc5p37-lockdep" ;;
	rt-prod|rt-irqsoff) echo "$REPO/kernel/locking/rt-spin-trylock/qemu/results-20261204/kernels/config-v74rc5-prod" ;;
	nonrt) echo "$REPO/kernel/locking/rt-spin-trylock/mark-cost/results-20261206/config-host-nrt-base" ;;
	esac
}

build_kernel()
{
	local k=$1 v=$2 src=$W/src-$1 out=$W/build/$1-$2
	mkdir -p "$out" "$W/art-$k"
	cp "$(seed_config "$v")" "$out/.config"
	"$src/scripts/config" --file "$out/.config" \
		--enable 64BIT --enable SMP --enable BLK_DEV_INITRD --enable RD_GZIP \
		--enable BPF_SYSCALL --enable BPF_JIT --enable BPF_JIT_ALWAYS_ON \
		--enable BPF_EVENTS --enable PERF_EVENTS --enable CGROUPS --enable MEMCG \
		--enable CGROUP_BPF --enable CGROUP_SCHED --enable FAIR_GROUP_SCHED \
		--enable CFS_BANDWIDTH --disable DEBUG_INFO_NONE --enable DEBUG_INFO \
		--enable DEBUG_INFO_DWARF5 --enable DEBUG_INFO_BTF --enable FTRACE \
		--enable TRACING --enable DEBUG_FS --enable SCHEDSTATS --enable SCHED_TRACER \
		--enable DEVTMPFS --enable DEVTMPFS_MOUNT --enable TMPFS \
		--enable SERIAL_8250 --enable SERIAL_8250_CONSOLE --enable VIRTIO_PCI \
		--enable RV --enable RV_REACTORS --enable RV_REACT_PRINTK \
		--set-str LOCALVERSION "-rfc4-$k-$v"
	case $v in
	rt-lockdep)
		"$src/scripts/config" --file "$out/.config" --enable PREEMPT_RT \
			--enable DEBUG_SPINLOCK --enable DEBUG_LOCK_ALLOC --enable PROVE_LOCKING \
			--enable DEBUG_RT_MUTEXES --enable DEBUG_ATOMIC_SLEEP \
			--enable RV_MON_NOLOCK_SLOWPATH ;;
	rt-prod|rt-irqsoff)
		"$src/scripts/config" --file "$out/.config" --enable PREEMPT_RT \
			--disable DEBUG_SPINLOCK --disable DEBUG_LOCK_ALLOC --disable PROVE_LOCKING \
			--disable DEBUG_RT_MUTEXES --disable DEBUG_ATOMIC_SLEEP \
			--enable RV_MON_NOLOCK_SLOWPATH
		[[ $v == rt-irqsoff ]] && "$src/scripts/config" --file "$out/.config" --enable IRQSOFF_TRACER ;;
	nonrt)
		"$src/scripts/config" --file "$out/.config" --disable PREEMPT_RT \
			--enable PREEMPT --disable DEBUG_SPINLOCK --disable DEBUG_LOCK_ALLOC \
			--disable PROVE_LOCKING --disable DEBUG_RT_MUTEXES --disable DEBUG_ATOMIC_SLEEP ;;
	esac
	make -C "$src" O="$out" ARCH=x86 LLVM=1 olddefconfig >"$out/config.log" 2>&1
	local want
	case $v in
	rt-lockdep) want="PREEMPT_RT=y PROVE_LOCKING=y DEBUG_RT_MUTEXES=y" ;;
	rt-prod) want="PREEMPT_RT=y PROVE_LOCKING=n DEBUG_RT_MUTEXES=n IRQSOFF_TRACER=n" ;;
	rt-irqsoff) want="PREEMPT_RT=y PROVE_LOCKING=n IRQSOFF_TRACER=y" ;;
	nonrt) want="PREEMPT_RT=n PROVE_LOCKING=n" ;;
	esac
	[[ $k == cand && $v == rt-* ]] && want+=" RV_MON_NOLOCK_SLOWPATH=y"
	for kv in $want; do
		local o=${kv%=*} e=${kv#*=} got
		got=$(grep "^CONFIG_$o=" "$out/.config" | cut -d= -f2)
		[[ ${got:-n} == "$e" ]] || { echo "VARIANT CONFIG MISMATCH $k-$v $o=${got:-n} want $e"; return 3; }
	done
	stamp "BUILD $k-$v"
	make -C "$src" O="$out" ARCH=x86 LLVM=1 -j"$JOBS" bzImage >"$out/build.log" 2>&1 ||
		{ tail -40 "$out/build.log"; return 1; }
	echo "$k-$v warnings=$(grep -c 'warning:' "$out/build.log")"
	cp "$out/arch/x86/boot/bzImage" "$W/art-$k/bzImage-$v"
	cp "$out/vmlinux" "$W/art-$k/vmlinux-$v"
	cp "$out/.config" "$RES/config-$k-$v"
}

if ! skip bisect && [[ ${RFC4_SERIES:-v4.0} == v4.1 ]]; then
	stamp BISECT
	bisect_build
fi

if ! skip build; then
	for k in ${RFC4_KERNELS:-stock cand}; do
		for v in ${RFC4_VARIANTS:-rt-prod rt-lockdep nonrt rt-irqsoff}; do
			build_kernel "$k" "$v" || exit 1
		done
	done
	(cd "$W" && sha256sum art-*/bzImage-*) | tee "$RES/kernels.sha256"
fi

build_perf()
{
	local name=$1 src=$2 out=$W/perf-$1
	stamp "PERF $name"
	# Not $out/build: build_initramfs.sh deletes that as its staging root.
	rm -rf "$out"; mkdir -p "$out/obj"
	make -C "$src/tools/perf" O="$out/obj" -j"$JOBS" \
		NO_PYTHON_MODULE=1 NO_LIBPERL=1 NO_LIBUNWIND=1 NO_SLANG=1 \
		>"$out/perf-build.log" 2>&1 || { tail -40 "$out/perf-build.log"; return 1; }
	"$out/obj/perf" version --build-options >"$out/perf-build-options.txt"
	grep -Eq 'bpf_skel(etons)?: +\[ on' "$out/perf-build-options.txt" || { echo "perf-$name without BPF skeletons"; return 1; }
	grep -Eq 'libtraceevent: +\[ on' "$out/perf-build-options.txt" || { echo "perf-$name without libtraceevent"; return 1; }
	cp "$out/perf-build-options.txt" "$RES/perf-build-options-$name.txt"
	(cd "$src" && sha256sum tools/perf/util/bpf_skel/off_cpu.bpf.c tools/perf/util/bpf_skel/kwork_top.bpf.c) \
		>"$RES/perf-bpf-sources-$name.sha256"
	grep -n 'BPF_LOCAL_STORAGE_GET_F_CREATE\|SEC("tp_btf' \
		"$src/tools/perf/util/bpf_skel/off_cpu.bpf.c" "$src/tools/perf/util/bpf_skel/kwork_top.bpf.c" \
		>"$RES/perf-bpf-create-sites-$name.txt" || true
	bash "$PT/build_initramfs.sh" "$out/obj/perf" "$out" >"$out/initramfs.log" 2>&1 ||
		{ tail -20 "$out/initramfs.log"; return 1; }
}

if ! skip perf; then
	build_perf base "$W/src-stock" || exit 1
	[[ -d $W/src-v612 ]] && { build_perf v612 "$W/src-v612" || echo "perf-v612 failed: series skipped"; }
fi

if ! skip userspace; then
	stamp USERSPACE
	RFC4_NATIVE=1 bash "$R/workload/build_userspace.sh" "$W/art-cand/vmlinux-rt-prod" "$W/userspace" ||
		{ echo "userspace build failed"; exit 1; }
	cp "$W/userspace/SHA256SUMS" "$RES/userspace.sha256"
	cp "$W/userspace/toolchain.txt" "$RES/userspace-toolchain.txt"
fi

INITRD=$W/userspace/initramfs.cpio.gz
export RFC4_QEMU=x86 RFC4_TIMEOUT=600
camp() { local k=$1 v=$2 out=$3; shift 3; bash "$R/workload/run_campaign.sh" "$k-$v" "$W/art-$k/bzImage-$v" "$INITRD" "$out" "$@"; }

if ! skip run1; then
	stamp "RUN1 comparison"
	O=$RES/rfc4
	export RFC4_ARGS="rfc4.secs=30 rfc4.pairs=4 rfc4.delete_every=16 rfc4.sleepers=4"
	camp stock rt-lockdep "$O" stock-norep:stock:0 stock-rep:stock:1 stock-fifotimer:stock:1:rfc4.sleeper_fifo=50
	camp cand rt-lockdep "$O" cached-norep:cached:0 cached-rep:cached:1 refusal-norep:refusal:0 \
		refusal-rep:refusal:1 cached-fifotimer:cached:1:rfc4.sleeper_fifo=50
	RFC4_ARGS="rfc4.secs=3 rfc4.pairs=4 rfc4.delete_every=16" \
		camp cand rt-lockdep "$O" rvctl-noguard:noguard:0:rfc4.trace=1 trace-cached:cached:1:rfc4.trace=1
	for r in 1 2 3; do
		camp stock rt-prod "$O" stock-norep-r$r:stock:0 stock-rep-r$r:stock:1
		camp cand rt-prod "$O" cached-norep-r$r:cached:0 cached-rep-r$r:cached:1 \
			refusal-norep-r$r:refusal:0 refusal-rep-r$r:refusal:1
	done
	camp cand rt-prod "$O" noguard-norep:noguard:0
	camp stock nonrt "$O" stock-norep:stock:0 stock-rep:stock:1
	camp cand nonrt "$O" stock-norep:stock:0 stock-rep:stock:1
	python3 "$R/workload/summarize.py" "$O" --json "$O/summary.json" --check >"$O/SUMMARY.md" 2>&1
	tail -3 "$O/SUMMARY.md"
	for log in "$O"/cand-rt-lockdep-rvctl-noguard.log "$O"/cand-rt-lockdep-trace-cached.log; do
		python3 "$REPO/tools/rv-monitors/replay_nolock_slowpath_trace.py" \
			--header "$W/src-cand/kernel/trace/rv/monitors/nolock_slowpath/nolock_slowpath.h" "$log" \
			>"$log.replay.txt" 2>&1
		tail -1 "$log.replay.txt"
	done
fi

if ! skip run2; then
	stamp "RUN2 tail latency"
	O=$RES/latency
	export RFC4_ARGS="rfc4.secs=60 rfc4.pairs=4 rfc4.delete_every=16 rfc4.sleepers=4 rfc4.sleeper_fifo=50 rfc4.sleep_us=1000 rfc4.rv=0"
	for r in 1 2 3; do
		camp stock rt-prod "$O" stock-r$r:stock:1
		camp cand rt-prod "$O" cached-r$r:cached:1 refusal-r$r:refusal:1
	done
	python3 "$R/workload/summarize.py" "$O" --json "$O/summary.json" --check >"$O/SUMMARY.md" 2>&1
	tail -3 "$O/SUMMARY.md"
fi

if ! skip run3; then
	stamp "RUN3 irqsoff"
	O=$RES/irqsoff
	export RFC4_ARGS="rfc4.secs=30 rfc4.pairs=4 rfc4.delete_every=16 rfc4.sleepers=4 rfc4.rv=0 rfc4.irqsoff=1"
	for r in 1 2 3; do
		camp stock rt-irqsoff "$O" stock-r$r:stock:1
		camp cand rt-irqsoff "$O" cached-r$r:cached:1 refusal-r$r:refusal:1
	done
	grep -H "RFC4_IRQSOFF" "$O"/*.log | tee "$O/irqsoff-max.txt"
	python3 "$R/workload/summarize.py" "$O" --json "$O/summary.json" --check >"$O/SUMMARY.md" 2>&1
	tail -3 "$O/SUMMARY.md"
fi

if ! skip run4; then
	stamp "RUN4 old perf"
	for perf in base v612; do
		[[ -f $W/perf-$perf/initramfs-perf-tools.cpio.gz ]] || continue
		for k in stock cand; do
			for vr in rt-prod:12 rt-lockdep:3 nonrt:6; do
				v=${vr%:*} n=${vr#*:}
				for tool in perf-offcpu perf-kwork; do
					o=$RES/perf/$perf/$k/$v-$tool
					mkdir -p "$o"
					python3 "$PT/run_x86_qemu.py" --accel kvm --variant "$v" --mode "$tool" \
						--runs "$n" --parallel 3 --dur 30 --timeout 150 --stall-timeout 12 \
						--artifacts "$W/art-$k" --initrd "$W/perf-$perf/initramfs-perf-tools.cpio.gz" \
						--outdir "$o" >"$o/campaign.log" 2>&1
					echo "perf=$perf kernel=$k variant=$v tool=$tool: $(tail -1 "$o/campaign.log")"
				done
			done
		done
	done | tee "$RES/perf-summary.txt"
fi

if ! skip arena; then
	stamp "Non-RT arena pressure"
	clang-20 --version >"$RES/arena-compiler.txt"
	bash "$R/vm/arena_nonrt.sh" >"$RES/arena-run.log" 2>&1 || { tail -20 "$RES/arena-run.log"; exit 1; }
fi

stamp DONE
echo CAMPAIGN_SUMMARY
