#!/usr/bin/env bash
# Fallback for Super+Shift+A when quickshell isn't running; uses the region selector's Lens helper.
lens=${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/ii/scripts/images/lens-search.sh
img=$(mktemp --suffix=.png)
grim -g "$(slurp)" "$img" && bash "$lens" "$img"
rm -f "$img"
