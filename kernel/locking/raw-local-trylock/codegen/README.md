# Generated code: does a section access leave the flag stores?

[`AUDIT.md`](../AUDIT.md) obligation 7. On `!PREEMPT_RT`, v7.4-rc5 takes
a `local_trylock_t` like this (`include/linux/local_lock_internal.h`):

    local_trylock():  preempt_disable(); READ_ONCE(acquired); WRITE_ONCE(acquired, 1)   (:145-160)
    local_lock():     preempt_disable(); WRITE_ONCE(acquired, 1)                        (:118)
    local_unlock():   WRITE_ONCE(acquired, 0); preempt_enable()                         (:193)

Every SLUB sheaf and memcg stock site uses these forms, so interrupts stay
on and the flag is what keeps a same-CPU hardirq out. Without
CONFIG_DEBUG_LOCK_ALLOC, `local_trylock_acquire()` and
`local_lock_release()` are empty. The barrier() in `preempt_disable()`
and `preempt_enable()` lies outside the two flag stores, and the stores
are volatile. C lets a compiler move a plain access across a volatile
one. If one moves a section access in front of `WRITE_ONCE(acquired, 1)`
or behind `WRITE_ONCE(acquired, 0)`, a hardirq there finds the flag
clear while the section is in progress
([`Cfg_V74rc5_SectionOutsideFlag_HardIrq`](../tla/README.md)).

`local_trylock_t` is declared only in `mm/slub.c` and `mm/memcontrol.c`
(and `lib/test_context-analysis.c`), so these two objects hold every
flag store of v7.4-rc5.

## Method

[`flag_window.py`](flag_window.py) reads `objdump -d -l -r` of an
object and finds, by the line table, every byte store of 1 (0) whose
line is a `local_lock()`/`local_trylock()` (`local_unlock()`) call in
the object's source file. It then follows the control flow of the
function:

- window A: every instruction on a path from a preempt-count increment
  to a flag-set store;
- window B: every instruction on a path from a flag-clear store to a
  preempt-count decrement.

A path ends at another preempt-count update or flag store. A memory
access in a window is expected if its line is the window's call line or
lies in the preempt, percpu, rwonce or compiler headers, or if it
accesses the preempt count. Stack accesses (`%rsp`; `sp`, `x29`) of
other lines are listed apart: an interrupt does not see the task's
locals. Any other access is reported as `UNEXPECTED`.

The preempt count is `%gs:__preempt_count` on x86-64 (found by its
relocation) and `current_thread_info()->preempt.count` on arm64. For
arm64 a must-dataflow over each function's control flow tracks which
registers hold `current` (`mrs xN, sp_el0`) or a constant on every path.
A `str wN, [xB, #off]` of a value just incremented or decremented by 1
is a preempt-count update if the line table puts it in `asm/preempt.h`,
or if `xB` holds `current` and `off` is the offset learnt from the first
kind. Clang gives some inlined `preempt_enable()` code the line of the
`local_unlock()` call, and may share one `preempt_enable()` between an
unlock and a failed trylock. On arm64 a flag-set store is `strb wK`
with `wK` holding 1 on every path.

Static-key branches (jump labels) are patched at run time between a jump
and a nop, and the listing shows only one of the two. The object's
`__jump_table` names each site and its target, and both become edges.

The line table is also checked against the code. A second, may-dataflow
finds every byte store to a per-CPU address without using lines. Such an
address is derived from `this_cpu_off` (x86-64), from `tpidr_el1`, or
from a call to `__kern_my_cpu_offset()` (arm64, where GCC may not inline
it), and the dataflow follows it through registers and stack slots. Every
flag store found by line must be one of these per-CPU byte stores. Every
per-CPU byte store not found by line is listed for review: a flag store
that the line table gave line 0 or a non-call line would appear there.

Checks of the checker:

- Every flag store must lie in a window, else exit 2.
- A call line without a flag store of its own (the compiler merged call
  sites, and the line table names one of them) must lie only in
  functions that have flag stores of that kind, else exit 2.
- Every flag store found by line must also be found by address, else
  exit 3.
- [`negative_control.py`](negative_control.py) moves one non-stack
  access of another line across a flag-set store (hoist) and one across
  a flag-clear store (sink) in the real listing. `flag_window.py` must
  report exactly that access as `UNEXPECTED`. It then puts one
  flag-set and one flag-clear store on line 0. `flag_window.py` must list
  each of them for review.

Every object is built twice, with and without debug info. Distribution
kernels are built with debug info. Clang for arm64 schedules some
instructions differently with `-g`, so the object without debug info is
checked as well. [`transfer_lines.py`](transfer_lines.py) gives it the
lines of the `-g` object by aligning the two instruction streams of each
function. An instruction it cannot place gets no line, and a memory
access without a line in a window counts as unexpected.

