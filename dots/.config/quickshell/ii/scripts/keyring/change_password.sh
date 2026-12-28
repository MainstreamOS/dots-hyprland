#!/usr/bin/env bash
# Changes this account's password with the command it is given, then the login
# keyring's, which would otherwise stay locked from the next login on.
# Reads the current password and the new one from stdin, a line each. Once the
# command has worked, prints keyring=changed, keyring=kept when the keyring has
# a password of its own, or keyring=failed.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IFS= read -r current
IFS= read -r new
printf '%s\n%s\n' "$current" "$new" | "$@" || exit

printf '%s\n%s\n' "$current" "$new" | python3 -I "$SCRIPT_DIR/control_unlock.py" change
case $? in
    0) echo keyring=changed ;;
    1) echo keyring=kept ;;
    # Without a keyring there is nothing to say.
    *) [[ ! -e "${XDG_DATA_HOME:-$HOME/.local/share}/keyrings/login.keyring" ]] || echo keyring=failed ;;
esac
exit 0
