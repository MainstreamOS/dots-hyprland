#!/usr/bin/env bash
# ydotool-repair.test.sh: an update turns ydotool back on once where a ./setup install had lost it,
# and never against a choice made later.
# Run: bash sdata/tests/ydotool-repair.test.sh   (exit 0 = all green)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0 FAIL=0
chk() {
    if [[ "$2" == "$3" ]]; then PASS=$((PASS + 1)); echo "  PASS  $1"
    else FAIL=$((FAIL + 1)); echo "  FAIL  $1"; printf '        got:  %q\n        want: %q\n' "$2" "$3"; fi
}
mkdir -p "$WORK/bin"
# Keeps the state in a file, and records every change asked of it.
cat > "$WORK/bin/systemctl" <<'S'
#!/usr/bin/env bash
[[ "$*" == *ydotool* ]] || exit 1
[[ -s "$HOME/state" ]] || { echo "Failed to connect to user scope bus" >&2; exit 1; }
case "$2" in
    is-enabled) cat "$HOME/state"; [[ "$(< "$HOME/state")" == enabled* ]] ;;
    enable) [[ ! -e "$HOME/refuse" ]] || exit 1; echo enabled > "$HOME/state"; echo enable >> "$HOME/asked" ;;
    start) echo start >> "$HOME/asked"; [[ ! -e "$HOME/no-start" ]] ;;
esac
S
chmod +x "$WORK/bin/systemctl"

fresh() {  # $1 = ydotool's state, empty when the session can't be reached; $2 = iso for no ./setup marks
    rm -rf "$WORK/home"; mkdir -p "$WORK/home/.config/illogical-impulse"
    printf '%s' "$1" > "$WORK/home/state"
    [[ "${2:-}" == iso ]] || touch "$WORK/home/.config/illogical-impulse/installed_true"
}
update() {
    rm -f "$WORK/home/asked"
    env -i PATH="$WORK/bin:/usr/bin" HOME="$WORK/home" REPO_ROOT="$ROOT" DRY_RUN="${DRY:-false}" \
        bash -euo pipefail -c 'source "$REPO_ROOT/sdata/lib/migrations.sh"' >"$WORK/log" 2>&1 || echo "failed: $?"
    [[ ! -e "$WORK/home/asked" ]] || tr '\n' ' ' < "$WORK/home/asked"
}
said() { grep -c ydotool "$WORK/log"; }

fresh disabled
chk "a PC that lost it gets it back, running right away" "$(update)" "enable start "
chk "and the update says so" "$(said)" "1"
echo disabled > "$WORK/home/state"
chk "turned off after that, it stays off" "$(update)" ""
fresh enabled; update >/dev/null; echo disabled > "$WORK/home/state"
chk "so does one that was never lost" "$(update)" ""
fresh disabled iso
chk "an ISO install that has it off chose that" "$(update)" ""
fresh masked
chk "a masked service is left alone" "$(update)" ""
fresh ""
chk "nothing is asked when the session can't be reached" "$(update)" ""
echo disabled > "$WORK/home/state"
chk "and the next update tries again" "$(update)" "enable start "
fresh not-found; update >/dev/null; echo disabled > "$WORK/home/state"
chk "a PC that gets ydotool later isn't skipped" "$(update)" "enable start "
fresh disabled; touch "$WORK/home/refuse"
chk "a failure doesn't stop the update" "$(update)" ""
rm "$WORK/home/refuse"
chk "and is tried again" "$(update)" "enable start "
fresh disabled; touch "$WORK/home/no-start"
chk "one that can't start yet is still turned on" "$(update)$(< "$WORK/home/state")" "enable start enabled"
fresh disabled
chk "a dry run changes nothing" "$(DRY=true update)" ""
chk "and doesn't count as the one time" "$(update)" "enable start "

echo; printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
