# Tools

TLC is not tracked here. Fetch `tla2tools.jar` (TLC 2.19, SHA-256 in
[`TOOLCHAIN.lock`](../TOOLCHAIN.lock)) from
https://github.com/tlaplus/tlaplus/releases and put it into this
directory, where every `tla/check.sh` looks for it, or point
`TLA2TOOLS` at it. `JAVA` names the Java binary if `java` on the `PATH`
is not one (on macOS `/usr/bin/java` is only a stub).

The rest of this directory is analysis code that spans models. Each
script checks itself and prints an `..._OK` line that
[`scripts/run_checks.py`](../scripts/run_checks.py) requires.

| Directory | What it does |
|---|---|
| [`lockclosure/`](lockclosure/) | builds the raw lock dependency graph of PREEMPT_RT with edges guarded by context predicates, and asks Z3 for a satisfiable cycle under each guard policy |
| [`policy-synthesis/`](policy-synthesis/) | searches with Z3 for the cheapest guard policy for kmalloc_nolock() that has no deadlock, never sleeps in atomic context, keeps arena->spinlock callers working and changes nothing on !PREEMPT_RT |
| [`trace-validator/`](trace-validator/) | replays JSON lock traces against the next-state relation of the rt-spin-trylock model, valid ones and ones that have to be rejected |
| [`rv-monitors/`](rv-monitors/) | four deterministic automata in the style of the kernel's rvgen monitors, checked against accepting and rejecting traces |

Versions used, also in [`TOOLCHAIN.lock`](../TOOLCHAIN.lock) and in
[`evidence/manifest.json`](../evidence/manifest.json) for the last run:

- Java 21 for TLC.
- CBMC 6.10.0 for the `cbmc/` harnesses.
- Z3 4.16.0 and its Python bindings for `lockclosure/` and
  `policy-synthesis/`.
- Lean 4.36.0 (`lake`) for [`proofs/lean/`](../proofs/lean/).
- clang with ASan and UBSan for the `differential/` and `kunit/` host
  tests.
- herd7 for the `litmus/` tests, not installed yet.
