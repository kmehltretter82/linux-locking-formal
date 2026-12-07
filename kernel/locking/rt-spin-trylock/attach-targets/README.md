# P3.8: attach targets that run under the unsafe locks

The verifier does not know which locks an fentry, fexit or kprobe target
runs under. [`DETECTION.md`](../DETECTION.md) had no answer for programs on
those targets. This directory lists the functions of a `v7.4-rc5`
`PREEMPT_RT` kernel that can run while a lock of the P3.2.2 set is held,
and keeps those a program can attach to ([`docs/PLAN.md`](../../../../docs/PLAN.md) P3.8).

## Result

Of the 42,939 function names in the built kernel's `available_filter_functions`:

| List | Attachable functions under a lock of the set | Without going through a BPF program |
|---|---:|---:|
| sound: every indirect call resolved by its kCFI type | **34,719** (81%) | 34,462 |
| core: direct and static calls, `pv_ops`, `sched_class` methods, hrtimer callbacks, tracepoint probes; no other kCFI type class | 7,457 (17%) | 3,139 |

fexit: 34,597 on the sound list. Tracepoints whose call can run under the
lock: 1,136 on the sound list and 281 on the core one (211 without a BPF
program). Of the 434 names on the kprobe blacklist, 7 are on the sound
list.

The sound list is an over-approximation under the assumptions below, so
it is a valid deny-list, and it holds four of five traceable functions. The
core list is about what a person reading the scheduler would write down.
It is not sound: the recorded runs reached `x2apic_send_IPI_self()`,
`native_apic_msr_write()` and `bpf_selem_free()` under the lock through
indirect calls it does not follow. Even this core list has 3,139 traceable
functions without any BPF program. Part of that comes from paths that the
call graph has and the run time does not take. For example, an allocation
under the lock reaches reclaim and block I/O in the call graph
(`kvfree_call_rcu()` to the page allocator), and only the GFP flags rule
that out at run time. The analysis does not say how large that part is.

So no attach-target list from the call graph lets the verifier allow
`kmalloc_nolock()` in fentry, fexit and kprobe programs and still refuse it
where it can deadlock. A list that is sound leaves almost nothing allowed,
and one that is short is not sound. That leaves the run-time check of
DETECTION.md (a), whose cost P3.6 measures, or refusing these program types
the allocator on `PREEMPT_RT`.

## The kernel

`vm_p3_8.sh build`: the `v7.4-rc5` production config of P3.2.2
(`PREEMPT_RT`, no lockdep) with `CONFIG_CFI=y`, built with Ubuntu clang
18.1.3, after
[`nolock-mark-all-classes-v7.4-rc5.patch`](nolock-mark-all-classes-v7.4-rc5.patch)
(`make_mark_patch.py --all-classes`). The patch raises the per-CPU count of
P3.6 at every acquisition of the P3.2.2 set and lowers it at every
release. That covers the rq lock, `pi_lock` and rt_mutex `wait_lock` of P3.6,
plus `hrtimer_cpu_base->lock`, `cfs_rq->removed.lock`, `mm->mm_cid.lock`,
`cfs_b->lock`, `dl_b->lock`, `cp->lock` and `rd->rto_lock`. The seqcount of
the set is not a lock and is not marked. In the generated code each
acquisition and release is then an `incl` or `decl` of `nolock_mark`: 225
increments in 147 functions, 354 decrements in 179.
`build/sha256-p38.txt` has the hashes of `vmlinux` and `bzImage`.
`vm_p3_8.sh lists` booted the kernel in QEMU and read
`available_filter_functions`, the kprobe blacklist and `available_events`
(`lists/`).

kCFI is there for the analysis only. Every indirect call then carries the
type hash of its target, and every function that can be called indirectly
has its hash in front of it. The runs of P3.2 to P3.5 used the same
source and config built with GCC without kCFI.

## Method

[`attach_closure.py`](attach_closure.py) reads `objdump -d -w` of the
vmlinux (GNU objdump 2.42); its docstring has the details.

- Per function, a dataflow over the control flow, jump-label targets
  included, finds the values the count can have relative to the function's
  entry, between -4 and 4.
- A call adds the callee's effect if the callee is a lock helper.
  Lock helpers are the functions the source annotates with
  `__acquires`/`__releases`/`__cond_acquires` for a lock of the set
  ([`annotated_functions.py`](annotated_functions.py), 15 in the binary, in
  `lock-functions.tsv`), plus any function the analysis finds always
  returns with a different count (none).
- Every other function counts as returning with the count it was entered
  with. That is the kernel's convention for unannotated functions. sparse
  checks it, and so does Clang's context analysis (Clang 23 and later) in
  `kernel/sched/core.c`, `fair.c`, `kernel/futex/` and `rtmutex_api.c`.
