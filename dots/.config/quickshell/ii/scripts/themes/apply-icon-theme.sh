#!/usr/bin/env bash
# Set the icon theme for GTK (gsettings), Qt (qt6ct, qt5ct) and KDE apps
# (kdeglobals), which each read their own setting. Only what differs is
# written: every write reaches each app watching it, the same value included.
#
# Usage: apply-icon-theme.sh <theme>
set -u

NAME="${1:-}"
[[ -z $NAME || $NAME == *$'\n'* ]] && exit 2
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"

if command -v gsettings >/dev/null 2>&1 \
   && [ "$(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null)" != "'$NAME'" ]; then
    gsettings set org.gnome.desktop.interface icon-theme "$NAME" 2>/dev/null || true
fi

KDE_NOW=$(awk '/^\[/ { icons = ($0 == "[Icons]") } icons && /^Theme=/ { print substr($0, 7); exit }' \
    "$CONFIG/kdeglobals" 2>/dev/null)
if [ "$KDE_NOW" != "$NAME" ]; then
    KWRITE=$(command -v kwriteconfig6 || command -v kwriteconfig5)
    if [ -n "$KWRITE" ] && "$KWRITE" --file kdeglobals --group Icons --key Theme "$NAME" >/dev/null 2>&1 \
       && command -v dbus-send >/dev/null 2>&1; then
        dbus-send --session --type=signal /KGlobalSettings org.kde.KGlobalSettings.notifyChange int32:4 int32:0 >/dev/null 2>&1 || true
    fi
fi

# The name goes into a sed replacement.
[[ $NAME == *[/\\'&|']* ]] && exit 2
# apply-gtk-font.sh rewrites qt6ct.conf whole under this lock, and a theme
# apply runs both at once.
LOCK_DIR="${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}"
mkdir -p -- "$LOCK_DIR" || exit 1
exec 9>>"$LOCK_DIR/mainstream-app-font.lock" || exit 1
flock -w 12 9 || exit 1

for conf in "$CONFIG/qt6ct/qt6ct.conf" "$CONFIG/qt5ct/qt5ct.conf"; do
    [ -f "$conf" ] || continue
    grep -qxF "icon_theme=$NAME" "$conf" && continue
    sed -i "s|^icon_theme=.*|icon_theme=$NAME|" "$conf" 2>/dev/null || true
done

exit 0
