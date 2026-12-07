#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""P3.8: the functions of a vmlinux that can run while a lock of the set is held.

The vmlinux is built with make_mark_patch.py --all-classes and kCFI
(vm_p3_8.sh).  The mark raises a per-CPU count (nolock_mark) after every
acquisition of a lock in the set and lowers it before every release, so in
the code the count is the number of held locks of the set.  This script
reads the disassembly (objdump -d -w) and finds where the count can be
above zero.

Functions.  One per symbol address: static functions that share a name
(rtmutex.c is included by several files) are name@address.  .cold parts
belong to their function.

Per function, a may-dataflow over its control flow (branches, jump-label
targets from __jump_table, tail calls) keeps the possible values of the
count relative to the function's entry, bounded to [-K, K].  An increment
or decrement of nolock_mark adds +1 or -1.  A direct call adds the callee's
summary (the values at its returns) if the callee is a lock helper, and 0
otherwise:

  lock helpers  functions the source annotates __acquires/__releases/
                __cond_acquires for a lock of the set (annotated_functions.py;
                all of kernel/sched/), and any function the analysis finds
                never returns with the count it was entered with.
  the rest      count as balanced for their callers.  This is the kernel's
                convention, which sparse and Clang's context analysis check.
                Where the path-insensitive analysis cannot confirm it
                (correlated branches around double_rq_lock() and the like)
                the function is listed in assumed-balanced.tsv.

Between functions, entry(f) is the set of counts f can be entered with:
for every call site of f with relative values D and every target g,
entry(g) gets e + d for e in entry(f) and d in D (bounded to [0, K]).

  fentry  max(entry(f)) > 0: an fentry or kprobe program on f can run with a
          lock of the set held.
  fexit   max(entry(f) + summary(f)) > 0: an fexit or kretprobe program.

Call targets (the sound list follows all of them):
  direct     call/jmp to the start of a function (tail calls too);
  kCFI       a call checked against hash H goes to every address-taken
             function whose __cfi_ preamble holds H.  Address-taken: the
             address is an aligned 8-byte value in an allocated section, is
             in code other than as a call or jump target, or the function
             is exported;
  static     a static-call trampoline goes to its default target, to every
             function a static_call_update() passes it, and, if an update
             passes a value from memory, to the kCFI class of the default
             target or, for a NULL default, of the functions in the field it
             is updated from (struct apic drivers, x86_pmu and the vendor
             structs copied into it).  A tracepoint's trampoline goes to its
             __traceiter_ function, whose kCFI class holds every probe;
  pv_ops     the slot's initial function and every function stored to it;
  bpf        a call with the type of bpf_prog->bpf_func, and the BPF
             dispatcher, run a program: a node whose callees are every helper
             (the hash of bpf_map_lookup_elem) and every function named in a
             BTF_ID set (all kfuncs, and more).
Other indirect calls without a kCFI check are listed as unresolved.

