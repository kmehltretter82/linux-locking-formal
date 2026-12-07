// SPDX-License-Identifier: MPL-2.0
/*
 * CBMC bounded verification harness for memcg nolock object accounting (P6.4).
 *
 * Verifies exact hierarchical charge conservation:
 *     c_recorded == c_live + c_reserved + c_pending
 * across nondeterministic sequences of:
 *   - refill_obj_stock()
 *   - obj_cgroup_charge_nolock()
 *   - memcg_alloc_abort_single()   (fixed in slab/for-7.5/kmalloc_nolock 94fa741f681)
 *   - obj_cgroup_uncharge_nolock()
 *   - drain_stock_and_deferred()
 *
 * Negative controls:
 *   -DTEST_PRE_94FA741F_ABORT_LEAK   -> fails assertion "memcg_charge_conservation"
 *   -DTEST_PRE_94FA741F_SYNC_RELEASE -> fails assertion "no_sync_objcg_release_in_nolock"
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern unsigned int nondet_uint(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

#define MAX_STEPS 6
#define MAX_QUANTA 16U
#define OBJ_SIZE 64U

struct memcg_state {
    uint32_t c_recorded;   /* Total bytes charged to parent page_counter */
    uint32_t c_live;       /* Bytes held by live slab objects */
    uint32_t c_reserved;   /* Cached pre-charged bytes in per-CPU obj_stock */
    uint32_t c_pending;    /* Bytes queued for deferred async uncharge/release */
    uint32_t objcg_refs;   /* Reference count on obj_cgroup */
    bool     sync_release_in_nolock;
};

static void check_invariants(const struct memcg_state *s)
{
    assert(s->c_recorded == s->c_live + s->c_reserved + s->c_pending &&
           "memcg_charge_conservation");
    assert(!s->sync_release_in_nolock &&
           "no_sync_objcg_release_in_nolock");
    assert(s->objcg_refs >= 1U && "objcg_refcount_alive");
}

static void refill_obj_stock(struct memcg_state *s, uint32_t bytes)
{
    if (s->c_recorded <= (MAX_QUANTA * OBJ_SIZE) - bytes) {
        s->c_recorded += bytes;
        s->c_reserved += bytes;
    }
}

static bool obj_cgroup_charge_nolock(struct memcg_state *s, uint32_t bytes)
{
    if (s->c_reserved < bytes)
        return false;
    s->c_reserved -= bytes;
    s->c_live += bytes;
    s->objcg_refs += 1U;
    return true;
}

static void memcg_alloc_abort_single(struct memcg_state *s, uint32_t bytes)
{
    if (s->c_live < bytes || s->objcg_refs <= 1U)
        return;

    s->c_live -= bytes;
    s->objcg_refs -= 1U;

#ifdef TEST_PRE_94FA741F_ABORT_LEAK
    /* Seeded pre-94fa741f681 bug: drops uncharge instead of returning to stock/pending */
    (void)bytes;
#elif defined(TEST_PRE_94FA741F_SYNC_RELEASE)
    /* Seeded pre-94fa741f681 bug: invokes synchronous obj_cgroup_release in nolock */
    s->c_recorded -= bytes;
    s->sync_release_in_nolock = true;
#else
    /* Fixed 94fa741f681 path: defer uncharge & objcg_put asynchronously */
    s->c_pending += bytes;
#endif
}

static void obj_cgroup_uncharge_nolock(struct memcg_state *s, uint32_t bytes, bool defer)
{
    if (s->c_live < bytes || s->objcg_refs <= 1U)
        return;

    s->c_live -= bytes;
    s->objcg_refs -= 1U;
    if (defer)
        s->c_pending += bytes;
    else
        s->c_reserved += bytes;
}

static void drain_deferred(struct memcg_state *s, uint32_t bytes)
{
    if (s->c_pending >= bytes && s->c_recorded >= bytes) {
        s->c_pending -= bytes;
        s->c_recorded -= bytes;
    }
}

static void drain_stock(struct memcg_state *s, uint32_t bytes)
{
    if (s->c_reserved >= bytes && s->c_recorded >= bytes) {
        s->c_reserved -= bytes;
        s->c_recorded -= bytes;
    }
}

int main(void)
{
    struct memcg_state st = {
        .c_recorded = 2U * OBJ_SIZE,
        .c_live = 0U,
        .c_reserved = 2U * OBJ_SIZE,
        .c_pending = 0U,
        .objcg_refs = 1U,
        .sync_release_in_nolock = false,
    };

    check_invariants(&st);

    for (unsigned int step = 0; step < MAX_STEPS; step++) {
        unsigned int op = nondet_uint();
        __CPROVER_assume(op < 6U);

        switch (op) {
        case 0:
            refill_obj_stock(&st, OBJ_SIZE);
            break;
        case 1:
            (void)obj_cgroup_charge_nolock(&st, OBJ_SIZE);
            break;
        case 2:
            if (obj_cgroup_charge_nolock(&st, OBJ_SIZE))
                memcg_alloc_abort_single(&st, OBJ_SIZE);
            break;
        case 3:
            obj_cgroup_uncharge_nolock(&st, OBJ_SIZE, nondet_bool());
            break;
        case 4:
            drain_deferred(&st, OBJ_SIZE);
            break;
        case 5:
            drain_stock(&st, OBJ_SIZE);
            break;
        }
        check_invariants(&st);
    }

    return 0;
}
