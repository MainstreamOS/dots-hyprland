#!/usr/bin/env bash
# What the shell's automatic updates service needs to know before it decides
# anything, read in one go so no two answers come from different moments.
#
#   auto-update-facts.sh <state dir> <dotfiles .update-lock> <entry script>
#                        <marker dir> <applied tag file> <boot id file> <blocked: 0|1>
#
# Prints key=value lines and changes nothing:
#   live=0|1       an update is running (update-live.sh on update.pid)
#   step=<title>   the last step banner in update.log, while one is running
#   blocked=0|1    something would stop a start now (update-blocked.sh); only when asked
#   success=<s>    update.success, the epoch second the last good update ended
#   logbroken=0|1  the last update's record says the boot menu would not start it
#   reboot=0|1     update.reboot exists and is newer than this boot
#   relogin=0|1    relogin-needed exists
#   boot=<id>      this boot's id
#   tag=<version>  the release the dotfiles are on
#   uid= admin=    the account, and whether it is an administrator (in wheel)
#   available=0|1  the entry script is installed
#   marker=0|1     the system's marker holds this account's login name
#   markerAt=<s>   when that marker was written
#   schedule.frequency= schedule.day= schedule.time=
#                  the schedule the system starts updates on, with the marker
#   schedules=0|1  the installed auto-update-setup keeps a schedule of its own
#   result.<key>=  each line of auto-update.result, when one is waiting
#   done=1         last, so a cut-off answer is never acted on; left out when the
#                  account could not be named, which would read as switched off
set -u

dir="${1:?state dir}"; lock="${2:?dotfiles lock}"; entry="${3:?entry script}"
markers="${4:?marker dir}"; tagfile="${5:?applied tag file}"; bootfile="${6:?boot id file}"
ask_blocked="${7:-0}"
here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

live=0
bash "$here/update-live.sh" "$dir/update.pid" >/dev/null 2>&1 && live=1
echo "live=$live"

# A banner is a title between two rules. Only the end of the log is read: the
# banner of the step under way is almost always there, and the log can be large.
if (( live )); then
    step=$(tail -c 131072 "$dir/update.log" 2>/dev/null | awk '
        /^═══/ { if (seen == 2) last = title; seen = 1; next }
        seen == 1 { title = $0; seen = 2; next }
        { seen = 0 }
        END { sub(/^[ \t]+/, "", last); sub(/[ \t]+$/, "", last); print last }')
    echo "step=$step"
fi

if [[ "$ask_blocked" == 1 ]]; then
    blocked=0
    bash "$here/update-blocked.sh" "$dir/update.pid" "$lock" >/dev/null 2>&1 && blocked=1
    echo "blocked=$blocked"
fi

success=""
[[ -r "$dir/update.success" ]] && read -r success < "$dir/update.success"
case "$success" in ""|*[!0-9]*) success="" ;; esac
echo "success=$success"
logbroken=0
grep -qs '^@@MAINSTREAM-UPDATE-BOOT-BROKEN' "$dir/update.log" && logbroken=1
echo "logbroken=$logbroken"

# The Update page's rule for its restart reminder: stale once the computer has
# started since the marker was written.
reboot=0
if [[ -f "$dir/update.reboot" ]]; then
    read -r up _ < /proc/uptime
    marked=$(stat -c %Y "$dir/update.reboot" 2>/dev/null) || marked=0
    (( marked >= $(date +%s) - ${up%.*} )) && reboot=1
fi
echo "reboot=$reboot"

relogin=0
[[ -e "$dir/relogin-needed" ]] && relogin=1
echo "relogin=$relogin"

boot=""
[[ -r "$bootfile" ]] && read -r boot < "$bootfile"
echo "boot=$boot"

# An account that has never run updatems reads the release it was made from, or else the tag
# baked into the image.
tag=""
if [[ -r "$tagfile" ]]; then read -r tag < "$tagfile"
elif [[ -r "$dir/dotfiles-tag" ]]; then read -r tag < "$dir/dotfiles-tag"
elif [[ -r /etc/mainstream-dotfiles-tag ]]; then read -r tag < /etc/mainstream-dotfiles-tag
fi
echo "tag=$tag"

uid=$(id -u 2>/dev/null) || uid=""
user=$(id -un 2>/dev/null) || user=""
echo "uid=$uid"
# No answer leaves the question open rather than calling the account a standard one.
memberships=$(id -nG 2>/dev/null) || memberships=""
if [[ -n "$memberships" ]]; then
    case " $memberships " in *" wheel "*) echo "admin=1" ;; *) echo "admin=0" ;; esac
fi

available=0
[[ -f "$entry" && -x "$entry" ]] && available=1
echo "available=$available"

marker=0
held=""
[[ -n "$uid" && -r "$markers/$uid" ]] && read -r held < "$markers/$uid"
if [[ -n "$user" && "$held" == "$user" ]]; then
    marker=1
    echo "markerAt=$(stat -c %Y "$markers/$uid" 2>/dev/null)"
    [[ -r "$markers/$uid.schedule" ]] \
        && awk -F= '$1 == "frequency" || $1 == "day" || $1 == "time" { print "schedule." $1 "=" $2 }' "$markers/$uid.schedule" 2>/dev/null
fi
echo "marker=$marker"
schedules=0
grep -qsF 'schedule FREQUENCY DAY TIME' "$(dirname "$entry")/auto-update-setup" && schedules=1
echo "schedules=$schedules"

# awk ends every line, so a last line without a newline cannot swallow the one below.
[[ -f "$dir/auto-update.result" ]] && awk '{ print "result." $0 }' "$dir/auto-update.result" 2>/dev/null

[[ -n "$uid" && -n "$user" ]] && echo "done=1"
exit 0
