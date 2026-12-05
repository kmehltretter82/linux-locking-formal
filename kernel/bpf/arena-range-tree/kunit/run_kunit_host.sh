#!/usr/bin/env bash
set -euo pipefail
M="$(cd "$(dirname "$0")/.." && pwd)"
TMPBIN="$(mktemp /tmp/kunit_rt.XXXXXX)"
trap 'rm -f "$TMPBIN"' EXIT
clang -O2 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$M/kernel_v74rc5/include" \
    -I "$M/shim" \
    -I "$M/kernel_v74rc5/kernel/bpf" \
    "$M/kunit/range_tree_kunit_candidate.c" \
    -o "$TMPBIN"
"$TMPBIN"
