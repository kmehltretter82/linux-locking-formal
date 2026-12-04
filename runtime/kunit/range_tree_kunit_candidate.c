// SPDX-License-Identifier: GPL-2.0
/*
 * Deterministic KUnit regression test candidate (P3.3) for
 * kernel/bpf/range_tree.c (Linux v7.4-rc5, fe6ff8d5d67).
 *
 * Extracted directly from CBMC counterexamples and Lean 4 IntervalAlgebra
 * theorems in linux-locking-formal:
 *   1. range_tree_test_best_fit_gap_reuse:
 *        With gaps of size 4 at [0,3] and size 2 at [6,7], range_tree_find(rt, 2)
 *        MUST return 6 (best-fit smallest fitting gap), NOT 0 (lowest address).
 *   2. range_tree_test_clear_enomem_rollback (commit 3941710a504a):
 *        Splitting [0, 7] via range_tree_clear(rt, 2, 2) when kmalloc_nolock()
 *        returns NULL MUST return -ENOMEM and leave [0, 7] completely intact.
 *   3. range_tree_test_set_enomem_rollback:
 *        Inserting a non-adjacent range [3, 4] into {[0, 1], [6, 7]} when
 *        kmalloc_nolock() fails MUST return -ENOMEM and leave {[0, 1], [6, 7]}
 *        completely intact. Nothing lies inside [3, 4], so this case passes
 *        with or without b51b058999e0 (checked by reverting it, 2026-12-04).
 *   3a. range_tree_test_set_enomem_keeps_inner_range (commit b51b058999e0):
 *        Setting [3, 4] over {[0, 1], [3, 3], [6, 7]} when kmalloc_nolock()
 *        fails MUST return -ENOMEM and keep [3, 3]; before the fix,
 *        range_tree_clear() freed it before the allocation failed.
 *   4. range_tree_test_find_then_clear_zero_alloc (v3 Patch 1 !RT regression):
 *        After start = range_tree_find(rt, len) >= 0, range_tree_clear(rt, start, len)
 *        MUST perform 0 kmalloc_nolock() calls and succeed even when
 *        kmalloc_nolock() unconditionally fails (simulating memcg at memory.max).
 *   5. range_tree_test_arena_max_entries_boundary (arena.c:302-304):
 *        Full arena slot range [0, SZ_4G / PAGE_SIZE - 1] (1,048,576 slots)
 *        supports boundary clear/set at slot 0 and slot (1<<20)-1 without
 *        triggering u32 wraparound.
 *
 * NOTE: Research/verification candidate only (Anti-Premature-Patch Gate:
 * do NOT submit upstream without independent human review & kernel KUnit build).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "../../models/bpf-arena/kernel_v74rc5/lib/rbtree.c"
#include "../../models/bpf-arena/kernel_v74rc5/kernel/bpf/range_tree.c"

static uint32_t g_live_nodes;
static uint32_t g_alloc_calls;
static int g_fail_after = -1; /* -1 = never fail; 0 = fail immediately; k > 0 = fail after k allocs */

void *kmalloc_nolock(size_t size, unsigned int gfp, int node)
{
	(void)gfp;
	(void)node;
	assert(size == sizeof(struct range_node));
	g_alloc_calls++;
	if (g_fail_after == 0)
		return NULL;
	if (g_fail_after > 0)
		g_fail_after--;
	void *p = calloc(1, size);
	assert(p != NULL);
	g_live_nodes++;
	return p;
}

void kfree_nolock(const void *p)
{
	if (!p)
		return;
	assert(g_live_nodes > 0u);
	g_live_nodes--;
	free((void *)p);
}

#define KUNIT_EXPECT_EQ(a, b) do { \
	int64_t _a = (int64_t)(a); \
	int64_t _b = (int64_t)(b); \
	if (_a != _b) { \
		fprintf(stderr, "KUNIT FAIL %s:%d: %s (%lld) != %s (%lld)\n", \
			__FILE__, __LINE__, #a, (long long)_a, #b, (long long)_b); \
		exit(1); \
	} \
} while (0)

static void test_best_fit_gap_reuse(void)
{
	struct range_tree rt;

	g_fail_after = -1;
	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, 8), 0);
	/* Carve out [4, 5], leaving free ranges [0, 3] (size 4) and [6, 7] (size 2) */
	KUNIT_EXPECT_EQ(range_tree_clear(&rt, 4, 2), 0);

	/* Best-fit for len=2 MUST pick [6, 7] (start=6), NOT [0, 3] (start=0) */
	KUNIT_EXPECT_EQ(range_tree_find(&rt, 2), 6);
	/* Best-fit for len=3 MUST pick [0, 3] (start=0) */
	KUNIT_EXPECT_EQ(range_tree_find(&rt, 3), 0);
	/* Best-fit for len=5 MUST return -ENOENT */
	KUNIT_EXPECT_EQ(range_tree_find(&rt, 5), -ENOENT);

	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(g_live_nodes, 0);
}

