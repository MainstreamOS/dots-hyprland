#!/usr/bin/env bash
# What an update started now would find to do, asked before an automatic one
# is announced.
#
#   auto-update-precheck.sh             everything below; needs the network and
#                                       can take a while
#   auto-update-precheck.sh leftover    only the last line, at once
#
# Prints, one per line:
#   updates=<count>|unknown    packages waiting; unknown when the repositories
#                              could not be asked
#   restart=0|1|unknown        whether installing them calls for a restart
#   leftover=system|none       system when the last Mainstream update never got
#                              to its root half, which any run then finishes
# Always exits 0.
set -u

here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
# Tests keep the system's files under a folder of their own.
root=""; (( EUID )) && root="${MAINSTREAM_AUTO_UPDATE_TEST_ROOT:-}"

# The root half installs the update tools, so a copy that differs from the
# clone's means it has not run since the clone moved on.
leftover() {
    local clone="$HOME/.cache/dots-hyprland"
    if [[ -e "$clone/.updatems-applied-tag" ]] \
        && { ! cmp -s "$root/usr/local/bin/updatems-system" "$clone/sdata/update/updatems-system" \
            || ! cmp -s "$root/usr/local/bin/mainstream-update-helper" "$clone/sdata/update/mainstream-update-helper"; }; then
        echo leftover=system
    else
        echo leftover=none
    fi
}

if [[ "${1:-}" == leftover ]]; then
    leftover
    exit 0
fi

# checkupdates exits 2 for nothing waiting and 1 when it could not tell. A file, not a
# pipe, which the sync could hold open; timeout ends the whole group a hung sync left.
list=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/mainstream-precheck.XXXXXX") || list=""
check=""
trap '[[ -n "$check" ]] && kill "$check" 2>/dev/null; [[ -n "$list" ]] && rm -f "$list"' EXIT
rc=1
if [[ -n "$list" ]]; then
    timeout -k 10 120 checkupdates </dev/null >"$list" 2>/dev/null &
    check=$!
    wait "$check"
    rc=$?
    check=""
fi
case "$rc" in
    0)
        names=$(awk 'NF { print $1 }' "$list")
        echo "updates=$(grep -c . <<<"$names")"
        verdict=$(bash "$here/reboot-check.sh" plan <<<"$names" 2>/dev/null | head -n 1)
        case "$verdict" in
            0|1) echo "restart=$verdict" ;;
            *) echo restart=unknown ;;
        esac
        ;;
    2)
        echo updates=0
        echo restart=0
        ;;
    *)
        echo updates=unknown
        echo restart=unknown
        ;;
esac
leftover
exit 0
