#!/usr/bin/env bash
# VM side: install new npcr files from ~ and rebuild base then fix.
cd ~/w
[ -f ~/npcr.c ] && mv -f ~/npcr.c npcr/
[ -f ~/init ] && mv -f ~/init npcr/
[ -f ~/apply_hooks.py ] && mv -f ~/apply_hooks.py npcr/
setsid nohup bash -c "bash npcr/build.sh base > build-base.log 2>&1; bash npcr/build.sh fix fix > build-fix.log 2>&1" < /dev/null > /dev/null 2>&1 &
echo rebuild started
