#!/usr/bin/env bash
# Whether anything is installing right now, so that an update must not start
# and the computer must not restart.
#
#   update-blocked.sh <update.pid> <dotfiles .update-lock>
#
# Exits 0 while something is, and names it on stdout:
#   update   this account's update run, or a dotfiles update
#   pacman   a package manager at work
#   helper   the update helper, whoever started it: another account, a terminal
# Exits 1 when nothing is; any other code means the check itself failed.
set -u

[[ $# -ge 2 ]] || { echo "usage: update-blocked.sh <update.pid> <dotfiles .update-lock>" >&2; exit 2; }
# Tests keep the system's files under a folder of their own.
root=""; (( EUID )) && root="${MAINSTREAM_AUTO_UPDATE_TEST_ROOT:-}"

if bash "$(dirname "${BASH_SOURCE[0]}")/update-busy.sh" "$1" "$2"; then
    echo update
    exit 0
fi

# The lock file alone may be left from a crash.
if [[ -e "$root/var/lib/pacman/db.lck" ]] && pidof pacman >/dev/null; then
    echo pacman
    exit 0
fi

# Root owns the helper's lock, so it is opened to read and asked for a shared lock:
# only the helper's exclusive hold answers, not another check at the same moment.
lock="$root/run/lock/mainstream-update.lock"
if [[ -e "$lock" ]] && { exec 8<"$lock"; } 2>/dev/null; then
    if ! flock -s -n 8; then
        echo helper
        exit 0
    fi
    exec 8<&-
fi
exit 1
