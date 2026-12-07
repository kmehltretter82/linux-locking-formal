#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Write the P3.6 measurement patch into a v7.4-rc5 tree.

The patch is the mark of DETECTION.md (a), for measuring its cost only. It
is not meant for posting. A per-CPU count, nolock_mark, goes up after each
acquisition and down before each release of

  - the rq lock: the raw_spin_rq_*() helpers and sched_core_lock()
    (kernel/sched/core.c:441-452, 697-746, sched.h:1747);
  - every p->pi_lock, in every statement that names it, the guard
    statements included;
  - every rt_mutex wait_lock: kernel/locking/rtmutex*.c, rwbase_rt.c, the
    rt_mutex half of ww_mutex.h, and the PI-futex code.

Up after the acquisition and down before the release, so that the count
only changes while preemption is off: the task cannot move to another CPU
between the lock and the count.  can_spin_trylock() returns false,
kfree_nolock() defers the free, and the memcg object stock is not taken
(trylock_stock(), which kfree_nolock() reaches through
memcg_slab_free_hook()) while the count is non-zero.  A lockdep
kernel warns once if the count is non-zero on the way back to user space,
which catches an acquisition or a release the patch missed.

Not marked: hrtimer_cpu_base->lock and the other classes below &rq->__lock
in DETECTION.md, where they are taken outside the rq lock.

Each edit checks how many places it changed against the counts below, so
the script fails on any other tree.

usage: make_mark_patch.py <v7.4-rc5 tree> [--all-classes]   (then: git -C <tree> diff)
"""
import re
import sys
from pathlib import Path

HEADER = """\
/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Measurement only, not for merging: the mark of DETECTION.md (a) in
 * linux-locking-formal, P3.6.  A per-CPU count of held locks under which
 * kmalloc_nolock() must not take a lock that is an rt_mutex on PREEMPT_RT:
 * the rq locks, p->pi_lock and rt_mutex wait_lock.  It goes up after the
 * acquisition and down before the release, while preemption is off.
 */
#ifndef _LINUX_NOLOCK_MARK_H
#define _LINUX_NOLOCK_MARK_H

#include <asm/percpu.h>

DECLARE_PER_CPU(unsigned int, nolock_mark);

#define nolock_mark_inc()	this_cpu_inc(nolock_mark)
#define nolock_mark_dec()	this_cpu_dec(nolock_mark)
#define nolock_marked()		(this_cpu_read(nolock_mark) != 0)

#define mark_raw_spin_lock(l)						\\
	do { raw_spin_lock(l); nolock_mark_inc(); } while (0)
#define mark_raw_spin_lock_nested(l, s)					\\
	do { raw_spin_lock_nested(l, s); nolock_mark_inc(); } while (0)
#define mark_raw_spin_lock_irq(l)					\\
	do { raw_spin_lock_irq(l); nolock_mark_inc(); } while (0)
#define mark_raw_spin_lock_irqsave(l, f)				\\
	do { raw_spin_lock_irqsave(l, f); nolock_mark_inc(); } while (0)
#define mark_raw_spin_trylock(l)					\\
	({ bool __nm = raw_spin_trylock(l); if (__nm) nolock_mark_inc(); __nm; })
#define mark_raw_spin_unlock(l)						\\
	do { nolock_mark_dec(); raw_spin_unlock(l); } while (0)
#define mark_raw_spin_unlock_irq(l)					\\
	do { nolock_mark_dec(); raw_spin_unlock_irq(l); } while (0)
#define mark_raw_spin_unlock_irqrestore(l, f)				\\
	do { nolock_mark_dec(); raw_spin_unlock_irqrestore(l, f); } while (0)
#define mark_raw_spin_unlock_irq_wake(l, w)				\\
	do { nolock_mark_dec(); raw_spin_unlock_irq_wake(l, w); } while (0)
#define mark_raw_spin_unlock_irqrestore_wake(l, f, w)			\\
	do { nolock_mark_dec(); raw_spin_unlock_irqrestore_wake(l, f, w); } while (0)

#endif /* _LINUX_NOLOCK_MARK_H */
"""

GUARDS = """
/* P3.6 measurement: the raw spinlock guards with the nolock_mark count. */
DEFINE_LOCK_GUARD_1(mark_raw_spinlock, raw_spinlock_t,
		    mark_raw_spin_lock(_T->lock),
		    mark_raw_spin_unlock(_T->lock))
DECLARE_LOCK_GUARD_1_ATTRS(mark_raw_spinlock, __acquires(_T), __releases(*(raw_spinlock_t **)_T))
#define class_mark_raw_spinlock_constructor(_T) WITH_LOCK_GUARD_1_ATTRS(mark_raw_spinlock, _T)

