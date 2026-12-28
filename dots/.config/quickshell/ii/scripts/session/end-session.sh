#!/usr/bin/env bash
# Logs out, restarts, shuts down or switches to Gaming Mode the way a session
# manager does: the open windows are recorded for the next login, every app is
# asked to close so it can save its work or ask to, and the session only ends
# once they have gone. An app that stays open cancels the request, with a
# notification saying which, rather than the session ending under it or later,
# when it is closed.
#
#   end-session.sh logout|poweroff|reboot|firmware|gaming
#
# It runs apart from the shell, so a shell reload while apps are closing
# cannot drop the request.
set -uo pipefail

# Messages in the shell's language, and in English while its library isn't installed.
if [[ -r /usr/local/lib/mainstream-tr.sh ]]; then
    # shellcheck source=/dev/null
    source /usr/local/lib/mainstream-tr.sh
fi
if declare -F tr_init >/dev/null; then
    tr_init
else
    t()  { printf '%s' "$1"; }
    tf() { local fmt="$1"; shift; printf -- "$fmt" "$@"; }
fi

action="${1:-}"
case "$action" in
    logout)          summary_wait="$(t "Logging out")";   summary_cancel="$(t "Log out canceled")" ;;
    poweroff)        summary_wait="$(t "Shutting down")"; summary_cancel="$(t "Shut down canceled")" ;;
    reboot|firmware) summary_wait="$(t "Restarting")";    summary_cancel="$(t "Restart canceled")" ;;
    gaming)          summary_wait="$(t "Switching to Gaming Mode")"; summary_cancel="$(t "Gaming Mode canceled")" ;;
    *) echo "usage: end-session.sh logout|poweroff|reboot|firmware|gaming" >&2; exit 2 ;;
esac

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/sessions"
ENDING="$STATE_DIR/ending"
# Long enough to answer a "save changes?" question, short enough that a
# window that will never close does not leave the request hanging.
TIMEOUT=30

# A second click while the first is still closing apps asks for the same thing.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/mainstream-end-session.lock"
flock -n 9 || exit 0

# Whether something keeps this shut down or restart from going ahead, as an update does
# while it installs packages. Says what if so. Log out is never held.
held_off() {
    local holder reason
    [[ "$action" == @(poweroff|reboot|firmware) ]] || return 1
    holder="$(bash "$DIR/blocked-by.sh" shutdown "$@")" || return 1
    case "$holder" in
        "Mainstream OS") reason="$(t "Mainstream is installing updates, so your PC needs to stay on for now. Try again in a few minutes.")" ;;
        *) reason="$(tf "%s isn't done yet, so your PC needs to stay on for now. Try again in a few minutes." "$holder")" ;;
    esac
    notify-send -a "Mainstream" -- "$summary_cancel" "$reason" 2>/dev/null
    return 0
}

# Asked before any app is closed. What an app of this session holds ends with the app.
held_off others && exit 1

# The windows as they are now, for the next login. Taken before anything
# closes, and waited for, since the session ending would cut it short.
bash "$DIR/snapshot.sh"

# The session watcher saves the desktop whenever a window closes, and apps
# closing one by one would otherwise be saved as a shrinking desktop over the
# snapshot just taken. It skips its saves while this file is fresh, so every
# way this run stops short of ending the session takes it away again.
mkdir -p "$STATE_DIR" && : > "$ENDING"
trap 'rm -f "$ENDING"' EXIT
trap 'exit 1' HUP INT TERM

windows_json="$(hyprctl clients -j 2>/dev/null)" || windows_json="[]"
want="$(jq -c '[.[].address]' <<<"$windows_json" 2>/dev/null)" || want="[]"

# Whether a process is a browser or an Electron app, told by its helper processes.
is_browser() {
    local child args comm=""
    # A mail app on the same engine may hold a message that is still being written.
    read -r comm 2>/dev/null <"/proc/$1/comm" || true
    [[ "$comm" == @(thunderbird|betterbird)* ]] && return 1
    for child in $(pgrep -P "$1" 2>/dev/null); do
        args="$(tr '\0' ' ' 2>/dev/null <"/proc/$child/cmdline")" || continue
        [[ " $args" == *" --type="* || " $args" == *" -contentproc"* ]] && return 0
    done
    return 1
}

