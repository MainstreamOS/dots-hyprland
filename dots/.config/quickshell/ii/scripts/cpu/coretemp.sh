#!/bin/bash

link_dir="${XDG_RUNTIME_DIR:-/run/user/$UID}/quickshell"
mkdir -p "$link_dir"

for d in /sys/class/hwmon/hwmon*; do
    if [ -f "$d/name" ]; then
        name=$(cat "$d/name")
        if [ "$name" = "coretemp" ] || [ "$name" = "k10temp" ]; then
            # Make symlink to CPU temp
            ln -sf "$d/temp1_input" "$link_dir/coretemp"
            exit 0
        fi
    fi
done
