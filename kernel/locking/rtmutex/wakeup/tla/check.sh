#!/bin/bash
# Run TLC on one configuration: ./check.sh <config-name> [workers]
# The module is the one .tla file in this directory.  The first line of the
# cfg says what to expect: "\* expected: pass" or
# "\* expected: violation <Invariant>".  A violation runs with one worker
# unless told otherwise, so that its counterexample is the same every time.
set -u
cd "$(dirname "$0")"
cfg=${1%.cfg}
jar=${TLA2TOOLS:-../../../../tools/tla2tools.jar}
mods=(*.tla)
if [ ${#mods[@]} -ne 1 ]; then echo "need exactly one .tla file here" >&2; exit 2; fi
module=${mods[0]%.tla}
meta=${TLC_METADIR:-${TMPDIR:-/tmp}/tlc-linux-locking-formal}/$cfg
mkdir -p "$meta/tmp" logs
read -r expect prop <<< "$(sed -n '1s/^\\\* expected: //p' "$cfg.cfg")"
[ "$expect" = pass ] && workers=${TLC_WORKERS:-2} || workers=1
start=$(date +%s)
"${JAVA:-java}" -XX:+UseParallelGC -Djava.io.tmpdir="$meta/tmp" -cp "$jar" tlc2.TLC \
     -workers "${2:-$workers}" -deadlock -cleanup \
     -metadir "$meta" -config "$cfg.cfg" "$module.tla" > "logs/$cfg.log" 2>&1
secs=$(( $(date +%s) - start ))
log=logs/$cfg.log
if grep -q 'TLC threw an unexpected exception\|Parsing or semantic analysis failed\|Error: Failed to open' "$log"; then
    result=ERROR
elif grep -q 'Invariant .* is violated' "$log"; then
    result=violation
    if [ -n "${prop:-}" ] && ! grep -q "Invariant $prop is violated" "$log"; then
        result="violation:$(sed -n 's/.*Invariant \(.*\) is violated.*/\1/p' "$log" | head -1)"
    fi
elif grep -q 'Temporal properties were violated' "$log"; then
    result=violation
elif grep -q 'Model checking completed. No error has been found' "$log"; then
    result=pass
else
    result=unknown
fi
states=$(sed -n 's/^\([0-9]*\) states generated, \([0-9]*\) distinct states found.*/\2/p' "$log" | tail -1)
printf '%-58s %-10s %-10s %-8s %-6s %s\n' "$cfg" "$expect" "$result" "$states" "${secs}s" \
    "$([ "$result" = "$expect" ] && echo ok || echo MISMATCH)"
