#!/usr/bin/env bash
# Test stand-in for scripts/update/auto-update-launch.sh <state dir> <tag> [helper flags...]:
# records the call and exits with the code the test prepared. On 0 a run is live from then
# on, unless the test says the launcher started nothing. It can also be told to hang or to
# be killed.
ctl="${AU_CTL:?}"
{ printf '%s\x1f' "$@"; echo; } >> "$ctl/launch.log"
[[ $# -ge 2 && -d "$1" ]] || { echo "auto-update-launch: bad arguments: $*" >> "$ctl/misuse.log"; exit 2; }
rc=0
[[ -s "$ctl/launch.rc" ]] && rc=$(cat "$ctl/launch.rc")
if [[ "$rc" == 0 && ! -e "$ctl/launch.dead" ]]; then
    : > "$ctl/live"
    echo "4242 1" > "$1/update.pid"
fi
# A launcher that hangs, before or after the update is under way, and one that is killed.
[[ -e "$ctl/launch.hang" ]] && exec sleep 600
[[ -e "$ctl/launch.crash" ]] && kill -KILL $$
exit "$rc"
