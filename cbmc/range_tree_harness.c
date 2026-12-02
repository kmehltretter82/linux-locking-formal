// SPDX-License-Identifier: GPL-2.0
/*
 * CBMC bounded model checking harness for the kernel/bpf/range_tree.c
 * interval-tree algorithm (Linux v7.4-rc5, including commits 3941710a504a
 * and b51b058999e0).
 *
 * Verifies against a ground-truth slot bitmask under arbitrary sequences of
 * range_tree_clear(), range_tree_set(), and range_tree_find() with
 * nondeterministic kmalloc_nolock() failures:
 *
 *   1. Interval invariants: valid (start <= last), strictly ordered, disjoint,
 *      and maximally coalesced (no adjacent intervals).
 *   2. Exact semantic equivalence with the reference slot bitmask.
 *   3. -ENOMEM rollback atomicity: if kmalloc_nolock() fails during either
 *      range_tree_clear() or range_tree_set(), the tree is completely unchanged.
 *   4. Allocation-necessity invariant (explaining why v3 Patch 1 regressed !RT):
 *      after range_tree_find(rt, len) returns start >= 0, range_tree_clear()
 *      NEVER allocates a node and NEVER fails with -ENOMEM.
 *
 * Run:
 *   cbmc cbmc/range_tree_harness.c --bounds-check --pointer-check --unwind 20
 *   cbmc -DTEST_V3_PREALLOC_BUG cbmc/range_tree_harness.c --unwind 20
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

#ifndef UNIVERSE
#define UNIVERSE   6u
#endif
#ifndef MAX_NODES
#define MAX_NODES  4u
#endif
#ifndef NUM_STEPS
#define NUM_STEPS  3
#endif

#define ENOMEM 12
#define ESRCH  3

extern bool nondet_bool(void);
extern uint32_t nondet_u32(void);

struct range_node {
	bool in_use;
	uint32_t rn_start;
	uint32_t rn_last; /* inclusive */
};

struct range_tree {
	struct range_node nodes[MAX_NODES];
	uint32_t count;
};

static uint32_t kmalloc_calls;
static bool force_alloc_fail;

static int alloc_node(struct range_tree *rt)
{
	kmalloc_calls++;
	if (force_alloc_fail || nondet_bool())
		return -1;
	for (uint32_t i = 0; i < MAX_NODES; i++) {
		if (!rt->nodes[i].in_use) {
			rt->nodes[i].in_use = true;
			rt->count++;
			return (int)i;
		}
	}
	return -1;
}

static void free_node(struct range_tree *rt, int idx)
{
	assert(idx >= 0 && (uint32_t)idx < MAX_NODES);
	assert(rt->nodes[idx].in_use);
	rt->nodes[idx].in_use = false;
	rt->count--;
}

/* Return index of first interval overlapping [start, last], or -1. */
static int range_it_iter_first(const struct range_tree *rt,
			       uint32_t start, uint32_t last)
{
	int best = -1;

	if (start > last)
		return -1;
	for (uint32_t i = 0; i < MAX_NODES; i++) {
		if (!rt->nodes[i].in_use)
			continue;
		if (rt->nodes[i].rn_last < start || rt->nodes[i].rn_start > last)
			continue;
		if (best < 0 || rt->nodes[i].rn_start < rt->nodes[best].rn_start)
			best = (int)i;
	}
	return best;
}

/* Faithful model of kernel/bpf/range_tree.c:range_tree_clear() (v7.4-rc5) */
static int range_tree_clear(struct range_tree *rt, uint32_t start, uint32_t len)
{
	uint32_t last = start + len - 1;
	int rn_idx;

	while ((rn_idx = range_it_iter_first(rt, start, last)) >= 0) {
		struct range_node *rn = &rt->nodes[rn_idx];

		if (rn->rn_start < start && rn->rn_last > last) {
			uint32_t old_last = rn->rn_last;
			int new_idx = alloc_node(rt);

			if (new_idx < 0)
				return -ENOMEM;

			rn->rn_last = start - 1;
			rt->nodes[new_idx].rn_start = last + 1;
			rt->nodes[new_idx].rn_last = old_last;
		} else if (rn->rn_start < start) {
			rn->rn_last = start - 1;
		} else if (rn->rn_last > last) {
			rn->rn_start = last + 1;
			break;
		} else {
			free_node(rt, rn_idx);
		}
	}
	return 0;
}

/* Faithful model of kernel/bpf/range_tree.c:range_tree_set() (v7.4-rc5) */
static int range_tree_set(struct range_tree *rt, uint32_t start, uint32_t len)
{
	uint32_t last = start + len - 1;
	int new_idx = -1;
	int left, right;
	int err;

	/* Already completely set? */
	left = range_it_iter_first(rt, start, last);
	if (left >= 0 && rt->nodes[left].rn_start <= start &&
	    rt->nodes[left].rn_last >= last)
		return 0;

	left = (start > 0) ? range_it_iter_first(rt, start - 1, start - 1) : -1;
	right = (last + 1 < UNIVERSE) ? range_it_iter_first(rt, last + 1, last + 1) : -1;
	if (left < 0 && right < 0) {
		new_idx = alloc_node(rt);
		if (new_idx < 0)
			return -ENOMEM;
		/* Keep detached until inserted below */
		rt->nodes[new_idx].rn_start = UNIVERSE + 1;
		rt->nodes[new_idx].rn_last = UNIVERSE + 1;
	}

	err = range_tree_clear(rt, start, len);
	if (err) {
		if (new_idx >= 0)
			free_node(rt, new_idx);
		return err;
	}

	if (left >= 0 && right >= 0) {
		rt->nodes[left].rn_last = rt->nodes[right].rn_last;
		free_node(rt, right);
	} else if (left >= 0) {
		rt->nodes[left].rn_last = last;
	} else if (right >= 0) {
		rt->nodes[right].rn_start = start;
	} else {
		rt->nodes[new_idx].rn_start = start;
		rt->nodes[new_idx].rn_last = last;
	}
	return 0;
}

