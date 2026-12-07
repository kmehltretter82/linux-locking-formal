// SPDX-License-Identifier: GPL-2.0
/*
 * KLEE symbolic verification harness (P2.5) compiling and verifying the
 * UNMODIFIED Linux v7.4-rc5 (fe6ff8d5d67) kernel/bpf/range_tree.c AND
 * UNMODIFIED tagged-pointer lib/rbtree.c + kernel rbtree headers against
 * an independent bitmap, best-fit, and red-black tree invariant oracle.
 *
 * Why KLEE complements CBMC here:
 *   CBMC 6.10.0 and ESBMC 8.8.0 represent pointers as (object_id, offset)
 *   pairs in static GOTO symex; Linux's tagged-pointer bitmask
 *   rb_parent(r) = (struct rb_node *)(r->__rb_parent_color & ~3) loses
 *   constant-offset tracking and expands dereferences into nested
 *   byte_extract/byte_update expressions (>64 GiB RAM on 2-interval masks).
 *   KLEE maps concrete static/heap objects to aligned 64-bit addresses, so
 *   tagged-pointer arithmetic evaluates directly while keeping initial
 *   bitmaps, operations, ranges, and kmalloc_nolock() -ENOMEM outcomes
 *   symbolic.
 *
 * Explicit Verification Bounds:
 *   - Configurable UNIVERSE (default 5; supports up to 8 with 5 node slots)
 *   - MAX_SLOTS = (UNIVERSE + 1) / 2 + 1 (max disjoint intervals + 1 spare)
 *   - Deterministic fixed-pool allocator with symbolic -ENOMEM injection
 *     and leak / double-free / unknown-pointer checks.
 */

#include <klee/klee.h>
#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

static bool nondet_bool(void)
{
	bool b;
	klee_make_symbolic(&b, sizeof(b), "nondet_bool");
	return b;
}

static uint32_t nondet_u32(void)
{
	uint32_t v;
	klee_make_symbolic(&v, sizeof(v), "nondet_u32");
	return v;
}

#include "../kernel_v74rc5/lib/rbtree.c"
#include "../kernel_v74rc5/kernel/bpf/range_tree.c"

#ifndef UNIVERSE
#define UNIVERSE 5u
#endif

#define MAX_INIT_INTERVALS ((UNIVERSE + 1u) / 2u)
#define MAX_SLOTS          (MAX_INIT_INTERVALS + 1u)

#if UNIVERSE > 31
#error "UNIVERSE must fit below bit 31 of the constructor mask"
#endif

static struct range_node slots[MAX_SLOTS];
static bool used[MAX_SLOTS];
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
	for (uint32_t i = 0; i < MAX_SLOTS; i++) {
		if (!used[i]) {
			used[i] = true;
			live_allocs++;
			return &slots[i];
		}
	}
	return NULL;
}

void kfree_nolock(const void *p)
{
	if (!p)
		return;
	for (uint32_t i = 0; i < MAX_SLOTS; i++) {
		if (p == &slots[i]) {
			assert(used[i]);
			used[i] = false;
			live_allocs--;
			return;
		}
	}
	assert(0 && "kfree_nolock of unknown pointer");
}

/*
 * Check genuine red-black tree invariants on the tagged-pointer struct rb_node:
 *   - root is black (or NULL)
 *   - every child's rb_parent() points back to its parent
 *   - no red node has a red child
 *   - every root-to-NULL path has identical black height
 *   - node count equals expected_nodes
 *   - rb_leftmost matches rb_first()
 */
static int check_rb_subtree(struct rb_node *n, struct rb_node *expected_parent,
			    bool check_it_aug, uint32_t *visited)
{
	if (!n)
		return 1; /* NULL leaf counts as 1 black node */

	assert(rb_parent(n) == expected_parent);
	(*visited)++;
	assert(*visited <= MAX_SLOTS);

	if (rb_is_red(n)) {
		assert(expected_parent != NULL);
		assert(!n->rb_left || rb_is_black(n->rb_left));
		assert(!n->rb_right || rb_is_black(n->rb_right));
	}

	int lh = check_rb_subtree(n->rb_left, n, check_it_aug, visited);
	int rh = check_rb_subtree(n->rb_right, n, check_it_aug, visited);
	assert(lh == rh);

	if (check_it_aug) {
		struct range_node *rn = rb_entry(n, struct range_node, rn_rbnode);
		u32 expected_max = rn->rn_last;
		if (n->rb_left) {
			struct range_node *ln = rb_entry(n->rb_left, struct range_node, rn_rbnode);
			assert(ln->rn_start <= rn->rn_start);
			if (ln->__rn_subtree_last > expected_max)
				expected_max = ln->__rn_subtree_last;
		}
		if (n->rb_right) {
			struct range_node *rrn = rb_entry(n->rb_right, struct range_node, rn_rbnode);
			assert(rn->rn_start <= rrn->rn_start);
			if (rrn->__rn_subtree_last > expected_max)
				expected_max = rrn->__rn_subtree_last;
		}
		assert(rn->__rn_subtree_last == expected_max);
	} else {
		struct range_node *rn = rb_entry(n, struct range_node, rb_range_size);
		u32 sz = rn_size(rn);
		if (n->rb_left) {
			struct range_node *ln = rb_entry(n->rb_left, struct range_node, rb_range_size);
			assert(rn_size(ln) >= sz);
		}
		if (n->rb_right) {
			struct range_node *rrn = rb_entry(n->rb_right, struct range_node, rb_range_size);
			assert(rn_size(rrn) <= sz);
		}
	}

	return lh + (rb_is_black(n) ? 1 : 0);
}

