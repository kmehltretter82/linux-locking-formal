#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Run range_tree_kunit.c in a kernel with tools/testing/kunit/kunit.py.
# A separate worktree gets the test file plus a Kconfig entry and a Makefile
# line; the worktrees used for the P3 kernels stay untouched.
# With a third argument, that upstream fix (a diff from mutants/) is first
# reverted in range_tree.c, to check that the tests notice.
# usage: run_kunit_vm.sh <name: v74rc5|slab94fa> <config: default|rt> [mutants/<fix>.diff]
set -euo pipefail
W=$HOME/p3
name=$1 cfg=$2 revert=${3:-}
K=$(cd "$(dirname "$0")" && pwd)
tag=$name${revert:+-revert-$(basename "$revert" .diff)}
SRC=$W/src-$tag-kunit
OUT=$W/results/p3.3-kunit/$tag-$cfg
mkdir -p "$OUT"
if [[ ! -d $SRC ]]; then
	git -C "$W/linux" worktree add --detach "$SRC" "$(git -C "$W/src-$name" rev-parse HEAD)" >/dev/null
	python3 - "$SRC/kernel/bpf/Kconfig" "$K/Kconfig.fragment" <<'PY'
import sys
p, frag = sys.argv[1], open(sys.argv[2]).read()
s = open(p).read()
end = 'endmenu # "BPF subsystem"'
assert s.count(end) == 1
open(p, "w").write(s.replace(end, frag + end))
PY
	echo 'obj-$(CONFIG_BPF_RANGE_TREE_KUNIT_TEST) += range_tree_kunit.o' >> "$SRC/kernel/bpf/Makefile"
	[[ -z $revert ]] || git -C "$SRC" apply -R "$K/$revert"
fi
cp "$K/range_tree_kunit.c" "$SRC/kernel/bpf/"
git -C "$SRC" diff > "$W/results/p3.3-kunit/$tag-tree.diff"
git -C "$SRC" status --short >> "$W/results/p3.3-kunit/$tag-tree.diff"
mkdir -p "$OUT/kunitconfig"
cp "$K/kunitconfig.$cfg" "$OUT/kunitconfig/.kunitconfig"
cd "$SRC"
python3 tools/testing/kunit/kunit.py run --arch=x86_64 --jobs="$(nproc)" \
	--build_dir="$W/build/kunit-$tag-$cfg" --kunitconfig="$OUT/kunitconfig" \
	--timeout=300 bpf_range_tree > "$OUT/kunit.log" 2>&1 && rc=0 || rc=$?
cp "$W/build/kunit-$tag-$cfg/.config" "$OUT/config"
grep -E "CONFIG_(PREEMPT_RT|KASAN|UBSAN|BPF_RANGE_TREE_KUNIT_TEST)=" "$OUT/config" || true
tail -6 "$OUT/kunit.log"
exit $rc