/* Faithful model of range_tree_find(): returns rn_start of a fitting interval */
static int range_tree_find(const struct range_tree *rt, uint32_t len)
{
	int best = -1;

	for (uint32_t i = 0; i < MAX_NODES; i++) {
		if (!rt->nodes[i].in_use)
			continue;
		uint32_t sz = rt->nodes[i].rn_last - rt->nodes[i].rn_start + 1;
		if (sz >= len) {
			if (best < 0 || rt->nodes[i].rn_start < rt->nodes[best].rn_start)
				best = (int)i;
		}
	}
	return best >= 0 ? (int)rt->nodes[best].rn_start : -ESRCH;
}

/* Check structural invariants and bitmask equivalence */
static void check_invariants(const struct range_tree *rt, const uint8_t ref[UNIVERSE])
{
	uint8_t covered[UNIVERSE] = { 0 };
	uint32_t live = 0;

	for (uint32_t i = 0; i < MAX_NODES; i++) {
		if (!rt->nodes[i].in_use)
			continue;
		live++;
		uint32_t s = rt->nodes[i].rn_start;
		uint32_t l = rt->nodes[i].rn_last;
		assert(s <= l && l < UNIVERSE);

		for (uint32_t p = s; p <= l; p++) {
			/* Disjointness */
			assert(covered[p] == 0);
			covered[p] = 1;
		}

		/* Maximally coalesced: no other interval is adjacent */
		for (uint32_t j = 0; j < MAX_NODES; j++) {
			if (i == j || !rt->nodes[j].in_use)
				continue;
			assert(rt->nodes[j].rn_start != l + 1);
			assert(rt->nodes[j].rn_last + 1 != s);
		}
	}
	assert(live == rt->count);

	for (uint32_t p = 0; p < UNIVERSE; p++)
		assert(covered[p] == ref[p]);
}

int main(void)
{
	struct range_tree rt = { 0 };
	uint8_t ref[UNIVERSE] = { 0 };

	/* Initial full range [0, UNIVERSE - 1] */
	force_alloc_fail = false;
	rt.nodes[0].in_use = true;
	rt.nodes[0].rn_start = 0;
	rt.nodes[0].rn_last = UNIVERSE - 1;
	rt.count = 1;
	for (uint32_t p = 0; p < UNIVERSE; p++)
		ref[p] = 1;
	check_invariants(&rt, ref);

	/* Bounded nondeterministic sequence of arbitrary clear/set/find ops */
	for (int step = 0; step < NUM_STEPS; step++) {
		uint32_t op = nondet_u32();

		if (op == 0) {
			/* Arbitrary fixed-address clear with nondet -ENOMEM */
			uint32_t start = nondet_u32();
			uint32_t len = nondet_u32();
			__CPROVER_assume(start < UNIVERSE);
			__CPROVER_assume(len >= 1 && len <= UNIVERSE - start);

			int err = range_tree_clear(&rt, start, len);
			if (err == 0) {
				for (uint32_t p = start; p < start + len; p++)
					ref[p] = 0;
			}
			/* On -ENOMEM, ref is unchanged -> verifies rollback atomicity! */
			check_invariants(&rt, ref);
		} else if (op == 1) {
			/* Arbitrary range_tree_set with nondet -ENOMEM */
			uint32_t start = nondet_u32();
			uint32_t len = nondet_u32();
			__CPROVER_assume(start < UNIVERSE);
			__CPROVER_assume(len >= 1 && len <= UNIVERSE - start);

			int err = range_tree_set(&rt, start, len);
			if (err == 0) {
				for (uint32_t p = start; p < start + len; p++)
					ref[p] = 1;
			}
			/* On -ENOMEM, ref is unchanged -> verifies rollback atomicity! */
			check_invariants(&rt, ref);
		} else {
			/*
			 * uaddr == 0 path: range_tree_find() + range_tree_clear().
			 * Even when kmalloc_nolock() ALWAYS fails (e.g. memcg at
			 * memory.max), this path must allocate 0 nodes and succeed!
			 */
			uint32_t len = nondet_u32();
			__CPROVER_assume(len >= 1 && len <= UNIVERSE);

			int start = range_tree_find(&rt, len);
			if (start >= 0) {
				kmalloc_calls = 0;
				force_alloc_fail = true;
#ifdef TEST_V3_PREALLOC_BUG
				/* Models v3 Patch 1's unconditional preallocation */
				int spare = alloc_node(&rt);
				assert(spare >= 0); /* Expected to FAIL under memory.max! */
				free_node(&rt, spare);
#endif
				int err = range_tree_clear(&rt, (uint32_t)start, len);
				force_alloc_fail = false;

				assert(err == 0);
				assert(kmalloc_calls == 0);
				for (uint32_t p = (uint32_t)start; p < (uint32_t)start + len; p++)
					ref[p] = 0;
				check_invariants(&rt, ref);
			}
		}
	}

	return 0;
}
