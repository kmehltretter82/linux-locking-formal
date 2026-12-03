------------------------- MODULE BpfArenaLifecycle -------------------------
(*
 * TLA+ model of BPF Arena Virtual-Range & Page Lifecycle (P6.5).
 *
 * Models end-to-end slot state transitions in kernel/bpf/arena.c + range_tree.c:
 *   Free -> Reserved -> PageAlloc -> Mapped -> Unmapped -> DeferredRelease -> Free
 *
 * Including nondeterministic failure transitions at EVERY stage:
 *   1. Reserve slot (range_tree_clear under arena->spinlock): can fail (-ENOMEM
 *      on split), leaving slot Free.
 *   2. Allocate physical page (alloc_pages_nolock / sleepable alloc): if page
 *      alloc fails, rollback MUST return the reserved range to Free via
 *      range_tree_set() (BrokenRollback = TRUE omits rollback -> violates
 *      NoLostRange!).
 *   3. Map page into arena kernel/user PTEs (vm_area_map_pages): if mapping
 *      fails, MUST free page AND restore range to Free.
 *   4. Unmap & release (arena_free_pages): either immediate release (Task) or
 *      deferred release via workqueue (atomic / raw spinlock contended).
 *
 * Verified invariants:
 *   - NoDoubleVaAllocation: slot states partition Slots cleanly
 *   - NoPageLeak: physPageAllocated[s] <=> s \in (pageAlloc \cup mapped \cup deferredFree)
 *   - NoLostRange: every slot not Free is actively tracked in a live/in-flight stage
 *   - NoDanglingMapping: mapped[s] => (~inRangeTree[s] /\ physPageAllocated[s])
 *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    BrokenRollback  \* FALSE = proper rollback on page-alloc failure; TRUE = negative control

Slots == {"S1", "S2"}

VARIABLES
    inRangeTree,       \* SUBSET Slots (marked unallocated/available in range_tree)
    reserved,          \* SUBSET Slots (range_tree_clear succeeded, awaiting page alloc)
    pageAlloc,         \* SUBSET Slots (page allocated, awaiting PTE map)
    mapped,            \* SUBSET Slots (live mapped arena page)
    deferredRelease,   \* SUBSET Slots (unmapped PTEs, awaiting deferred page free + range_tree_set)
    physPageLive       \* SUBSET Slots (physical page currently allocated from page allocator)

vars == <<inRangeTree, reserved, pageAlloc, mapped, deferredRelease, physPageLive>>

--------------------------------------------------------------------------------
Init ==
    /\ inRangeTree     = Slots
    /\ reserved        = {}
    /\ pageAlloc       = {}
    /\ mapped          = {}
    /\ deferredRelease = {}
    /\ physPageLive    = {}

--------------------------------------------------------------------------------
\* Stage 1: Reserve virtual slot via range_tree_find/clear under arena->spinlock
Reserve_Success(s) ==
    /\ s \in inRangeTree
    /\ inRangeTree' = inRangeTree \ {s}
    /\ reserved'    = reserved \cup {s}
    /\ UNCHANGED <<pageAlloc, mapped, deferredRelease, physPageLive>>

\* Stage 1 failure (-ENOMEM on range_tree_clear split): atomic rollback leaves inRangeTree intact
Reserve_FailNoop(s) ==
    /\ s \in inRangeTree
    /\ UNCHANGED vars

\* Stage 2: Allocate physical page for reserved slot s
PageAlloc_Success(s) ==
    /\ s \in reserved
    /\ reserved'     = reserved \ {s}
    /\ pageAlloc'    = pageAlloc \cup {s}
    /\ physPageLive' = physPageLive \cup {s}
    /\ UNCHANGED <<inRangeTree, mapped, deferredRelease>>

\* Stage 2 failure: alloc_pages_nolock() returns NULL -> MUST restore s to inRangeTree!
PageAlloc_FailRollback(s) ==
    /\ s \in reserved
    /\ reserved'    = reserved \ {s}
    /\ inRangeTree' = IF BrokenRollback THEN inRangeTree ELSE (inRangeTree \cup {s})
    /\ UNCHANGED <<pageAlloc, mapped, deferredRelease, physPageLive>>

\* Stage 3: Install PTE mapping (vm_area_map_pages)
Map_Success(s) ==
    /\ s \in pageAlloc
    /\ pageAlloc' = pageAlloc \ {s}
    /\ mapped'    = mapped \cup {s}
    /\ UNCHANGED <<inRangeTree, reserved, deferredRelease, physPageLive>>

\* Stage 3 failure: PTE mapping fails -> free physical page AND restore s to inRangeTree
Map_FailRollback(s) ==
    /\ s \in pageAlloc
    /\ pageAlloc'    = pageAlloc \ {s}
    /\ physPageLive' = physPageLive \ {s}
    /\ inRangeTree'  = inRangeTree \cup {s}
    /\ UNCHANGED <<reserved, mapped, deferredRelease>>

\* Stage 4a: Immediate arena_free_pages() -> unmaps PTE, frees page, restores range_tree
Unmap_ImmediateRelease(s) ==
    /\ s \in mapped
    /\ mapped'       = mapped \ {s}
    /\ physPageLive' = physPageLive \ {s}
    /\ inRangeTree'  = inRangeTree \cup {s}
    /\ UNCHANGED <<reserved, pageAlloc, deferredRelease>>

\* Stage 4b: Deferred arena_free_pages() (when spinlock/context requires deferral)
Unmap_DeferRelease(s) ==
    /\ s \in mapped
    /\ mapped'          = mapped \ {s}
    /\ deferredRelease' = deferredRelease \cup {s}
    /\ UNCHANGED <<inRangeTree, reserved, pageAlloc, physPageLive>>

Drain_DeferredRelease(s) ==
    /\ s \in deferredRelease
    /\ deferredRelease' = deferredRelease \ {s}
    /\ physPageLive'    = physPageLive \ {s}
    /\ inRangeTree'     = inRangeTree \cup {s}
    /\ UNCHANGED <<reserved, pageAlloc, mapped>>

--------------------------------------------------------------------------------
Next ==
    \E s \in Slots :
        \/ Reserve_Success(s)
        \/ Reserve_FailNoop(s)
        \/ PageAlloc_Success(s)
        \/ PageAlloc_FailRollback(s)
        \/ Map_Success(s)
        \/ Map_FailRollback(s)
        \/ Unmap_ImmediateRelease(s)
        \/ Unmap_DeferRelease(s)
        \/ Drain_DeferredRelease(s)

Spec == Init /\ [][Next]_vars

--------------------------------------------------------------------------------
\* Safety Invariants

\* 1. No double virtual-address allocation: lifecycle stages are pairwise disjoint
NoDoubleVaAllocation ==
    /\ inRangeTree \cap reserved = {}
    /\ (inRangeTree \cup reserved) \cap pageAlloc = {}
    /\ (inRangeTree \cup reserved \cup pageAlloc) \cap mapped = {}
    /\ (inRangeTree \cup reserved \cup pageAlloc \cup mapped) \cap deferredRelease = {}

\* 2. No lost virtual-address range: every slot is accounted for in some stage
NoLostRange ==
    (inRangeTree \cup reserved \cup pageAlloc \cup mapped \cup deferredRelease) = Slots

\* 3. No physical page leak or use-after-free: physPageLive matches page-owning stages
NoPageLeak ==
    physPageLive = (pageAlloc \cup mapped \cup deferredRelease)

\* 4. No dangling PTE mapping: every mapped slot has a live physical page and is not free in range_tree
NoDanglingMapping ==
    /\ mapped \subseteq physPageLive
    /\ mapped \cap inRangeTree = {}

Safety ==
    /\ NoDoubleVaAllocation
    /\ NoLostRange
    /\ NoPageLeak
    /\ NoDanglingMapping

================================================================================
