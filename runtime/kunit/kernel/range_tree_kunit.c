// SPDX-License-Identifier: GPL-2.0
/*
 * KUnit tests for kernel/bpf/range_tree.c.
 *
 * In-kernel port of runtime/kunit/range_tree_kunit_candidate.c from
 * linux-locking-formal (P3.3). range_tree.c is included below with
 * kmalloc_nolock() and kfree_nolock() replaced by wrappers that fail on
 * demand and count live nodes, and with its global functions renamed so they
 * do not clash with the real ones.
 *
 * Research candidate only: not for submission without review.
 */
#include <kunit/test.h>
#include <linux/slab.h>

static int rt_fail_after = -1;	/* -1: never fail, 0: fail, k > 0: fail after k */
static unsigned int rt_alloc_calls;
static int rt_live_nodes;

static void *rt_test_kmalloc_nolock(size_t size, gfp_t gfp, int node)
{
	void *p;

	rt_alloc_calls++;
	if (rt_fail_after == 0)
		return NULL;
	if (rt_fail_after > 0)
		rt_fail_after--;
	p = kmalloc_node(size, GFP_KERNEL, node);
	if (p)
		rt_live_nodes++;
	return p;
}

static void rt_test_kfree_nolock(const void *p)
{
	if (!p)
		return;
	rt_live_nodes--;
	kfree(p);
}

#undef kmalloc_nolock
#define kmalloc_nolock(size, gfp, node)	rt_test_kmalloc_nolock(size, gfp, node)
#define kfree_nolock(p)			rt_test_kfree_nolock(p)
#define range_tree_find			rt_test_range_tree_find
#define range_tree_clear		rt_test_range_tree_clear
#define is_range_tree_set		rt_test_is_range_tree_set
#define range_tree_set			rt_test_range_tree_set
#define range_tree_destroy		rt_test_range_tree_destroy
#define range_tree_init			rt_test_range_tree_init
#include "range_tree.c"

static int rt_test_init(struct kunit *test)
{
	rt_fail_after = -1;
	rt_alloc_calls = 0;
	rt_live_nodes = 0;
	return 0;
}

/* Free ranges [0, 3] and [6, 7]: a request for 2 takes the smaller gap. */
static void range_tree_test_best_fit_gap_reuse(struct kunit *test)
{
	struct range_tree rt;

	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, 8), 0);
	KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, 4, 2), 0);
	KUNIT_EXPECT_EQ(test, range_tree_find(&rt, 2), 6);
	KUNIT_EXPECT_EQ(test, range_tree_find(&rt, 3), 0);
	KUNIT_EXPECT_EQ(test, range_tree_find(&rt, 5), -ENOENT);
	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(test, rt_live_nodes, 0);
}

/* Splitting [0, 7] fails with -ENOMEM and leaves [0, 7] intact. */
static void range_tree_test_clear_enomem_rollback(struct kunit *test)
{
	struct range_tree rt;

	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, 8), 0);
	rt_fail_after = 0;
	KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, 2, 2), -ENOMEM);
	rt_fail_after = -1;
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 0, 8), 0);
	KUNIT_EXPECT_EQ(test, range_tree_find(&rt, 8), 0);
	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(test, rt_live_nodes, 0);
}

/* Inserting [3, 4] between [0, 1] and [6, 7] fails and changes nothing. */
static void range_tree_test_set_enomem_rollback(struct kunit *test)
{
	struct range_tree rt;
	u32 p;

	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 6, 2), 0);
	rt_fail_after = 0;
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 3, 2), -ENOMEM);
	rt_fail_after = -1;
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 6, 2), 0);
	for (p = 2; p <= 5; p++)
		KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, p, 1), -ESRCH);
	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(test, rt_live_nodes, 0);
}

/*
 * A failed range_tree_set() keeps set ranges inside [start, last]:
 * {[0, 1], [3, 3], [6, 7]}, then set(3, 2) without memory. Before
 * b51b058999e0 range_tree_clear() freed [3, 3] before the allocation failed.
 */
static void range_tree_test_set_enomem_keeps_inner_range(struct kunit *test)
{
	struct range_tree rt;

	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 3, 1), 0);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 6, 2), 0);
	rt_fail_after = 0;
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 3, 2), -ENOMEM);
	rt_fail_after = -1;
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 0, 2), 0);
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 3, 1), 0);
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 4, 1), -ESRCH);
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 6, 2), 0);
	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(test, rt_live_nodes, 0);
}

/* Clearing a range returned by range_tree_find() allocates nothing. */
static void range_tree_test_find_then_clear_zero_alloc(struct kunit *test)
{
	struct range_tree rt;
	u32 req;

	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, 16), 0);
	KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, 4, 2), 0);
	KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, 10, 3), 0);
	rt_fail_after = 0;
	for (req = 1; req <= 4; req++) {
		s64 start = range_tree_find(&rt, req);

		KUNIT_ASSERT_GE(test, start, 0);
		rt_alloc_calls = 0;
		KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, (u32)start, req), 0);
		KUNIT_EXPECT_EQ(test, rt_alloc_calls, 0);
	}
	rt_fail_after = -1;
	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(test, rt_live_nodes, 0);
}

/* The full 4 GiB arena page range, cleared and set at both ends. */
static void range_tree_test_arena_4g_page_boundary(struct kunit *test)
{
	const u32 max_pages = 1u << 20;	/* SZ_4G / 4 KiB pages */
	struct range_tree rt;

	range_tree_init(&rt);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, max_pages), 0);
	KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, 0, 1), 0);
	KUNIT_EXPECT_EQ(test, range_tree_clear(&rt, max_pages - 1, 1), 0);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, 0, 1), 0);
	KUNIT_EXPECT_EQ(test, range_tree_set(&rt, max_pages - 1, 1), 0);
	KUNIT_EXPECT_EQ(test, is_range_tree_set(&rt, 0, max_pages), 0);
	range_tree_destroy(&rt);
	KUNIT_EXPECT_EQ(test, rt_live_nodes, 0);
}

static struct kunit_case range_tree_test_cases[] = {
	KUNIT_CASE(range_tree_test_best_fit_gap_reuse),
	KUNIT_CASE(range_tree_test_clear_enomem_rollback),
	KUNIT_CASE(range_tree_test_set_enomem_rollback),
	KUNIT_CASE(range_tree_test_set_enomem_keeps_inner_range),
	KUNIT_CASE(range_tree_test_find_then_clear_zero_alloc),
	KUNIT_CASE(range_tree_test_arena_4g_page_boundary),
	{}
};

static struct kunit_suite range_tree_test_suite = {
	.name = "bpf_range_tree",
	.init = rt_test_init,
	.test_cases = range_tree_test_cases,
};
kunit_test_suite(range_tree_test_suite);
