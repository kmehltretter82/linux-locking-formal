// SPDX-License-Identifier: MPL-2.0
/*
 * Extracted C11 concurrent algorithm for `rt_mutex` owner handoff (P7.3 / P7.4).
 * Verified jointly by GenMC (RC11/IMM) and Dartagnan/Dat3M (C11/IMM/TSO/ARM8/RISCV/POWER).
 *
 * Initial state: P0 holds rt_mutex (`owner = 1`). P0 writes shared payload `data = 42`
 * and releases `owner = 0` with release semantics. P1 tries `cmpxchg_acquire(0 -> 1)`
 * and reads `data`. If P1 acquires, it MUST observe `data == 42`.
 * Mutant build (-DBROKEN_BARRIER): relaxed release/acquire allows stale `data == 0`!
 */
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>

atomic_int rt_owner = 1;
atomic_int protected_data = 0;
atomic_int p1_acquired = 0;
atomic_int p1_observed = -1;

static void *holder_p0(void *arg)
{
    (void)arg;
    atomic_store_explicit(&protected_data, 42, memory_order_relaxed);
#ifdef BROKEN_BARRIER
    atomic_store_explicit(&rt_owner, 0, memory_order_relaxed);
#else
    atomic_store_explicit(&rt_owner, 0, memory_order_release);
#endif
    return NULL;
}

static void *acquirer_p1(void *arg)
{
    (void)arg;
    int expected = 0;
#ifdef BROKEN_BARRIER
    int ok = atomic_compare_exchange_strong_explicit(
        &rt_owner, &expected, 1, memory_order_relaxed, memory_order_relaxed);
#else
    int ok = atomic_compare_exchange_strong_explicit(
        &rt_owner, &expected, 1, memory_order_acquire, memory_order_relaxed);
#endif
    if (ok) {
        int v = atomic_load_explicit(&protected_data, memory_order_relaxed);
        atomic_store_explicit(&p1_observed, v, memory_order_relaxed);
        atomic_store_explicit(&p1_acquired, 1, memory_order_relaxed);
    }
    return NULL;
}

int main(void)
{
    pthread_t t0, t1;
    pthread_create(&t0, NULL, holder_p0, NULL);
    pthread_create(&t1, NULL, acquirer_p1, NULL);
    pthread_join(t0, NULL);
    pthread_join(t1, NULL);

    if (atomic_load_explicit(&p1_acquired, memory_order_relaxed) == 1) {
        assert(atomic_load_explicit(&p1_observed, memory_order_relaxed) == 42);
    }
    return 0;
}
