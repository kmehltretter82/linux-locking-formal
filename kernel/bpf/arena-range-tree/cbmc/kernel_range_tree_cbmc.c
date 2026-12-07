// SPDX-License-Identifier: GPL-2.0
/*
 * CBMC bounded verification harness (P2.5) compiling and verifying the ACTUAL
 * Linux v7.4-rc5 (fe6ff8d5d67) kernel/bpf/range_tree.c against an independent
 * bitmap and best-fit reference oracle.  CBMC uses the semantic tree shim in
 * shim_cbmc/; the host differential harness separately compiles lib/rbtree.c.
 *
 * Explicit Verification Bounds:
 *   - UNIVERSE = 5 slots (inductive 1-step over all 2^5 = 32 canonical bitmaps)
 *   - Four struct range_node slots (max ceil(5/2) = 3 live + 1 spare)
 *   - Deterministic fixed-pool allocator for kmalloc_nolock() / kfree_nolock()
 *     with nondeterministic -ENOMEM injection and double-free / leak checks.
 *
 * Build & run with CBMC:
 *   cd kernel/bpf/arena-range-tree
 *   cbmc cbmc/kernel_range_tree_cbmc.c \
 *        -I cbmc/shim_cbmc \
 *        -I kernel_v74rc5/include \
 *        -I shim \
 *        -I kernel_v74rc5/kernel/bpf \
 *        --bounds-check --pointer-check --unwind 10 --unwinding-assertions \
 *        --drop-unused-functions --slice-formula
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
#if !defined(__CPROVER__) || defined(REAL_RBTREE)
/* REAL_RBTREE: CBMC on the tagged-pointer lib/rbtree.c too (P2.5); build
 * without -I cbmc/shim_cbmc so that the kernel's own rbtree headers apply. */
#include "../kernel_v74rc5/lib/rbtree.c"
#endif
#include "../kernel_v74rc5/kernel/bpf/range_tree.c"

#ifndef UNIVERSE
#define UNIVERSE 5u
#endif
#ifndef MAX_INIT_INTERVALS
#define MAX_INIT_INTERVALS 3u
#endif

#if UNIVERSE > 31
#error "UNIVERSE must fit below bit 31 of the constructor mask"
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

/*
 * Verify both unmodified kernel/bpf/range_tree.c dual RB-trees (it_root &
 * range_size_root) match ref[UNIVERSE] without nested rb_next() pointer-chasing
 * loops:
 *   1. Direct slot inspection verifies valid/disjoint/maximally-coalesced intervals
 *      and exact bitmap coverage over live slots.
 *   2. Probing is_range_tree_set(rt, p, 1) for every p < UNIVERSE verifies
 *      it_root's augmented interval search matches ref[p] exactly!
 *   3. Probing range_tree_find(rt, len) verifies range_size_root's best-fit
 *      RB-tree search matches the independent bitmap oracle!
 */
static void check_kernel_invariants(struct range_tree *rt, const uint8_t ref[UNIVERSE])
{
	struct range_node *slots[4] = { &slot0, &slot1, &slot2, &slot3 };
	bool used[4] = { used0, used1, used2, used3 };
	uint8_t covered[UNIVERSE] = { 0 };
	uint32_t live = 0;

	for (uint32_t i = 0; i < 4u; i++) {
		if (!used[i])
			continue;
		live++;
		uint32_t s = slots[i]->rn_start;
		uint32_t l = slots[i]->rn_last;
		assert(s <= l && l < UNIVERSE);
		for (uint32_t p = s; p <= l; p++) {
			assert(covered[p] == 0u);
			covered[p] = 1u;
		}
		for (uint32_t j = 0; j < 4u; j++) {
			if (i == j || !used[j])
				continue;
			assert(slots[j]->rn_start != l + 1u);
			assert(slots[j]->rn_last + 1u != s);
		}
	}
	assert(live == live_allocs);

	/* Verify bitmap AND it_root interval search agree on every slot p */
	for (uint32_t p = 0; p < UNIVERSE; p++) {
		assert(covered[p] == ref[p]);
		int rc = is_range_tree_set(rt, p, 1u);
		assert(rc == (ref[p] ? 0 : -ESRCH));
	}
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
	 * Construct the canonical intervals for an arbitrary UNIVERSE-bit bitmap.
	 * The bounded mask has exactly 2^UNIVERSE valuations and avoids making two
	 * full-width u32 interval endpoints symbolic.  INIT_MASK can pin one state
	 * for diagnostic matrix runs without changing the transition under test.
	 */
#ifdef INIT_MASK
	uint32_t init_mask = (uint32_t)(INIT_MASK);
#else
	uint32_t init_mask = nondet_u32();
#endif
	__CPROVER_assume(init_mask < (1u << UNIVERSE));

	uint32_t initial_intervals = 0;
	uint32_t p = 0;
	while (p < UNIVERSE) {
		if ((init_mask & (1u << p)) == 0u) {
			p++;
			continue;
		}

		uint32_t s = p;
		do {
			ref[p] = 1u;
			p++;
		} while (p < UNIVERSE && (init_mask & (1u << p)) != 0u);

		struct range_node *rn = kmalloc_nolock(sizeof(*rn), __GFP_ACCOUNT,
						 NUMA_NO_NODE);
		assert(rn != NULL);
		rn->rn_start = s;
		rn->rn_last = p - 1u;
		range_it_insert(rn, &rt);
		initial_intervals++;
	}
	assert(initial_intervals <= MAX_INIT_INTERVALS);

	/* Inductive 1-step transition with nondeterministic -ENOMEM */
	allow_alloc_fail = true;
#ifdef TEST_ALLOC_FAIL
	allow_alloc_fail = false;
	force_alloc_fail = (bool)(TEST_ALLOC_FAIL);
#endif
#ifdef TEST_OP
	uint32_t op = (uint32_t)(TEST_OP);
#else
	uint32_t op = nondet_u32();
#endif

	if (op == 0u) {
#ifdef TEST_START
		uint32_t start = (uint32_t)(TEST_START);
#else
		uint32_t start = nondet_u32();
#endif
#ifdef TEST_LEN
		uint32_t len = (uint32_t)(TEST_LEN);
#else
		uint32_t len = nondet_u32();
#endif
		__CPROVER_assume(start < UNIVERSE);
		__CPROVER_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_clear(&rt, start, len);
		if (err == 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 0u;
		}
		check_kernel_invariants(&rt, ref);
	} else if (op == 1u) {
#ifdef TEST_START
		uint32_t start = (uint32_t)(TEST_START);
#else
		uint32_t start = nondet_u32();
#endif
#ifdef TEST_LEN
		uint32_t len = (uint32_t)(TEST_LEN);
#else
		uint32_t len = nondet_u32();
#endif
		__CPROVER_assume(start < UNIVERSE);
		__CPROVER_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_set(&rt, start, len);
		if (err == 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 1u;
		}
		check_kernel_invariants(&rt, ref);
	} else if (op == 2u) {
#ifdef TEST_LEN
		uint32_t len = (uint32_t)(TEST_LEN);
#else
		uint32_t len = nondet_u32();
#endif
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