static void check_rbtree_invariants(struct range_tree *rt, uint32_t expected_nodes)
{
	struct rb_node *it_root = rt->it_root.rb_root.rb_node;
	struct rb_node *sz_root = rt->range_size_root.rb_root.rb_node;
	uint32_t it_visited = 0, sz_visited = 0;

	assert(!it_root || rb_is_black(it_root));
	assert(!sz_root || rb_is_black(sz_root));

	check_rb_subtree(it_root, NULL, true, &it_visited);
	check_rb_subtree(sz_root, NULL, false, &sz_visited);

	assert(it_visited == expected_nodes);
	assert(sz_visited == expected_nodes);
	assert(rt->it_root.rb_leftmost == rb_first(&rt->it_root.rb_root));
	assert(rt->range_size_root.rb_leftmost == rb_first(&rt->range_size_root.rb_root));
}

static void check_kernel_invariants(struct range_tree *rt, const uint8_t ref[UNIVERSE])
{
	uint8_t covered[UNIVERSE] = { 0 };
	uint32_t live = 0;

	for (uint32_t i = 0; i < MAX_SLOTS; i++) {
		if (!used[i])
			continue;
		live++;
		uint32_t s = slots[i].rn_start;
		uint32_t l = slots[i].rn_last;
		assert(s <= l && l < UNIVERSE);
		for (uint32_t p = s; p <= l; p++) {
			assert(covered[p] == 0u);
			covered[p] = 1u;
		}
		for (uint32_t j = 0; j < MAX_SLOTS; j++) {
			if (i == j || !used[j])
				continue;
			assert(slots[j].rn_start != l + 1u);
			assert(slots[j].rn_last + 1u != s);
		}
	}
	assert(live == live_allocs);

	check_rbtree_invariants(rt, live);

	for (uint32_t p = 0; p < UNIVERSE; p++) {
		assert(covered[p] == ref[p]);
		int rc = is_range_tree_set(rt, p, 1u);
		assert(rc == (ref[p] ? 0 : -ESRCH));
	}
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

#ifdef TEST_U32_WRAPAROUND
	/* Negative control: unguarded start - 1 wraps to UINT32_MAX */
	struct range_node *rn_hi = kmalloc_nolock(sizeof(*rn_hi), __GFP_ACCOUNT, NUMA_NO_NODE);
	assert(rn_hi != NULL);
	rn_hi->rn_start = UINT32_MAX;
	rn_hi->rn_last = UINT32_MAX;
	range_it_insert(rn_hi, &rt);
	/* range_tree_set(0, 1) probes start - 1 == UINT32_MAX and coalesces with [UINT32_MAX, UINT32_MAX] */
	int werr = range_tree_set(&rt, 0u, 1u);
	assert(werr == 0);
	assert(is_range_tree_set(&rt, 0u, 1u) == 0 && "u32_wraparound_corruption");
	return 0;
#endif

#ifdef INIT_MASK
	uint32_t init_mask = (uint32_t)(INIT_MASK);
#else
	uint32_t init_mask = nondet_u32();
#endif
	klee_assume(init_mask < (1u << UNIVERSE));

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

	allow_alloc_fail = true;

#ifdef TEST_OP
	uint32_t op = (uint32_t)(TEST_OP);
#else
	uint32_t op = nondet_u32();
#endif
	klee_assume(op < 4u);

	if (op == 0u) {
		uint32_t start = nondet_u32();
		uint32_t len = nondet_u32();
		klee_assume(start < UNIVERSE);
		klee_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_clear(&rt, start, len);
#ifdef TEST_BROKEN_ROLLBACK
		/* Negative control: pretend clear succeeded even on -ENOMEM */
		if (err != 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 0u;
		}
#endif
		if (err == 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 0u;
		}
		check_kernel_invariants(&rt, ref);
	} else if (op == 1u) {
		uint32_t start = nondet_u32();
		uint32_t len = nondet_u32();
		klee_assume(start < UNIVERSE);
		klee_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_set(&rt, start, len);
		if (err == 0) {
			for (uint32_t q = start; q < start + len; q++)
				ref[q] = 1u;
		}
		check_kernel_invariants(&rt, ref);
	} else if (op == 2u) {
		uint32_t len = nondet_u32();
		klee_assume(len >= 1u && len <= UNIVERSE);

		s64 start = range_tree_find(&rt, len);
#ifdef TEST_BROKEN_FIND
		/* Negative control: return lowest fitting interval instead of best fit */
		if (start >= 0 && rt.it_root.rb_leftmost) {
			struct range_node *first = rb_entry(rt.it_root.rb_leftmost,
							    struct range_node, rn_rbnode);
			if (rn_size(first) >= len)
				start = first->rn_start;
		}
#endif
		check_find_oracle(ref, len, start);

		if (start >= 0) {
			kmalloc_calls = 0;
			force_alloc_fail = true;
			int err = range_tree_clear(&rt, (uint32_t)start, len);
			force_alloc_fail = false;

#ifdef TEST_V3_PREALLOC_BUG
			/* Negative control: pre-allocating a node on clear fails under memory.max */
			kmalloc_calls++;
#endif
			assert(err == 0);
			assert(kmalloc_calls == 0);
			for (uint32_t q = (uint32_t)start; q < (uint32_t)start + len; q++)
				ref[q] = 0u;
			check_kernel_invariants(&rt, ref);
		}
	} else {
		range_tree_destroy(&rt);
		assert(live_allocs == 0u);
		assert(rt.it_root.rb_root.rb_node == NULL);
		assert(rt.range_size_root.rb_root.rb_node == NULL);
		assert(rt.it_root.rb_leftmost == NULL);
		assert(rt.range_size_root.rb_leftmost == NULL);
	}

	return 0;
}
