#!/usr/bin/env bash
# hypridle-carry.test.sh: an update that replaces hypridle.conf keeps the idle times set in
# Settings and the waits written for NVIDIA. Works on copies only, and no hypridle is started.
# Run: bash sdata/tests/hypridle-carry.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NEW="$ROOT/dots/.config/hypr/hypridle.conf"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export TMPDIR="$WORK"
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }
eval "$(awk '/^hypridle_with_own_times\(\) \{/,/^}/' "$ROOT/sdata/lib/functions.sh")"
eval "$(awk '/^hypridle_fix_nvidia\(\) \{/,/^}/' "$ROOT/sdata/lib/gpu-config.sh")"
times() { XDG_CONFIG_HOME="$1" python3 "$ROOT/dots/.config/quickshell/ii/scripts/hyprland/idle_timeout.py" get | sort | tr '\n' ' '; }

# The home copy as an older release left it: another lock command, no wait for updates.
mkdir -p "$WORK/home/.config/hypr" "$WORK/new/hypr"
OLD="$WORK/home/.config/hypr/hypridle.conf"
sed -e 's/^\$lock_cmd = .*/$lock_cmd = older/' -e '/condition_/d' "$NEW" > "$OLD"

merged=$(hypridle_with_own_times "$NEW" "$OLD"); chk "stock times" "$? $merged" "1 "

sed -i -e 's/timeout = 300 /timeout = 120 /' -e 's/timeout = 900 /timeout = 599940 /' "$OLD"
merged=$(hypridle_with_own_times "$NEW" "$OLD"); chk "own times" "$?" 0
cp "$merged" "$WORK/new/hypr/hypridle.conf"
chk "times read back" "$(times "$WORK/new")" "blank 600 lock 120 suspend off "
chk "only the times differ" "$(diff "$NEW" "$merged" | grep -c '^[<>]')" 4
chk "mode" "$(stat -c %a "$merged")" "$(stat -c %a "$NEW")"

GPU_SUDO="" hypridle_fix_nvidia "$WORK/home"
merged=$(hypridle_with_own_times "$NEW" "$OLD"); chk "NVIDIA" "$?" 0
cp "$merged" "$WORK/new/hypr/hypridle.conf"
chk "NVIDIA times" "$(times "$WORK/new")" "blank 600 lock 120 suspend off "
chk "NVIDIA waits" "$(grep -oE '(after_sleep_cmd|on-resume) = sleep [0-9]+ && hyprctl' "$merged" | tr '\n' ';')" \
    "after_sleep_cmd = sleep 2 && hyprctl;on-resume = sleep 1 && hyprctl;"
chk "the release's lines stay" "$(grep -cE '^\$lock_cmd = .*qs -c|condition_cmd|condition_retry' "$merged")" 3
chk "the waits are what gpu-config.sh writes" "$(mkdir -p "$WORK/n/.config/hypr"; cp "$NEW" "$WORK/n/.config/hypr/"; GPU_SUDO="" hypridle_fix_nvidia "$WORK/n"
    grep -h sleep "$WORK/n/.config/hypr/hypridle.conf" | cksum)" "$(grep -h sleep "$merged" | cksum)"

# A home copy that is empty or cut short must not keep the release's lock from going in.
: > "$OLD"
merged=$(hypridle_with_own_times "$NEW" "$OLD"); chk "an empty file" "$? $merged" "1 "
sed '$d' "$NEW" > "$OLD"; tail -1 "$NEW" | grep -q '^}' || echo "  the last line is no brace"
merged=$(hypridle_with_own_times "$NEW" "$OLD"); chk "no closing brace" "$? $merged" "1 "
sed -i 's/timeout = 300 /timeout = 120 /' "$OLD"
merged=$(hypridle_with_own_times "$NEW" "$OLD"); chk "no closing brace, own times" "$? $(diff "$NEW" "$merged" | grep -c '^[<>]')" "0 2"

echo "hypridle-carry: $CASES cases, $FAILS failed"
[[ $FAILS -eq 0 ]]
