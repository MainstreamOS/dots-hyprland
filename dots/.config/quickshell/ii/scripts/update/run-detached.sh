#!/usr/bin/env bash
# Starts the system update in a session of its own and records everything it
# says, so the Settings window is only ever a viewer of it.
#
#   run-detached.sh <state dir> <command...>
#
# The password for `sudo -S` is read from this script's stdin and handed on
# through a pipe; it never appears on a command line or in the environment.
#
# Why detached: the window that starts the update is a Quickshell instance,
# and Quickshell kills a child process when the object that owns it goes away.
# A reload of that window, or the user closing it, used to take the running
# update with it, part way through pacman. Here the window only launches, and
# the update carries on under its own session leader whatever the window does.
#
# What is left in the state dir, for the page to pick up at any point:
#   update.log   everything the helper printed, ending in the sentinel line
#                "@@MAINSTREAM-UPDATE-EXIT <code>" once it has finished
#   update.exit  the exit code, present only once the run is over, a run cut
#                short by a shutdown included
#   update.pid   the session leader and its start tick while it runs, for
#                the Stop button and the page's liveness check
#   update.success  when a run last ended well (0 or 100), in epoch seconds
#
# Exits 3, with the state dir left exactly as it was, when a run is already
# under way there.
#
# With MAINSTREAM_UPDATE_RESULT set to a path, auto-update-result.sh also
# writes what the run did there once it ends; an automatic update's launcher
# sets it, the Update page never does.
set -u

dir="$1"; shift
[[ $# -gt 0 ]] || { echo "run-detached: no command given" >&2; exit 2; }
here="$(dirname "$(readlink -f "$0")")"
sound="$here/finished-sound.sh"
mkdir -p "$dir" || exit 2
log="$dir/update.log"; exitf="$dir/update.exit"; pidf="$dir/update.pid"

# One run per state dir, or a second launch would wipe the live run's record and pid.
# The detached shell below keeps the lock; where it cannot be had, the pid file answers.
if { exec 9>>"$dir/update.launch.lock"; } 2>/dev/null; then
    flock -n 9
    [[ $? -eq 1 ]] && exit 3
fi
bash "$here/update-live.sh" "$pidf" >/dev/null 2>&1 && exit 3

rm -f "$exitf" "$pidf" "$dir/update.seen"
# A result nobody collected would be taken for this run's.
[[ -n "${MAINSTREAM_UPDATE_RESULT:-}" ]] && rm -f "$MAINSTREAM_UPDATE_RESULT"
: > "$log" || exit 2

# Waiting for the whole line is what keeps this from racing the page: the
# password is only forwarded once it has actually arrived.
IFS= read -r pw || { echo "run-detached: no password on stdin" >&2; exit 2; }

# The helper runs in the foreground of the new session, so its stdin is the
# pipe carrying the password and a TERM aimed at it is not deferred by a
# waiting shell. The Stop button signals the child of the recorded pid.
printf '%s\n' "$pw" | setsid -f bash -c '
    log="$1"; exitf="$2"; pidf="$3"; sound="$4"; shift 4
    dir="${log%/*}"
    # A shutdown or restart signals this shell along with the helper. Caught, it
    # waits for the helper to stop and still records how the run ended; ignored,
    # the helper would inherit the ignore and never hear the signal.
    interrupted=0
    trap "interrupted=1" INT TERM HUP
    printf -v started "%(%s)T" -1
    # The tick this session started at goes in beside the pid, so the page can
    # tell the run from whatever later inherits its number.
    echo "$$ $(sed "s/^[^)]*) //" /proc/$$/stat | awk "{print \$20}")" > "$pidf"
    if (( interrupted )); then
        rc=143
    else
        # Not given the launch lock, which something the update leaves running
        # would otherwise keep, shutting out every later run.
        "$@" >> "$log" 2>&1 9>&-
        rc=$?
    fi
    printf "\n@@MAINSTREAM-UPDATE-EXIT %s\n" "$rc" >> "$log"
    # Renamed into place, so a write cut short never leaves an empty exit code.
    echo "$rc" > "$exitf.tmp" && mv -f "$exitf.tmp" "$exitf"
    # 100 counts as a success here as it does to the page and the sound.
    if [[ "$rc" == 0 || "$rc" == 100 ]]; then
        printf "%(%s)T\n" -1 > "$dir/update.success.tmp" && mv -f "$dir/update.success.tmp" "$dir/update.success"
    fi
    if [[ -n "${MAINSTREAM_UPDATE_RESULT:-}" ]]; then
        bash "${sound%/*}/auto-update-result.sh" "$log" "$rc" "$started" </dev/null 9>&-
    fi
    rm -f "$pidf"
    # Once the result is on disk, so neither the page nor the next run waits
    # on the sound.
    exec 9>&-
    (( interrupted )) || { [[ -x "$sound" ]] && "$sound" "$rc"; }
' bash "$log" "$exitf" "$pidf" "$sound" "$@"
unset pw
exit 0
