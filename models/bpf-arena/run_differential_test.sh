#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPBIN="$(mktemp /tmp/krt_diff.XXXXXX)"
trap 'rm -f "$TMPBIN"' EXIT
clang -O2 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$ROOT/models/bpf-arena/kernel_v74rc5/include" \
    -I "$ROOT/models/bpf-arena/shim" \
    -I "$ROOT/models/bpf-arena/kernel_v74rc5/kernel/bpf" \
    "$ROOT/models/bpf-arena/kernel_range_tree_diff.c" \
    -o "$TMPBIN"
"$TMPBIN"
