#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""E1: counting edits for a v7.4-rc5 tree that already carries the mark of
P3.8 (make_mark_patch.py --all-classes).  Measurement only, not for posting.

Under the P3.2 churn the programs of E1 deadlock an unmarked PREEMPT_RT
kernel within seconds (P3.2.2, P3.5).  With the mark, kmalloc_nolock() and
kfree_nolock() refuse while a lock of the set is held, and the kernel keeps
running.  These edits look, just before that decision, at what the per-CPU
fast path holds:

  kmalloc_nolock()  the kmalloc cache the call would use; whether its main
                    sheaf on this CPU has an object; whether the memcg
                    charge is covered by the per-CPU obj stock (the objcg is
                    cached with enough bytes) or by the per-CPU page stock
                    (the memcg is cached with a page), or is not charged;
                    and, for calls that go on, whether alloc_from_pcs()
                    served them (to check the look against what happened).
  kfree_nolock()    whether the slab can go to the sheaves at all
                    (can_free_to_pcs()), and whether the main sheaf has room.

Each count is split by whether nolock_mark is non-zero, that is, whether a
lock of the set is held: those calls are the contexts Option (e) is meant
for.  The looks read per-CPU data without its lock, with preemption off.
A holder preempted inside its section (PREEMPT_RT) can leave it half
updated, so a single look can be wrong; over many calls that does not
matter.  /proc/e1_nolock prints the sums over all CPUs.

