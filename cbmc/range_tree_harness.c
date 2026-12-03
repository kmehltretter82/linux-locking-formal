// SPDX-License-Identifier: GPL-2.0
/*
 * CBMC inductive bounded verification harness (P2.1-P2.4) for the
 * kernel/bpf/range_tree.c interval-tree algorithm (Linux v7.4-rc5,
 * fe6ff8d5d67, including commits 3941710a504a and b51b058999e0).
 *
 * Explicit Verification Bounds (Inductive 1-Step over ALL Canonical Bitmaps):
 *   - UNIVERSE  = 8 slots (all 2^8 = 256 arbitrary valid bitmaps covered)
 *   - MAX_NODES = 6 nodes (max ceil(8/2) = 4 live intervals + 2 spare slots)
 *   - Inductive step: arbitrary valid canonical bitmap -> 1 arbitrary op
 *     (range_tree_clear, range_tree_set, or range_tree_find + clear) with
 *     nondeterministic kmalloc_nolock() failures.
 *   - Separate u32 boundary check verifying unguarded start - 1 / last + 1
 *     wraparound (range_tree.c:212-213) vs arena.c:302-304 precondition.
 *
 * Properties Verified:
 *   1. Interval invariants: valid (start <= last), disjoint, maximally coalesced.
 *   2. Exact semantic equivalence with the reference slot bitmap.
 *   3. Exact best-fit search oracle for range_tree_find() (s64 / -ENOENT):
 *      iff-existence, set-membership, interval-start alignment, minimal fit size.
 *   4. -ENOMEM rollback atomicity for both range_tree_clear() and range_tree_set().
 *   5. Zero-allocation guarantee after range_tree_find() (uaddr == 0 path).
 *   6. u32 boundary precondition (start == 0 / last == UINT32_MAX wraparound).
 *
 * Negative Controls:
 *   -DTEST_V3_PREALLOC_BUG : unconditional prealloc fails under memory.max
 *   -DTEST_BROKEN_FIND     : lowest-address stub violates best_fit_oracle
 *   -DTEST_U32_WRAPAROUND  : unguarded u32 wraparound violates u32_boundary
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

#ifndef UNIVERSE
#define UNIVERSE   8u
#endif
#ifndef MAX_NODES
#define MAX_NODES  6u
#endif

#define ENOMEM 12
#define ENOENT 2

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

static uint32_t rn_size(const struct range_node *rn)
{
	return rn->rn_last - rn->rn_start + 1u;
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

/* Faithful model of kernel/bpf/range_tree.c:range_tree_clear() (v7.4-rc5:136-183) */
static int range_tree_clear(struct range_tree *rt, uint32_t start, uint32_t len)
{
	uint32_t last = start + len - 1u;
	int rn_idx;

	while ((rn_idx = range_it_iter_first(rt, start, last)) >= 0) {
		struct range_node *rn = &rt->nodes[rn_idx];

		if (rn->rn_start < start && rn->rn_last > last) {
			uint32_t old_last = rn->rn_last;
			int new_idx = alloc_node(rt);

			if (new_idx < 0)
				return -ENOMEM;

			rn->rn_last = start - 1u;
			rt->nodes[new_idx].rn_start = last + 1u;
			rt->nodes[new_idx].rn_last = old_last;
		} else if (rn->rn_start < start) {
			rn->rn_last = start - 1u;
		} else if (rn->rn_last > last) {
			rn->rn_start = last + 1u;
			break;
		} else {
			free_node(rt, rn_idx);
		}
	}
	return 0;
}

/*
 * Faithful model of kernel/bpf/range_tree.c:range_tree_set() (v7.4-rc5:199-254).
 * Intentionally preserves the kernel's UNGUARDED u32 arithmetic at lines 212-213:
 *   left  = range_it_iter_first(rt, start - 1, start - 1);
 *   right = range_it_iter_first(rt, last + 1, last + 1);
 * Safe iff caller guarantees no interval contains UINT32_MAX (arena.c:302-304).
 */