DEFINE_LOCK_GUARD_1(mark_raw_spinlock_irq, raw_spinlock_t,
		    mark_raw_spin_lock_irq(_T->lock),
		    mark_raw_spin_unlock_irq(_T->lock))
DECLARE_LOCK_GUARD_1_ATTRS(mark_raw_spinlock_irq, __acquires(_T), __releases(*(raw_spinlock_t **)_T))
#define class_mark_raw_spinlock_irq_constructor(_T) WITH_LOCK_GUARD_1_ATTRS(mark_raw_spinlock_irq, _T)

DEFINE_LOCK_GUARD_1(mark_raw_spinlock_irqsave, raw_spinlock_t,
		    mark_raw_spin_lock_irqsave(_T->lock, _T->flags),
		    mark_raw_spin_unlock_irqrestore(_T->lock, _T->flags),
		    unsigned long flags)
DECLARE_LOCK_GUARD_1_ATTRS(mark_raw_spinlock_irqsave, __acquires(_T), __releases(*(raw_spinlock_t **)_T))
#define class_mark_raw_spinlock_irqsave_constructor(_T) WITH_LOCK_GUARD_1_ATTRS(mark_raw_spinlock_irqsave, _T)
"""

DOUBLE_GUARD = """
/* P3.6 measurement: double_raw_spinlock with the nolock_mark count. */
DEFINE_LOCK_GUARD_2(mark_double_raw_spinlock, raw_spinlock_t,
		    double_raw_lock(_T->lock, _T->lock2); nolock_mark_inc(); nolock_mark_inc(),
		    nolock_mark_dec(); nolock_mark_dec(); double_raw_unlock(_T->lock, _T->lock2))

DECLARE_LOCK_GUARD_2_ATTRS(mark_double_raw_spinlock,
			   __acquires(_T1, _T2),
			   __releases(*(raw_spinlock_t **)_T1),
			   __releases(*(raw_spinlock_t **)_T2));
#define class_mark_double_raw_spinlock_constructor(_T1, _T2) \\
	WITH_LOCK_GUARD_2_ATTRS(mark_double_raw_spinlock, _T1, _T2)
