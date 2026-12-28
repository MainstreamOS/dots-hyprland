#!/usr/bin/env bash
# Starts an automatic update: the run the Update page starts, through the
# entry that asks for no password once automatic updates are turned on.
#
#   auto-update-launch.sh <state dir> <tag> [helper flags...]
#
# The tag comes back in the run's result (auto-update-result.sh), so the
# scheduler can tell which of its launches a result belongs to.
#
# MAINSTREAM_SUSPEND_LEVEL is the charge at which the shell suspends on battery, in
# percent. At that level the update stops holding sleep off; 0 or unset, never.
#
# Exit codes:
#   0    started
#   2    could not be launched
#   3    an update is already running, or something else is installing
#   70   automatic updates are not set up for this account
#   74   no update is due on the account's schedule, or one already started for this slot
#   75   one was started too recently
#   76   the account has no active local session
#   77   the account may no longer do this
#   78   the update helper is missing
# Any other code is the entry's own, passed on as it came.
set -u

[[ $# -ge 2 ]] || { echo "usage: auto-update-launch.sh <state dir> <tag> [helper flags...]" >&2; exit 2; }
dir="$1"; tag="$2"; shift 2
here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
# Tests keep the system's files under a folder of their own.
root=""; (( EUID )) && root="${MAINSTREAM_AUTO_UPDATE_TEST_ROOT:-}"
entry="$root/usr/lib/mainstream/auto-update"
level="${MAINSTREAM_SUSPEND_LEVEL:-0}"
[[ "$level" =~ ^[0-9]+$ ]] || level=0

# Asked first, and the answer is final: the launch below begins by wiping the
# last run's record, which a start that is then refused must leave to be read.
[[ -x "$entry" ]] || exit 70
sudo -n "$entry" --check </dev/null >/dev/null 2>&1
rc=$?
case "$rc" in
    0) ;;
    # sudo itself: it wants a password because the rule that let this through
    # is gone, or it could not be run at all. The entry never exits with these.
    1|126|127) exit 70 ;;
    *) exit "$rc" ;;
esac

# sudo -n reads no password, so the launcher's line is empty. Output goes nowhere:
# the run would hold it open, and the caller would wait for that.
MAINSTREAM_UPDATE_RESULT="$dir/auto-update.result" MAINSTREAM_UPDATE_RESULT_TAG="$tag" \
    bash "$here/run-detached.sh" "$dir" sudo -n "$entry" "$@" <<<"" >/dev/null 2>&1
rc=$?
(( rc == 0 )) || exit "$rc"

# The helper holds sleep off only around pacman. In a session of its own, so the shell
# going away does not end it; refused, the run goes on without it.
setsid -f systemd-inhibit --no-ask-password --what=sleep --mode=block --who="Mainstream OS" --why="Installing updates" \
    bash -c '
        live="$1"; pidf="$2"; exitf="$3"; level="$4"
        # Discharging, and down to the level the shell suspends at.
        battery_out() {
            local kind charge state
            { read -r kind charge && read -r kind state; } < <(busctl --system --timeout=3 get-property \
                org.freedesktop.UPower /org/freedesktop/UPower/devices/DisplayDevice \
                org.freedesktop.UPower.Device Percentage State 2>/dev/null) || return 1
            charge="${charge%.*}"
            [[ "$state" == 2 && "$charge" =~ ^[0-9]+$ ]] && (( charge <= level ))
        }
        # The pid file is written a moment after the launcher returns. A run
        # that is already over has left its exit code instead.
        for ((i = 0; i < 30; i++)); do
            [[ -e "$pidf" || -e "$exitf" ]] && break
            sleep 0.5
        done
        # Two misses in a row end it: the update replaces these scripts as it
        # goes, and one asked mid-copy can fail on a run that is still live.
        misses=0 low=0
        while (( misses < 2 )); do
            if bash "$live" "$pidf" >/dev/null 2>&1; then
                misses=0
                # Kept awake, the PC would lose power mid-update. Not while pacman installs, nor on
                # one failed reading, which UPower gives as 0% until it reads again within 30 seconds.
                if (( level > 0 )) && battery_out; then low=$((low + 1)); else low=0; fi
                (( low > 7 )) && ! pidof pacman >/dev/null && exit 0
                sleep 5
            else
                misses=$((misses + 1))
                sleep 2
            fi
        done
    ' bash "$here/update-live.sh" "$dir/update.pid" "$dir/update.exit" "$level" </dev/null >/dev/null 2>&1
exit 0
