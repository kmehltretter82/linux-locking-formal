#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Reflexive successor closure of the rt_mutex wait_lock class in a
/proc/lockdep capture (P3.2.2).

Input grammar (kernel/locking/lockdep_proc.c, l_show() and print_name(),
v7.4-rc5, CONFIG_PROVE_LOCKING=y, CONFIG_DEBUG_LOCKDEP=n, captured with
no_hash_pointers so %p prints the raw 16-digit address):

    file      := "all lock classes:" NL class_rec*
    class_rec := class_line dep_line* NL
    class_line:= KEY [" OPS:" N] " FD:" SP* N " BD:" SP* N " " USAGE ": " NAME NL
    dep_line  := " -> [" KEY "] " NAME NL
    NAME      := class->name ["#" name_version] ["/" subclass]

Each class is a node, identified by its key address (subclass n of key K
has key K + n).  Each dep_line is a directed edge from the class above it.
l_show() prints only the entries of class->locks_after with distance 1, so
the edges are lockdep's direct dependencies.  Lockdep also stores entries of
distance > 1 (a lock taken while a trylock-acquired lock sits between it
and an older held lock), which /proc/lockdep does not print.  FD is
lockdep's own count of the forward closure over all entries, including the
class itself; it is compared below with the closure of the printed edges.
Printed names are not unique (lockdep appends #N to repeated names), so
nodes are never merged by name.

Seeds: every class whose name without #N and /N is `_T->lock` and whose key
lies in a static object of the translation unit rtmutex_api.c (lockdep_keymap.py).
That is the class __rt_mutex_base_init() (rtmutex_common.h:181-183) gives
every rt_mutex_base::wait_lock through scoped_guard(raw_spinlock_init, ...):
the guard's constructor is an inline function in spinlock.h:606, so each
translation unit that uses the guard gets its own `__key` and its own
`_T->lock` class.  rtmutex_api.c (which includes rtmutex.c) is the only
caller of __rt_mutex_base_init() in v7.4-rc5.

Other rt_mutex wait_lock classes are reported separately:
  pi_futex   rt_mutex_init_proxy_locked() sets &pi_futex_key
             (rtmutex_api.c:281-293)
  static     statically initialized rt_mutex_base (DEFINE_SPINLOCK,
             DEFINE_MUTEX, DEFINE_RT_MUTEX on PREEMPT_RT):
             __RT_MUTEX_BASE_INITIALIZER names its wait_lock
             "<lock>.wait_lock" and lockdep keys it by its own address
  other      any other class keyed in rtmutex_api.c

Cross-check with /proc/lockdep_chains (optional): every chain lists the
classes held when its last lock was acquired, in acquisition order, so "X
before Y in one chain" also covers dependencies of distance > 1 and
trylocks, which lockdep does not record as dependencies.  This relation is
reported twice: over all classes, and skipping the classes that have no
printed edge at all.  The second excludes maps that lockdep never checks
(check=0, such as rcu_read_lock); they never wait, so a path through them
is not a wait-for path.

The closure is complete for the captured graph only.  It says nothing about
dependencies that this boot did not exercise.

usage: lockdep_closure.py --lockdep proc-lockdep.raw --keymap keymap.tsv
                          [--chains proc-lockdep_chains.raw] --outdir DIR
"""
import argparse
import re
from collections import deque
from pathlib import Path

CLASS = re.compile(r"^(?P<key>[0-9a-f]+)(?: OPS:\s*(?P<ops>\d+))? FD:\s*(?P<fd>\d+) "
                   r"BD:\s*(?P<bd>\d+) (?P<usage>[-+?.]+): (?P<name>.*)$")
DEP = re.compile(r"^ -> \[(?P<key>[0-9a-f]+)\] (?P<name>.*)$")
NAME = re.compile(r"^(?P<base>.*?)(?:#(?P<ver>\d+))?(?:/(?P<sub>\d+))?$")
CHAIN_CTX = re.compile(r"^irq_context: (\S+)$")
CHAIN_LOCK = re.compile(r"^\[(?P<key>[0-9a-f]+)\] (?P<name>.*)$")
PI_FUTEX_SYM = re.compile(r"^pi_futex_key(\.\d+)?$")


def parse_lockdep(path):
    nodes, edges, order = {}, [], []
    stats = dict(lines=0, class_lines=0, dep_lines=0, blank=0, header=0,
                 duplicate_classes=0, duplicate_edges=0, unparsed=0,
                 dep_before_class=0)
    unparsed = []
    seen_edges = set()
    cur = None
    for no, ln in enumerate(path.read_text().split("\n"), 1):
        if no == 1 and ln == "" and path.stat().st_size == 0:
            break
        stats["lines"] += 1
        if ln == "all lock classes:":
            stats["header"] += 1
            continue
        if ln == "":
            stats["blank"] += 1
            cur = None
            continue
        m = CLASS.match(ln)
        if m:
            stats["class_lines"] += 1
            k = m.group("key")
            if k in nodes:
                stats["duplicate_classes"] += 1
            else:
                nm = NAME.match(m.group("name"))
                nodes[k] = dict(key=k, name=m.group("name"), base=nm.group("base"),
                                ver=nm.group("ver") or "", sub=nm.group("sub") or "",
                                fd=int(m.group("fd")), bd=int(m.group("bd")),
                                usage=m.group("usage"), line=no)
                order.append(k)
            cur = k
            continue
        m = DEP.match(ln)
        if m:
            stats["dep_lines"] += 1
            if cur is None:
                stats["dep_before_class"] += 1
                unparsed.append((no, ln))
                continue
            e = (cur, m.group("key"))
            if e in seen_edges:
                stats["duplicate_edges"] += 1
                continue
            seen_edges.add(e)
            edges.append(dict(src=cur, dst=m.group("key"), dst_name=m.group("name"), line=no))
            continue
        stats["unparsed"] += 1
        unparsed.append((no, ln))
    # The file ends with "\n", so split() yields one empty trailing field.
    return nodes, order, edges, stats, unparsed


def parse_chains(path):
    chains, ctx, cur, unparsed = [], None, None, 0
    for ln in path.read_text().split("\n"):
        if ln in ("all lock chains:", ""):
            if cur:
                chains.append((ctx, cur))
            cur = None
            continue
        m = CHAIN_CTX.match(ln)
        if m:
            if cur:
                chains.append((ctx, cur))
            ctx, cur = m.group(1), []
            continue
        m = CHAIN_LOCK.match(ln)
        if m and cur is not None:
            cur.append(m.group("key"))
            continue
        unparsed += 1
    if cur:
        chains.append((ctx, cur))
    return chains, unparsed


def read_keymap(path):
    km = {}
    lines = path.read_text().splitlines()
    for ln in lines[1:]:
        k, sym, off, size, f = ln.split("\t")
        km[k] = dict(symbol=sym, offset=off, size=size, file=f)
    return km


def bfs(seeds, adj):
    """Deterministic BFS: seeds and successors in key order.  Returns
    {node: (depth, predecessor or None)}."""
    pred = {}
    q = deque()
    for s in sorted(seeds):
        if s not in pred:
            pred[s] = (0, None)
            q.append(s)
    while q:
        u = q.popleft()
        d = pred[u][0]
        for v in adj.get(u, ()):
            if v not in pred:
                pred[v] = (d + 1, u)
                q.append(v)
    return pred


def path_to(pred, v):
    p = [v]
    while pred[p[-1]][1] is not None:
        p.append(pred[p[-1]][1])
    return p[::-1]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--lockdep", type=Path, required=True)
    ap.add_argument("--keymap", type=Path, required=True)
    ap.add_argument("--chains", type=Path)
    ap.add_argument("--seed-name", default="_T->lock")
    ap.add_argument("--seed-file", default="rtmutex_api.c")
    ap.add_argument("--outdir", type=Path, required=True)
    a = ap.parse_args()
    out = a.outdir
    out.mkdir(parents=True, exist_ok=True)

    nodes, order, edges, st, unparsed = parse_lockdep(a.lockdep)
    km = read_keymap(a.keymap)
    blank_km = dict(symbol="-", offset="-", size="-", file="-")
    unknown_targets = sorted({e["dst"] for e in edges if e["dst"] not in nodes})
    name_mismatch = [e for e in edges if e["dst"] in nodes and nodes[e["dst"]]["name"] != e["dst_name"]]
    missing_km = sorted(k for k in nodes if k not in km)

    adj = {}
    for e in edges:
        adj.setdefault(e["src"], []).append(e["dst"])
    for k in adj:
        adj[k].sort()
    edge_set = {(e["src"], e["dst"]) for e in edges}

    def kmap(k):
        return km.get(k, blank_km)

    seeds = sorted(k for k, n in nodes.items()
                   if n["base"] == a.seed_name and kmap(k)["file"] == a.seed_file)

    # rt_mutex wait_lock classes other than the seeds.
    special = []
    for k in sorted(nodes):
        n, m = nodes[k], kmap(k)
        if k in seeds:
            continue
        if PI_FUTEX_SYM.match(m["symbol"]) or n["base"] == "&pi_futex_key":
            special.append((k, "pi_futex"))
        elif n["base"].endswith(".wait_lock"):
            special.append((k, "static"))
        elif m["file"] == a.seed_file:
            special.append((k, "other"))
    same_name_other = sorted(k for k, n in nodes.items()
                             if n["base"] == a.seed_name and k not in seeds)

    pred = bfs(seeds, adj)
    reach = sorted(pred)

    # Self-check: every witness path starts at a seed and uses saved edges only.
    bad_paths = 0
    for v in reach:
        p = path_to(pred, v)
        if p[0] not in seeds or len(p) != pred[v][0] + 1:
            bad_paths += 1
        for x, y in zip(p, p[1:]):
            if (x, y) not in edge_set:
                bad_paths += 1

    # FD cross-check for every class: closure size over the printed edges.
    fd_eq = fd_lt = fd_gt = 0
    fd_rows = []
    for k in sorted(nodes):
        ours = len(bfs([k], adj))
        fd = nodes[k]["fd"]
        if ours == fd:
            fd_eq += 1
        elif ours < fd:
            fd_lt += 1
        else:
            fd_gt += 1
        fd_rows.append(f"{k}\t{fd}\t{ours}\t{nodes[k]['name']}")

    # Closure of each other wait_lock class on its own.
    own_closure = {k: set(bfs([k], adj)) for k, _ in special}
    own_dist = {}
    for k, _ in special:
        n = len(own_closure[k] & set(pred))
        own_dist[n] = own_dist.get(n, 0) + 1
    own_elsewhere = sum(1 for k, _ in special if own_closure[k] - set(pred) - {k})
    own_reach_seed = sum(1 for k, _ in special if set(seeds) & own_closure[k])

    # Union closure from every rt_mutex wait_lock class.
    union_pred = bfs(seeds + [k for k, _ in special], adj)

    # Chain order, an upper bound: X before Y in one held-lock chain.
    chain_lines = []
    if a.chains:
        chains, chain_unparsed = parse_chains(a.chains)
        in_graph = {e["src"] for e in edges} | {e["dst"] for e in edges}

        def chain_closure(skip_unconnected):
            cadj = {k: set(v) for k, v in adj.items()}
            pairs = 0
            for _, ch in chains:
                ch = [k for k in ch if not skip_unconnected or k in in_graph]
                for i in range(len(ch)):
                    for j in range(i + 1, len(ch)):
                        if ch[i] != ch[j]:
                            cadj.setdefault(ch[i], set()).add(ch[j])
                            pairs += 1
            return bfs(seeds, {k: sorted(v) for k, v in cadj.items()}), pairs

        unknown_chain_keys = {k for _, ch in chains for k in ch if k not in nodes}
        name = lambda x: nodes.get(x, {}).get("name", "?")
        for tag, skip in (("all", False), ("graph-only", True)):
            cpred, pairs = chain_closure(skip)
            extra = sorted(set(cpred) - set(pred))
            via = {}
            for k in extra:
                p = path_to(cpred, k)
                first = next(x for x in p if x not in pred)
                via[name(first)] = via.get(name(first), 0) + 1
            chain_lines.append(
                f"chain order ({tag}): {len(chains)} chains, {pairs} ordered pairs; closure over "
                f"printed edges + chain order {len(cpred)} classes, {len(extra)} more than over "
                f"printed edges; first class outside the closure on those paths: "
                f"{dict(sorted(via.items(), key=lambda kv: (-kv[1], kv[0]))[:5])}")
            with (out / f"chain-order-extra-{tag}.tsv").open("w") as f:
                f.write("key\tname\tchain_witness_path_keys\tchain_witness_path_names\n")
                for k in extra:
                    p = path_to(cpred, k)
                    f.write(f"{k}\t{name(k)}\t{' -> '.join(p)}\t{' -> '.join(name(x) for x in p)}\n")
        chain_lines.append(f"chains: unparsed lines {chain_unparsed}, keys not in /proc/lockdep "
                           f"{len(unknown_chain_keys)}, classes without any printed edge "
                           f"{len(set(nodes) - in_graph)}")

    # Outputs.
    with (out / "nodes.tsv").open("w") as f:
        f.write("key\tname\tbase\tname_version\tsubclass\tfd\tbd\tusage\tsymbol\toffset\tfile\tline\n")
        for k in sorted(nodes):
            n, m = nodes[k], kmap(k)
            f.write(f"{k}\t{n['name']}\t{n['base']}\t{n['ver']}\t{n['sub']}\t{n['fd']}\t{n['bd']}\t"
                    f"{n['usage']}\t{m['symbol']}\t{m['offset']}\t{m['file']}\t{n['line']}\n")
    with (out / "edges.tsv").open("w") as f:
        f.write("src_key\tdst_key\tsrc_name\tdst_name\tline\n")
        for e in sorted(edges, key=lambda e: (e["src"], e["dst"])):
            f.write(f"{e['src']}\t{e['dst']}\t{nodes[e['src']]['name']}\t{e['dst_name']}\t{e['line']}\n")
    with (out / "seeds.tsv").open("w") as f:
        f.write("key\tname\tsymbol\tfile\tfd\n")
        for k in seeds:
            f.write(f"{k}\t{nodes[k]['name']}\t{kmap(k)['symbol']}\t{kmap(k)['file']}\t{nodes[k]['fd']}\n")
    with (out / "closure.tsv").open("w") as f:
        f.write("key\tname\tdepth\tpredecessor\twitness_path_keys\twitness_path_names\n")
        for k in reach:
            p = path_to(pred, k)
            f.write(f"{k}\t{nodes[k]['name'] if k in nodes else '?'}\t{pred[k][0]}\t"
                    f"{pred[k][1] or '-'}\t{' -> '.join(p)}\t"
                    f"{' -> '.join(nodes[x]['name'] if x in nodes else '?' for x in p)}\n")
    with (out / "fd-check.tsv").open("w") as f:
        f.write("key\tlockdep_fd\tprinted_edge_closure\tname\n")
        f.write("\n".join(fd_rows) + "\n")
    with (out / "rtmutex-wait-lock-classes.tsv").open("w") as f:
        f.write("key\tkind\tname\tsymbol\tfile\tfd\tin_closure_from_seeds\twitness_path_names\t"
                "own_closure\town_closure_in_seed_closure\town_closure_elsewhere\treaches_seed\n")
        for k in seeds:
            f.write(f"{k}\tgeneric(seed)\t{nodes[k]['name']}\t{kmap(k)['symbol']}\t{kmap(k)['file']}\t"
                    f"{nodes[k]['fd']}\tyes\t{nodes[k]['name']}\t{len(pred)}\t{len(pred)}\t0\tyes\n")
        for k, kind in special:
            if k in pred:
                res, wp = "yes", " -> ".join(nodes[x]["name"] for x in path_to(pred, k))
            else:
                res, wp = "no", "not observed in this capture"
            own = own_closure[k]
            f.write(f"{k}\t{kind}\t{nodes[k]['name']}\t{kmap(k)['symbol']}\t{kmap(k)['file']}\t"
                    f"{nodes[k]['fd']}\t{res}\t{wp}\t{len(own)}\t{len(own & set(pred))}\t"
                    f"{len(own - set(pred) - {k})}\t{'yes' if set(seeds) & own else 'no'}\n")
    with (out / "unparsed.txt").open("w") as f:
        for no, ln in unparsed:
            f.write(f"{no}: {ln}\n")

    kinds = {}
    for _, kind in special:
        kinds[kind] = kinds.get(kind, 0) + 1
    in_closure = {}
    for k, kind in special:
        if k in pred:
            in_closure[kind] = in_closure.get(kind, 0) + 1
    seed_fd = ", ".join(f"{k} FD={nodes[k]['fd']} printed-edge closure={len(bfs([k], adj))}"
                        for k in seeds)
    summary = [
        f"input: {a.lockdep} ({a.lockdep.stat().st_size} bytes)",
        f"lines {st['lines']}: header {st['header']}, class lines {st['class_lines']}, "
        f"dependency lines {st['dep_lines']}, blank {st['blank']}, unparsed {st['unparsed']}, "
        f"dependency lines before any class {st['dep_before_class']}",
        f"classes: {len(nodes)} (duplicate class records {st['duplicate_classes']})",
        f"edges: {len(edges)} distinct (duplicate dependency lines {st['duplicate_edges']})",
        f"edge targets without a class record: {len(unknown_targets)}",
        f"edge target names differing from the class record: {len(name_mismatch)}",
        f"classes without a keymap row: {len(missing_km)}; "
        f"keys not resolved to a vmlinux symbol: {sum(1 for k in nodes if kmap(k)['symbol'] == '-')}",
        f"seed rule: base name == {a.seed_name!r} and key in a static object of {a.seed_file}",
        f"seeds: {len(seeds)}: {seed_fd}",
        f"classes with the same base name {a.seed_name!r} but another key (not seeds): {len(same_name_other)}",
        f"reflexive closure from the seeds over printed edges: {len(reach)} classes, "
        f"max depth {max((pred[k][0] for k in reach), default=0)}",
        f"witness self-check: {'PASS' if bad_paths == 0 else f'FAIL ({bad_paths})'} "
        f"({len(reach)} paths, every edge present in the input, every path from a seed)",
        f"FD check over all classes (printed-edge closure vs lockdep FD): equal {fd_eq}, "
        f"smaller {fd_lt}, larger {fd_gt}",
        f"other rt_mutex wait_lock classes: {len(special)} {dict(sorted(kinds.items()))}; "
        f"in the closure from the seeds: {dict(sorted(in_closure.items()))}",
        f"reflexive closure from seeds + all other rt_mutex wait_lock classes: {len(union_pred)} classes; "
        f"outside the seed closure and the wait_lock classes themselves: "
        f"{len(set(union_pred) - set(pred) - {k for k, _ in special})}",
        f"each other rt_mutex wait_lock class on its own: classes of the seed closure it reaches "
        f"{{count: classes}} {dict(sorted(own_dist.items()))}; reaching a class outside the seed "
        f"closure other than itself: {own_elsewhere}; reaching a seed: {own_reach_seed}",
        *chain_lines,
        "The closure is complete for this captured graph only, not for all kernel executions.",
    ]
    (out / "summary.txt").write_text("\n".join(summary) + "\n")
    print("\n".join(summary))
    return 0 if bad_paths == 0 and st["unparsed"] == 0 and st["dep_before_class"] == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