"""

CALL = re.compile(r"(?<![\w])(raw_spin_(?:lock|lock_nested|lock_irq|lock_irqsave|trylock|unlock|"
                  r"unlock_irq|unlock_irqrestore|unlock_irq_wake|unlock_irqrestore_wake))\(")
GUARD = re.compile(r"((?:scoped_guard\s*\(\s*|guard\(|CLASS\(\s*))(raw_spinlock(?:_irq|_irqsave)?|double_raw_spinlock)\b")
COMMENT = re.compile(r"^\s*(\*|/\*|//)")

# Statements that name the lock, per file (calls, guards).  pi_lock: every
# file of the tree outside tools/, Documentation/ and samples/.
PI_LOCK = {
    "include/linux/sched.h": (6, 0),
    "kernel/freezer.c": (2, 0),
    "kernel/futex/core.c": (10, 2),
    "kernel/futex/pi.c": (11, 0),
    "kernel/kthread.c": (0, 2),
    "kernel/locking/rtmutex.c": (21, 1),
    "kernel/locking/rtmutex_api.c": (3, 0),
    "kernel/rcu/rcutorture.c": (4, 0),
    "kernel/sched/core.c": (18, 6),
    "kernel/sched/core_sched.c": (2, 0),
    "kernel/sched/deadline.c": (3, 0),
    "kernel/sched/ext/idle.c": (2, 0),
    "kernel/sched/sched.h": (1, 0),
    "kernel/sched/syscalls.c": (0, 2),
    "kernel/task_work.c": (4, 0),
    "kernel/trace/trace_osnoise.c": (4, 0),
}
# rt_mutex wait_lock: these files only (mutex.c, rwsem.c and the mutex half
# of ww_mutex.h have struct mutex / rw_semaphore wait_locks, not rt_mutex).
WAIT_LOCK = {
    "kernel/futex/core.c": (3, 0),
    "kernel/futex/pi.c": (14, 0),
    "kernel/locking/rtmutex.c": (26, 0),
    "kernel/locking/rtmutex_api.c": (8, 0),
    "kernel/locking/rwbase_rt.c": (13, 0),
    "kernel/locking/ww_mutex.h": (2, 0),
}
WAIT_LOCK_RE = {"kernel/locking/ww_mutex.h": re.compile(r"rtmutex\.wait_lock\b")}

# --all-classes (P3.8): also the other classes that the wait_lock class
# reaches in the P3.2.2 capture, each in the files that take it.  Not the
# seqcount, which is written inside sections of these locks.
EXTRA = {
    "hrtimer_bases.lock": (r"cpu_base->lock\b", {"kernel/time/hrtimer.c": (18, 5), "kernel/time/timer_list.c": (3, 0)}),
    "&cfs_rq->removed.lock": (r"removed\.lock\b", {"kernel/sched/fair.c": (4, 0)}),
    "&mm->mm_cid.lock": (r"mm_cid\.lock\b", {"kernel/sched/core.c": (0, 4)}),
    "&cfs_b->lock": (r"\bcfs_b->lock\b", {"kernel/sched/core.c": (0, 1), "kernel/sched/fair.c": (2, 7)}),
    "&dl_b->lock": (r"\bdl_b->lock\b", {"kernel/sched/deadline.c": (18, 3)}),
    "&cp->lock": (r"\bcp->lock\b", {"kernel/sched/cpudeadline.c": (4, 0)}),
    "&rd->rto_lock": (r"rto_lock\b", {"kernel/sched/rt.c": (4, 0)}),
}

# The rq lock: exact statements in the helpers, (file, old, count).
RQ_LOCK = [
    ("kernel/sched/core.c", "raw_spin_lock_nested(&cpu_rq(t)->__lock, i++);", 1),
    ("kernel/sched/core.c", "raw_spin_unlock(&cpu_rq(t)->__lock);", 1),
    ("kernel/sched/core.c", "raw_spin_lock_nested(&rq->__lock, subclass);", 1),
    ("kernel/sched/core.c", "raw_spin_lock_nested(lock, subclass);", 1),
    ("kernel/sched/core.c", "raw_spin_unlock(lock);", 2),
    ("kernel/sched/core.c", "ret = raw_spin_trylock(&rq->__lock);", 1),
    ("kernel/sched/core.c", "ret = raw_spin_trylock(lock);", 1),
    ("kernel/sched/sched.h", "raw_spin_unlock(rq_lockp(rq));", 1),
]


def arg_of(line, start):
    """The text of the first argument of the call whose '(' is at start-1."""
    depth, i = 1, start
    while i < len(line) and depth:
        c = line[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if not depth:
                break
        elif c == "," and depth == 1:
            break
        i += 1
    return line[start:i]


def mark_lines(text, target):
    """Prefix mark_ to the calls and guards on non-comment lines that name target."""
    calls = guards = 0
    out = []
    for line in text.splitlines(keepends=True):
        if not target.search(line) or COMMENT.match(line):
            out.append(line)
            continue
        new, pos = [], 0
        for m in CALL.finditer(line):
            if target.search(arg_of(line, m.end())):
                new.append(line[pos:m.start()] + "mark_" + m.group(1) + "(")
                pos = m.end()
                calls += 1
        line = "".join(new) + line[pos:]
        line, n = GUARD.subn(lambda m: m.group(1) + "mark_" + m.group(2), line)
        guards += n
        out.append(line)
    return "".join(out), calls, guards


def edit(tree, rel, fn):
    p = tree / rel
    s = p.read_text()
    p.write_text(fn(s))


def replace_once(s, old, new):
    if s.count(old) != 1:
        raise SystemExit(f"expected one {old!r}, found {s.count(old)}")
    return s.replace(old, new)


def main():
    tree = Path(sys.argv[1])
    fail = []

    (tree / "include/linux/nolock_mark.h").write_text(HEADER)
    edit(tree, "include/linux/spinlock.h", lambda s: replace_once(
        replace_once(s, "#include <linux/spinlock_types.h>\n",
                     "#include <linux/spinlock_types.h>\n#include <linux/nolock_mark.h>\n"),
        "DEFINE_LOCK_GUARD_1(raw_spinlock_init,", GUARDS.lstrip("\n") + "\nDEFINE_LOCK_GUARD_1(raw_spinlock_init,"))
    edit(tree, "kernel/sched/sched.h", lambda s: replace_once(
        s, "#define class_double_raw_spinlock_constructor(_T1, _T2) \\\n"
           "\tWITH_LOCK_GUARD_2_ATTRS(double_raw_spinlock, _T1, _T2)\n",
        "#define class_double_raw_spinlock_constructor(_T1, _T2) \\\n"
        "\tWITH_LOCK_GUARD_2_ATTRS(double_raw_spinlock, _T1, _T2)\n" + DOUBLE_GUARD))

    for rel, old, n in RQ_LOCK:
        p = tree / rel
        s = p.read_text()
        if s.count(old) != n:
            fail.append(f"{rel}: {old!r} {s.count(old)} times, want {n}")
            continue
        p.write_text(s.replace(old, old.replace("raw_spin_", "mark_raw_spin_")))

    found = {}
    for lock, table in (("pi_lock", PI_LOCK), ("wait_lock", WAIT_LOCK)):
        files = sorted(table) if lock == "wait_lock" else sorted(
            str(p.relative_to(tree)) for p in tree.rglob("*.[ch]")
            if p.parts[len(tree.parts)] not in ("tools", "Documentation", "samples")
            and "pi_lock" in p.read_text(errors="replace"))
        for rel in files:
            target = WAIT_LOCK_RE.get(rel, re.compile(r"\b%s\b" % lock)) if lock == "wait_lock" \
                else re.compile(r"\bpi_lock\b")
            p = tree / rel
            s, c, g = mark_lines(p.read_text(), target)
            if c or g:
                found[(lock, rel)] = (c, g)
                p.write_text(s)
        for rel in sorted(set(table) | {r for (l, r) in found if l == lock}):
            got, want = found.get((lock, rel), (0, 0)), table.get(rel, (0, 0))
            print(f"{lock:9} {rel:34} calls {got[0]:3} guards {got[1]}"
                  + ("" if got == want else f"   WANT {want}"))
            if got != want:
                fail.append(f"{lock} {rel}: {got}, want {want}")

    if "--all-classes" in sys.argv[2:]:
        for cls, (pat, table) in EXTRA.items():
            for rel, want in table.items():
                p = tree / rel
                s, c, g = mark_lines(p.read_text(), re.compile(pat))
                p.write_text(s)
                print(f"{cls:22} {rel:34} calls {c:3} guards {g}" + ("" if (c, g) == want else f"   WANT {want}"))
                if (c, g) != want:
                    fail.append(f"{cls} {rel}: {(c, g)}, want {want}")

    edit(tree, "kernel/sched/core.c", lambda s: replace_once(
        s, "DEFINE_PER_CPU_SHARED_ALIGNED(struct rq, runqueues);\n",
        "DEFINE_PER_CPU_SHARED_ALIGNED(struct rq, runqueues);\n"
        "/* P3.6 measurement: see include/linux/nolock_mark.h. */\n"
        "DEFINE_PER_CPU(unsigned int, nolock_mark);\n"
        "EXPORT_PER_CPU_SYMBOL_GPL(nolock_mark);\n"))
    edit(tree, "mm/internal.h", lambda s: replace_once(
        s, "\t */\n\tif (IS_ENABLED(CONFIG_PREEMPT_RT) && (in_nmi() || in_hardirq()))\n",
        "\t */\n\tif (nolock_marked())\n\t\treturn false;\n\n"
        "\tif (IS_ENABLED(CONFIG_PREEMPT_RT) && (in_nmi() || in_hardirq()))\n"))
    edit(tree, "mm/slub.c", lambda s: replace_once(
        s, "\tif (likely(can_free_to_pcs(slab)) && likely(free_to_pcs(s, x, false)))\n\t\treturn;\n",
        "\tif (likely(!nolock_marked()) && likely(can_free_to_pcs(slab)) &&\n"
        "\t    likely(free_to_pcs(s, x, false)))\n\t\treturn;\n"))
    # kfree_nolock() takes obj_stock.lock in memcg_slab_free_hook() before
    # free_to_pcs(); without a stock it uncharges through atomics.
    edit(tree, "mm/memcontrol.c", lambda s: replace_once(
        s, "static struct obj_stock_pcp *trylock_stock(void)\n{\n\tif (local_trylock(&obj_stock.lock))\n",
        "static struct obj_stock_pcp *trylock_stock(void)\n{\n\tif (!nolock_marked() && local_trylock(&obj_stock.lock))\n"))
    edit(tree, "kernel/locking/lockdep.c", lambda s: replace_once(
        s, "\t/*\n\t * The lock history for each syscall should be independent. So wipe the\n",
        "\t/* P3.6 measurement: a missed acquisition or release of a marked lock. */\n"
        "\tWARN_ONCE(this_cpu_read(nolock_mark),\n"
        "\t\t  \"nolock_mark %u when returning to user space\\n\",\n"
        "\t\t  this_cpu_read(nolock_mark));\n\n"
        "\t/*\n\t * The lock history for each syscall should be independent. So wipe the\n"))

    if fail:
        print("\n".join(["FAILED:"] + fail))
        return 1
    print("=== MARK_PATCH_APPLIED ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
