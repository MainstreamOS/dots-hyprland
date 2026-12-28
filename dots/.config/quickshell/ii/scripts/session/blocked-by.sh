#!/usr/bin/env bash
# Who is keeping the computer from sleeping or shutting down, as an update does
# while it installs packages.
#
#   blocked-by.sh sleep|shutdown [others]
#
# Prints the holder's name and exits 0 when something is; exits 1 when nothing is,
# or when it could not be told. With "others", what this account's own apps hold
# does not count.
set -u

case "${1:-}" in
    sleep|shutdown) ;;
    *) echo "usage: blocked-by.sh sleep|shutdown [others]" >&2; exit 2 ;;
esac
skip=-1
[[ "${2:-}" == others ]] && skip=$UID

busctl --system --timeout=5 --json=short call org.freedesktop.login1 /org/freedesktop/login1 \
    org.freedesktop.login1.Manager ListInhibitors 2>/dev/null </dev/null \
    | jq -er --arg what "$1" --argjson skip "$skip" 'first(.data[0][]
        | select(.[3] == "block" and .[4] != $skip and (.[0] | split(":") | index($what))) | .[1])' 2>/dev/null \
    || exit 1
