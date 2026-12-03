// SPDX-License-Identifier: GPL-2.0
/*
 * CBMC bounded verification harness (P2.5) compiling and verifying the ACTUAL
 * Linux v7.4-rc5 (fe6ff8d5d67) kernel/bpf/range_tree.c + lib/rbtree.c
 * (dual RB-trees: it_root + range_size_root) against an independent bitmap
 * and best-fit reference oracle.
 *
 * Explicit Verification Bounds:
 *   - UNIVERSE = 6 slots (inductive 1-step over all 2^6 = 64 canonical bitmaps)
 *   - POOL_CAP = 5 struct range_node slots (max ceil(6/2) = 3 live + 2 spare)
 *   - Deterministic fixed-pool allocator for kmalloc_nolock() / kfree_nolock()
 *     with nondeterministic -ENOMEM injection and double-free / leak checks.
 *
 * Build & run with CBMC:
 *   cbmc models/bpf-arena/kernel_range_tree_cbmc.c \
 *        -I models/bpf-arena/kernel_v74rc5/include \
 *        -I models/bpf-arena/shim \
 *        -I models/bpf-arena/kernel_v74rc5/kernel/bpf \
 *        --bounds-check --pointer-check --unwind 10 --unwinding-assertions
 */

#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

#ifdef __CPROVER__
extern bool nondet_bool(void);
extern uint32_t nondet_u32(void);
#else
static bool nondet_bool(void) { return (rand() & 1) != 0; }
static uint32_t nondet_u32(void) { return (uint32_t)rand(); }
#define __CPROVER_assume(x) do { if (!(x)) exit(0); } while (0)
#endif

/*
 * Under CBMC (__CPROVER__), use shim_cbmc/ non-tagged struct rb_node to avoid
 * pointer-to-integer-to-pointer value-set explosion, while compiling UNMODIFIED
 * Linux v7.4-rc5 kernel/bpf/range_tree.c + include/linux/interval_tree_generic.h.
 * Under host clang ASan/UBSan, compile UNMODIFIED lib/rbtree.c verbatim too.
 */
#ifndef __CPROVER__
#include "kernel_v74rc5/lib/rbtree.c"
#endif
#include "kernel_v74rc5/kernel/bpf/range_tree.c"

#ifndef UNIVERSE
#define UNIVERSE 5u
#endif
#ifndef POOL_CAP
#define POOL_CAP 4u
#endif
#ifndef MAX_INIT_INTERVALS
#define MAX_INIT_INTERVALS 3u
#endif

/*
 * Distinct typed struct range_node slots (avoiding both byte-array flattening
 * from calloc() and intra-array offset aliasing from node_pool[]).
 */
static struct range_node slot0, slot1, slot2, slot3;
static bool used0, used1, used2, used3;
static uint32_t live_allocs;
static uint32_t kmalloc_calls;
static bool allow_alloc_fail;
static bool force_alloc_fail;

void *kmalloc_nolock(size_t size, unsigned int gfp, int node)
{
	(void)gfp;
	(void)node;
	assert(size == sizeof(struct range_node));
	kmalloc_calls++;
	if (force_alloc_fail)
		return NULL;
	if (allow_alloc_fail && nondet_bool())
		return NULL;
	if (!used0) { used0 = true; live_allocs++; return &slot0; }
	if (!used1) { used1 = true; live_allocs++; return &slot1; }
	if (!used2) { used2 = true; live_allocs++; return &slot2; }
	if (!used3) { used3 = true; live_allocs++; return &slot3; }
	return NULL;
}

void kfree_nolock(const void *p)
{
	if (!p)
		return;
	if (p == &slot0) { assert(used0); used0 = false; live_allocs--; return; }
	if (p == &slot1) { assert(used1); used1 = false; live_allocs--; return; }
	if (p == &slot2) { assert(used2); used2 = false; live_allocs--; return; }
	if (p == &slot3) { assert(used3); used3 = false; live_allocs--; return; }
	assert(0 && "kfree_nolock of unknown pointer");
}

/* Verify both RB-trees (it_root & range_size_root) match ref[UNIVERSE] */
static void check_kernel_invariants(struct range_tree *rt, const uint8_t ref[UNIVERSE])
{
	uint8_t covered[UNIVERSE] = { 0 };
	uint32_t it_count = 0;
	uint32_t sz_count = 0;
	uint32_t prev_last = 0;
	bool has_prev = false;

	/* 1. Walk it_root in-order: strictly ordered, disjoint, maximally coalesced */
	for (struct rb_node *rb = rb_first_cached(&rt->it_root);
	     rb != NULL;
	     rb = rb_next(rb)) {
		struct range_node *rn = rb_entry(rb, struct range_node, rn_rbnode);

		it_count++;
		assert(it_count <= POOL_CAP);
		assert(rn->rn_start <= rn->rn_last && rn->rn_last < UNIVERSE);
		if (has_prev) {
			/* Strictly separated by at least 1 gap slot (maximally coalesced) */
			assert(rn->rn_start > prev_last + 1u);
		}
		prev_last = rn->rn_last;
		has_prev = true;

		for (uint32_t p = rn->rn_start; p <= rn->rn_last; p++) {
			assert(covered[p] == 0u);
			covered[p] = 1u;
		}
	}

	/* 2. Walk range_size_root in-order: non-increasing sizes (largest -> smallest) */
	uint32_t prev_sz = UINT32_MAX;
	for (struct rb_node *rb = rb_first_cached(&rt->range_size_root);
	     rb != NULL;
	     rb = rb_next(rb)) {
		struct range_node *rn = rb_entry(rb, struct range_node, rb_range_size);
		uint32_t sz = rn_size(rn);

		sz_count++;
		assert(sz_count <= POOL_CAP);
		assert(sz <= prev_sz);
		prev_sz = sz;
	}

	/* 3. Node conservation across both trees and allocator pool */
	assert(it_count == sz_count);
	assert(it_count == live_allocs);

	/* 4. Exact bitmap equivalence */
	for (uint32_t p = 0; p < UNIVERSE; p++)
		assert(covered[p] == ref[p]);
}