## Builds

[`vm_setup.sh`](vm_setup.sh), [`build_one.sh`](build_one.sh) and
[`run_matrix.sh`](run_matrix.sh) ran on a GCP Spot VM (n2-standard-16,
Ubuntu 24.04) on 2026-12-05. A first run, with scripts that had neither
the address check nor the jump-label edges, gave the same windows and
verdicts. The results here come from a second VM with the final scripts.
The toolchain was the same, and all 48 objects are byte-identical to the
first run's. v7.4-rc5 is commit fe6ff8d5d675, checked
after a shallow clone. `defconfig` for each architecture, and for
x86-64 also the config of the VM's Ubuntu 7.0 GCP kernel through
`olddefconfig` ("distro"). Every build has `PREEMPT_RT=n`,
`DEBUG_LOCK_ALLOC=n` and `MEMCG=y`. In v7.4-rc5 both architectures
select `ARCH_HAS_PREEMPT_LAZY`, so their only `!RT` models are
`PREEMPT` and `PREEMPT_LAZY`, and `PREEMPT_COUNT=y` always.

## Results

In [`results-20261205/`](results-20261205/). There is one row per build,
and each build covers both objects with and without debug info. The
counts below are the same for both, and so are the verdicts. In all 24
objects:

- no window has an unexpected access or a call;
- every flag store lies in a window;
- every flag store found by line is also found by address;
- all three negative controls pass.

| Build | `-g` changes the code | `slub.o` windows (lock/unlock) | `memcontrol.o` windows | Memory accesses in the windows | Windows with stack accesses of other lines | Per-CPU byte stores (`slub.o` + `memcontrol.o`) | Of them not found by line |
|---|---|---|---|---:|---:|---:|---:|
| x86-64 GCC 13.3, defconfig | no | 29/44 | 5/11 | 92 | 0 | 72 + 22 | 0 + 6 |
| x86-64 GCC 14.2, defconfig | no | 29/48 | 5/13 | 93 | 1 | 76 + 24 | 0 + 6 |
| x86-64 GCC 13.3, distro | no | 29/44 | 5/12 | 95 | 1 | 72 + 23 | 0 + 6 |
| x86-64 Clang 18.1, defconfig | no | 30/48 | 9/9 | 103 | 1 | 77 + 23 | 0 + 5 |
| x86-64 Clang 18.1, distro | no | 30/48 | 9/9 | 104 | 1 | 77 + 29 | 0 + 11 |
| x86-64 Clang 19.1, defconfig | no | 30/48 | 9/9 | 104 | 0 | 77 + 23 | 0 + 5 |
| x86-64 Clang 20.1, defconfig | no | 30/48 | 9/9 | 104 | 0 | 77 + 23 | 0 + 5 |
| arm64 GCC 13.3, defconfig | no | 28/47 | 5/5 | 106 | 0 | 75 + 16 | 0 + 6 |
| arm64 GCC 14.2, defconfig | no | 28/48 | 5/5 | 107 | 0 | 76 + 16 | 0 + 6 |
| arm64 Clang 18.1, defconfig | yes | 30/48 | 9/9 | 119 | 0 | 77 + 22 | 0 + 4 |
| arm64 Clang 19.1, defconfig | yes | 30/48 | 9/9 | 120 | 1 | 77 + 22 | 0 + 4 |
| arm64 Clang 20.1, defconfig | yes | 30/48 | 9/9 | 120 | 1 | 77 + 22 | 0 + 4 |

A window is counted once per inlined copy. The accesses in the windows
are those of the lock code itself: the flag read of `local_trylock()`,
the per-CPU pointer and the preempt count. Per file:

- `<build>-<object>.debug.tsv`, `.nodebug.tsv`: every window, with its
  verdict, its accesses, its calls and its stack accesses of other
  lines, then the call lines, the per-CPU byte stores not found by line
  (`REVIEW`) and the number of jump-label sites
- `.transfer.txt`, `.negative-control.txt`, `.build.log`
- `.config.gz`, `.config-summary.txt`
- `objects.sha256` (the 48 objects, which are not in the repo),
  `scripts.sha256` (the scripts as
  they ran), `vm-env.txt` (compilers and binutils), `summary.txt`,
  `SHA256SUMS`

Findings:

- **No section access lies outside the flag stores in these builds.**
  Between the preempt-count increment and `WRITE_ONCE(acquired, 1)`, and
  between `WRITE_ONCE(acquired, 0)` and the decrement, there is only the
  lock's own code. This holds for both architectures, GCC 13 and 14,
  Clang 18 to 20, defconfig and the Ubuntu config, with and without
  debug info.
