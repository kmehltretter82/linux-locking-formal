# Phase 3 GCP build evidence — 2026-12-03

## Scope and instance lifecycle

- Instance: `rt-v74rc5-p3-20261203`
- Zone: `us-central1-a`
- Machine: `n2-standard-16` Spot, nested virtualization enabled
- Created: `2026-12-02T23:23:36.550-08:00`
- Observed termination timestamp: `2026-12-03T11:23:38.528743Z`
- Automatic termination action: `DELETE`
- At `2026-12-03T18:38:46Z`, both an instance-list query and a disk-list
  query returned no resource with this name. No replacement instance was
  created.

The VM home and standard staging directories contained no previously prepared
Phase 3 scripts. The build-only helper in `runtime/phase3/` was therefore
written and reviewed locally, copied to the instance, and verified byte-for-byte
before use. Its SHA-256 was
`b33b81627e722fb26c20422959229ffc0f6984e9c8a798f7745ea9607373f2a0`.

## Exact source points

- `v7.4-rc5`: `fe6ff8d5d675c01793b9f051d16055dd4aa75244`
- slab comparison point:
  `94fa741f6811adb21ed611c31ba5d1fe24435eca`
  (`Merge branch 'slab/for-7.5/kmalloc_nolock' into slab/for-next`)

The latter full object ID was resolved through the official `mm/slab.git`
repository and fetched by full SHA.

## Configuration and build outcome

Both configurations contain built-in `PREEMPT_RT`, lockdep,
`PROVE_RAW_LOCK_NESTING`, `DEBUG_ATOMIC_SLEEP`, BPF tracing, memcg, BTF,
KUnit, page shuffling, and page reporting. The exact files and configuration
logs are retained beside this note.

The build helper completed `bzImage` and `vmlinux` for the first revision and
then proceeded to and completed the second revision; `set -e` would have stopped
before the second build on any first-build or checksum failure. The instance
was automatically deleted before the build logs and binaries were copied
locally, so the first build's binary hashes are not recoverable from the local
evidence set and must not be inferred.

The final output retained for the slab comparison build reported:

```text
config  893f87d6d81a1efd2de3cbf8320d17bb6c727df2381c0173bf77d043d7c7a001
bzImage 0b77c4e704dde1dc05093daad936ee383adc3a96f5256c95f072033a9c9d3b09
vmlinux 1b67ed0ed2aed49c80ac2de3bb75d296854068c93e6c6038fbeef0663ef62213
```

Its embedded version was
`7.4.0-rc3-p3-slab94fa-00224-g94fa741f6811`, `SMP PREEMPT_RT`, built at
`2026-12-03T08:15:38Z`.

## Runtime-result boundary

P3.1 and the VM portion of P3.3 were **not run** before automatic deletion.
Consequently this evidence contains no clean runtime result and makes no
“not observed under these conditions” claim. The pinned source already contains
`tools/testing/selftests/bpf/prog_tests/arena_memcg.c`, which matches P3.3's
sleepable `uaddr == NULL` / `memory.max` condition, but it was only inspected,
not executed in these builds.