The core tier follows no kCFI type class and no static-call type class,
except the two classes the plan names, sched_class methods (to the methods
in the five sched_class objects with the call's hash) and hrtimer callbacks,
and the probes a tracepoint's __traceiter_ function calls.
It is not an over-approximation; it shows how much of the sound list comes
from type classes.

Not covered: NMI handlers (an NMI can come in while the lock is held, but
can_spin_trylock() already refuses in NMI); code patched in at run time
(alternatives, the BPF dispatcher image); modules.

usage: attach_closure.py [--annotated annotated-functions.tsv]
                         <objdump -d -w output> <vmlinux> <System.map> <outdir>
                         [available_filter_functions]
"""
import bisect
import collections
import re
import struct
import sys
from pathlib import Path

K = 4
STATE = {}  # for inspection from an interactive session

LABEL = re.compile(r"^([0-9a-f]{16}) <(.+)>:$")
INSN = re.compile(r"^\s*([0-9a-f]+):\t(\S+)\s*(.*)$")
TARGET = re.compile(r"^([0-9a-f]+) <([^>+]+)(\+0x[0-9a-f]+)?>")
COMMENT_SYM = re.compile(r"#\s*([0-9a-f]+)\s*<([^>+]+)(\+0x[0-9a-f]+)?>")
JCC = re.compile(r"^j(?!mp)[a-z]+$")
ZERO = frozenset([0])
# Lock expressions of the set in __acquires/__releases annotations outside
# kernel/sched/ (where every annotation is about the rq or pi lock).
SET_LOCKS = re.compile(r"__rq_lockp|pi_lock|wait_lock|cpu_base->lock|timer->base->lock|rto_lock|"
                       r"cfs_b->lock|dl_b->lock|\bcp->lock|removed\.lock|mm_cid\.lock")
SUMMARY_KINDS = {"direct", "tail"}
PREFIXES = {"cs", "ds", "es", "ss", "notrack", "bnd", "data16", "addr32", "lock", "rep", "repz", "repnz"}


class Elf:
    """Just enough ELF64 to read section bytes at a virtual address."""

    def __init__(self, path):
        self.f = open(path, "rb")
        h = self.f.read(64)
        shoff, = struct.unpack_from("<Q", h, 0x28)
        shentsize, shnum, shstrndx = struct.unpack_from("<HHH", h, 0x3A)
        self.f.seek(shoff)
        raw = self.f.read(shentsize * shnum)
        secs = [struct.unpack_from("<IIQQQQIIQQ", raw, i * shentsize) for i in range(shnum)]
        strtab = secs[shstrndx]
        self.f.seek(strtab[4])
        names = self.f.read(strtab[5])
        self.sec = {}
        for s in secs:
            name = names[s[0]:names.index(b"\0", s[0])].decode()
            self.sec[name] = (s[3], s[4], s[5], s[1], s[2])  # addr, offset, size, type, flags

    def section(self, name):
        addr, off, size, typ, fl = self.sec[name]
        self.f.seek(off)
        return addr, self.f.read(size)

    def read(self, addr, n):
        for name, (a, off, size, typ, fl) in self.sec.items():
            if a and a <= addr < a + size and typ != 8:  # not NOBITS
                self.f.seek(off + addr - a)
                return self.f.read(n)
        return None


def base_of(key):
    """The symbol name of a function key (name, or name@address for a
    static function whose name occurs more than once)."""
    return key.split("@")[0]


def strip_suffix(n):
    return re.sub(r"\.(isra|constprop|part|cold|llvm)\..*$", "", base_of(n))


def load_disasm(path):
    """Labels in address order: key -> list of (addr, mnemonic, operands).
    A name that labels more than one address (static functions of the same
    name in different files) gets the key name@address at each."""
    labels = []
    with open(path, errors="replace") as f:
        for line in f:
            m = LABEL.match(line)
            if m:
                labels.append((m.group(2), int(m.group(1), 16), []))
                continue
            m = INSN.match(line)
            if m and labels:
                mn, ops = m.group(2), m.group(3)
                while mn in PREFIXES and ops:
                    mn, _, ops = ops.partition(" ")
                    ops = ops.strip()
                labels[-1][2].append((int(m.group(1), 16), mn, ops))
    count = collections.Counter(n for n, _, _ in labels)
    funcs = collections.OrderedDict()
    for n, a, ins in labels:
        key = n if count[n] == 1 else f"{n}@{a:x}"
        funcs.setdefault(key, []).extend(ins)
    return funcs


def main():
    args = sys.argv[1:]
    annotated = set()
    if "--annotated" in args:
        i = args.index("--annotated")
        for l in open(args[i + 1]):
            n, loc, ann = (l.rstrip("\n").split("\t") + ["", ""])[:3]
            if loc.startswith("kernel/sched/") or SET_LOCKS.search(ann):
                annotated.add(n)
        del args[i:i + 2]
    dis, vmlinux, sysmap, out = args[0], args[1], args[2], Path(args[3])
    aff = set()
    if len(args) > 4:
        for l in open(args[4]):
            # "name" or "name [module]"; ftrace may print "name.isra.0" etc.
            aff.add(l.split()[0])
    out.mkdir(parents=True, exist_ok=True)
    elf = Elf(vmlinux)
    symaddr = {}
    for l in open(sysmap):
        a, t, n = l.split()[:3]
        symaddr.setdefault(n, int(a, 16))
    mark = symaddr["nolock_mark"]

    raw = load_disasm(dis)
    # Merge .cold parts into their function; drop __pfx_ padding.  The cold
    # part of a name that several static functions share goes into each of
    # them: only jumps from its own copy reach it.
    funcs = collections.OrderedDict()
    owner_name = {}
    cold_parts = collections.defaultdict(list)
    for key, ins in raw.items():
        nm = base_of(key)
        if nm.startswith("__pfx_"):
            continue
        if ".cold" in nm:
            cold_parts[nm.split(".cold")[0]].append((key, ins))
            continue
        funcs.setdefault(key, []).extend(ins)
        owner_name[key] = key
    copies = collections.defaultdict(list)
    for key in funcs:
        copies[base_of(key)].append(key)
    for b, parts in cold_parts.items():
        targets = copies.get(b, [])
        for (key, ins) in parts:
            if not targets:
                funcs[key] = list(ins)
                owner_name[key] = key
                continue
            owner_name[key] = targets[0]
            for t in targets:
                funcs[t].extend(ins)
    starts = []
    for name, ins in funcs.items():
        if ins and not name.startswith("__cfi_"):
            ins.sort()
    labels = sorted((ins[0][0], name) for name, ins in raw.items() if ins)
    label_addrs = [a for a, _ in labels]

    def func_at(addr):
        i = bisect.bisect_right(label_addrs, addr) - 1
        if i < 0:
            return None
        return owner_name.get(labels[i][1], labels[i][1])

    func_start = {}
    for name, ins in raw.items():
        if ins and not name.startswith(("__pfx_", "__cfi_")) and ".cold" not in name:
            func_start[ins[0][0]] = name

    # kCFI preambles: __cfi_f: mov $H,%eax, 16 bytes before f.
    hash_of = {}
    by_hash = collections.defaultdict(set)
    for name, ins in raw.items():
        if name.startswith("__cfi_") and ins:
            m = re.match(r"\$0x([0-9a-f]+),%eax", ins[0][2])
            f = func_start.get(ins[0][0] + 16)
            if ins[0][1] == "mov" and m and f and base_of(f) == base_of(name)[len("__cfi_"):]:
                h = int(m.group(1), 16)
                hash_of[f] = h
                by_hash[h].add(f)

    # Jump labels: struct jump_entry { s32 code; s32 target; long key; }
    # In vmlinux the table lies in .data between these two symbols.
    jl = collections.defaultdict(set)
    a0, a1 = symaddr.get("__start___jump_table"), symaddr.get("__stop___jump_table")
    if a0 and a1:
        data = elf.read(a0, a1 - a0)
        for i in range(0, len(data) - 15, 16):
            code, tgt = struct.unpack_from("<ii", data, i)
            ca, ta = a0 + i + code, a0 + i + 4 + tgt
            jl[ca].add(ta)

    # Static-call trampolines: default target = the jmp in __SCT__x.
    sct_default = {}
    for name, ins in raw.items():
        if name.startswith("__SCT__") and ins:
            for a, mn, ops in ins:
                m = TARGET.match(ops)
                if mn == "jmp" and m:
                    sct_default[name] = func_start.get(int(m.group(1), 16), m.group(2))
                    break

    # Address-taken functions: only these can be the target of an indirect
    # call.  A function is address-taken if its start address is stored in
    # an allocated section (an aligned 8-byte value; in this vmlinux .data
    # is flagged executable, so code sections are read too), appears
    # in code other than as the target of a call or jump (an immediate or a
    # rip-relative operand), or is exported (a module can take it).
    taken = set()
    for sname, (sa, so, ssz, styp, sfl) in elf.sec.items():
        if not sa or styp == 8 or not ssz or not (sfl & 2):
            continue
        elf.f.seek(so)
        buf = elf.f.read(ssz)
        n8 = (len(buf) // 8) * 8
        for (v,) in struct.iter_unpack("<Q", buf[:n8]):
            if v in func_start:
                taken.add(func_start[v])
    imm = re.compile(r"\$0x(ffffffff8[0-9a-f]{7})\b|#\s*(ffffffff8[0-9a-f]{7})\s*<")
    for name, ins in raw.items():
        for a, mn, ops in ins:
            if "ffffffff8" not in ops or mn.startswith(("call", "j")):
                continue
            for m in imm.finditer(ops):
                v = int(m.group(1) or m.group(2), 16)
                if v in func_start:
                    taken.add(func_start[v])
    for n in symaddr:
        if n.startswith("__ksymtab_"):
            taken.add(n[len("__ksymtab_"):])
    by_hash_all = by_hash
    by_hash = collections.defaultdict(set)
    for h, fs in by_hash_all.items():
        by_hash[h] = {f for f in fs if f in taken}

    def last_write(ins, k, regs):
        """The instruction that last wrote one of regs before ins[k], within
        40 instructions and no call or jump in between; None if not found."""
        for j in range(k - 1, max(-1, k - 41), -1):
            a, mn, ops = ins[j]
            if mn.startswith(("call", "j", "ret")):
                return None
            dest = ops.split("#")[0].strip().split(",")[-1].strip()
            if dest in regs:
                return (mn, ops.split("#")[0].strip())
        return None

    # Static calls: a trampoline goes to its default target and to every
    # function a static_call_update() gives it.  The update sites pass the
    # trampoline in %rsi and the function in %rdx.  A tracepoint's
    # trampoline goes to its __traceiter_ function or to one registered
    # probe, and every probe is a kCFI target of __traceiter_.
    sct_updates = collections.defaultdict(set)
    sct_untracked = set()
    sct_unknown_sites = []
    sct_family = {}
    sct_sources = collections.defaultdict(set)
    for name, ins in raw.items():
        for k, (a, mn, ops) in enumerate(ins):
            if not (mn.startswith("call") and "<__static_call_update>" in ops):
                continue
            w_si = last_write(ins, k, ("%rsi",))
            w_dx = last_write(ins, k, ("%rdx", "%edx"))
            m_si = w_si and re.match(r"\$0x([0-9a-f]+),%rsi$", w_si[1])
            tramp = func_start.get(int(m_si.group(1), 16)) if m_si else None
            m_dx = w_dx and re.match(r"\$0x([0-9a-f]+),%rdx$", w_dx[1])
            fn = func_start.get(int(m_dx.group(1), 16)) if m_dx else None
            if not tramp and fn in hash_of:
                # Trampoline unknown, function known: static_call_update()
                # checks the type, so it goes to the trampolines whose
                # default target has the function's type.
                for t, d in sct_default.items():
                    if hash_of.get(d) == hash_of[fn]:
                        sct_updates[t].add(fn)
                continue
            if not tramp:
                # Update sites that pass the trampoline in a register:
                # tracepoint.c (the rule above), the BPF dispatcher (its
                # image runs programs) and the LSM hooks.
                if base_of(name).startswith("tracepoint_"):
                    pass
                elif base_of(name) == "bpf_dispatcher_change_prog":
                    sct_family["__SCT__bpf_dispatcher_"] = "bpf"
                elif base_of(name) == "lsm_static_call_init":
                    sct_family["__SCT__lsm_static_call_"] = "hash"
                else:
                    sct_unknown_sites.append(f"{name}+{a:x}")
                continue
            if w_dx and w_dx[0] == "xor":
                continue  # NULL: the call does nothing
            if m_dx and int(m_dx.group(1), 16) in func_start:
                sct_updates[tramp].add(func_start[int(m_dx.group(1), 16)])
            else:
                sct_untracked.add(tramp)
                # Where the function comes from: a field at OFF of the
                # object a register points to, or a global slot.
                src = None
                if w_dx:
                    mf = re.match(r"mov(q)?$", w_dx[0]) and re.match(r"(-?0x[0-9a-f]+)?\(%r(?!ip)\w+\),%rdx$", w_dx[1])
                    if mf:
                        src = ("field", int(mf.group(1) or "0", 16))
                    else:
                        cm = None
                        for (ka, kmn, kops) in ins[max(0, k - 41):k]:
                            if kops.split("#")[0].strip().endswith(",%rdx") and "(%rip)" in kops:
                                cm = COMMENT_SYM.search(kops)
                        if cm:
                            src = ("global", int(cm.group(1), 16))
                sct_sources[tramp].add(src)

    # Immediates stored to a global slot by the code (x86_pmu.f = func).
    global_stores = collections.defaultdict(set)
    for name, ins in raw.items():
        for a, mn, ops in ins:
            if not mn.startswith("mov") or "(%rip)" not in ops:
                continue
            m = re.match(r"\$0x([0-9a-f]+),", ops)
            cm = COMMENT_SYM.search(ops)
            if m and cm and int(m.group(1), 16) in func_start:
                global_stores[int(cm.group(1), 16)].add(func_start[int(m.group(1), 16)])

    # A static call with no typed default target (NULL: it jumps to the
    # return thunk) and an update from memory: the functions it can get are
    # those of its source field.  The source is a field of a struct apic
    # (apic->f: the drivers of __apicdrivers and apic_noop) or a slot of
    # x86_pmu (filled in code, or copied from the vendor's struct).  Their
    # kCFI type gives the class; static_call_update() checks the type.
    def objects_of(sym_list):
        return [symaddr[o] for o in sym_list if o in symaddr]
    apic_objs = objects_of(["apic_noop"])
    a0, a1 = symaddr.get("__apicdrivers"), symaddr.get("__apicdrivers_end")
    if a0 and a1:
        for (v,) in struct.iter_unpack("<Q", elf.read(a0, a1 - a0)):
            apic_objs.append(v)
    pmu_objs = objects_of(["intel_pmu", "core_pmu", "amd_pmu", "zhaoxin_pmu"])
    x86_pmu = symaddr.get("x86_pmu")

    def source_functions(tramp, src):
        fs = set()
        if src and src[0] == "field" and tramp.startswith("__SCT__apic_call_"):
            for o in apic_objs:
                v = elf.read(o + src[1], 8)
                if v and struct.unpack("<Q", v)[0] in func_start:
                    fs.add(func_start[struct.unpack("<Q", v)[0]])
        if src and src[0] == "global":
            v = elf.read(src[1], 8)
            if v and struct.unpack("<Q", v)[0] in func_start:
                fs.add(func_start[struct.unpack("<Q", v)[0]])
            fs |= global_stores.get(src[1], set())
            if x86_pmu and 0 <= src[1] - x86_pmu < 0x1000:
                for o in pmu_objs:
                    v = elf.read(o + src[1] - x86_pmu, 8)
                    if v and struct.unpack("<Q", v)[0] in func_start:
                        fs.add(func_start[struct.unpack("<Q", v)[0]])
        return fs

    # Fields no driver object sets, with the type of a field that one does
    # (arch/x86/include/asm/apic.h: native_eoi is a copy of eoi;
    # wakeup_secondary_cpu_64 has the type of wakeup_secondary_cpu).
    SAME_TYPE = {"__SCT__apic_call_native_eoi": "__SCT__apic_call_eoi",
                 "__SCT__apic_call_wakeup_secondary_cpu_64": "__SCT__apic_call_wakeup_secondary_cpu"}
    sct_typed = {}      # trampoline -> targets by the type of its sources
    sct_any = set()     # untyped: every address-taken function
    for t in sorted(sct_untracked, key=lambda t: t in SAME_TYPE):
        if t in SAME_TYPE and SAME_TYPE[t] in sct_typed:
            sct_typed[t] = sct_typed[SAME_TYPE[t]]
            continue
        if hash_of.get(sct_default.get(t)) is not None:
            continue
        hs = {hash_of[f] for src in sct_sources[t] for f in source_functions(t, src) if f in hash_of}
        if hs and None not in sct_sources[t]:
            sct_typed[t] = set().union(*(by_hash[h] for h in hs))
        else:
            sct_any.add(t)

    # pv_ops slots: the initial value and every immediate stored to the slot.
    pv_slots = collections.defaultdict(set)
    pv_untracked = set()
    for name, ins in raw.items():
        for a, mn, ops in ins:
            cm = COMMENT_SYM.search(ops)
            if not cm or cm.group(2) != "pv_ops" or not mn.startswith("mov"):
                continue
            src, _, dst = ops.split("#")[0].strip().rpartition(",")
            if "(%rip)" not in dst:
                continue
            slot = int(cm.group(1), 16)
            m = re.match(r"\$0x([0-9a-f]+)$", src)
            if m and int(m.group(1), 16) in func_start:
                pv_slots[slot].add(func_start[int(m.group(1), 16)])
            else:
                pv_untracked.add(slot)

    bpf_run = re.compile(r"^(__bpf_prog_run|bpf_prog_run|trace_call_bpf|__bpf_trace_run|bpf_dispatcher|"
                         r"bpf_trace_run|__bpf_prog_test_run|bpf_struct_ops|bpf_iter_run_prog|"
                         r"__cgroup_bpf_run|bpf_prog_run_array|bpf_dispatcher_xdp)")
    helper_hash = hash_of.get("bpf_map_lookup_elem")
    # The type of bpf_prog->bpf_func: a checked call with its hash runs a
    # program (JITed, or the interpreter, which is in vmlinux).
    bpf_func_hash = hash_of.get("__bpf_prog_run32")
    btf_id_funcs = {m.group(1) for n in symaddr
                    for m in [re.match(r"^__BTF_ID__func__(.+)__\d+$", n)] if m}
    bpf_targets = (set(by_hash.get(helper_hash, ())) | {k for f in btf_id_funcs for k in copies.get(f, ())})

    unresolved = []
    site_hash = {}  # (f, insn index) -> kCFI hash of an indirect call
    core_static = {}  # (f, insn index) -> static call targets without type classes
    calls = {}      # f -> list of (insn index, [targets], kind)
    succ_cache = {}
    stats = collections.Counter()

    def resolve_hash(h):
        return sorted(by_hash.get(h, ()))

    for name, ins in funcs.items():
        if name.startswith(("__cfi_", "__SCT__")):
            continue
        cs = []
        last_hash = None  # kCFI: mov $-H,%r10d before the call
        for k, (a, mn, ops) in enumerate(ins):
            m = re.match(r"\$0x([0-9a-f]+),%r10d", ops)
            if mn == "mov" and m:
                last_hash = (-int(m.group(1), 16)) & 0xFFFFFFFF
            is_call = mn.startswith("call")
            is_jmp = mn.startswith("jmp") or JCC.match(mn)
            if not (is_call or is_jmp):
                continue
            t = TARGET.match(ops)
            if t:
                ta, tsym = int(t.group(1), 16), t.group(2)
                if "indirect_thunk" in tsym or "indirect_call_thunk" in tsym:
                    kind, tg = "kcfi", []
                    if last_hash is not None:
                        tg = resolve_hash(last_hash)
                        if last_hash == bpf_func_hash:
                            tg = tg + ["<bpf-program>"]
                    elif bpf_run.match(name):
                        kind, tg = "bpf", ["<bpf-program>"]
                    else:
                        kind = "unresolved"
                        unresolved.append((name, a, mn, ops))
                    cs.append((k, tg, kind, is_jmp))
                    stats[kind] += 1
                    site_hash[(name, k)] = last_hash
                    last_hash = None
                    continue
                if "return_thunk" in tsym or tsym == "__fentry__":
                    continue
                if tsym.startswith("__SCT__"):
                    d = sct_default.get(tsym)
                    tg = set()
                    ti = "__traceiter_" + tsym[len("__SCT__tp_func_"):]
                    if tsym.startswith("__SCT__tp_func_") and ti in funcs:
                        tg.add(ti)
                    elif d and d in funcs:
                        tg.add(d)
                        tg |= sct_updates.get(tsym, set())
                        fam = [v for pre, v in sct_family.items() if tsym.startswith(pre)]
                        if "bpf" in fam:
                            tg.add("<bpf-program>")
                        core_static[(name, k)] = sorted(tg)
                        if (tsym in sct_untracked or sct_unknown_sites or "hash" in fam) and d in hash_of:
                            tg |= by_hash[hash_of[d]]
                        tg |= sct_typed.get(tsym, set())
                        if tsym in sct_any:
                            tg |= taken
                    cs.append((k, sorted(tg), "static", is_jmp))
                    stats["static"] += 1
                    continue
                if is_call:
                    g = func_start.get(ta) or func_at(ta)
                    cs.append((k, [g] if g else [], "direct", False))
                    stats["direct"] += 1
                elif func_start.get(ta) and func_start[ta] != name:
                    cs.append((k, [func_start[ta]], "tail", True))
                    stats["tail"] += 1
                continue
            if "*" in ops:
                # call *%r11 or call *pv_ops+off(%rip)
                cm = COMMENT_SYM.search(ops)
                tg, kind = [], "unresolved"
                if last_hash is not None:
                    tg, kind = resolve_hash(last_hash), "kcfi"
                elif cm and cm.group(2) == "pv_ops":
                    slot = int(cm.group(1), 16)
                    v = elf.read(slot, 8)
                    d = func_start.get(struct.unpack("<Q", v)[0]) if v else None
                    tg = set(pv_slots.get(slot, ())) | ({d} if d else set())
                    if slot in pv_untracked and d:
                        tg |= by_hash.get(hash_of.get(d), set())
                    tg = sorted(tg)
                    kind = "pv_ops"
                elif bpf_run.match(name):
                    tg, kind = ["<bpf-program>"], "bpf"
                if kind == "unresolved":
                    unresolved.append((name, a, mn, ops))
                cs.append((k, tg, kind, is_jmp))
                stats[kind] += 1
                site_hash[(name, k)] = last_hash
                last_hash = None
        calls[name] = cs

    calls["<bpf-program>"] = [(0, sorted(bpf_targets), "bpf-callee", False)]
    funcs["<bpf-program>"] = [(0, "call", "<bpf helpers and kfuncs>"), (1, "ret", "")]

    def is_mark(ops):
        m = COMMENT_SYM.search(ops)
        if m and m.group(2) == "nolock_mark":
            return True
        m = re.search(r"%gs:0x([0-9a-f]+)\b(?!\()", ops)
        return bool(m and int(m.group(1), 16) == mark)

    def mark_step(mn, ops):
        if not is_mark(ops):
            return 0
        if mn.startswith("inc"):
            return 1
        if mn.startswith("dec"):
            return -1
        dest = ops.split("#")[0].strip().split(",")[-1]
        if mn.startswith(("cmp", "test")) or (mn.startswith("mov") and dest.startswith("%")):
            return 0  # a read: nolock_marked()
        m = re.match(r"\$0x([0-9a-f]+),", ops)
        if mn.startswith("add") and m:
            v = int(m.group(1), 16)
            return 1 if v == 1 else -1 if v in (0xFFFFFFFF, 0xFFFFFFFFFFFFFFFF) else 99
        if mn.startswith("sub") and m:
            return -1 if int(m.group(1), 16) == 1 else 99
        return 99

    marks = collections.Counter()
    for name, ins in funcs.items():
        for a, mn, ops in ins:
            s = mark_step(mn, ops) if "%gs" in ops or "nolock_mark" in ops else 0
            if s:
                marks[(name, s)] += 1
    odd = [(n, s) for (n, s) in marks if s == 99]

    def clamp(v):
        return max(-K, min(K, v))

    # Summaries: the least fixpoint.  Functions that cannot reach a mark
    # update through calls return with the count unchanged ({0}); the
    # others start with no known return (None) and only grow.
    callers = collections.defaultdict(set)
    scallers = collections.defaultdict(set)
    for f, cs in calls.items():
        for (_, tg, kind, _) in cs:
            for g in tg:
                callers[g].add(f)
                if kind in SUMMARY_KINDS:
                    scallers[g].add(f)
    reach = set(n for (n, s) in marks)
    stack = list(reach)
    while stack:
        g = stack.pop()
        for c in scallers[g]:
            if c not in reach:
                reach.add(c)
                stack.append(c)
    summary = {f: (None if f in reach else ZERO) for f in funcs}
    site_vals = {}

    def analyse(name):
        ins = funcs[name]
        if not ins:
            return frozenset([0]), {}
        idx = {a: k for k, (a, _, _) in enumerate(ins)}
        cmap = {k: (tg, kind, isj) for (k, tg, kind, isj) in calls.get(name, [])}
        state = {0: frozenset([0])}
        work = [0]
        rets = set()
        at_call = collections.defaultdict(set)
        while work:
            k = work.pop()
            vals = state[k]
            a, mn, ops = ins[k]
            step = mark_step(mn, ops) if ("%gs" in ops or "nolock_mark" in ops) else 0
            if step == 99:
                step = 0
            out = frozenset(clamp(v + step) for v in vals)
            succ = []
            terminal = False
            if k in cmap:
                tg, kind, isj = cmap[k]
                at_call[k] |= set(out)
                # A callee whose summary is not known yet has no known
                # return: the path stops there until it has one.
                summ = set()
                for g in tg:
                    sg = summary.get(g, ZERO) if (kind in SUMMARY_KINDS and g in helpers) else ZERO
                    if sg is not None:
                        summ |= sg
                if not tg:
                    summ = {0}
                if not summ:
                    continue
                out = frozenset(clamp(v + d) for v in out for d in summ)
                if isj:
                    if mn == "jmp" or mn.startswith("jmp"):
                        rets |= set(out)
                        terminal = True
                    else:  # conditional tail call: also falls through
                        rets |= set(out)
            if not terminal:
                if mn.startswith("ret") or mn in ("ud2", "int3", "hlt") or \
                        (mn.startswith("jmp") and "return_thunk" in ops):
                    if mn.startswith("ret") or "return_thunk" in ops:
                        rets |= set(out)
                else:
                    t = TARGET.match(ops)
                    if (mn.startswith("jmp") or JCC.match(mn)) and t and k not in cmap:
                        ta = int(t.group(1), 16)
                        if ta in idx:
                            succ.append(idx[ta])
                    if not mn.startswith("jmp") and k + 1 < len(ins):
                        succ.append(k + 1)
                    if mn.startswith("jmp") and not t and k not in cmap:
                        pass  # indirect jump without a call record: no known successor
                    for ta in jl.get(a, ()):
                        if ta in idx:
                            succ.append(idx[ta])
                    if a in jl and k + 1 < len(ins) and mn.startswith("jmp"):
                        succ.append(k + 1)
            for s in succ:
                old = state.get(s, frozenset())
                new = old | out
                if new != old:
                    state[s] = new
                    work.append(s)
        return frozenset(rets), at_call

    # Callers use the summary of a lock helper: a function the source
    # annotates with __acquires/__releases (annotated_functions.py), or one
    # the analysis finds never returns with the count it was entered with.
    # Every other function counts as balanced for its callers, which is the
    # kernel's convention for unannotated functions; the functions where
    # the analysis cannot confirm it are listed (assumed-balanced.tsv).
    helpers = {f for f in funcs if base_of(f) in annotated or strip_suffix(f) in annotated}
    found_helpers = set()
    rounds = 0
    while True:
        for f in reach:
            summary[f] = None
        work = collections.deque(sorted(reach))
        inq = set(work)
        while work:
            f = work.popleft()
            inq.discard(f)
            rounds += 1
            s, _ = analyse(f)
            old = summary[f] or frozenset()
            new = old | s
            if new != old or summary[f] is None and new:
                summary[f] = new
                if f in helpers:
                    for c in scallers[f]:
                        if c in reach and c not in inq:
                            work.append(c)
                            inq.add(c)
        new_helpers = {f for f in reach if f not in helpers and summary[f] and 0 not in summary[f]}
        if not new_helpers:
            break
        helpers |= new_helpers
        found_helpers |= new_helpers
    never = sorted(f for f in reach if summary[f] is None)
    for f in never:
        summary[f] = frozenset()
    assumed = sorted(f for f in reach if f not in helpers and summary[f] and summary[f] != ZERO)
    # Call-site values for every function that touches the mark or calls one
    # with a non-zero summary; all others have {0} at every site.
    nonzero = {f for f in helpers if summary.get(f) and summary[f] != ZERO}
    touch = {n for (n, s) in marks} | {c for f in nonzero for c in callers[f]}
    for f in touch:
        _, site_vals[f] = analyse(f)

    # The core tier follows no kCFI type class except the two the plan
    # names: sched_class methods (to the functions in the five sched_class
    # objects with the call's hash) and hrtimer callbacks (their whole class).
    sched_methods = collections.defaultdict(set)
    for obj in ("stop_sched_class", "dl_sched_class", "rt_sched_class", "fair_sched_class",
                "idle_sched_class", "ext_sched_class"):
        if obj in symaddr:
            buf = elf.read(symaddr[obj], 0xe8) or b""
            for (v,) in struct.iter_unpack("<Q", buf[:len(buf) // 8 * 8]):
                f = func_start.get(v)
                if f in hash_of:
                    sched_methods[hash_of[f]].add(f)
    hrtimer_hash = next((hash_of[f] for f in ("hrtick", "sched_cfs_period_timer", "tick_nohz_handler")
                         if f in hash_of), None)

    def core_targets(f, k, tg, kind):
        if kind == "static":
            return core_static.get((f, k), tg)
        if kind != "kcfi":
            return tg
        h = site_hash.get((f, k))
        if h is not None and h == bpf_func_hash:
            return ["<bpf-program>"]
        if h is not None and h in sched_methods:
            return sorted(sched_methods[h])
        if h is not None and h == hrtimer_hash:
            return tg
        if base_of(f).startswith("__traceiter_"):
            return tg  # the probes of the tracepoint's prototype
        return []

    assumed_set = set(assumed)

    def propagate(skip, core=False, exact=False):
        entry = collections.defaultdict(lambda: frozenset([0]))
        work = collections.deque(f for f in touch)
        inq = set(work)
        while work:
            f = work.popleft()
            inq.discard(f)
            sv = site_vals.get(f)
            for (k, tg, kind, isj) in calls.get(f, []):
                rel = sv.get(k, {0}) if sv is not None else {0}
                if exact and f in assumed_set:
                    # Leave out the values the analysis cannot confirm: an
                    # assumed-balanced function counts as not raising the
                    # count at its call sites.
                    rel = {d for d in rel if d <= 0} or {0}
                vals = frozenset(max(0, min(K, e + d)) for e in entry[f] for d in rel)
                for g in (core_targets(f, k, tg, kind) if core else tg):
                    if g in skip:
                        continue
                    new = entry[g] | vals
                    if new != entry[g]:
                        entry[g] = new
                        if g not in inq:
                            work.append(g)
                            inq.add(g)
        return entry

    # Without programs: what the kernel itself runs under the lock.  With
    # them: also what a BPF program that runs under the lock can call.
    entry_k = propagate({"<bpf-program>"})
    entry = propagate(set())
    under_k = {f for f in funcs if max(entry_k[f]) > 0}
    entry_c = propagate(set(), core=True)
    under_c = {f for f in funcs if max(entry_c[f]) > 0}
    entry_ck = propagate({"<bpf-program>"}, core=True)
    under_ck = {f for f in funcs if max(entry_ck[f]) > 0}
    entry_cx = propagate({"<bpf-program>"}, core=True, exact=True)
    under_cx = {f for f in funcs if max(entry_cx[f]) > 0}

    under = sorted(f for f in funcs if max(entry[f]) > 0)
    fexit = sorted(f for f in funcs if summary[f] and max(entry[f]) + max(summary[f]) > 0)

    def strip(n):
        n = base_of(n)
        return n.split(".")[0] if re.search(r"\.(isra|constprop|part|cold|llvm)\.", n + ".") else n

    with open(out / "functions.tsv", "w") as fo:
        fo.write("function\tentry_counts\tsummary\tfentry_under_lock\tfexit_under_lock\t"
                 "only_through_a_bpf_program\tcore_tier\tcore_only_through_a_bpf_program\t"
                 "core_without_unconfirmed_sites\t"
                 "available_filter_function\n")
        for f in sorted(set(under) | set(fexit)):
            if f.startswith("<"):
                continue
            fo.write(f"{f}\t{','.join(map(str, sorted(entry[f])))}\t"
                     f"{','.join(map(str, sorted(summary[f])))}\t"
                     f"{'yes' if f in under else 'no'}\t{'yes' if f in fexit else 'no'}\t"
                     f"{'no' if f in under_k else 'yes'}\t"
                     f"{'yes' if f in under_c else 'no'}\t"
                     f"{('no' if f in under_ck else 'yes') if f in under_c else '-'}\t"
                     f"{'yes' if f in under_cx else 'no'}\t"
                     f"{'yes' if (f in aff or strip(f) in aff) else 'no' if aff else '-'}\n")
    import gzip
    with gzip.open(out / "call-edges.tsv.gz", "wt") as fo:
        fo.write("caller\tcallee\tkind\n")
        for f in sorted(calls):
            for g, kind in sorted({(g, kind) for (k, tg, kind, isj) in calls[f] for g in tg
                                   if kind in ("direct", "tail", "static", "pv_ops")}):
                fo.write(f"{f}\t{g}\t{kind}\n")
    with open(out / "all-functions.txt", "w") as fo:
        fo.write("\n".join(sorted(f for f in funcs if not f.startswith(("<", "__cfi_", "__SCT__")))) + "\n")
    # Functions that call out while the count may be above their entry value.
    with open(out / "holders.tsv", "w") as fo:
        fo.write("function\tcallees_called_with_count_raised\n")
        for f in sorted(site_vals):
            cs = sorted({g for (k, tg, kind, isj) in calls.get(f, []) for g in tg
                         if any(v > 0 for v in site_vals[f].get(k, ()))})
            if cs:
                fo.write(f"{f}\t{','.join(cs)}\n")
    with open(out / "lock-functions.tsv", "w") as fo:
        fo.write("function\tsummary\tmark_incs\tmark_decs\thelper\n")
        for f in sorted(nonzero | {n for (n, s) in marks}):
            h = "annotated" if f in helpers and f not in found_helpers else \
                "found" if f in found_helpers else "no"
            fo.write(f"{f}\t{','.join(map(str, sorted(summary[f])))}\t{marks[(f, 1)]}\t"
                     f"{marks[(f, -1)]}\t{h}\n")
    with open(out / "assumed-balanced.tsv", "w") as fo:
        fo.write("function\tcomputed_summary\tmark_incs\tmark_decs\n")
        for f in assumed:
            fo.write(f"{f}\t{','.join(map(str, sorted(summary[f])))}\t{marks[(f, 1)]}\t{marks[(f, -1)]}\n")
    # Unresolved indirect calls that can run under the lock.
    risky = [(f, a, mn, ops) for (f, a, mn, ops) in unresolved
             if max(entry[f]) > 0 or any(v > 0 for vs in site_vals.get(f, {}).values() for v in vs)]
    with open(out / "unresolved-indirect.tsv", "w") as fo:
        fo.write("function\taddress\tinsn\tunder_lock\n")
        for (f, a, mn, ops) in unresolved:
            fo.write(f"{f}\t{a:x}\t{mn} {ops}\t{'maybe' if (f, a, mn, ops) in risky else 'no'}\n")
    # Tracepoints whose call site can run with the count above zero.
    def tp_under(ent):
        r = set()
        for f, cs in calls.items():
            for (k, tg, kind, isj) in cs:
                if kind == "static" and tg and tg[0].startswith("__traceiter_"):
                    rel = site_vals.get(f, {}).get(k, {0})
                    if any(e + d > 0 for e in ent[f] for d in rel):
                        r.add(tg[0][len("__traceiter_"):])
        return r
    tps, tps_k, tps_c, tps_ck = tp_under(entry), tp_under(entry_k), tp_under(entry_c), tp_under(entry_ck)
    tps_cx = tp_under(entry_cx)
    with open(out / "tracepoints-under-lock.tsv", "w") as fo:
        fo.write("tracepoint\tonly_through_a_bpf_program\tcore_tier\tcore_only_through_a_bpf_program\t"
                 "core_without_unconfirmed_sites\n")
        for t in sorted(tps):
            fo.write(f"{t}\t{'no' if t in tps_k else 'yes'}\t{'yes' if t in tps_c else 'no'}\t"
                     f"{('no' if t in tps_ck else 'yes') if t in tps_c else '-'}\t"
                     f"{'yes' if t in tps_cx else 'no'}\n")
    rep = [
        f"functions: {len(funcs)}; with __cfi_ hash: {len(hash_of)}; distinct hashes: {len(by_hash)}",
        f"call sites: {dict(stats)}",
        f"jump-label entries: {sum(len(v) for v in jl.values())}",
        f"mark increments: {sum(v for (n, s), v in marks.items() if s == 1)} in "
        f"{len({n for (n, s) in marks if s == 1})} functions; decrements: "
        f"{sum(v for (n, s), v in marks.items() if s == -1)} in {len({n for (n, s) in marks if s == -1})}; "
        f"other updates: {odd}",
        f"functions that can reach a mark update: {len(reach)}; summary rounds: {rounds}; "
        f"never return: {len(never)}",
        f"lock helpers: {len(helpers)} annotated or found, {len(nonzero)} with a non-zero summary; "
        f"found without annotation: {sorted(found_helpers)}",
        f"unannotated functions assumed balanced although the analysis gives other values: {len(assumed)}",
        f"entered with the count possibly > 0 (fentry): {len(under)}; without going through a "
        f"BPF program: {len(under_k)}",
        f"core tier (no kCFI type class but sched_class methods, hrtimer callbacks, tracepoint probes): "
        f"{len(under_c)}; without going through a BPF program: {len(under_ck)}; of these without "
        f"the call sites of assumed-balanced functions the analysis gives positive values: {len(under_cx)}",
        f"returning with it possibly > 0 (fexit): {len(fexit)}",
        f"bpf node callees: {len(bpf_targets)} (helpers by hash {helper_hash and hex(helper_hash)}: "
        f"{len(by_hash.get(helper_hash, ()))})",
        f"address-taken functions: {len(taken)}; with a kCFI hash: {len(set(hash_of) & taken)} of {len(hash_of)}",
        f"static_call_update sites: trampolines with tracked updates {len(sct_updates)}, untracked "
        f"{len(sct_untracked)}, sites with unknown trampoline outside tracepoint.c: {sct_unknown_sites}; "
        f"untyped NULL-default trampolines resolved by their source field: {len(sct_typed)}, "
        f"to every address-taken function: {sorted(sct_any)}",
        f"pv_ops slots stored in code: {len(pv_slots)}; untracked: {len(pv_untracked)}",
        f"unresolved indirect calls: {len(unresolved)}, in functions that may run under the lock: {len(risky)}",
        f"tracepoints called under the lock: {len(tps)} (without a BPF program: {len(tps_k)}); "
        f"core tier: {len(tps_c)} (without a BPF program: {len(tps_ck)}; and without unconfirmed "
        f"sites: {len(tps_cx)})",
    ]
    if aff:
        def n_aff(fs):
            # distinct names, as available_filter_functions lists them
            return len({strip(f) for f in fs if strip(f) in aff})
        rep.append(f"available_filter_functions (distinct names): {len(aff)}; on the fentry list: {n_aff(under)} "
                   f"(without a BPF program: {n_aff(under_k)}); fexit list: {n_aff(fexit)}; "
                   f"core tier: {n_aff(under_c)} (without a BPF program: {n_aff(under_ck)}; and without "
                   f"unconfirmed sites: {n_aff(under_cx)})")
    STATE.update(locals())
    (out / "report.txt").write_text("\n".join(rep) + "\n")
    print("\n".join(rep))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
