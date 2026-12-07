#!/usr/bin/env bash
# Test stand-in for scripts/update/update-blocked.sh <update.pid> <dotfiles .update-lock>:
# exit 0 while the test says something blocks a start.
[[ $# -eq 2 ]] || { echo "update-blocked: $# arguments" >> "${AU_CTL:?}/misuse.log"; exit 2; }
[[ -e "${AU_CTL:?}/blocked" ]]
