// SPDX-License-Identifier: MPL-2.0
/*
 * Extracted C11 concurrent algorithm for `raw_local_trylock_t` (P7.3 / P7.4).
 * Verified jointly by GenMC (RC11/IMM) and Dartagnan/Dat3M (C11/IMM/TSO/ARM8/RISCV/POWER).
 *
 * Mirrors `kernel/locking/raw-local-trylock/litmus/raw_local_trylock_nmi_reentrancy.litmus`:
 *   P0 and P1 both attempt `raw_local_trylock()` (CAS 0 -> 1), read `sheaf_data`,
 *   write their unique tag (1 or 2), and release via `raw_local_unlock()`.
 *   If both succeed, their critical sections MUST serialize: they can NEVER both
 *   observe the initial `sheaf_data == 0`!
 *
 * Mutant build (-DBROKEN_BARRIER): drops acquire/release semantics on lock/unlock ->
 * weak memory allows both threads to observe `sheaf_data == 0` (caught by BOTH
 * GenMC and Dat3M!).
 */
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>

atomic_int acquired = 0;
atomic_int sheaf_data = 0;
atomic_int p0_won = 0;
atomic_int p1_won = 0;
atomic_int p0_seen = -1;
atomic_int p1_seen = -1;

static int raw_local_trylock(void)
{
    int expected = 0;
#ifdef BROKEN_BARRIER
    return atomic_compare_exchange_strong_explicit(
        &acquired, &expected, 1, memory_order_relaxed, memory_order_relaxed);
#else
    return atomic_compare_exchange_strong_explicit(
        &acquired, &expected, 1, memory_order_acquire, memory_order_relaxed);
#endif
}

static void raw_local_unlock(void)
{
#ifdef BROKEN_BARRIER
    atomic_store_explicit(&acquired, 0, memory_order_relaxed);
#else
    atomic_store_explicit(&acquired, 0, memory_order_release);
#endif
}

static void *thread_p0(void *arg)
{
    (void)arg;
    if (raw_local_trylock()) {
        int v = atomic_load_explicit(&sheaf_data, memory_order_relaxed);
        atomic_store_explicit(&sheaf_data, 1, memory_order_relaxed);
        atomic_store_explicit(&p0_seen, v, memory_order_relaxed);
        atomic_store_explicit(&p0_won, 1, memory_order_relaxed);
        raw_local_unlock();
    }
    return NULL;
}

static void *thread_p1(void *arg)
{
    (void)arg;
    if (raw_local_trylock()) {
        int v = atomic_load_explicit(&sheaf_data, memory_order_relaxed);
        atomic_store_explicit(&sheaf_data, 2, memory_order_relaxed);
        atomic_store_explicit(&p1_seen, v, memory_order_relaxed);
        atomic_store_explicit(&p1_won, 1, memory_order_relaxed);
        raw_local_unlock();
    }
    return NULL;
}

int main(void)
{
    pthread_t t0, t1;
    pthread_create(&t0, NULL, thread_p0, NULL);
    pthread_create(&t1, NULL, thread_p1, NULL);
    pthread_join(t0, NULL);
    pthread_join(t1, NULL);

    if (atomic_load_explicit(&p0_won, memory_order_relaxed) == 1 &&
        atomic_load_explicit(&p1_won, memory_order_relaxed) == 1) {
        int s0 = atomic_load_explicit(&p0_seen, memory_order_relaxed);
        int s1 = atomic_load_explicit(&p1_seen, memory_order_relaxed);
        /* Serialization: cannot both observe initial value 0 */
        assert(!(s0 == 0 && s1 == 0));
    }
    return 0;
}
