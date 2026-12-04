#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Candidate fix on top of the npcr hooks: select the fallback CPU under
rq_lock() after the task_rq/queued/migration checks.  The npcr waits stay at
the same places, so A stalls exactly as in the unfixed run."""
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "kernel/sched/core.c"
s = p.read_text()
pairs = [
    ("\t\tnpcr_npc_before_select(p, rq->cpu);\n"
     "\t\tcpu = select_fallback_rq(rq->cpu, p);\n"
     "\t\tnpcr_npc_after_select(p, rq->cpu, cpu);\n",
     "\t\tnpcr_npc_before_select(p, rq->cpu);\n"
     "\t\tcpu = -1;\n"
     "\t\tnpcr_npc_after_select(p, rq->cpu, nr_cpu_ids);\n"),
    ("\t\t    !is_migration_disabled(p)) {\n"
     "\t\t\tstruct rq *dest_rq = move_queued_task(rq, &rf, p, cpu);\n\n"
     "\t\t\tif (rq != dest_rq)\n"
     "\t\t\t\tschedstat_inc(p->stats.nr_migrations_cpu_non_preferred);\n",
     "\t\t    !is_migration_disabled(p)) {\n"
     "\t\t\tstruct rq *dest_rq;\n\n"
     "\t\t\tcpu = __select_fallback_rq(rq->cpu, p);\n"
     "\t\t\tnpcr_npc_checked(p, rq->cpu, cpu, 1);\n"
     "\t\t\tdest_rq = move_queued_task(rq, &rf, p, cpu);\n\n"
     "\t\t\tif (rq != dest_rq)\n"
     "\t\t\t\tschedstat_inc(p->stats.nr_migrations_cpu_non_preferred);\n"),
]
for old, new in pairs:
    n = s.count(old)
    if n != 1:
        sys.exit(f"anchor found {n} times: {old[:70]!r}")
    s = s.replace(old, new)
p.write_text(s)
print("fix applied")
