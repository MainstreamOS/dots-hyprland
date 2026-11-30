#!/usr/bin/env bash
# Unlocks the login keyring inside the running gnome-keyring-daemon, as
# pam_gnome_keyring does at a password login, so the Secret Service never leaves the bus.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Skip if already unlocked
if "${SCRIPT_DIR}/is_unlocked.sh"; then
    exit 1
fi

if [[ -z "${UNLOCK_PASSWORD}" && -t 0 ]]; then
    read -rs -p 'Login password: ' UNLOCK_PASSWORD
    echo '' >&2
fi
# A fingerprint unlock has no password to hand over.
[[ -n "${UNLOCK_PASSWORD}" ]] || exit 1

printf '%s' "${UNLOCK_PASSWORD}" | python3 -I "${SCRIPT_DIR}/control_unlock.py"
