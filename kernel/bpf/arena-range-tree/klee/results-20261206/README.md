# P2.5 Symbolic Verification of Unmodified `v7.4-rc5` `range_tree.c` + Tagged-Pointer `lib/rbtree.c` (2026-12-06)

Tree: Linux `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`).
Unmodified kernel sources under verification (`kernel/bpf/arena-range-tree/kernel_v74rc5/`, zero tree shim):

- `kernel/bpf/range_tree.c` (SHA-256 `2ad154df...`)
- `kernel/bpf/range_tree.h` (`e66dac42...`)
- `lib/rbtree.c` (`3bc417b0...`, unmodified kernel RB-tree using `__rb_parent_color` lowest-bit pointer tagging)
- `include/linux/rbtree.h`, `rbtree_types.h`, `rbtree_augmented.h`, `interval_tree_generic.h`

## 1. KLEE 3.1 Verification Results

Harness: [`../kernel_range_tree_klee.c`](../kernel_range_tree_klee.c), runner [`../run_klee_verify.py`](../run_klee_verify.py), executed inside `klee/klee:3.1` (LLVM 13.0.1, Clang 13.0.1) on GCP `p25-cbmc-20261206` (32 vCPU, 125 GiB RAM).

For every reachable initial bitmap of `UNIVERSE` slots, the harness explores all operations (`range_tree_clear`, `range_tree_set`, `range_tree_find` + `range_tree_clear`), all `(start, len)` bounds, and both allocation-succeeds and `-ENOMEM` injection outcomes, checking:

1. Exact bitmap correspondence (`covered[p] == ref[p]`) and canonical maximally merged non-overlapping intervals (`prev_last + 1 < cur_start`).
2. Full red-black tree structural invariants on both `it_root` and `range_size_root`: root is black, no red-red parent-child pair, equal black-height on all root-to-leaf paths, exact `rb_parent()` back-links through tagged `__rb_parent_color`, BST key ordering, exact `__rn_subtree_last` augmentation, and exact `rb_leftmost` cache.
3. Independent best-fit oracle on `range_tree_find()` (iff-existence, set membership, minimal fitting interval size) and zero-allocation invariant on `find -> clear`.
4. Exact `-ENOMEM` rollback (`covered[p] == pre_op_ref[p]`, zero memory leak across `range_tree_destroy()`).

| Run | Archive | Initial bitmaps | Max RB nodes | Partitioned? | Completed paths | Partially completed paths | LLVM instructions | Errors | Wall time |
|---|---|---:|---:|---|---:|---:|---:|---:|---:|
| `UNIVERSE=5` + 4 negative controls | [`klee-u5-summary.json`](klee-u5-summary.json) | 32 (all 5-bit) | 3 | No (single symbolic `init_mask`) | 1,054 | **0** | 2,289,165 | **0** | 181.14 s |
| `UNIVERSE=8` | [`klee-u8-summary.json`](klee-u8-summary.json) | 256 (all 8-bit) | 5 | Yes (256 masks, 24 workers) | 18,559 | **0** | 61,034,773 | **0** | 207.64 s (max case 26.4 s) |

### Negative Controls (`klee-u5-summary.json`)

All four negative controls triggered their exact expected assertion on the unmodified kernel sources:

| Control | Compile defines | Expected assertion substring | Result | Time |
|---|---|---|---|---:|
| `neg_broken_find` | `UNIVERSE=5 TEST_OP=2 TEST_BROKEN_FIND=1` | `kernel_best_fit_oracle` | `EXPECTED_VIOLATION_CAUGHT` (`test000004.assert.err`) | 0.65 s |
| `neg_u32_wrap` | `UNIVERSE=5 TEST_U32_WRAPAROUND=1` | `u32_wraparound_corruption` | `EXPECTED_VIOLATION_CAUGHT` (`test000001.assert.err`) | 0.12 s |
| `neg_v3_prealloc` | `UNIVERSE=5 TEST_OP=2 TEST_V3_PREALLOC_BUG=1` | `kmalloc_calls == 0` | `EXPECTED_VIOLATION_CAUGHT` (`test000003.assert.err`) | 0.57 s |
| `neg_broken_rollback` | `UNIVERSE=5 TEST_OP=0 TEST_BROKEN_ROLLBACK=1` | `covered[p] == ref[p]` | `EXPECTED_VIOLATION_CAUGHT` (`test000012.assert.err`) | 9.24 s |

## 2. Diagnosis of CBMC 6.10.0 and ESBMC 8.8.0 Scaling Limits on Tagged Pointers

Before adopting KLEE 3.1 for the real-rbtree check, direct symbolic execution of unmodified `lib/rbtree.c` was attempted with CBMC 6.10.0 (`run_kernel_cbmc_matrix.py --real-rbtree` on `p25-cbmc-20261206`, 125 GiB RAM) and ESBMC 8.8.0:

- CBMC completed 199 of 1,152 `UNIVERSE=5` cases (single-interval/empty bitmaps `mask=0..4`, 235,356 properties, 0 failures; summary in [`cbmc-real-rbtree-summary.json`](cbmc-real-rbtree-summary.json)), then OOM-killed (`rc=-9`, 43.3–64.7 GiB RSS per worker) on the very first 2-interval bitmap (`mask=5, op=1, start=1, len=2`).
- Root cause confirmed via `cbmc --show-points-to-sets --json-ui` on `((unsigned long)&a | 1) & ~3`: CBMC's pointer analysis loses constant-offset tracking across integer-cast bitmasking (`object_descriptor(integer_address, unknown)` + `object_descriptor(a, unknown)`), collapsing struct field sensitivity into nested `byte_extract_little_endian` / `byte_update_little_endian` formulas across `rb_parent()` and `__range_it_augment_propagate()` loops.
- Tight unwinding bounds, `--paths lifo`, `--symex-cache-dereferences`, `--no-array-field-sensitivity`, and ESBMC 8.8.0 (`--boolector`, `--z3 --smt-during-symex`, `--incremental-bmc`) exhibited the same symbolic-execution blowup at the tagged-pointer augmentation loops.
- KLEE 3.1 maps concrete heap/pool objects to aligned 64-bit addresses, evaluating `rb_parent()`'s `(__rb_parent_color & ~3)` arithmetic natively without pointer-object splitting (`0` partially completed paths across all 256 `UNIVERSE=8` bitmaps, <30 MiB RSS per worker).

## 3. Epistemic Scope

- Bounded symbolic proof over all initial bitmaps up to `UNIVERSE=8` (up to 5 concurrent RB-tree nodes, exercising left/right rotations, color flips, `rb_erase_augmented` rebalancing, `__rn_subtree_last` propagation, and `rb_leftmost` updates) for one operation + `-ENOMEM` rollback on unmodified `v7.4-rc5` C sources.
- Does not replace unbounded inductive proofs (cf. Lean 4 `IntervalAlgebra.lean` for `u32` bounds and zero-split properties) and does not model concurrent callers (`range_tree` is serialized by `arena->lock` in `kernel/bpf/arena.c`).