static int range_tree_set(struct range_tree *rt, uint32_t start, uint32_t len)
{
	uint32_t last = start + len - 1u;
	int new_idx = -1;
	int left, right;
	int err;

	/* Already completely set? */
	left = range_it_iter_first(rt, start, last);
	if (left >= 0 && rt->nodes[left].rn_start <= start &&
	    rt->nodes[left].rn_last >= last)
		return 0;

	/* Unguarded u32 wraparound matching kernel/bpf/range_tree.c:212-213 */
	left = range_it_iter_first(rt, start - 1u, start - 1u);
	right = range_it_iter_first(rt, last + 1u, last + 1u);
	if (left < 0 && right < 0) {
		new_idx = alloc_node(rt);
		if (new_idx < 0)
			return -ENOMEM;
		/* Keep detached until inserted below */
		rt->nodes[new_idx].rn_start = UNIVERSE + 1u;
		rt->nodes[new_idx].rn_last = UNIVERSE + 1u;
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

/*
 * Faithful model of kernel/bpf/range_tree.c:__find_range() + range_tree_find()
 * (v7.4-rc5:55-82): best-fit (smallest interval with size >= len), returning
 * s64 (rn_start or -ENOENT).
 */
static int64_t range_tree_find(const struct range_tree *rt, uint32_t len)
{
	int best = -1;
	uint32_t best_sz = UINT32_MAX;

	for (uint32_t i = 0; i < MAX_NODES; i++) {
		if (!rt->nodes[i].in_use)
			continue;
		uint32_t sz = rn_size(&rt->nodes[i]);
		if (sz >= len) {
#ifdef TEST_BROKEN_FIND
			/* Negative control: lowest-address instead of best-fit */
			if (best < 0 || rt->nodes[i].rn_start < rt->nodes[best].rn_start) {
				best = (int)i;
				best_sz = sz;
			}
#else
			if (best < 0 || sz < best_sz) {
				best = (int)i;
				best_sz = sz;
			}
#endif
		}
	}
	return best >= 0 ? (int64_t)rt->nodes[best].rn_start : -(int64_t)ENOENT;
}

/* Independent best-fit oracle over reference bitmap ref[UNIVERSE] (P2.2) */
static void check_find_oracle(const uint8_t ref[UNIVERSE], uint32_t len, int64_t res)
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
		assert(res == -(int64_t)ENOENT);
		return;
	}

	/* Existence, bounds, interval-start alignment, set membership */
	assert(res >= 0 && (uint32_t)res < UNIVERSE);
	uint32_t s = (uint32_t)res;
	assert(s == 0u || ref[s - 1u] == 0u);
	assert(s + len <= UNIVERSE);

	uint32_t found_sz = 0;
	for (uint32_t q = s; q < UNIVERSE && ref[q]; q++)
		found_sz++;
	assert(found_sz >= len);
	assert(found_sz == min_fit_sz && "best_fit_oracle");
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
			assert(covered[p] == 0);
			covered[p] = 1;
		}

		for (uint32_t j = 0; j < MAX_NODES; j++) {
			if (i == j || !rt->nodes[j].in_use)
				continue;
			assert(rt->nodes[j].rn_start != l + 1u);
			assert(rt->nodes[j].rn_last + 1u != s);
		}
	}
	assert(live == rt->count);

	for (uint32_t p = 0; p < UNIVERSE; p++)
		assert(covered[p] == ref[p]);
}

/* Build canonical range_tree from an arbitrary bitmap ref[UNIVERSE] (P2.4) */
static void build_canonical_from_bitmap(struct range_tree *rt, const uint8_t ref[UNIVERSE])
{
	uint32_t slot = 0;
	uint32_t p = 0;

	for (uint32_t i = 0; i < MAX_NODES; i++) {
		rt->nodes[i].in_use = false;
		rt->nodes[i].rn_start = 0;
		rt->nodes[i].rn_last = 0;
	}
	rt->count = 0;

	while (p < UNIVERSE) {
		if (!ref[p]) {
			p++;
			continue;
		}
		uint32_t s = p;
		while (p < UNIVERSE && ref[p])
			p++;
		assert(slot < MAX_NODES);
		rt->nodes[slot].in_use = true;
		rt->nodes[slot].rn_start = s;
		rt->nodes[slot].rn_last = p - 1u;
		rt->count++;
		slot++;
	}
}

#ifdef TEST_U32_WRAPAROUND
/*
 * Negative control (P2.3): Demonstrates that range_tree_set(rt, 0, 1) with
 * unguarded `start - 1` (range_tree.c:212) corrupts an interval ending at
 * UINT32_MAX if the caller violates arena.c:302-304's upper-bound precondition.
 */
static void check_u32_wraparound(void)
{
	struct range_tree rt = { 0 };

	/* Interval [UINT32_MAX - 1, UINT32_MAX] present in tree */
	rt.nodes[0].in_use = true;
	rt.nodes[0].rn_start = UINT32_MAX - 1u;
	rt.nodes[0].rn_last = UINT32_MAX;
	rt.count = 1;

	force_alloc_fail = false;
	int err = range_tree_set(&rt, 0u, 1u);
	if (err == 0) {
		/* Every live node must still satisfy rn_start <= rn_last */
		for (uint32_t i = 0; i < MAX_NODES; i++) {
			if (!rt.nodes[i].in_use)
				continue;
			assert(rt.nodes[i].rn_start <= rt.nodes[i].rn_last && "u32_boundary");
		}
	}
}
#endif

int main(void)
{
#ifdef TEST_U32_WRAPAROUND
	check_u32_wraparound();
	return 0;
#endif

	struct range_tree rt = { 0 };
	uint8_t ref[UNIVERSE];

	/* Inductive hypothesis: arbitrary valid canonical bitmap of size UNIVERSE */
	for (uint32_t p = 0; p < UNIVERSE; p++)
		ref[p] = nondet_bool() ? 1u : 0u;
	build_canonical_from_bitmap(&rt, ref);
	check_invariants(&rt, ref);

	/* Inductive 1-step transition: arbitrary clear / set / find+clear */
	uint32_t op = nondet_u32();
	force_alloc_fail = false;

	if (op == 0u) {
		uint32_t start = nondet_u32();
		uint32_t len = nondet_u32();
		__CPROVER_assume(start < UNIVERSE);
		__CPROVER_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_clear(&rt, start, len);
		if (err == 0) {
			for (uint32_t p = start; p < start + len; p++)
				ref[p] = 0u;
		}
		check_invariants(&rt, ref);
	} else if (op == 1u) {
		uint32_t start = nondet_u32();
		uint32_t len = nondet_u32();
		__CPROVER_assume(start < UNIVERSE);
		__CPROVER_assume(len >= 1u && len <= UNIVERSE - start);

		int err = range_tree_set(&rt, start, len);
		if (err == 0) {
			for (uint32_t p = start; p < start + len; p++)
				ref[p] = 1u;
		}
		check_invariants(&rt, ref);
	} else {
		uint32_t len = nondet_u32();
		__CPROVER_assume(len >= 1u && len <= UNIVERSE);

		int64_t start = range_tree_find(&rt, len);
		check_find_oracle(ref, len, start);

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
				ref[p] = 0u;
			check_invariants(&rt, ref);
		}
	}

	return 0;
}
