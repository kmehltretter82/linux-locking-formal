#!/bin/bash
# Run every configuration (or the ones named on the command line) one after
# the other; the summary also goes to logs/summary.txt.  ./check-all.sh [cfg...]
cd "$(dirname "$0")"
mkdir -p logs
[ $# -eq 0 ] && set -- $(ls *.cfg | sed 's/\.cfg$//' | sort -V)
{ printf '%-58s %-10s %-10s %-8s %-6s %s\n' config expected result states time check
  for cfg in "$@"; do ./check.sh "$cfg"; done; } | tee logs/summary.txt
