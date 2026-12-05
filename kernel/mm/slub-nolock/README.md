# Object ownership in SLUB's no-lock sheaf path

Status: mainline at v7.4-rc5, abstracted. The model follows who owns
each object between the per-CPU sheaves, the barn and the deferred list,
not mm/slub.c line by line.

Two CPUs, each with a task that an NMI can interrupt, one per-CPU sheaf
behind a trylock, a shared barn behind its own lock, and three object
tokens. Allocation and free go through the sheaf, a full or empty sheaf
is exchanged with the barn in three steps so that other CPUs and NMIs
interleave while both locks are held, and a free that fails the trylock
goes to the deferred list. `UseTrylock = FALSE` lets an NMI into the
section the interrupted task holds.

Tree: v7.4-rc5 (fe6ff8d5d675).
[`docs/SOURCE-CORRESPONDENCE.md`](../../../docs/SOURCE-CORRESPONDENCE.md)
section 5 maps the actions to mm/slub.c.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `SlubNolock`, 2 configurations |

## Findings

| Finding | Shown by |
|---|---|
| Every object is in exactly one place, and one context at a time is inside a sheaf | `Cfg_SlubNolockSafe` |
| Without the trylock an NMI enters the sheaf section of the task it interrupted | `Cfg_SlubBrokenReentry` |

## Not modelled

Spare and RCU sheaves, capacity limits, KASAN hooks, partial slab lists,
memcg accounting, CPU hotplug, weak memory, and what happens to an object
after allocation.
