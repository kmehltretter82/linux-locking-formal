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
| CBMC | [`cbmc/`](cbmc/) | `range_tree_harness.c`: a model of the algorithm, one operation from every bitmap of 8 slots; `kernel_range_tree_cbmc.c`: the unmodified `range_tree.c` over semantic tree shims, every bitmap of 5 slots and every operation, as 1,152 CBMC runs (`run_kernel_cbmc_matrix.py`) |
| KLEE 3.1 | [`klee/`](klee/results-20261206/README.md) | the unmodified `v7.4-rc5` `range_tree.c` **and** unmodified tagged-pointer `lib/rbtree.c` + kernel rbtree headers (no tree shim): all 32 five-slot bitmaps (unpartitioned, 1,054 paths + 4 negative controls) and all 256 eight-slot bitmaps (up to 5-node RB-trees, 18,559 paths, 0 partial paths) |
| Differential | [`differential/`](differential/) | the unmodified `range_tree.c` and `lib/rbtree.c` against a bitmap, every bitmap of 8 slots and every operation, with and without allocation failure |
| KUnit | [`kunit/`](kunit/kernel/README.md) | six cases taken from the counterexamples, on the host and as an in-kernel KUnit suite |
| TLA+ (TLC) | [`tla/`](tla/README.md) | `BpfArenaLifecycle`, 2 configurations |
| Lean 4 | [`IntervalAlgebra.lean`](../../../proofs/lean/IntervalAlgebra.lean) | why a clear at the start of the interval a find returned never splits it, and why the u32 arithmetic cannot wrap under `arena.c`'s limit |

## Findings

| Finding | Shown by |
|---|---|
| The intervals stay valid, disjoint and maximally merged, they match the bitmap, `range_tree_find()` returns the best fit, an `-ENOMEM` leaves the tree as it was, a clear right after a find allocates nothing, and both dual RB-trees (`it_root`, `range_size_root`) preserve root-black, no red-red, uniform black-height, `rb_parent()`, `__rn_subtree_last`, and `rb_leftmost` invariants | CBMC: 363 properties of the model, 809,050 of unmodified `range_tree.c` over semantic shims (346 unwinding assertions); KLEE 3.1 on unmodified `range_tree.c` + tagged-pointer `lib/rbtree.c`: 1,054 paths (`U=5`, 4/4 negative controls caught) and 18,559 paths (`U=8`, 256 masks, 0 partial paths, 61.0M LLVM instrs); differential: 38,912 cases, no leak |
| Without the allocate-first fixes an `-ENOMEM` leaves the tree changed: each of two KUnit cases fails exactly when its fix is reverted | KUnit with `3941710a504a` or `b51b058999e0` reverted, in the kernel and on the host; KLEE `neg_broken_rollback` |
| Allocating a node up front, as patch 1 of the RFC v3 series did, fails at `memory.max` where a clear right after a find needs no allocation at all | CBMC & KLEE negative control `TEST_V3_PREALLOC_BUG`; KUnit `range_tree_test_find_then_clear_zero_alloc` |
| `range_tree_set()` computes `start - 1` and `last + 1` in `u32` without a check. `arena.c` keeps it safe by limiting an arena to 4 GiB. | CBMC & KLEE negative control `TEST_U32_WRAPAROUND` |
| The KUnit suite passes on `v7.4-rc5` and on the slab merge point `94fa741f6811`, with and without `PREEMPT_RT` | [KUnit results](../../locking/rt-spin-trylock/qemu/results-20261204/p3.3-kunit/README.md) |
| In the lifecycle model no range or page is lost and no slot is mapped while its range is free or its page is gone; without the rollback a range is lost | `Cfg_BpfArenaLifecycleSafe`, `Cfg_BpfArenaBrokenRollback` |

## Not modelled

CBMC 6.10.0 and ESBMC 8.8.0 lose constant-offset field sensitivity across `lib/rbtree.c`'s lowest-bit `__rb_parent_color` pointer tagging (`((unsigned long)p | color) & ~3`), causing symbolic-execution memory blowup on multi-interval trees (>64 GiB RSS on `mask=5`; 199 single-interval cases passed). The tagged-pointer `lib/rbtree.c` gap is closed symbolically by KLEE 3.1 (`klee/results-20261206/`), which evaluates aligned concrete pointer arithmetic natively up to 8 slots (5-node RB-trees). All C proofs remain bounded to 8 slots (5 slots for the CBMC shim matrix) and single-threaded (`arena->lock` serializes callers in `kernel/bpf/arena.c`). The lifecycle model has two slots and no concurrency between them.
