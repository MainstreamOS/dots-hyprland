#!/usr/bin/env bash
# Test stand-in for scripts/update/auto-update-precheck.sh: prints what the test prepared
# (updates=, restart=, leftover=), after a pause when one is asked for, and always exits 0.
# It can also be told to hang.
ctl="${AU_CTL:?}"
echo "precheck" >> "$ctl/precheck.log"
# A check that never answers: nothing is left running once it is ended.
[[ -e "$ctl/precheck.hang" ]] && exec sleep 600
[[ -s "$ctl/precheck.sleep" ]] && sleep "$(cat "$ctl/precheck.sleep")"
if [[ -e "$ctl/precheck" ]]; then cat "$ctl/precheck"
else printf 'updates=3\nrestart=0\nleftover=none\n'
fi
exit 0
