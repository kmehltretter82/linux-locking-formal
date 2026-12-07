// SPDX-License-Identifier: MPL-2.0
/*
 * Extracted C11 concurrent algorithm for `llist_add()` + `irq_work_claim()` vs
 * `irq_work_single()` clear-before-drain (`llist_del_all()`) (P7.3 / P7.4).
 * Verified jointly by GenMC (RC11/IMM) and Dartagnan/Dat3M (C11/IMM/TSO/ARM8/RISCV/POWER).
 *
 * Safe build (default): Dekker full-barrier (seq_cst) ordering guarantees that
 * producer seeing irq_pending == 1 AND consumer draining empty list (0) is IMPOSSIBLE.
 * Mutant build (-DBROKEN_BARRIER): relaxed ordering (or late clear) permits lost wakeup!
 */
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>

atomic_int llist_head = 0;
atomic_int irq_pending = 1;
atomic_int prod_saw_pending = 0;
atomic_int cons_drained = 0;

static void *producer(void *arg)
{
    (void)arg;
#ifdef BROKEN_BARRIER
    atomic_store_explicit(&llist_head, 1, memory_order_relaxed);
    int p = atomic_load_explicit(&irq_pending, memory_order_relaxed);
#else
    atomic_exchange_explicit(&llist_head, 1, memory_order_seq_cst);
    int p = atomic_load_explicit(&irq_pending, memory_order_seq_cst);
#endif
    atomic_store_explicit(&prod_saw_pending, p, memory_order_relaxed);
    return NULL;
}

static void *consumer(void *arg)
{
    (void)arg;
#ifdef BROKEN_BARRIER
    /* Broken: relaxes ordering between clear and llist_del_all */
    atomic_store_explicit(&irq_pending, 0, memory_order_relaxed);
    int h = atomic_load_explicit(&llist_head, memory_order_relaxed);
#else
    /* Safe kernel/irq_work.c: clear PENDING with full barrier BEFORE llist_del_all */
    atomic_exchange_explicit(&irq_pending, 0, memory_order_seq_cst);
    int h = atomic_exchange_explicit(&llist_head, 0, memory_order_seq_cst);
#endif
    atomic_store_explicit(&cons_drained, h, memory_order_relaxed);
    return NULL;
}

int main(void)
{
    pthread_t tp, tc;
    pthread_create(&tp, NULL, producer, NULL);
    pthread_create(&tc, NULL, consumer, NULL);
    pthread_join(tp, NULL);
    pthread_join(tc, NULL);

    int saw_p = atomic_load_explicit(&prod_saw_pending, memory_order_relaxed);
    int drained = atomic_load_explicit(&cons_drained, memory_order_relaxed);
    /* Lost wakeup forbidden: cannot simultaneously skip wake (saw_p==1) AND drain nothing (drained==0) */
    assert(!(saw_p == 1 && drained == 0));
    return 0;
}