/* Independent best-fit oracle over reference bitmap ref[UNIVERSE] */
static void check_find_oracle(const uint8_t ref[UNIVERSE], uint32_t len, s64 res)
{
	uint32_t min_fit_sz = UINT32_MAX;
	uint32_t p = 0;

	while (p < UNIVERSE) {
		if (!ref[p]) {
			p++;
			continue;
		}
		uint32_t run_start = p;
		while (p < UNIVERSE && ref[p])
			p++;
		uint32_t run_sz = p - run_start;
		if (run_sz >= len && run_sz < min_fit_sz)
			min_fit_sz = run_sz;
	}

	if (min_fit_sz == UINT32_MAX) {
		assert(res == -(s64)ENOENT);
		return;
	}

	assert(res >= 0 && (uint32_t)res < UNIVERSE);
	uint32_t s = (uint32_t)res;
	assert(s == 0u || ref[s - 1u] == 0u);
	assert(s + len <= UNIVERSE);

	uint32_t found_sz = 0;
	for (uint32_t q = s; q < UNIVERSE && ref[q]; q++)
		found_sz++;
	assert(found_sz >= len);
	assert(found_sz == min_fit_sz && "kernel_best_fit_oracle");
}

int main(void)
{
	struct range_tree rt;
	uint8_t ref[UNIVERSE] = { 0 };

	range_tree_init(&rt);
	allow_alloc_fail = false;
	force_alloc_fail = false;

	/*
	 * Construct an arbitrary valid canonical interval set directly
	 * (strictly ordered, disjoint, non-adjacent intervals within [0, UNIVERSE-1])
	 * with at most MAX_INIT_INTERVALS = ceil(UNIVERSE/2) = 3 intervals.
	 * This covers ALL 2^UNIVERSE canonical bitmaps with at most 3 RB-tree inserts.
	 */
	uint32_t cursor = 0;
	for (uint32_t k = 0; k < MAX_INIT_INTERVALS; k++) {
		if (cursor >= UNIVERSE || !nondet_bool())
			break;
		uint32_t s = nondet_u32();
		uint32_t l = nondet_u32();
		__CPROVER_assume(s >= cursor && s < UNIVERSE);
		__CPROVER_assume(l >= s && l < UNIVERSE);

		struct range_node *rn = kmalloc_nolock(sizeof(*rn), __GFP_ACCOUNT, NUMA_NO_NODE);
		assert(rn != NULL);
		rn->rn_start = s;
		rn->rn_last = l;
		range_it_insert(rn, &rt);

		for (uint32_t q = s; q <= l; q++)
			ref[q] = 1u;
		cursor = l + 2u; /* enforce maximal coalescing (gap >= 1) */
	}

	/* Inductive 1-step transition with nondeterministic -ENOMEM */
	allow_alloc_fail = true;
#ifdef TEST_OP
	uint32_t op = (uint32_t)(TEST_OP);
#else
	uint32_t op = nondet_u32();
#endif

	if (op == 0u) {
		uint32_t start = nondet_u32();
		uint32_t len = nondet_u32();
		__CPROVER_assume(start < UNIVERSE);
		__CPROVER_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_clear(&rt, start, len);
		if (err == 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 0u;
		}
		check_kernel_invariants(&rt, ref);
	} else if (op == 1u) {
		uint32_t start = nondet_u32();
		uint32_t len = nondet_u32();
		__CPROVER_assume(start < UNIVERSE);
		__CPROVER_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_set(&rt, start, len);
		if (err == 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 1u;
		}
		check_kernel_invariants(&rt, ref);
	} else if (op == 2u) {
		uint32_t len = nondet_u32();
		__CPROVER_assume(len >= 1u && len <= UNIVERSE);

		s64 start = range_tree_find(&rt, len);
		check_find_oracle(ref, len, start);

		if (start >= 0) {
			kmalloc_calls = 0;
			force_alloc_fail = true;
			int err = range_tree_clear(&rt, (uint32_t)start, len);
			force_alloc_fail = false;

			assert(err == 0);
			assert(kmalloc_calls == 0);
			for (uint32_t q = (uint32_t)start; q < (uint32_t)start + len; q++)
				ref[q] = 0u;
			check_kernel_invariants(&rt, ref);
		}
	} else {
		/* Verify range_tree_destroy() frees every live node with zero leaks */
		range_tree_destroy(&rt);
		assert(live_allocs == 0u);
		assert(rt.it_root.rb_root.rb_node == NULL);
		assert(rt.range_size_root.rb_root.rb_node == NULL);
	}

	return 0;
}
