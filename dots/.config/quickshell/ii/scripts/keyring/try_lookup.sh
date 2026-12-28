#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

lookup() {
    secret-tool lookup 'application' 'illogical-impulse'
}

data=$(lookup)
if [[ -z "$data" ]]; then
    if "${SCRIPT_DIR}/is_unlocked.sh"; then
        # A closed prompt gives nothing, even if the lock screen opened the keyring meanwhile.
        data=$(lookup)
        if [[ -z "$data" ]]; then
            echo 'not found'
            exit 1
        fi
    # Unlike a lookup, a search lists a locked entry and doesn't ask for the password.
    elif entries=$(secret-tool search 'application' 'illogical-impulse') && [[ -z "$entries" ]]; then
        echo 'not found'
        exit 1
    else 
        echo 'locked'
        exit 2
    fi
fi
echo "$data"