usage: make_count_patch.py <linux tree>
"""
import sys
from pathlib import Path

SLUB_DEFS = r'''
/*
 * E1 (measurement only, linux-locking-formal): what the per-CPU fast path
 * holds at each kmalloc_nolock() and kfree_nolock(), split by nolock_mark.
 */
#include <linux/proc_fs.h>
#include <linux/seq_file.h>

enum e1_item {
	E1_ALLOC,		/* calls with 0 < size <= KMALLOC_MAX_CACHE_SIZE */
	E1_ALLOC_NO_SHEAVES,	/* the cache has no per-CPU sheaves */
	E1_ALLOC_MAIN_HAS,	/* the main sheaf has an object */
	E1_ALLOC_MAIN_EMPTY,	/* the main sheaf is empty */
	E1_ALLOC_NOT_CHARGED,	/* no memcg charge */
	E1_ALLOC_OBJ_STOCK,	/* the obj stock covers the charge */
	E1_ALLOC_PAGE_STOCK,	/* only the page stock covers it */
	E1_ALLOC_NO_STOCK,	/* neither stock covers it */
	E1_ALLOC_PCS_SERVED,	/* alloc_from_pcs() returned an object */
	E1_ALLOC_PCS_MISSED,	/* alloc_from_pcs() returned NULL */
	E1_FREE,		/* kfree_nolock() calls that reach the sheaf test */
	E1_FREE_NOT_PCS,	/* can_free_to_pcs() is false */
	E1_FREE_NO_SHEAVES,
	E1_FREE_MAIN_ROOM,	/* the main sheaf has room */
	E1_FREE_MAIN_FULL,	/* the main sheaf is full */
	E1_NR,
};

static const char *const e1_name[E1_NR] = {
	"alloc", "alloc_no_sheaves", "alloc_main_has", "alloc_main_empty",
	"alloc_not_charged", "alloc_obj_stock", "alloc_page_stock",
	"alloc_no_stock", "alloc_pcs_served", "alloc_pcs_missed",
	"free", "free_not_pcs", "free_no_sheaves", "free_main_room",
	"free_main_full",
};

static DEFINE_PER_CPU(unsigned long [2][E1_NR], e1_count);

#define e1_inc(m, i)	this_cpu_inc(e1_count[m][i])

static void e1_peek_alloc(struct kmem_cache *s, gfp_t gfp)
{
	int m = nolock_marked() ? 1 : 0;
	struct slab_sheaf *main;

	guard(preempt)();
	e1_inc(m, E1_ALLOC);
	if (!s->cpu_sheaves) {
		e1_inc(m, E1_ALLOC_NO_SHEAVES);
	} else {
		main = READ_ONCE(this_cpu_ptr(s->cpu_sheaves)->main);
		e1_inc(m, main && READ_ONCE(main->size) ?
			  E1_ALLOC_MAIN_HAS : E1_ALLOC_MAIN_EMPTY);
	}
	if (!memcg_kmem_online() ||
	    (!(gfp & __GFP_ACCOUNT) && !(s->flags & SLAB_ACCOUNT)))
		e1_inc(m, E1_ALLOC_NOT_CHARGED);
	else
		e1_inc(m, E1_ALLOC_NOT_CHARGED + e1_memcg_peek(s, gfp));
}

static int e1_show(struct seq_file *sf, void *v)
{
	int m, i, cpu;

	for (m = 0; m < 2; m++)
		for (i = 0; i < E1_NR; i++) {
			unsigned long sum = 0;

			for_each_possible_cpu(cpu)
				sum += per_cpu(e1_count, cpu)[m][i];
			seq_printf(sf, "E1_COUNT %s %s %lu\n",
				   m ? "marked" : "unmarked", e1_name[i], sum);
		}
	return 0;
}

static int __init e1_init(void)
{
	proc_create_single("e1_nolock", 0444, NULL, e1_show);
	return 0;
}
late_initcall(e1_init);

'''

SLUB_FREE_DEF = r'''/* E1 (measurement only): the sheaf test of kfree_nolock(). */
static void e1_peek_free(struct kmem_cache *s, struct slab *slab)
{
	int m = nolock_marked() ? 1 : 0;
	struct slab_sheaf *main;

	guard(preempt)();
	e1_inc(m, E1_FREE);
	if (!can_free_to_pcs(slab)) {
		e1_inc(m, E1_FREE_NOT_PCS);
	} else if (!s->cpu_sheaves) {
		e1_inc(m, E1_FREE_NO_SHEAVES);
	} else {
		main = READ_ONCE(this_cpu_ptr(s->cpu_sheaves)->main);
		e1_inc(m, main && READ_ONCE(main->size) < s->sheaf_capacity ?
			  E1_FREE_MAIN_ROOM : E1_FREE_MAIN_FULL);
	}
}

'''

MEMCG_DEF = r'''
/*
 * E1 (measurement only, linux-locking-formal): would the per-CPU stocks
 * cover the charge of one object of s?  1: the obj stock holds the objcg
 * with enough bytes; 2: only the page stock holds its memcg with a page;
 * 3: neither; 0: there is no objcg to charge.
 */
int e1_memcg_peek(struct kmem_cache *s, gfp_t gfp)
{
	struct obj_cgroup *objcg = current_obj_cgroup();
	size_t size = obj_full_size(s);
	struct obj_stock_pcp *os;
	struct memcg_stock_pcp *ms;
	struct mem_cgroup *memcg;
	int i, ret = 3;

	if (!objcg)
		return 0;
	os = this_cpu_ptr(&obj_stock);
	for (i = 0; i < NR_OBJ_STOCK; i++)
		if (READ_ONCE(os->cached[i]) == objcg &&
		    READ_ONCE(os->nr_bytes[i]) >= size)
			return 1;
	rcu_read_lock();
	memcg = obj_cgroup_memcg(objcg);
	ms = this_cpu_ptr(&memcg_stock);
	for (i = 0; i < NR_MEMCG_STOCK; i++)
		if (READ_ONCE(ms->cached[i]) == memcg && READ_ONCE(ms->nr_pages[i]))
			ret = 2;
	rcu_read_unlock();
	return ret;
}
'''

EDITS = [
    ("mm/slub.c",
     "static void *__kmalloc_nolock_noprof(DECL_TOKEN_PARAMS(size, token), gfp_t gfp_flags,\n",
     SLUB_DEFS + "static void *__kmalloc_nolock_noprof(DECL_TOKEN_PARAMS(size, token), gfp_t gfp_flags,\n"),
    ("mm/slub.c",
     "\tif (unlikely(!size))\n\t\treturn ZERO_SIZE_PTR;\n\n\tif (!can_spin_trylock())\n\t\treturn NULL;\n",
     "\tif (unlikely(!size))\n\t\treturn ZERO_SIZE_PTR;\n\n"
     "\tif (size <= KMALLOC_MAX_CACHE_SIZE)\n"
     "\t\te1_peek_alloc(kmalloc_slab(size, NULL, gfp_flags, PASS_TOKEN_PARAM(token),\n"
     "\t\t\t\t\t   ac->alloc_flags), gfp_flags);\n\n"
     "\tif (!can_spin_trylock())\n\t\treturn NULL;\n"),
    ("mm/slub.c",
     "\tret = alloc_from_pcs(s, gfp_flags, ac->alloc_flags, node);\n\tif (ret)\n\t\tgoto success;\n",
     "\tret = alloc_from_pcs(s, gfp_flags, ac->alloc_flags, node);\n"
     "\te1_inc(nolock_marked() ? 1 : 0, ret ? E1_ALLOC_PCS_SERVED : E1_ALLOC_PCS_MISSED);\n"
     "\tif (ret)\n\t\tgoto success;\n"),
    ("mm/slub.c",
     "void kfree_nolock(const void *object)\n{\n",
     SLUB_FREE_DEF + "void kfree_nolock(const void *object)\n{\n"),
    # The mark patch's kfree_nolock() condition.
    ("mm/slub.c",
     "\tif (likely(!nolock_marked()) && likely(can_free_to_pcs(slab)) &&\n",
     "\te1_peek_free(s, slab);\n"
     "\tif (likely(!nolock_marked()) && likely(can_free_to_pcs(slab)) &&\n"),
    ("mm/slab.h",
     "#endif /* MM_SLAB_H */\n",
     "int e1_memcg_peek(struct kmem_cache *s, gfp_t gfp);\n\n#endif /* MM_SLAB_H */\n"),
    ("mm/memcontrol.c",
     "static inline size_t obj_full_size(struct kmem_cache *s)\n{\n\t/*\n"
     "\t * For each accounted object there is an extra space which is used\n"
     "\t * to store obj_cgroup membership. Charge it too.\n\t */\n"
     "\treturn s->size + sizeof(struct obj_cgroup *);\n}\n",
     "static inline size_t obj_full_size(struct kmem_cache *s)\n{\n\t/*\n"
     "\t * For each accounted object there is an extra space which is used\n"
     "\t * to store obj_cgroup membership. Charge it too.\n\t */\n"
     "\treturn s->size + sizeof(struct obj_cgroup *);\n}\n" + MEMCG_DEF),
]


def main():
    tree = Path(sys.argv[1])
    texts = {}
    for rel, old, new in EDITS:
        s = texts.setdefault(rel, (tree / rel).read_text())
        if s.count(old) != 1:
            raise SystemExit(f"{rel}: expected one {old[:70]!r}, found {s.count(old)}")
        texts[rel] = s.replace(old, new)
    for rel, s in texts.items():
        (tree / rel).write_text(s)
        print(f"edited {rel}")


if __name__ == "__main__":
    main()
