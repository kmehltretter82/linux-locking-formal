#!/usr/bin/env bash
set -uo pipefail
export KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=vm
R=$HOME/p3/results/p3.2.2
for v in lockdep prod; do
	echo "=== START v74rc5-$v $(date -u +%FT%TZ) ==="
	/usr/bin/time -v bash $HOME/p3/harness/vm_build.sh v74rc5 $v > $R/build-v74rc5-$v.log 2>&1
	echo "rc=$? v74rc5-$v $(date -u +%FT%TZ)"
	tail -3 $R/build-v74rc5-$v.log | grep BUILT
done
echo "=== BUILDS_DONE ==="
