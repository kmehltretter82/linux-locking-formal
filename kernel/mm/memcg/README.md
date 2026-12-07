# Memcg Nolock Object Accounting (`mm/memcontrol.c`) — P6.4

Bounded TLA+ and CBMC verification of per-CPU `obj_stock` / `memcg_stock` batching and hierarchical charge conservation:
$$C_{\text{recorded}} = C_{\text{live}} + C_{\text{reserved}} + C_{\text{pending}}$$
benchmarked directly against upstream `slab/for-7.5/kmalloc_nolock` (`94fa741f681`) fixes for `memcg_alloc_abort_single()` and deferred `obj_cgroup_release()`.

## Assume–Guarantee Contract ($M_{\text{memcg}} \models A_{\text{memcg}} \Rightarrow G_{\text{memcg}}$)

- **Assumptions ($A_{\text{memcg}}$):**
  1. Per-CPU stock lock provides single-owner access to `obj_stock` on each CPU.
  2. Callers only abort or uncharge objects they previously charged.
  3. Deferred uncharge/release work executes in safe Task context (outside atomic/nolock).
- **Guarantees ($G_{\text{memcg}}$):**
  1. `ChargeConservation`: $C_{\text{recorded}} = C_{\text{live}} + C_{\text{reserved}} + C_{\text{pending}}$ across every charge, abort, uncharge, and drain step.
  2. `NoSyncObjcgReleaseInNolock`: No synchronous `obj_cgroup_release()` runs in atomic/nolock context.
  3. `objcg_refcount_alive`: Reference count never underflows.
- **Progress class:** *Try-and-return* on the per-CPU `obj_stock` fast path; *fairness-dependent* asynchronous uncharge/release drain.
- **Status note (`E2`):** Because `E2` is deferred based on `E1` + `P3.6`, this model serves as a standalone formal benchmark and historical bug corpus model (for `94fa741f681`), not as a pending upstream kernel patch.