- The analysis does not follow branch conditions. Where it cannot confirm
  the convention, the function is listed in `assumed-balanced.tsv`: 21
  functions, all in `kernel/sched/` and `kernel/locking/`. Each locks on one
  branch and unlocks on a correlated one (`double_rq_lock()`,
  `double_lock_balance()`, the `wait_lock` retry loops of the rt_mutex slow
  paths).
- Between functions, the counts a function can be entered with flow from
  every call site to every target.

Call targets, all followed by the sound list:

- **direct** calls and tail calls.
- **kCFI**: an indirect call checked against hash H goes to every function
  with hash H whose address is taken. An address is taken if it is stored
  in an allocated section, used in code other than as a call target, or
  exported. 41,599 functions qualify.
- **static calls**: the default target, every function a
  `static_call_update()` passes, and the kCFI class of the default when an
  update passes a value from memory. A tracepoint's trampoline goes to its
  `__traceiter_` function, which reaches every probe through its kCFI call.
  41 trampolines have a NULL default and are updated from a struct field
  (`apic->f`, `x86_pmu.f`). They take the type of the functions in that
  field of the `struct apic` drivers and of the vendor structs `x86_pmu` is
  copied from. Two fields no driver sets take the type of the sibling
  field the source gives them (`native_eoi` is a copy of `eoi`).
- **pv_ops**: the slot's initial function and the one stored to it in the
  code.
- **BPF programs**: a call with the type of `bpf_prog->bpf_func`, and the
  BPF dispatcher, run a program. A program can call every helper and every
  function named in a `BTF_ID` set; that is more than the kfuncs, so the
  table says how much is reached only through a program.

Not covered, and so outside the sound list's claim:

- NMI handlers; `can_spin_trylock()` refuses in NMI anyway.
- Code patched in at run time: alternatives, the dispatcher image, BPF
  trampolines.
- Modules.
- 169 indirect calls that have no kCFI check (`unresolved-indirect.tsv`).
  The five that can run under the lock are in `ibt_selftest`, ACPI
  play-dead, kexec, EFI calls and hibernation restore.

## Cross-check

[`crosscheck.py`](crosscheck.py), run by [`run_crosscheck.sh`](run_crosscheck.sh),
checks every function that ran with a lock of the set held in the recorded
evidence of P3.2, P3.2b, P3.2.2 and P3.5: 225 boot logs and 114 GDB
captures.

- **Lockdep reports.** In each circular report, the functions on the
  backtrace inside the function that took a held lock of the set, and in
  each dependency trace, the function that took the next lock while one of
  the set was held.
- **GDB captures.** Every frame up to the BPF helper on the CPU that runs the
  program, and every frame inside `rt_mutex_setprio()` on the CPU that holds
  `wait_lock`.

Result (`analysis/crosscheck.txt`): 288 items, 49 distinct functions. The
recorded runs used GCC builds, so a frame is checked in the Clang build
only where it exists there and its caller calls it there.

- **2,017 frame checks are on the sound list, and none is missing.** The
  core list misses 97 of them, in 4 functions.
- 1,080 frames are functions that the Clang build does not have: they are
  inlined there.
- 116 frames name a function the Clang build has, but their GCC caller does
  not call it there. Two of these functions are not on the list:
  `enqueue_task()` and `___task_rq_lock()`. Clang inlines every call to
  them, and nothing in the vmlinux calls or references the out-of-line
  copies, so a program attached to them never runs.

The evidence covers only the paths the P3.2 to P3.5 workloads took, so the
cross-check shows the list is not missing those; it cannot show that the
list is sound.

## Files

- `vm_p3_8.sh`, `init_attach.sh`: build and boot on the VM.
- `annotated_functions.py`: the annotated functions of the source tree.
- `attach_closure.py`: the analysis.
- `crosscheck.py`, `run_crosscheck.sh`: the cross-check.
- `results-20261206/`:
  - `annotated-functions.tsv`
  - `analysis/`:
    - `functions.tsv`: one row per function under the lock. Columns: the
      entry counts, fentry/fexit, only through a BPF program, core tier,
      available filter function.
    - `tracepoints-under-lock.tsv`, `lock-functions.tsv`,
      `assumed-balanced.tsv`, `holders.tsv`, `unresolved-indirect.tsv`,
      `report.txt`, `crosscheck.txt`.
    - `all-functions.txt` and `call-edges.tsv.gz`, for the cross-check.
  - `build/`: config, compiler and objdump versions, hashes, build log.
  - `lists/`: what the booted kernel listed.

To run the analysis again:

```
objdump -d -w --no-show-raw-insn vmlinux > disasm.txt
python3 annotated_functions.py <v7.4-rc5 tree> > annotated-functions.tsv
python3 attach_closure.py --annotated annotated-functions.tsv disasm.txt vmlinux \
    System.map outdir lists/available_filter_functions.txt
bash run_crosscheck.sh outdir
```

The vmlinux (290 MB) and its disassembly are not in the repository.
`vm_p3_8.sh build` makes the same kernel again, and its hash is in
`build/sha256-p38.txt`.
