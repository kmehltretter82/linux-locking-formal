# P3.3: `range_tree` KUnit in the kernel — 2026-12-04

`runtime/kunit/kernel/range_tree_kunit.c` is an in-kernel port of the host
candidate `runtime/kunit/range_tree_kunit_candidate.c`. It includes
`kernel/bpf/range_tree.c` with `kmalloc_nolock()`/`kfree_nolock()` replaced
by wrappers that fail on demand and count live nodes, and with the global
functions renamed. `run_kunit_vm.sh` puts it into a separate worktree of
each revision, adds `CONFIG_BPF_RANGE_TREE_KUNIT_TEST` and a Makefile line
(`<name>-tree.diff`), and runs `tools/testing/kunit/kunit.py run
--arch=x86_64` in QEMU. Both configurations have `KASAN` and `UBSAN`; `rt`
also has `PREEMPT_RT` (`*/config`).

`range_tree.c` and `range_tree.h` are identical in `v74rc5` and `slab94fa`.

## Results

| Tree | Config | Result |
|---|---|---|
| `v74rc5` | default | 6 of 6 passed |
| `v74rc5` | rt | 6 of 6 passed |
| `slab94fa` | default | 6 of 6 passed |
| `slab94fa` | rt | 6 of 6 passed |
| `v74rc5` with 3941710a504a reverted | default | 5 passed; `range_tree_test_clear_enomem_rollback` failed |
| `v74rc5` with b51b058999e0 reverted | default | 5 passed; `range_tree_test_set_enomem_keeps_inner_range` failed |

The reverted fixes are the upstream commits that pre-allocate before
modifying the tree (`runtime/kunit/kernel/mutants/`):

- 3941710a504a "bpf: Fix range_tree_clear inconsistency on kmalloc_nolock
  failure in arena"
- b51b058999e0 "bpf: Fix range_tree_set inconsistency on kmalloc_nolock
  failure in arena"

`first-run-5-cases/` is the first run, with the five cases of the original
candidate: 5 of 5 passed in all four configurations. The revert check then
showed that none of the five notices a missing b51b058999e0:
`range_tree_test_set_enomem_rollback` sets [3, 4] where nothing is set, so
the pre-fix clear removes nothing. The candidate's header had claimed that
case for it. `range_tree_test_set_enomem_keeps_inner_range` was added
(set [3, 4] over {[0, 1], [3, 3], [6, 7]} without memory must keep [3, 3]),
to the kernel port and to the host candidate. The host candidate shows the
same pattern against the same two reverted copies of `range_tree.c` (clang
ASan/UBSan, macOS): reverting 3941710a504a fails
`test_clear_enomem_rollback`; reverting b51b058999e0 passes the five
original tests and fails only the new one.

Harness hashes: `harness.sha256`.
