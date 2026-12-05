# In-kernel KUnit port of the `range_tree` candidate

`range_tree_kunit.c` runs the cases of `../range_tree_kunit_candidate.c` as
KUnit tests inside a kernel. It includes `kernel/bpf/range_tree.c` with
`kmalloc_nolock()`/`kfree_nolock()` replaced by wrappers that fail on demand
and count live nodes, and with the six global `range_tree` functions renamed.

`run_kunit_vm.sh <tree> <default|rt> [mutants/<fix>.diff]` copies the file
into a separate worktree of a pinned revision, adds
`CONFIG_BPF_RANGE_TREE_KUNIT_TEST` (`Kconfig.fragment`) and a Makefile line,
and runs `tools/testing/kunit/kunit.py run --arch=x86_64` with
`kunitconfig.<config>` (KASAN and UBSAN; `rt` adds `PREEMPT_RT`). With a
third argument it first reverts that upstream fix in `range_tree.c`, to
check that a case fails without it.

Research candidate only: `docs/PLAN.md` gates any submission. Results:
[`p3.3-kunit/README.md`](../../../../locking/rt-spin-trylock/qemu/results-20261204/p3.3-kunit/README.md) of the phase 3 runs.
