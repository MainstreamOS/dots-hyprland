#!/usr/bin/env bash

shopt -s nullglob
for battery in /sys/class/power_supply/*BAT*; do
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