- **Six windows hold stack accesses of other lines.** All six are at the
  `local_trylock()` of `alloc_from_pcs_bulk()` (`mm/slub.c:4925`),
  inlined into `kmem_cache_alloc_bulk_noprof()`. GCC stores the local
  `allocated = 0` (line 4921) there, and with frame pointers it also
  stores three registers to the frame. Clang loads a stack slot there on
  x86-64 and stores one on arm64. These are the task's own stack slots,
  and a hardirq on the same CPU does not read them.
- **Clang changes the arm64 code with `-g`.** Clang 18 to 20 schedule
  121 to 160 functions per object differently with `-g`, for example the
  place of `mov x29, sp` in the prologue. The transfer placed all but 2
  or 3 instructions per `slub.o` and all of `memcontrol.o`. The objects
  without debug info give the same windows and verdicts.
- **Every flag store is found without the line table too.** Every flag
  store found by line is a per-CPU byte store. No per-CPU byte store in
  `slub.o` lacks a flag-store line. In `memcontrol.o`, the 68 that do (4
  to 11 per object) all store a field of `memcg_stock`:
  - `nr_pages[i]` at offsets 1 to 7: `WRITE_ONCE()` at lines 2179, 2215,
    2303 and 2319;
  - `drain_idx` at offset 104: lines 2313 and 2314.

  Nine of them show no offset in the instruction, so they were checked
  in the code. Seven are Clang's unrolled `nr_pages[0..6] = 0` on x86-64
  (`0x0(%r14)` with relocations `memcg_stock+0x1` to `+0x7`). Two on
  arm64 store through a pointer that `ldrb wN, [xP, #1]!` has just moved
  to `nr_pages[i]`. None is the flag at offset 0.
- **Call lines without a flag store of their own:**
  - `mm/slub.c:6302` lies under `kasan_slab_pre_free()`, which is
    constant false without KASAN, so it is dead code in all 12 builds.
  - 4763, 4936, 6024 and 6256 (the x86-64 GCC builds) and 6030 (arm64
    GCC 13) are early-exit unlocks with no instruction of their own.
    That fits GCC merging them with another unlock of the same function,
    with the line table keeping one line. A separate store under another
    line would have been listed for review, and none was.

## Not covered

- **Per-CPU addresses from elsewhere:** the address check finds per-CPU
  addresses derived within the function, from `this_cpu_off`,
  `tpidr_el1` or `__kern_my_cpu_offset()`. A flag store through a
  pointer that came in as an argument, or out of another call, would not
  be found that way. The `local_lock()` macros compute
  `this_cpu_ptr()` where they are used, and every flag store found by
  line was found by address as well.
- **Builds not checked:** compilers older than GCC 13 and Clang 18 or
  newer than GCC 14 and Clang 20, arm64 LTO/sanitizer builds, other
  architectures, and configs other than the ones above.
- **LTO and sanitizer builds (B1, 2026-12-06):** checked in
  [`results-20261206-b1/`](results-20261206-b1/README.md) on x86-64:
  Clang 18 ThinLTO and FullLTO on both `defconfig` and Ubuntu `distro`
  (4 full-kernel `vmlinux`/`vmlinux.o` links via `merge_lto_disasm.py`,
  up to 689 cross-TU SLUB and 288 memcontrol functions, 100% instruction
  offset match), plus KASAN inline/outline (GCC 13, Clang 18) and KCSAN
  (Clang 18). All 8 builds exited `0` (`unexpected: 0`, `NO_WINDOW: 0`,
  `STRUCT_MISS: 0`), including `mm/slub.c:6302` once live under KASAN.
  Every `REVIEW` store was audited (`memcg_stock`, `mm/vmstat.c`,
  `folio_batch.h`, `mmap_lock.h` tracepoints).
- **Language guarantee & B1 verdict:** across all 20 checked builds, no
  section access lies outside the flag stores, so there is no observed
  `v7.4-rc5` miscompilation. C still permits the move under
  `CONFIG_DEBUG_LOCK_ALLOC=n`; adding `barrier()` in
  `include/linux/local_lock_internal.h` would be defensive hardening
  only and is not proposed here (per `docs/PLAN.md` §0 rule 5).
- **Not part of `scripts/run_checks.py`:** the check needs the cross
  compilers and the kernel tree. The results are recorded evidence, like
  the QEMU runs.

To repeat the check: run `vm_setup.sh`, then `run_matrix.sh`, on Ubuntu
24.04 with these scripts in `~/w`.
