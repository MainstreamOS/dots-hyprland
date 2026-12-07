#!/usr/bin/env bash
# Shows one of the automatic update's notices and carries its buttons back to
# the shell.
#
#   auto-update-notify.sh <notice file or -> <slot> <urgency normal|critical>
#                         <expire default|0> <title> <body> [key=Label ...]
#   auto-update-notify.sh --close <notice file>
#
# A button's answer goes to whoever sent the notice, so the sender has to
# outlive the notice: it waits in a session of its own, where the shell
# reloading or restarting does not reach it, and passes a pressed button on as
#   qs -c ii ipc call autoUpdate act <key> <slot>
#
# A notice file names the notice while it is open, as "<pid of notify-send>
# <its start tick> <slot>", and is gone once the notice is. --close takes the
# notice down through that notify-send, which closes what it sent. Sending to
# a file that still names an open notice closes that one first, so a file
# never stands for more than one. With a file the notice is waited on even
# without buttons, so that it can be closed.
#
# --close exits 0 when it closed a notice and 1 when the file named none.
set -u

usage() {
    echo "usage: auto-update-notify.sh <notice file or -> <slot> <normal|critical> <default|0> <title> <body> [key=Label ...]" >&2
    echo "       auto-update-notify.sh --close <notice file>" >&2
    exit 2
}

# Field 22 of /proc/<pid>/stat, after cutting the command name, which may hold
# spaces and brackets.
start_tick() {
    local stat fields
    stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    IFS=' ' read -ra fields <<<"${stat##*) }"
    [[ -n "${fields[19]:-}" ]] && echo "${fields[19]}"
}

# Whether "<pid> <tick>" still names the recorded notify-send; the kernel hands a
# number on once its process is gone.
is_ours() {
    [[ "$1" =~ ^[0-9]+$ && "$2" =~ ^[0-9]+$ ]] || return 1
    kill -0 "$1" 2>/dev/null || return 1
    [[ "$(start_tick "$1")" == "$2" ]] || return 1
    [[ "$(cat "/proc/$1/comm" 2>/dev/null)" == notify-send ]]
}

# Whether the server that took the notice sent at tick $1 is gone. A newer one numbers
# from 1 again, so closing by number would close someone else's notice.
notice_is_gone() {
    local bus=(busctl --user --timeout=3 call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus) answer tick
    answer=$("${bus[@]}" NameHasOwner s org.freedesktop.Notifications 2>/dev/null) || return 1
    [[ "$answer" == "b false" ]] && return 0
    answer=$("${bus[@]}" GetConnectionUnixProcessID s org.freedesktop.Notifications 2>/dev/null) || return 1
    [[ "${answer#u }" =~ ^[0-9]+$ ]] || return 1
    tick=$(start_tick "${answer#u }") || return 1
    [[ "$tick" =~ ^[0-9]+$ ]] && (( tick > $1 ))
}

# Takes down the notice the file names, if it still names one, and removes
# the file. Call with the folder locked.
close_recorded() {
    local pid tick rest closed=1
    if IFS=' ' read -r pid tick rest 2>/dev/null <"$1" && is_ours "$pid" "$tick"; then
        # On INT notify-send closes its notice and leaves. Where that notice
        # no longer exists it is only stopped.
        if notice_is_gone "$tick"; then
            kill -TERM "$pid" 2>/dev/null && closed=0
        else
            kill -INT "$pid" 2>/dev/null && closed=0
        fi
    fi
    rm -f "$1"
    return "$closed"
}

# One writer at a time per folder. The folder itself is locked, so no lock
# file is left beside the notices.
lock_folder() {
    { exec 8<"$(dirname "$1")"; } 2>/dev/null && flock -w 5 8
}

if [[ "${1:-}" == --close ]]; then
    [[ $# -eq 2 && -n "$2" && "$2" != - ]] || usage
    [[ -e "$2" ]] || exit 1
    lock_folder "$2" || exit 1
    close_recorded "$2"
    exit $?
fi

if [[ "${1:-}" != --wait ]]; then
    [[ $# -ge 6 && -n "$1" ]] || usage
    case "$3" in normal|critical) ;; *) usage ;; esac
    case "$4" in default|0) ;; *) usage ;; esac
    for action in "${@:7}"; do
        [[ "$action" == ?*=?* ]] || usage
    done
    # Its own session: the shell stops its child processes when it reloads.
    setsid -f "${BASH:-bash}" "$0" --wait "$@" </dev/null >/dev/null 2>&1
    exit 0
fi
shift

file="$1"; slot="$2"; urgency="$3"; expire="$4"; title="$5"; body="$6"
shift 6
[[ "$file" == - ]] && file=""

args=(-a "Mainstream updates" -i mainstream-update -u "$urgency")
# No -t unless asked for: with buttons notify-send waits for an answer, and an
# expire time is also the longest it waits, after which the buttons are dead.
[[ "$expire" == 0 ]] && args+=(-t 0)
keys=()
for action in "$@"; do
    args+=(-A "$action")
    keys+=("${action%%=*}")
done
[[ -n "$file" && ${#keys[@]} -eq 0 ]] && args+=(-w)
args+=(-- "$title")
[[ -n "$body" ]] && args+=("$body")

ns=""; tick=""
forget() {
    [[ -n "$file" && -n "$ns" ]] || return 0
    lock_folder "$file" || return 0
    local pid started rest
    # Only this notice's own record: a later notice may have taken the file.
    if IFS=' ' read -r pid started rest 2>/dev/null <"$file" && [[ "$pid" == "$ns" && "$started" == "$tick" ]]; then
        rm -f "$file"
    fi
    exec 8<&-
}
# Stopped from outside, at logout for one: notify-send would be left answering
# to nobody, so it goes too. The read below leaves IFS empty for this to find.
stop() {
    IFS=$' \t\n'
    [[ -n "$ns" ]] && kill -TERM "$ns" 2>/dev/null
    forget
    exit 0
}
trap stop INT TERM HUP

if [[ -n "$file" ]]; then
    mkdir -p "$(dirname "$file")" && lock_folder "$file" || file=""
fi
[[ -n "$file" ]] && close_recorded "$file"
# INT closes the notice; a background start may have ignored it, so env restores it.
exec 3< <(exec env --default-signal=INT notify-send "${args[@]}" 2>/dev/null 8<&-)
ns=$!
if [[ -n "$file" ]]; then
    # Recorded once it runs under its own name, which --close checks.
    for ((i = 0; i < 100; i++)); do
        [[ "$(cat "/proc/$ns/comm" 2>/dev/null)" == notify-send ]] && break
        kill -0 "$ns" 2>/dev/null || break
        sleep 0.02
    done
    tick=$(start_tick "$ns") || tick=""
    if [[ -n "$tick" ]]; then
        printf '%s %s %s\n' "$ns" "$tick" "$slot" > "$file.tmp.$$" && mv -f "$file.tmp.$$" "$file"
    fi
    exec 8<&-
fi

# Until a button is pressed, or the notice is dismissed or closed.
chosen=""
IFS= read -r chosen <&3
exec 3<&-
wait "$ns" 2>/dev/null
forget
ns=""

for key in "${keys[@]}"; do
    [[ "$key" == "$chosen" ]] || continue
    # A call made while the shell reloads finds nobody to take it.
    for ((try = 0; try < 10; try++)); do
        timeout 10 qs -c ii ipc call autoUpdate act "$chosen" "$slot" >/dev/null 2>&1 && break
        sleep 1
    done
    break
done
exit 0
