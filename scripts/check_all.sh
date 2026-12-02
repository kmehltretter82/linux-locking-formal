#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ -n "${JAVA:-}" ]]; then
    JAVA_BIN="$JAVA"
elif command -v java >/dev/null 2>&1 && java -version >/dev/null 2>&1; then
    JAVA_BIN="$(command -v java)"
elif [[ -x /opt/homebrew/opt/openjdk@21/bin/java ]]; then
    JAVA_BIN=/opt/homebrew/opt/openjdk@21/bin/java
else
    echo "ERROR: No Java runtime found (set JAVA=...)" >&2
    exit 1
fi

TLA_JAR="${TLA2TOOLS:-$HOME/codex/tla/tools/tla2tools.jar}"
CBMC_BIN="${CBMC:-cbmc}"

if [[ ! -f "$TLA_JAR" ]]; then
    echo "ERROR: tla2tools.jar not found at $TLA_JAR (set TLA2TOOLS=...)" >&2
    exit 1
fi

run_tlc() {
    local cfg="$1"
    local expect="$2" # "pass" or "fail"
    local tmpdir
    tmpdir="$(mktemp -d)"
    trap 'rm -rf "$tmpdir"' RETURN

    set +e
    (cd "$ROOT/tla" && "$JAVA_BIN" -XX:+UseParallelGC -cp "$TLA_JAR" tlc2.TLC \
        -deadlock -workers 2 -metadir "$tmpdir" -config "$cfg" \
        RtSpinTrylockDeadlock.tla >"$tmpdir/out.log" 2>&1)
    local rc=$?
    set -e

    if [[ "$expect" == "pass" && $rc -eq 0 ]]; then
        echo "[OK]   TLC $cfg (passed as expected)"
    elif [[ "$expect" == "fail" && $rc -ne 0 ]]; then
        local errline
        errline="$(grep -m1 'Error:' "$tmpdir/out.log" || true)"
        echo "[OK]   TLC $cfg (counterexample found as expected: $errline)"
    else
        echo "[FAIL] TLC $cfg (expected $expect, got rc=$rc)" >&2
        tail -n 25 "$tmpdir/out.log" >&2
        exit 1
    fi
    rm -rf "$tmpdir"
    trap - RETURN
}

echo "=== 1. TLA+ / TLC checks (tla/RtSpinTrylockDeadlock.tla) ==="
run_tlc Cfg1_V74rc5_PiLock.cfg fail
run_tlc Cfg2_OptionC_HrtimerSelfDeadlock.cfg fail
run_tlc Cfg3_OptionC_SlowTrylock3CPU.cfg fail
run_tlc Cfg4_NoRtMutexUnderRaw.cfg pass
run_tlc Cfg5_OptionC_ArenaLockSafe.cfg pass

echo ""
echo "=== 2. CBMC checks (cbmc/range_tree_harness.c) ==="
if command -v "$CBMC_BIN" >/dev/null 2>&1; then
    "$CBMC_BIN" "$ROOT/cbmc/range_tree_harness.c" \
        --bounds-check --pointer-check --unwind 8 --unwinding-assertions >/dev/null
    echo "[OK]   CBMC range_tree_harness.c (upstream v7.4-rc5 invariants verified)"

    set +e
    "$CBMC_BIN" -DTEST_V3_PREALLOC_BUG "$ROOT/cbmc/range_tree_harness.c" \
        --unwind 8 --stop-on-fail >/dev/null 2>&1
    rc=$?
    set -e
    if [[ $rc -ne 0 ]]; then
        echo "[OK]   CBMC -DTEST_V3_PREALLOC_BUG (regression counterexample found as expected)"
    else
        echo "[FAIL] CBMC -DTEST_V3_PREALLOC_BUG unexpectedly passed" >&2
        exit 1
    fi
else
    echo "[SKIP] cbmc not found"
fi