# Closed one window at a time, a browser remembers only the last, so one with several is asked to
# quit as a whole. Any other window is closed through Hyprland, so its app can ask about unsaved work.
quit_pids=()
rest_pids=()
declare -A quits=()
while IFS=$'\t' read -r target pid windows; do
    [[ "$target" =~ ^0x[0-9a-fA-F]+$ && "$pid" =~ ^-?[0-9]+$ ]] || continue
    if (( pid > 1 )) && [[ -z "${quits[$pid]:-}" ]]; then
        quits[$pid]=no
        if (( windows > 1 )) && is_browser "$pid" && kill -TERM "$pid" 2>/dev/null; then
            quits[$pid]=yes
            quit_pids+=("$pid")
        else
            rest_pids+=("$pid")
        fi
    fi
    [[ "${quits[$pid]:-no}" == yes ]] \
        || hyprctl dispatch "hl.dsp.window.close({ window = \"address:$target\" })" >/dev/null 2>&1
done < <(jq -r 'group_by(.pid)[] | length as $windows
    | .[] | "\(.address)\t\(.pid)\t\($windows)"' <<<"$windows_json" 2>/dev/null)

# Whether any window asked to close is still open.
any_open() {
    hyprctl clients -j 2>/dev/null \
        | jq -e --argjson want "$want" 'any(.[]; .address as $a | $want | index($a))' >/dev/null 2>&1
}

# An app's name as its launcher shows it, from the desktop entry named after
# its window class or claiming it, so the message reads "Text Editor" rather
# than org.gnome.TextEditor.
app_name() {
    local class="$1" d f name="" IFS=:
    for d in "${XDG_DATA_HOME:-$HOME/.local/share}" ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do
        f="$d/applications/$class.desktop"
        [[ -f "$f" ]] || f="$(grep -lsx "StartupWMClass=$class" "$d"/applications/*.desktop 2>/dev/null | head -n1)"
        [[ -n "$f" ]] && name="$(sed -n 's/^Name=//p' "$f" | head -n1)"
        [[ -n "$name" ]] && break
    done
    printf '%s' "${name:-${class##*.}}"
}

# The apps whose windows are still open, joined for a message.
open_names() {
    local class
    while IFS= read -r class; do
        app_name "$class"
        echo
    done < <(hyprctl clients -j 2>/dev/null | jq -r --argjson want "$want" '
        [.[] | select(.address as $a | $want | index($a))
             | (if (.class // "") != "" then .class else "app" end)]
        | unique | .[]' 2>/dev/null) | sort -u | paste -sd, | sed 's/,/, /g'
}

# Until none of the given processes is running, or the deadline (in SECONDS)
# comes first.
wait_gone() {
    local until="$1" pid
    shift
    for pid; do
        while kill -0 "$pid" 2>/dev/null; do
            (( SECONDS < until )) || return
            sleep 0.2
        done
    done
}

# The processes behind the tray's icons, one per line. Read through a call,
# since get-property ignores --timeout and waits 25 s on a stuck shell.
tray_pids() {
    local name
    busctl --user --auto-start=no --timeout=0.3 --json=short call org.kde.StatusNotifierWatcher \
        /StatusNotifierWatcher org.freedesktop.DBus.Properties Get ss \
        org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems 2>/dev/null \
        | jq -r '.data[0].data[] | sub("/.*"; "")' 2>/dev/null \
        | while IFS= read -r name; do
            busctl --user --auto-start=no --timeout=0.3 --json=short call org.freedesktop.DBus /org/freedesktop/DBus \
                org.freedesktop.DBus GetConnectionUnixProcessID s "$name" 2>/dev/null | jq -r '.data[0]' 2>/dev/null
        done
}

# The CPU time a process has used, in hundredths of a second, set in REPLY so
# the poll forks nothing. Fails while any of its threads is waiting on the disk.
cpu_used() {
    local stat line t
    local -a f
    { read -r stat <"/proc/$1/stat"; } 2>/dev/null || return 1
    for t in /proc/"$1"/task/*/stat; do
        { read -r line <"$t"; } 2>/dev/null && [[ "${line##*) }" == D* ]] && return 1
    done
    read -r -a f <<<"${stat##*) }"
    REPLY=$(( f[11] + f[12] ))
}

# Like wait_gone, but an app in the tray is also let go after about half a
# second at no more than a tenth of a CPU, since one still quitting is busy.
wait_settled() {
    local until="$1" tray="" pid now pass=0
    shift
    local -A base=() polls=()
    local left=("$@") next
    while (( ${#left[@]} && SECONDS < until )); do
        next=()
        for pid in "${left[@]}"; do
            kill -0 "$pid" 2>/dev/null || continue
            # The tray is asked only about an app still running after the
            # first look, which just notes each app's CPU time.
            (( pass )) && [[ -z "$tray" ]] && tray=" $(tray_pids | tr '\n' ' ') "
            if [[ -z "$tray" || "$tray" == *" $pid "* ]] && cpu_used "$pid"; then
                now=$REPLY
                if [[ -z "${base[$pid]:-}" ]]; then
                    base[$pid]=$now polls[$pid]=0
                elif (( ++polls[$pid] >= 3 )); then
                    (( now - base[$pid] <= 6 )) && continue
                    base[$pid]=$now polls[$pid]=0
                fi
            else
                unset "base[$pid]"
            fi
            next+=("$pid")
        done
        left=("${next[@]}")
        (( ${#left[@]} )) && sleep 0.2 && pass=1
    done
}

deadline=$((SECONDS + TIMEOUT))
notice_at=$((SECONDS + 3))
notice=""
while any_open; do
    if (( SECONDS >= deadline )); then
        replace=()
        [[ "$notice" =~ ^[0-9]+$ ]] && replace=(-r "$notice")
        notify-send "${replace[@]}" -a "Mainstream" "$summary_cancel" \
            "$(tf "%s didn't close. Save your work there, then try again." "$(open_names)")" 2>/dev/null
        exit 1
    fi
    # Said only once closing takes long enough to notice, which is when an
    # app is most likely asking something.
    if [[ -z "$notice" ]] && (( SECONDS >= notice_at )); then
        notice="$(notify-send -p -a "Mainstream" "$summary_wait" \
            "$(tf "Waiting for %s to close. If it's asking to save your work, answer it there." "$(open_names)")" 2>/dev/null)" || notice="-"
    fi
    sleep 0.25
done

# A window going away is not the app being done: a browser is still writing
# down its tabs after its windows close, and the session ending under it
# makes it offer to recover them next time, the very thing closing apps
# first is for. The apps asked to quit get until the deadline. The rest get a
# moment, since an app that keeps running after its window closes would
# otherwise hold everything up, and one resting in the tray is let go sooner.
wait_gone "$deadline" "${quit_pids[@]}"
wait_settled $((SECONDS + 3)) "${rest_pids[@]}"

# From here the session ends, and the watcher has to stay quiet while it does,
# so the file outlasts this run unless ending the session fails.
trap - EXIT
case "$action" in
    # Hyprland's own exit, rather than killing it, runs the shutdown hook that
    # stops the session's systemd target. Left running across a log out, the
    # next login finds it already up and starts none of the apps set to open
    # at login, such as a VPN whose kill switch then holds the network closed.
    logout)   hyprctl dispatch 'hl.dsp.exit()' >/dev/null 2>&1 || pkill -i Hyprland ;;
    poweroff) systemctl poweroff || loginctl poweroff ;;
    reboot)   systemctl reboot || loginctl reboot ;;
    firmware) systemctl reboot --firmware-setup || loginctl reboot --firmware-setup ;;
    # The gamescope session reuses this user manager, so the desktop's
    # displays leave it only now that the switch is going ahead, and come
    # back if the switch is refused.
    gaming)   systemctl --user unset-environment WAYLAND_DISPLAY DISPLAY 2>/dev/null
              if sudo -n /usr/bin/gaming-mode-switch gaming; then
                  # The switch ends Hyprland without its shutdown hook, so the
                  # session target is stopped here, as for a log out.
                  systemctl --user stop --no-block hyprland-session.target 2>/dev/null || true
              else
                  systemctl --user import-environment WAYLAND_DISPLAY DISPLAY 2>/dev/null
                  notify-send -a "Mainstream" "$summary_cancel" "$(t "Couldn't switch sessions. A system update may be needed.")" 2>/dev/null
                  false
              fi ;;
esac || {
    rm -f "$ENDING"
    # Packages can start installing while the apps are closing.
    held_off
}
