#!/usr/bin/env bash
# The layout that leads the login screen leads this session too. That is the
# pick made on the login screen, which the greeter's bridge records under /run,
# or otherwise the head of localed's list, which the last switch in the
# previous session left there. Runs once from the session's start hook.
set -uo pipefail

PICK=/run/mainstream-greeter/pick
X11_CONF=/etc/X11/xorg.conf.d/00-keyboard.conf
CUSTOM_GENERAL="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/custom/general.lua"
TOOL="$HOME/.config/quickshell/ii/scripts/keyboard/write-layouts.py"

lead=""
picked=0
if [[ -s "$PICK" ]]; then
    # A pick belongs to the login screen that just ran. A session started by
    # autologin, which is how Gaming Mode comes back to the desktop, had no login
    # screen, so a pick older than the display manager's current start is stale.
    dm_start=$(date -d "$(systemctl show sddm -p ActiveEnterTimestamp --value 2>/dev/null)" +%s 2>/dev/null || echo 0)
    if (( $(stat -c %Y "$PICK" 2>/dev/null || echo 0) >= dm_start )); then
        IFS='|' read -r layout variant < "$PICK"
        if [[ -n "$layout" ]]; then
            lead="$layout:${variant:-}"
            picked=1
        fi
    fi
fi

if (( ! picked )); then
    # No fresh greeter pick: hyprland/general.lua already reads 00-keyboard.conf
    # directly at startup, so there is nothing to reconcile unless custom/general.lua
    # has a managed keyboard-layouts block whose list differs from localed's.
    [[ -r "$X11_CONF" && -r "$CUSTOM_GENERAL" ]] || exit 0

    in_block=0
    cur_layouts=""
    cur_variants=""
    while IFS= read -r line; do
        if [[ "$line" == "-- BEGIN keyboard-layouts"* ]]; then
            in_block=1
            continue
        elif [[ "$line" == "-- END keyboard-layouts"* ]]; then
            break
        elif (( in_block )); then
            [[ "$line" =~ kb_layout[[:space:]]*=[[:space:]]*\"([^\"]*)\" ]] && cur_layouts="${BASH_REMATCH[1]}"
            [[ "$line" =~ kb_variant[[:space:]]*=[[:space:]]*\"([^\"]*)\" ]] && cur_variants="${BASH_REMATCH[1]}"
        fi
    done < "$CUSTOM_GENERAL"
    [[ -n "$cur_layouts" ]] || exit 0

    x11_layouts=""
    x11_variants=""
    while IFS= read -r line; do
        if [[ -z "$x11_layouts" && "$line" =~ Option[[:space:]]+\"XkbLayout\"[[:space:]]+\"([^\"]*)\" ]]; then
            x11_layouts="${BASH_REMATCH[1]}"
        elif [[ -z "$x11_variants" && "$line" =~ Option[[:space:]]+\"XkbVariant\"[[:space:]]+\"([^\"]*)\" ]]; then
            x11_variants="${BASH_REMATCH[1]}"
        fi
    done < "$X11_CONF"
    [[ -n "$x11_layouts" ]] || exit 0

    # Whole lists, as layout:variant pairs: the login screen gets the full list,
    # so a difference past the first layout still needs the sync.
    pairs() {  # $1 = result var, $2 = layouts, $3 = variants
        local -a l v
        local i out=""
        IFS=, read -ra l <<< "$2"
        IFS=, read -ra v <<< "$3"
        for i in "${!l[@]}"; do out+="${l[i]}:${v[i]:-},"; done
        printf -v "$1" '%s' "$out"
    }
    pairs block_pairs "$cur_layouts" "$cur_variants"
    pairs x11_pairs "$x11_layouts" "$x11_variants"
    [[ "$block_pairs" == "$x11_pairs" ]] && exit 0

    layout="${x11_layouts%%,*}"
    variant="${x11_variants%%,*}"
    lead="$layout:${variant:-}"
fi

[[ -n "$lead" ]] || exit 0
exec python3 "$TOOL" --from-hyprland --lead "$lead" --apply
