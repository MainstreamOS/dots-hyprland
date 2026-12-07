#!/usr/bin/env bash
# Test stand-in for scripts/update/update-live.sh: a run is live while the test says so.
[[ -e "${AU_CTL:?}/live" ]] || exit 1
echo 4242
