#!/usr/bin/env bash
# A picture of the whole screen, in the folder set in Settings and on the clipboard.
#   --file-only   leaves the clipboard alone
#   --satty       opens it in Satty as well

CONFIG_FILE="$HOME/.config/illogical-impulse/config.json"
PICTURES="$(xdg-user-dir PICTURES 2>/dev/null)"
[[ -n "$PICTURES" && "$PICTURES" != "$HOME" ]] || PICTURES="$HOME/Pictures"

DIR="$(jq -r '.screenSnip.savePath // "" | gsub("^\\s+|\\s+$"; "")' "$CONFIG_FILE" 2>/dev/null)"
# Settings keeps a ~ as it was typed.
[[ "$DIR" == "~" || "$DIR" == "~/"* ]] && DIR="$HOME${DIR:1}"
# The folder can be on a drive that isn't there.
if [[ -z "$DIR" ]] || ! mkdir -p "$DIR" 2>/dev/null || [[ ! -w "$DIR" ]]; then
    DIR="$PICTURES/Screenshots"
    mkdir -p "$DIR" || exit 1
fi
SCREENSHOT="$DIR/Screenshot_$(date '+%Y-%m-%d_%H.%M.%S').png"

if [[ "$1" == "--file-only" ]]; then
    exec grim "$SCREENSHOT"
fi
grim - | tee "$SCREENSHOT" | wl-copy || exit 1
if [[ "$1" == "--satty" ]]; then
    SATTY_SIZE="$(hyprctl monitors -j | jq -r '.[] | select(.focused) | "\((.width/.scale/2|floor))x\((.height/.scale/2|floor))"')"
    exec satty --filename "$SCREENSHOT" --resize "$SATTY_SIZE"
fi
