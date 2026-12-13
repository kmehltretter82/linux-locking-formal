# Message for ChatGPT: RFC v4 review help (13 December 2026)

How to use this file:

1. Paste the message below into ChatGPT.
2. Run the commands in "Files to paste", one block at a time, from the repo
   root (`~/codex/collaboration/linux-locking-formal`). Paste each block's
   output as its own message, starting with the line "Block N".
3. After the last block, send: "That was all. Please answer the questions."

Every command uses `tail -n +1`, which prints each file whole with a
`==> path <==` header, so ChatGPT can tell the files apart. Blocks are
sized to stay below roughly 40-60 KB each. Block 4 can wait until the Pi
series is complete (all six boots).

---

## Message

Hi. I want a second opinion on a Linux kernel patch series I have not sent
yet. Please be critical: I would rather hear "this design is wrong" now
than from the maintainers. I will paste the material in numbered blocks
after this message. Please wait until I say "That was all" before you
answer.

### Background

The problem: on PREEMPT_RT, a BPF program attached to the `sched_waking`
tracepoint runs inside the wakee's `p->pi_lock`, a raw spinlock. If that
program creates BPF local storage, it calls `kmalloc_nolock()`. On RT,
the slab and memcg slow paths take `spinlock_t`, which is an rtmutex on
RT and must not be taken under a raw spinlock. My v1-v3 attempts
(trylock-based) were reviewed on linux-rt-devel, bpf and linux-mm; no
reviewer approved them, and the plan document in Block 1 summarises what
each reviewer said.

RFC v4 (draft, local only) tries a different approach:

- The caller marks a restricted scope around the locked `sched_waking`
  (`nolock_restrict`).
- Inside it, `kmalloc_nolock()` is cache-only: it may use existing per-CPU
  sheaf objects and matching memcg obj_stock credit, taken with a new
  fast-only `local_trylock_nowait()`. If either is busy or missing, it
  returns NULL and never enters an rtmutex path.
- Frees in the scope are deferred.
- The alternative compared against it is "refusal": always fail creation
  in the scope.

Patches 0001-0003 are the candidate; 0004-0006 are test-only (an RV
monitor and memcg counters).

### Evidence so far

- TLA+ models of the PI side (29/29 checks as expected) and of the
  allocation side and memcg credit (ObjStockCredit).
- An RV monitor (`nolock_slowpath`) replayed on arm64 and x86.
- Non-RT builds are object-identical to stock apart from build metadata.
- x86 KVM production comparison, 18 boots (Block 2, PRODUCTION.md):
  stock misses 0 wakeup observations; cache-only misses 98.21% without a
  replenisher thread and 36.25% with one; refusal misses 100%.
- All 18 production boots pass the guest drain check, but the strict suite
  still fails: every boot (stock too) logs an x86 `note_page` W+X warning
  before the workload; one lockdep refusal run with replenishment did not
  return memcg accounting to baseline; two long trace logs lack completion
  markers.
- Memcg credit after drain is open on RT. On non-RT the 3-4 KiB
  unreclaimable-slab residue disappears after shrink + wait + second drain,
  consistent with deferred frees, but that experiment cannot separate the
  three effects.
- Real hardware: Raspberry Pi 500+ (BCM2712 D0, PREEMPT_RT, no lockdep in
  these builds), 3 stock and 3 candidate boots alternating, cyclictest idle
  and under the BPF workload plus the storage workload (Block 4). No
  warnings in any dmesg so far.

### Questions

1. **Is cache-only worth it?** With a replenisher it still misses 36% of
   events (longest failure streak 8,397). Is that a useful improvement over
   refusal, or should v4 propose refusal (simple, predictable) and leave
   allocation in this scope to a later, separate design? What would a BPF
   or MM maintainer most likely say?
