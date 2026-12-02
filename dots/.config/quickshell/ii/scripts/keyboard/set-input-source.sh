#!/usr/bin/env bash
# Applies an input source picked in Settings. Everything it writes is the
# user's own configuration; root appears only when the engine package has
# to be installed, through one pkexec prompt.
set -u
engine="${1:-}"

pkg=""
case "$engine" in
    none) ;;
    mozc)   pkg=fcitx5-mozc ;;
    pinyin) pkg=fcitx5-chinese-addons ;;
    hangul) pkg=fcitx5-hangul ;;
    unikey) pkg=fcitx5-unikey ;;
    *) echo "unknown input source: $engine" >&2; exit 2 ;;
esac

layout=$(hyprctl -j getoption input:kb_layout 2>/dev/null | grep -oP '"str":\s*"\K[^",]+' | cut -d, -f1)
[[ -z "$layout" ]] && layout=us

profile="$HOME/.config/fcitx5/profile"
mkdir -p "$HOME/.config/fcitx5"
env_lua="$HOME/.config/hypr/custom/env.lua"
execs_lua="$HOME/.config/hypr/custom/execs.lua"
fcitx_start='hl.on("hyprland.start", function() hl.exec_cmd("fcitx5 -d") end)'

# hl.env takes the name and value as two strings. Table-form lines set nothing
# and error on every config load, so any found here are removed.
im_env_lines=(
    'hl.env("XMODIFIERS", "@im=fcitx")'
    'hl.env("QT_IM_MODULE", "fcitx")'
    'hl.env("QT_IM_MODULES", "wayland;fcitx")'
    'hl.env("SDL_IM_MODULE", "fcitx")'
    'hl.env("GLFW_IM_MODULE", "ibus")'
)
old_im_env_lines=(
    'hl.env({ name = "XMODIFIERS", value = "@im=fcitx" })'
    'hl.env({ name = "QT_IM_MODULE", value = "fcitx" })'
    'hl.env({ name = "QT_IM_MODULES", value = "wayland;fcitx" })'
    'hl.env({ name = "SDL_IM_MODULE", value = "fcitx" })'
    'hl.env({ name = "GLFW_IM_MODULE", value = "ibus" })'
)

# Removes the given whole lines from a file, if the file exists.
drop_lines() {
    local file="$1" line
    shift
    [[ -f "$file" ]] || return 0
    local patterns=()
    for line in "$@"; do patterns+=(-e "$line"); done
    grep -vxF "${patterns[@]}" "$file" > "$file.tmp"
    # grep answers 1 when nothing is left, which is a file that held only
    # those lines, not a failure.
    if (( $? <= 1 )); then mv -f "$file.tmp" "$file"; else rm -f "$file.tmp"; fi
}

# fcitx5 saves its own profile as it exits, over anything written while it ran.
stop_fcitx5() {
    pkill -x fcitx5 2>/dev/null || return 0
    for _ in $(seq 30); do
        pgrep -x fcitx5 >/dev/null || return 0
        sleep 0.1
    done
}

if [[ "$engine" == none ]]; then
    # Everything the engine path below adds comes out again. Left in place,
    # the GTK setting alone has every GTK app start fcitx5 over D-Bus, and it
    # then sits between the keyboard and the apps for nothing, one key behind
    # on every layout switch.
    drop_lines "$env_lua" "${im_env_lines[@]}" "${old_im_env_lines[@]}"
    drop_lines "$execs_lua" "$fcitx_start"
    for gtkv in gtk-3.0 gtk-4.0; do
        ini="$HOME/.config/$gtkv/settings.ini"
        [[ -f "$ini" ]] && sed -i '/^gtk-im-module=fcitx$/d' "$ini"
    done
    # The fcitx5 package ships an XDG autostart entry, so it would come back at
    # the next login whatever else is undone. A user copy marked hidden stands
    # in front of it.
    mkdir -p "$HOME/.config/autostart"
    printf '[Desktop Entry]\nType=Application\nName=Fcitx 5\nHidden=true\n' > "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop"
    stop_fcitx5
    cat > "$profile" <<EOF
[Groups/0]
Name=Default
Default Layout=$layout
DefaultIM=keyboard-$layout

[Groups/0/Items/0]
Name=keyboard-$layout
Layout=

[GroupOrder]
0=Default
EOF
    echo "plain keyboard"
    exit 0
fi

if ! pacman -Q "$pkg" &>/dev/null; then
    pkexec pacman -S --needed --noconfirm fcitx5 fcitx5-configtool fcitx5-gtk fcitx5-qt "$pkg" || exit 1
fi

# The input method is only reachable once these two files carry it, so a
# machine that never got them seeded is given them here rather than quietly
# skipped: the profile below would otherwise be written, the script would
# report success, and no application would take input.
mkdir -p "$(dirname "$env_lua")" || exit 1
if [[ ! -f "$env_lua" ]]; then
    printf -- '-- Put extra environment variables here\n-- https://wiki.hypr.land/Configuring/Environment-variables/\n\n' > "$env_lua" || exit 1
fi
drop_lines "$env_lua" "${old_im_env_lines[@]}"
# Only a live line counts; the shipped file carries these commented out.
if ! grep -qE '^[[:space:]]*hl\.env\("XMODIFIERS"' "$env_lua"; then
    printf '%s\n' "${im_env_lines[@]}" >> "$env_lua"
fi
if [[ ! -f "$execs_lua" ]]; then
    printf -- '-- Custom auto-start commands\n-- https://wiki.hypr.land/Configuring/Keywords/#executing\n\n' > "$execs_lua" || exit 1
fi
grep -qxF "$fcitx_start" "$execs_lua" || echo "$fcitx_start" >> "$execs_lua"
for gtkv in gtk-3.0 gtk-4.0; do
    ini="$HOME/.config/$gtkv/settings.ini"
    if [[ -f "$ini" ]]; then
        grep -q '^gtk-im-module=' "$ini" || sed -i '/^\[Settings\]/a gtk-im-module=fcitx' "$ini"
    else
        mkdir -p "$HOME/.config/$gtkv"
        printf '[Settings]\ngtk-im-module=fcitx\n' > "$ini"
    fi
done

rm -f "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop"

stop_fcitx5
cat > "$profile" <<EOF
[Groups/0]
Name=Default
Default Layout=$layout
DefaultIM=$engine

[Groups/0/Items/0]
Name=keyboard-$layout
Layout=

[Groups/0/Items/1]
Name=$engine
Layout=

[GroupOrder]
0=Default
EOF

fcitx5 -d &>/dev/null &
echo "$engine"
