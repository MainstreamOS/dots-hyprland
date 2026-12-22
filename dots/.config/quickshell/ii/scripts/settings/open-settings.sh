#!/usr/bin/env bash
# Opens Settings at a page (by file) and section; a window already open takes them.
#   open-settings.sh [Page.qml [section]]
set -uo pipefail

page="${1:-}"
section="${2:-}"
settings="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/settings.qml"

# One request at a time, so two made at once cannot both start a window.
exec 9>>"${XDG_RUNTIME_DIR:-/tmp}/mainstream-settings-open.lock"
flock -w 45 9

qs_runtime="${XDG_RUNTIME_DIR:-/run/user/$UID}/quickshell"

# Fast path: skip the cold-start `qs ipc` invocation when no live instance of
# this settings.qml is registered under Quickshell's runtime directory.
# Quickshell indexes instances under by-path/<md5(path)>/<id> and
# by-pid/<pid> -> by-id/<id> (leaving stale links behind after exit). If the
# expected layout is absent or any live pid points to an id for this path,
# fall back cleanly to `qs ipc`.
has_live_instance() {
    [[ -d "$qs_runtime/by-path" && -d "$qs_runtime/by-pid" ]] || return 0
    command -v md5sum >/dev/null 2>&1 || return 0
    local real_settings p hash path_dir link pid_link pid target id
    local -A ids=()
    local -a paths=("$settings")
    real_settings="$(realpath "$settings" 2>/dev/null || printf '%s' "$settings")"
    [[ "$real_settings" != "$settings" ]] && paths+=("$real_settings")
    for p in "${paths[@]}"; do
        hash=$(printf '%s' "$p" | md5sum)
        hash=${hash%% *}
        path_dir="$qs_runtime/by-path/$hash"
        [[ -d "$path_dir" ]] || continue
        for link in "$path_dir"/*; do
            [[ -e "$link" || -L "$link" ]] && ids["${link##*/}"]=1
        done
    done
    (( ${#ids[@]} > 0 )) || return 1
    for pid_link in "$qs_runtime/by-pid"/*; do
        [[ -L "$pid_link" ]] || continue
        pid="${pid_link##*/}"
        [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || continue
        target=$(readlink "$pid_link" 2>/dev/null) || return 0
        id="${target##*/}"
        [[ -n "${ids[$id]:-}" ]] && return 0
    done
    return 1
}

# Asks again while a window restarts or loads; --newest reaches the one that stays.
# Longer than a restart's own 15 s wait, so a failed one is answered by the old window.
if has_live_instance; then
    deadline=$((SECONDS + 25))
    while ((SECONDS < deadline)); do
        answer=$(timeout 10 qs ipc --newest -p "$settings" call settings openPage "$page" "$section" 2>&1) || break
        grep -qx ok <<<"$answer" && exit 0
        # A Settings window from before openPage existed.
        grep -q "Function not found" <<<"$answer" && break
        sleep 0.2
    done
fi

env ${page:+"QS_SETTINGS_PAGE=$page"} ${section:+"QS_SETTINGS_SECTION=$section"} qs -p "$settings" 9>&- &
# The lock is kept until the new window can be asked, so the next request goes to it.
# Its lock file, written once IPC listens, is checked first: each qs list starts a quickshell.
lock_file="${XDG_RUNTIME_DIR:-/run/user/$UID}/quickshell/by-pid/$!/instance.lock"
for _ in $(seq 100); do
    [[ -s "$lock_file" ]] && qs list -j -p "$settings" 2>/dev/null | grep -qE "\"pid\": $!(,|$)" && break
    kill -0 $! 2>/dev/null || break
    sleep 0.05
done
