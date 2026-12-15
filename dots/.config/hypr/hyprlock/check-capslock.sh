#!/usr/bin/env bash

# Hyprland sets every keyboard's Caps Lock LED, so reading one costs no process.
# A setup with no such LED asks Hyprland instead.
shopt -s nullglob
leds=(/sys/class/leds/*::capslock/brightness)
if (( ${#leds[@]} )); then
    for led in "${leds[@]}"; do
        if read -r state < "$led" 2>/dev/null && [[ "$state" == "1" ]]; then
            printf 'Caps Lock active\n'
            exit 0
        fi
    done
    printf '\n'
    exit 0
fi

MAIN_KB_CAPS=$(hyprctl devices | grep -B 6 "main: yes" | grep "capsLock" | head -1 | awk '{print $2}')
if [ "$MAIN_KB_CAPS" = "yes" ]; then
    echo "Caps Lock active"
else
    echo ""
fi
