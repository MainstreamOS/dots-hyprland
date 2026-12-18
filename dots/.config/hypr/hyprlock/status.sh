#!/usr/bin/env bash

shopt -s nullglob
# By type, not name: a Mac's battery is macsmc-battery. Mice and controllers
# report scope Device.
for battery in /sys/class/power_supply/*; do
  type= scope=
  { read -r type < "$battery/type"; } 2>/dev/null
  { read -r scope < "$battery/scope"; } 2>/dev/null
  [[ "$type" == Battery && "$scope" != Device ]] || continue
  if [[ -r "$battery/status" && -r "$battery/capacity" ]]; then
    read -r status < "$battery/status"
    read -r capacity < "$battery/capacity"
    if [[ "$status" == "Charging" ]]; then
      printf '(+) %s%%\n' "$capacity"
    else
      printf '%s%% remaining\n' "$capacity"
    fi
    exit 0
  fi
done

printf '\n'