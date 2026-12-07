# B1 Results: Clang LTO and Sanitizer Code-Generation Checks (2026-12-06)

Extends [`../results-20261205/`](../results-20261205/) (12 non-LTO, non-sanitizer builds) to Clang 18 LTO (`CONFIG_LTO_CLANG_THIN`, `CONFIG_LTO_CLANG_FULL`, on both `defconfig` and the Ubuntu 7.0 GCP `distro` config) and KASAN/KCSAN builds on Linux `v7.4-rc5` (`fe6ff8d5d675c01793b9f051d16055dd4aa75244`, x86-64, `PREEMPT_RT=n`, `DEBUG_LOCK_ALLOC=n`, `MEMCG=y`).

## 1. Method for LTO Builds

Under Clang LTO, `mm/slub.o` and `mm/memcontrol.o` are LLVM IR bitcode (verified in each build's `objects.txt`), and code is generated and cross-TU inlined during the `vmlinux.o` `ld.lld -r` link. Because GNU `objdump -d -l -r` resolves `.debug_line` relocations quadratically on ~1.2 GiB relocatable `vmlinux.o` files, [`../merge_lto_disasm.py`](../merge_lto_disasm.py) merges relocated DWARF line tables from `llvm-objdump -d -l --no-show-raw-insn vmlinux` with section addresses and relocations from `llvm-objdump -d -r --no-show-raw-insn vmlinux.o`, verifying **100% exact per-function instruction-offset alignment (0 unmatched instructions across all 8 LTO listings)**, and feeds the GNU-format listing plus `objdump -r -j __jump_table vmlinux.o` directly to unmodified [`../flag_window.py`](../flag_window.py) and [`../negative_control.py`](../negative_control.py).

## 2. Clang 18 LTO Results (`b1/`)

All four LTO builds exited `0` in `flag_window.py` (`unexpected: 0`, `NO_WINDOW: 0`, `STRUCT_MISS: 0`, `calls: 0` in all windows) and passed all four `negative_control.py` checks (`hoist`, `sink`, `line0-lock`, `line0-unlock`):

| Build | `slub.c` funcs (insns matched) | `memcontrol.c` funcs (insns matched) | `slub` windows (lock/unlock) | `memcontrol` windows | Window mem accesses (slub + memcg) | Stack accesses of other lines | Per-CPU byte stores (slub + memcg) | REVIEW stores (slub + memcg) | Negative controls |
|---|---:|---:|---|---|---:|---:|---|---|---|
| `defconfig-thin` (`LTO_CLANG_THIN`) | 184 (17,381/17,381) | 156 (10,497/10,497) | 30/48 | 9/9 | 87 + 16 | 1 | 77 + 23 | 0 + 5 | PASS |
| `defconfig-full` (`LTO_CLANG_FULL`) | 538 (87,244/87,244) | 234 (39,422/39,422) | 30/48 | 9/9 | 87 + 16 | 1 | 77 + 55 | 0 + 37 | PASS |
| `distro-thin` (`LTO_CLANG_THIN`) | 197 (20,760/20,760) | 168 (13,961/13,961) | 30/48 | 9/9 | 87 + 16 | 1 | 77 + 29 | 0 + 11 | PASS |
| `distro-full` (`LTO_CLANG_FULL`) | 689 (131,109/131,109) | 288 (62,932/62,932) | 30/48 | 9/9 | 87 + 16 | 1 | 77 + 58 | 0 + 40 | PASS |

Every `REVIEW` per-CPU byte store across all four LTO builds was audited by location:

- `mm/slub.c`: **0** unattributed per-CPU byte stores across all 4 builds (up to 689 cross-TU functions under `distro-full`).
- `mm/memcontrol.c`:
  - `defconfig-thin` (5) & `distro-thin` (11): exclusively `memcg_stock.nr_pages[i]` and `drain_idx` (`mm/memcontrol.c:2179, 2215, 2303, 2313, 2319`).
  - `defconfig-full` (37): the same 5 `memcg_stock` stores plus 28 `mm/vmstat.c:371,407` per-CPU `s8` counter stores, 3 `include/trace/events/mmap_lock.h:14,47` perf tracepoint field stores, and 1 `include/linux/folio_batch.h:77` store in cross-TU functions where FullLTO inlined `memcontrol.c` helpers.
  - `distro-full` (40): the same 11 `memcg_stock` stores plus 29 `mm/vmstat.c:371,407` per-CPU counter stores.
  - None is a `local_trylock_t` `acquired` flag store.

## 3. Sanitizer Results (`b1-sanitizers/`)

Built with `defconfig` + `MEMCG=y`, `PREEMPT_RT=n`, `DEBUG_LOCK_ALLOC=n`:

| Build | `slub` windows (lock/unlock) | `memcontrol` windows | Window mem accesses (slub + memcg) | Window calls (slub + memcg) | Per-CPU byte stores (slub + memcg) | REVIEW stores (slub + memcg) | Negative controls |
|---|---|---|---|---|---:|---|---|
| `clang18-kasan-inline` (`KASAN_INLINE=y`) | 30/49 | 9/9 | 88 + 32 | 0 + 16 | 78 + 22 | 0 + 4 | PASS / PASS |
| `clang18-kasan-outline` (`KASAN_OUTLINE=y`) | 30/49 | 9/9 | 88 + 17 | 0 + 16 | 78 + 22 | 0 + 4 | PASS / PASS |
| `clang18-kcsan` (`KCSAN=y`) | 30/48 | 9/9 | 87 + 17 | 0 + 16 | 77 + 22 | 0 + 4 | PASS / PASS |
| `gcc13-kasan-inline` (`KASAN_INLINE=y`) | 29/44 | 5/11 | 84 + 13 | 0 + 5 | 72 + 22 | 0 + 6 | PASS / FAIL* |

Notes:
- **Zero unexpected accesses, zero `NO_WINDOW`, and zero `STRUCT_MISS` in all 4 sanitizer builds.**
- Under Clang KASAN (both inline and outline), `mm/slub.c:6302` (`local_unlock()` under `kasan_slab_pre_free()`) becomes live code (giving 49 unlock windows instead of 48, `missing: lock [], unlock []`) and is clean.
- The `16` (Clang) / `5` (GCC) calls inside `memcontrol.o` lock windows are exclusively sanitizer instrumentation calls on the `acquired` flag accesses themselves (1 call per `local_lock()` window, 2 calls per Clang `local_trylock()` window for `READ_ONCE` + `WRITE_ONCE`; 0 calls in unlock windows; 0 calls in `slub.o`, where `mm/Makefile` disables KASAN/KCSAN).
- `*` In `gcc13-kasan-inline` `memcontrol.o`, `hoist`, `line0-lock`, and `line0-unlock` all passed, while `negative_control.py`'s `sink` mutation reported `no candidate found` because GCC's inline KASAN shadow checks push the preceding non-branch section memory access beyond `negative_control.py`'s 12-instruction search radius.
- Every `REVIEW` store in `memcontrol.o` is `memcg_stock.nr_pages` / `drain_idx` (`2179, 2206, 2215, 2303, 2313, 2319`).

## 4. Verdict on `barrier()` in `include/linux/local_lock_internal.h`

Across **20 builds total** (12 non-LTO x86-64/arm64 builds from 2026-12-05 + 4 Clang 18 Thin/Full LTO builds + 4 KASAN/KCSAN builds), **zero section memory accesses were placed outside the `acquired` flag stores**. Thus there is **no observed miscompilation bug** in `v7.4-rc5` today.

Nevertheless, C still permits a compiler to move plain critical-section accesses across `WRITE_ONCE(acquired, 1/0)` when `CONFIG_DEBUG_LOCK_ALLOC=n` (`RawLocalTrylock.tla`: `Cfg_V74rc5_SectionOutsideFlag_HardIrq`, `Cfg_V74rc5_SectionOutsideFlag_Nmi`). That makes adding `barrier()` after `WRITE_ONCE(acquired, 1)` and before `WRITE_ONCE(acquired, 0)` in `include/linux/local_lock_internal.h` a **low-priority defensive hardening cleanup**, not an urgent bug fix — and per [`docs/PLAN.md`](../../../../../docs/PLAN.md) §0 rule 5, no upstream patch is submitted here without explicit author review.
