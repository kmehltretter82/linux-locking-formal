#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Build perf from the v7.4-rc5 worktree of vm_setup.sh, with its BPF skeletons
# (off_cpu.bpf.c, kwork_top.bpf.c) and libtraceevent (perf kwork needs it).
# perf finds its Python interpreter, which generates the PMU event tables,
# through python3-config (python3-dev); NO_PYTHON_MODULE=1 leaves out only the
# Python binding.
# usage: build_perf.sh <outdir>
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
readonly W=$HOME/p3
readonly KSRC=$W/src-v74rc5
OUT=$1
O=$W/build/perf
sudo apt-get install -y -qq --no-install-recommends \
	libtraceevent-dev libdw-dev libnuma-dev liblzma-dev python3-dev >/dev/null
mkdir -p "$O" "$OUT"
make -C "$KSRC/tools/perf" O="$O" NO_PYTHON_MODULE=1 NO_LIBPERL=1 NO_LIBUNWIND=1 NO_SLANG=1 \
	-j"$(nproc)" > "$OUT/perf-build.log" 2>&1 || { tail -40 "$OUT/perf-build.log"; exit 1; }
"$O/perf" version --build-options | tee "$OUT/perf-build-options.txt"
grep -Eq 'bpf_skel(etons)?: +\[ on' "$OUT/perf-build-options.txt" || { echo "perf without BPF skeletons"; exit 1; }
grep -Eq 'libtraceevent: +\[ on' "$OUT/perf-build-options.txt" || { echo "perf without libtraceevent"; exit 1; }
cp "$O/perf" "$OUT/perf"
# The BPF sources compiled into this perf, and the lines P3.5 relies on.
(cd "$KSRC" && sha256sum tools/perf/util/bpf_skel/off_cpu.bpf.c tools/perf/util/bpf_skel/kwork_top.bpf.c) \
	> "$OUT/perf-bpf-sources.sha256"
{
	echo "== off_cpu.bpf.c: can_record() and the task-storage create in off_cpu_stat()"
	grep -n 'PF_KTHREAD\|TASK_INTERRUPTIBLE\|TASK_UNINTERRUPTIBLE\|BPF_LOCAL_STORAGE_GET_F_CREATE\|SEC("tp_btf' \
		"$KSRC/tools/perf/util/bpf_skel/off_cpu.bpf.c"
	echo "== kwork_top.bpf.c: the task-storage create in on_sched_in()"
	grep -n 'BPF_LOCAL_STORAGE_GET_F_CREATE\|SEC("tp_btf\|BPF_F_NO_PREALLOC' \
		"$KSRC/tools/perf/util/bpf_skel/kwork_top.bpf.c"
} > "$OUT/perf-source-facts.txt"
cat "$OUT/perf-source-facts.txt"
echo "=== PERF_BUILT $("$O/perf" version) ==="
