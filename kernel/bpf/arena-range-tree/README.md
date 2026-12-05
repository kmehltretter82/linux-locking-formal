# The BPF arena's range_tree and page lifecycle

Status: mainline at v7.4-rc5, as modelled. That includes Yuan Chen's
3941710a504a and b51b058999e0, which make range_tree_clear() and
range_tree_set() allocate before they change the tree. The KUnit tests
are a candidate and were not sent.

kernel/bpf/range_tree.c keeps the free slots of a BPF arena as intervals
in two augmented rbtrees, one by address and one by size, and allocates
its nodes with kmalloc_nolock(), which can fail in any context. The C
methods take the file as it is in v7.4-rc5 (`kernel_v74rc5/`, unmodified,
with lib/rbtree.c and the headers it needs) and run it on every input up
to a small size, CBMC symbolically and clang with ASan and UBSan
concretely. The TLA+ model is the arena around it: a slot goes from free
through reserved, page allocated and mapped to unmapped and released,
and every step may fail. `BrokenRollback = TRUE` leaves out the rollback
of the range when the page allocation fails.

Tree: v7.4-rc5 (fe6ff8d5d675).
[`docs/SOURCE-CORRESPONDENCE.md`](../../../docs/SOURCE-CORRESPONDENCE.md)
section 2 maps the harnesses to range_tree.c.

| Method | Directory | What it covers |
|---|---|---|
| CBMC | [`cbmc/`](cbmc/) | `range_tree_harness.c`: a model of the algorithm, one operation from every bitmap of 8 slots; `kernel_range_tree_cbmc.c`: the unmodified range_tree.c over semantic tree shims, every bitmap of 5 slots and every operation, as 1,152 CBMC runs (`run_kernel_cbmc_matrix.py`) |
| Differential | [`differential/`](differential/) | the unmodified range_tree.c and lib/rbtree.c against a bitmap, every bitmap of 8 slots and every operation, with and without allocation failure |
| KUnit | [`kunit/`](kunit/kernel/README.md) | six cases taken from the counterexamples, on the host and as an in-kernel KUnit suite |
| TLA+ (TLC) | [`tla/`](tla/README.md) | `BpfArenaLifecycle`, 2 configurations |
| Lean 4 | [`IntervalAlgebra.lean`](../../../proofs/lean/IntervalAlgebra.lean) | why a clear at the start of the interval a find returned never splits it, and why the u32 arithmetic cannot wrap under arena.c's limit |

## Findings

| Finding | Shown by |
|---|---|
| The intervals stay valid, disjoint and maximally merged, they match the bitmap, range_tree_find() returns the best fit, an -ENOMEM leaves the tree as it was, and a clear right after a find allocates nothing | CBMC: 363 properties of the model, 809,050 of the unmodified file (346 of them unwinding assertions); differential: 38,912 cases, no leak |
| Without the allocate-first fixes an -ENOMEM leaves the tree changed: each of two KUnit cases fails exactly when its fix is reverted | KUnit with 3941710a504a or b51b058999e0 reverted, in the kernel and on the host |
| Allocating a node up front, as patch 1 of the RFC v3 series did, fails at memory.max where a clear right after a find needs no allocation at all | CBMC negative control `TEST_V3_PREALLOC_BUG`; KUnit `range_tree_test_find_then_clear_zero_alloc` |
| range_tree_set() computes start - 1 and last + 1 in u32 without a check. arena.c keeps it safe by limiting an arena to 4 GiB. | CBMC negative control `TEST_U32_WRAPAROUND` |
| The KUnit suite passes on v7.4-rc5 and on the slab merge point 94fa741f6811, with and without PREEMPT_RT | [KUnit results](../../locking/rt-spin-trylock/qemu/results-20261204/p3.3-kunit/README.md) |
| In the lifecycle model no range or page is lost and no slot is mapped while its range is free or its page is gone; without the rollback a range is lost | `Cfg_BpfArenaLifecycleSafe`, `Cfg_BpfArenaBrokenRollback` |

## Not modelled

CBMC does not see lib/rbtree.c with its tagged pointers: the matrix
runs over shims that keep the tree semantics, and the actual rbtree code
is covered by the differential test only. The bounds are 8 slots for the
algorithm model and the differential test and 5 for the unmodified file.
The lifecycle model has two slots and no concurrency between them.