2. **Correctness of the patches** (Block 3): please review 0001-0003 for
   races, missed preemption/migration windows, IRQ/NMI reentrancy, wrong
   lock ordering against `p->pi_lock` and the rq lock, leaks on the
   partial-allocation path, and anything that would still reach an rtmutex
   inside the scope. Point to exact lines.
3. **Memcg credit**: is the nested obj_stock debit sound? Can credit leak
   or be double-counted when the scope's object is freed later from a
   different CPU or memcg context? How would you design a strict drain
   check that distinguishes a real leak from deferred frees?
4. **The failing strict checks**: is the `note_page` W+X warning (it also
   appears on stock) safe to exclude from the strict suite? What would you
   look for in the lockdep refusal-with-replenishment balance failure?
5. **Experiments**: is anything important missing before this could be
   posted as an RFC (e.g. perf sample loss, NMI context, other tracepoints
   under `pi_lock`/rq lock, cgroup v1)? Are the workloads measuring the
   right thing?
6. **Presentation**: if you think it should be posted, what should the
   cover letter lead with, and what should it not claim?

Please separate what you are confident about from guesses, and say when
you would need source you have not seen (I can paste any file from
v7.4-rc3).

---

## Files to paste

Block 1: plan, results README, source map (about 45 KB)

```sh
cd ~/codex/collaboration/linux-locking-formal && R=kernel/locking/rt-spin-trylock/rfc-v4 && tail -n +1 docs/RFC-V4-PLAN.md $R/README.md $R/SOURCE-MAP.md | pbcopy
```

Block 2: measured results (about 40 KB)

```sh
cd ~/codex/collaboration/linux-locking-formal && R=kernel/locking/rt-spin-trylock/rfc-v4 && tail -n +1 $R/results-kvm-20261212/results/rfc4/PRODUCTION.md $R/results-kvm-20261212/results/rfc4/SUMMARY.md $R/results-park-split-20261212/SUMMARY.md | pbcopy
```

Block 3: the candidate patches and the memcg credit model (about 45 KB)

```sh
cd ~/codex/collaboration/linux-locking-formal && R=kernel/locking/rt-spin-trylock/rfc-v4 && tail -n +1 $R/patches/STAT.txt $R/patches/0001-*.diff $R/patches/0002-*.diff $R/patches/0003-*.diff $R/patches/0005-*.diff kernel/locking/raw-local-trylock/cached-create/ObjStockCredit.tla | pbcopy
```

Block 3b (optional, if ChatGPT asks for the workload or the drain check):

```sh
cd ~/codex/collaboration/linux-locking-formal && R=kernel/locking/rt-spin-trylock/rfc-v4 && tail -n +1 $R/workload/waking_storage.bpf.c $R/workload/init_rfc4.sh kernel/locking/raw-local-trylock/cached-create/README.md | pbcopy
```

Block 3c (optional, the warning and the balance failure in context):

```sh
cd ~/codex/collaboration/linux-locking-formal && D=kernel/locking/rt-spin-trylock/rfc-v4/results-kvm-20261212/results/rfc4 && { grep -m1 -A25 'note_page' $D/cand-rt-prod-cached-rep-r1.log; echo '==> refusal-rep tail <=='; tail -n 60 $D/cand-rt-lockdep-refusal-rep.log; } | pbcopy
```

Block 4: Pi 500+ hardware results (after all six boots)

```sh
cd ~/codex/collaboration/linux-locking-formal/kernel/locking/rt-spin-trylock/rfc-v4/pi500/results-20261213 && { for b in boot-*/; do echo "==> $b verdict: $(cat $b/verdict | tr '\n' ' ')"; for f in $b/run-*/idle-?.txt $b/run-*/traced-?.txt; do echo "$f"; grep -E '^T:' $f; done; tail -n +1 $b/storage-*/*.log | grep -E '^==>|RFC4_'; done; } | pbcopy
```

Each command copies its output to the clipboard (`pbcopy`); paste it
into ChatGPT. To see it in the terminal instead, drop `| pbcopy`.