static void test_clear_enomem_rollback(void)
{
	struct range_tree rt;

	g_fail_after = -1;
	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, 8), 0);

	/* Force -ENOMEM on interior split [2, 3] inside [0, 7] */
	g_fail_after = 0;
	KUNIT_EXPECT_EQ(range_tree_clear(&rt, 2, 2), -ENOMEM);
	g_fail_after = -1;

	/* Entire [0, 7] MUST remain intact and set */
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 0, 8), 0);
	KUNIT_EXPECT_EQ(range_tree_find(&rt, 8), 0);

	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(g_live_nodes, 0);
}

static void test_set_enomem_rollback(void)
{
	struct range_tree rt;

	g_fail_after = -1;
	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, 2), 0); /* [0, 1] */
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 6, 2), 0); /* [6, 7] */

	/* Force -ENOMEM when inserting non-adjacent [3, 4] */
	g_fail_after = 0;
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 3, 2), -ENOMEM);
	g_fail_after = -1;

	/* Tree MUST still have [0, 1] and [6, 7] intact, and [2, 5] unset */
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 6, 2), 0);
	for (u32 p = 2; p <= 5; p++)
		KUNIT_EXPECT_EQ(is_range_tree_set(&rt, p, 1), -ESRCH);

	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(g_live_nodes, 0);
}

/*
 * A failed range_tree_set() keeps set ranges inside [start, last]:
 * {[0, 1], [3, 3], [6, 7]}, then set(3, 2) without memory. Before
 * b51b058999e0 range_tree_clear() freed [3, 3] before the allocation failed.
 * (test_set_enomem_rollback above cannot see that bug: nothing lies inside
 * [3, 4] there, so the clear does nothing.)
 */
static void test_set_enomem_keeps_inner_range(void)
{
	struct range_tree rt;

	g_fail_after = -1;
	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 3, 1), 0);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 6, 2), 0);
	g_fail_after = 0;
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 3, 2), -ENOMEM);
	g_fail_after = -1;
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 3, 1), 0);
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 4, 1), -ESRCH);
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 6, 2), 0);

	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(g_live_nodes, 0);
}

static void test_find_then_clear_zero_alloc(void)
{
	struct range_tree rt;

	g_fail_after = -1;
	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, 16), 0);
	KUNIT_EXPECT_EQ(range_tree_clear(&rt, 4, 2), 0);
	KUNIT_EXPECT_EQ(range_tree_clear(&rt, 10, 3), 0);

	/* Simulate memcg at memory.max: every kmalloc_nolock() fails! */
	g_fail_after = 0;
	for (u32 req = 1; req <= 4; req++) {
		s64 start = range_tree_find(&rt, req);
		assert(start >= 0);
		g_alloc_calls = 0;
		KUNIT_EXPECT_EQ(range_tree_clear(&rt, (u32)start, req), 0);
		KUNIT_EXPECT_EQ(g_alloc_calls, 0);
	}
	g_fail_after = -1;

	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(g_live_nodes, 0);
}

static void test_arena_4g_page_boundary(void)
{
	const u32 max_arena_pages = (1u << 20); /* SZ_4G / PAGE_SIZE (4K) */
	struct range_tree rt;

	g_fail_after = -1;
	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, max_arena_pages), 0);
	KUNIT_EXPECT_EQ(range_tree_clear(&rt, 0, 1), 0);
	KUNIT_EXPECT_EQ(range_tree_clear(&rt, max_arena_pages - 1u, 1), 0);
	/* Re-setting slot 0 exercises start - 1 == UINT32_MAX without wraparound corruption */
	KUNIT_EXPECT_EQ(range_tree_set(&rt, 0, 1), 0);
	KUNIT_EXPECT_EQ(range_tree_set(&rt, max_arena_pages - 1u, 1), 0);
	KUNIT_EXPECT_EQ(is_range_tree_set(&rt, 0, max_arena_pages), 0);

	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(g_live_nodes, 0);
}

int main(void)
{
	test_best_fit_gap_reuse();
	test_clear_enomem_rollback();
	test_set_enomem_rollback();
	test_set_enomem_keeps_inner_range();
	test_find_then_clear_zero_alloc();
	test_arena_4g_page_boundary();
	printf("RANGE_TREE_KUNIT_CANDIDATE_OK (6 deterministic test suites passed)\n");
	return 0;
}
