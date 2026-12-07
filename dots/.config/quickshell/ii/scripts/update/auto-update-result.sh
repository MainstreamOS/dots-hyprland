#!/usr/bin/env bash
# Writes down what an automatic update did, for the shell to read whenever it
# next looks: the Update page lets a finished run's record go once it has been
# seen, and the shell may be reloading, or not running at all, when a run ends.
#
#   auto-update-result.sh <log> <exit code> <started, epoch seconds>
#
# run-detached.sh calls it as a run ends. The file named by
# MAINSTREAM_UPDATE_RESULT gets one key=value per line, in this order:
#   tag         MAINSTREAM_UPDATE_RESULT_TAG, which names the run to its launcher
#   rc          the exit code
#   started     as given
#   ended       now, epoch seconds
#   boot        this boot's id, which tells a run cut short by a shutdown apart
#   entry       1 when the passwordless entry accepted the run
#   helper      1 when the update helper started
#   reboot      what the helper's verdict line said, "1 linux nvidia-utils" or
#               "0"; empty without one. Its plan line is a forecast, not this.
#   bootbroken  the code of the helper's last boot menu warning, or empty
#   packages    how many packages pacman installed or upgraded since the start
#   relogin     1 when the session's own code was replaced
set -u

log="${1:?log}"; rc="${2:?exit code}"; started="${3:?start time}"
out="${MAINSTREAM_UPDATE_RESULT:-}"
[[ -n "$out" ]] || exit 0
# Tests keep the system's files under a folder of their own.
root=""; (( EUID )) && root="${MAINSTREAM_AUTO_UPDATE_TEST_ROOT:-}"

# Looked for anywhere in a line, as the page does: a prompt sudo prints without
# a newline can share the line with the helper's first.
marks=$(awk -v verdict="@@MAINSTREAM-UPDATE-REBOOT " -v warning="@@MAINSTREAM-UPDATE-BOOT-BROKEN" '
    { sub(/\r$/, "") }
    index($0, "@@MAINSTREAM-AUTO-UPDATE-START") { entry = 1 }
    index($0, "@@MAINSTREAM-UPDATE-HELPER-START") { helper = 1 }
    (at = index($0, verdict)) { reboot = substr($0, at + length(verdict)) }
    (at = index($0, warning)) { warned = 1; broken = substr($0, at + length(warning)) }
    END {
        gsub(/^[ \t]+|[ \t]+$/, "", reboot); gsub(/^[ \t]+|[ \t]+$/, "", broken)
        # A warning without its code is still a warning.
        if (warned && broken == "") broken = 1
        printf "entry=%d\nhelper=%d\nreboot=%s\nbootbroken=%s\n", entry, helper, reboot, broken
    }' "$log" 2>/dev/null) || marks=""
[[ -n "$marks" ]] || marks=$'entry=0\nhelper=0\nreboot=\nbootbroken='

# By the clock rather than as text: the log stamps local time with its offset,
# and that offset moves when daylight saving does.
packages=0
if [[ "$started" =~ ^[0-9]+$ ]]; then
    packages=$(TZ=UTC0 awk -v since="$started" '
        $2 == "[ALPM]" && ($3 == "upgraded" || $3 == "installed") {
            if ($1 !~ /^\[[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][+-][0-9][0-9][0-9][0-9]\]$/) next
            at = mktime(substr($1, 2, 4) " " substr($1, 7, 2) " " substr($1, 10, 2) " " substr($1, 13, 2) " " substr($1, 16, 2) " " substr($1, 19, 2))
            offset = (substr($1, 22, 2) * 60 + substr($1, 24, 2)) * 60
            at += substr($1, 21, 1) == "-" ? offset : -offset
            if (at >= since) count++
        }
        END { print count + 0 }' "$root/var/log/pacman.log" 2>/dev/null) || packages=0
    [[ "$packages" =~ ^[0-9]+$ ]] || packages=0
fi

relogin=0
[[ -e "$(dirname "$log")/relogin-needed" ]] && relogin=1
boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) || boot=""
tag="${MAINSTREAM_UPDATE_RESULT_TAG:-}"

# Renamed into place, so a reader never finds half of it.
{
    printf 'tag=%s\n' "${tag//$'\n'/ }"
    printf 'rc=%s\n' "${rc//$'\n'/ }"
    printf 'started=%s\n' "${started//$'\n'/ }"
    printf 'ended=%(%s)T\n' -1
    printf 'boot=%s\n' "$boot"
    printf '%s\n' "$marks"
    printf 'packages=%s\n' "$packages"
    printf 'relogin=%s\n' "$relogin"
} > "$out.tmp.$$" && mv -f "$out.tmp.$$" "$out"
