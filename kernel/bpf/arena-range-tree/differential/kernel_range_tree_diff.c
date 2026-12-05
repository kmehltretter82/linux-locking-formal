// SPDX-License-Identifier: GPL-2.0
/*
 * Exhaustive host C differential verifier (Clang ASan + UBSan) for UNMODIFIED
 * Linux v7.4-rc5 (fe6ff8d5d67) kernel/bpf/range_tree.c + lib/rbtree.c.
 *
 * Exhaustively tests EVERY canonical bitmap over UNIVERSE = 8 slots (all 256
 * states) across:
 *   - Every (start, len) range_tree_clear() with both normal and forced -ENOMEM
 *   - Every (start, len) range_tree_set() with both normal and forced -ENOMEM
 *   - Every len range_tree_find() against exact best-fit oracle + 0-alloc clear
 *   - Every (start, len) is_range_tree_set()
 *   - range_tree_destroy() zero-leak verification
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "../kernel_v74rc5/lib/rbtree.c"
#include "../kernel_v74rc5/kernel/bpf/range_tree.c"

#define UNIVERSE 8u

static uint32_t live_allocs;
static uint32_t kmalloc_calls;
static bool force_alloc_fail;

void *kmalloc_nolock(size_t size, unsigned int gfp, int node)
{
	(void)gfp;
	(void)node;
	assert(size == sizeof(struct range_node));
	kmalloc_calls++;
	if (force_alloc_fail)
		return NULL;
	void *p = calloc(1, size);
	assert(p != NULL);
	live_allocs++;
	return p;
}

void kfree_nolock(const void *p)
{
	if (!p)
		return;
	assert(live_allocs > 0);
	live_allocs--;
	free((void *)p);
}

static void check_invariants(struct range_tree *rt, const uint8_t ref[UNIVERSE])
{
	uint8_t covered[UNIVERSE] = { 0 };
	uint32_t it_count = 0, sz_count = 0;
	uint32_t prev_last = 0;
	bool has_prev = false;

	for (struct rb_node *rb = rb_first_cached(&rt->it_root); rb; rb = rb_next(rb)) {
		struct range_node *rn = rb_entry(rb, struct range_node, rn_rbnode);
		it_count++;
		assert(rn->rn_start <= rn->rn_last && rn->rn_last < UNIVERSE);
		if (has_prev)
			assert(rn->rn_start > prev_last + 1u);
		prev_last = rn->rn_last;
		has_prev = true;
		for (uint32_t p = rn->rn_start; p <= rn->rn_last; p++) {
			assert(covered[p] == 0u);
			covered[p] = 1u;
		}
	}

	uint32_t prev_sz = UINT32_MAX;
	for (struct rb_node *rb = rb_first_cached(&rt->range_size_root); rb; rb = rb_next(rb)) {
		struct range_node *rn = rb_entry(rb, struct range_node, rb_range_size);
		uint32_t sz = rn_size(rn);
		sz_count++;
		assert(sz <= prev_sz);
		prev_sz = sz;
	}

	assert(it_count == sz_count);
	assert(it_count == live_allocs);
	for (uint32_t p = 0; p < UNIVERSE; p++)
		assert(covered[p] == ref[p]);
}

static void build_from_mask(struct range_tree *rt, uint8_t ref[UNIVERSE], uint32_t mask)
{
	range_tree_init(rt);
	force_alloc_fail = false;
	for (uint32_t p = 0; p < UNIVERSE; p++)
		ref[p] = (mask >> p) & 1u;

	uint32_t p = 0;
	while (p < UNIVERSE) {
		if (!ref[p]) {
			p++;
			continue;
		}
		uint32_t s = p;
		while (p < UNIVERSE && ref[p])
			p++;
		struct range_node *rn = kmalloc_nolock(sizeof(*rn), __GFP_ACCOUNT, NUMA_NO_NODE);
		rn->rn_start = s;
		rn->rn_last = p - 1u;
		range_it_insert(rn, rt);
	}
	check_invariants(rt, ref);
}

static void check_find_oracle(const uint8_t ref[UNIVERSE], uint32_t len, s64 res)
{
	uint32_t min_fit_sz = UINT32_MAX;
	uint32_t p = 0;
	while (p < UNIVERSE) {
		if (!ref[p]) {
			p++;
			continue;
		}
		uint32_t s = p;
		while (p < UNIVERSE && ref[p])
			p++;
		uint32_t sz = p - s;
		if (sz >= len && sz < min_fit_sz)
			min_fit_sz = sz;
	}
	if (min_fit_sz == UINT32_MAX) {
		assert(res == -(s64)ENOENT);
		return;
	}
	assert(res >= 0 && (uint32_t)res < UNIVERSE);
	uint32_t s = (uint32_t)res;
	assert(s == 0u || ref[s - 1u] == 0u);
	uint32_t found_sz = 0;
	for (uint32_t q = s; q < UNIVERSE && ref[q]; q++)
		found_sz++;
	assert(found_sz >= len && found_sz == min_fit_sz);
}

int main(void)
{
	uint64_t cases = 0;

	for (uint32_t mask = 0; mask < (1u << UNIVERSE); mask++) {
		/* 1. Exhaustive range_tree_clear (normal + forced -ENOMEM) */
		for (uint32_t start = 0; start < UNIVERSE; start++) {
			for (uint32_t len = 1; len <= UNIVERSE - start; len++) {
				for (int fail = 0; fail <= 1; fail++) {
					struct range_tree rt;
					uint8_t ref[UNIVERSE];
					build_from_mask(&rt, ref, mask);
					force_alloc_fail = (fail != 0);
					int err = range_tree_clear(&rt, start, len);
					if (err == 0) {
						for (uint32_t q = start; q < start + len; q++)
							ref[q] = 0u;
					} else {
						assert(err == -ENOMEM);
					}
					check_invariants(&rt, ref);
					range_tree_destroy(&rt);
					assert(live_allocs == 0u);
					cases++;
				}
			}
		}

		/* 2. Exhaustive range_tree_set (normal + forced -ENOMEM) + is_range_tree_set */
		for (uint32_t start = 0; start < UNIVERSE; start++) {
			for (uint32_t len = 1; len <= UNIVERSE - start; len++) {
				for (int fail = 0; fail <= 1; fail++) {
					struct range_tree rt;
					uint8_t ref[UNIVERSE];
					build_from_mask(&rt, ref, mask);

					bool all_set = true;
					for (uint32_t q = start; q < start + len; q++)
						if (!ref[q]) all_set = false;
					int is_set = is_range_tree_set(&rt, start, len);
					assert(is_set == (all_set ? 0 : -ESRCH));

					force_alloc_fail = (fail != 0);
					int err = range_tree_set(&rt, start, len);
					if (err == 0) {
						for (uint32_t q = start; q < start + len; q++)
							ref[q] = 1u;
					} else {
						assert(err == -ENOMEM);
					}
					check_invariants(&rt, ref);
					range_tree_destroy(&rt);
					assert(live_allocs == 0u);
					cases++;
				}
			}
		}

		/* 3. Exhaustive range_tree_find + zero-alloc range_tree_clear */
		for (uint32_t len = 1; len <= UNIVERSE; len++) {
			struct range_tree rt;
			uint8_t ref[UNIVERSE];
			build_from_mask(&rt, ref, mask);
			s64 start = range_tree_find(&rt, len);
			check_find_oracle(ref, len, start);
			if (start >= 0) {
				kmalloc_calls = 0;
				force_alloc_fail = true;
				int err = range_tree_clear(&rt, (uint32_t)start, len);
				assert(err == 0);
				assert(kmalloc_calls == 0);
				for (uint32_t q = (uint32_t)start; q < (uint32_t)start + len; q++)
					ref[q] = 0u;
				check_invariants(&rt, ref);
			}
			range_tree_destroy(&rt);
			assert(live_allocs == 0u);
			cases++;
		}
	}

	printf("DIFFERENTIAL_ORACLE_OK (%llu exhaustive v7.4-rc5 kernel range_tree+rbtree cases, 0 leaks)\n",
	       (unsigned long long)cases);
	return 0;
}
