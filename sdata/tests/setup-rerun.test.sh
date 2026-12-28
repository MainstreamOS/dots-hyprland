#!/usr/bin/env bash
# setup-rerun.test.sh: what ./setup install and Repair Install leave alone on a PC that already has
# Mainstream, and what they back up.
# Run: bash sdata/tests/setup-rerun.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }
has() { [[ -e "$1" ]] && echo yes || echo no; }

BIN="$WORK/bin" REPO="$WORK/repo" HOME_DIR="$WORK/home" ETC="$WORK/etc" CALLS="$WORK/calls"
mkdir -p "$BIN"
stub() { printf '#!/usr/bin/env bash\necho "%s $*" >> "%s"\n%s\n' "$1" "$CALLS" "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }
for name in pkexec run0 pacman hyprctl gsettings dbus-send kwriteconfig6 xdg-settings usermod fc-cache; do stub "$name" ""; done
# Only for the scratch copies of the system's files, and the stand-ins above.
stub sudo '[[ $1 != -n ]] || shift
for a in "$@"; do case "$a" in /etc/*|/usr/*|/var/*|/boot/*) echo "REAL PATH $a" >> "'"$WORK"'/refused"; exit 97;; esac; done
case "$1" in test|md5sum|install|rm|chmod|bash|systemctl|usermod|firewall-offline-cmd) exec "$@";; esac
echo "$*" >> "'"$WORK"'/refused"; exit 97'
stub systemctl 'case "$1" in
  cat) [[ -e "'"$ETC"'/units/$2" ]] ;;
  is-enabled) grep -qsx enabled "'"$ETC"'/units/${3:-$2}" ;;
  enable) shift; for u in "$@"; do echo enabled > "'"$ETC"'/units/$u"; done ;;
  disable) echo disabled > "'"$ETC"'/units/$2" ;;
  list-units) [[ -e "'"$ETC"'/chroot" ]] || grep -lsx running "'"$ETC"'"/units/* | sed "s|.*/||; s|\$| loaded active|" ;;
  list-unit-files) grep -lsx enabled "'"$ETC"'"/units/* | grep -v NetworkManager | sed "s|.*/||; s|\$| enabled|" ;;
esac'
stub firewall-offline-cmd 'case "$1" in
  --get-default-zone) cat "'"$ETC"'/default-zone" ;;
  --set-default-zone=*) echo "${1#*=}" > "'"$ETC"'/default-zone" ;;
esac'
stub xdg-mime 'if [[ $1 == query ]]; then cat "$HOME/default-$(tr / - <<<"$3")" 2>/dev/null; else for t in "${@:3}"; do echo "$2" > "$HOME/default-$(tr / - <<<"$t")"; done; fi'
stub xdg-user-dirs-update ""
stub dconf 'cat "$HOME/icon-theme" 2>/dev/null'
export PATH="$BIN:/usr/bin:/bin"
for name in sudo pkexec run0 systemctl pacman usermod firewall-offline-cmd; do
  [[ "$(command -v "$name")" == "$BIN/$name" ]] || { echo "$name is not the stand-in, refusing to run"; exit 1; }
done

# Two releases of a small tree: 5.0.0 changes a decoration default and a config file.
SHIPPED=(autostart fish fontconfig foot hypr kdeglobals kitty mainstream mpv qt6ct zshrc.d)
mkdir -p "$REPO/dots/.config/quickshell/ii/scripts" "$REPO/dots/.config/GIMP/3.2" "$REPO/dots/.local/share/icons"
for name in "${SHIPPED[@]}"; do cp -r "$ROOT/dots/.config/$name" "$REPO/dots/.config/"; done
cp -r "$ROOT/dots/.config/quickshell/ii/scripts/"{themes,hyprland} "$REPO/dots/.config/quickshell/ii/scripts/"
for name in konsole applications flatpak nautilus-python; do cp -r "$ROOT/dots/.local/share/$name" "$REPO/dots/.local/share/"; done
echo "shipped" > "$REPO/dots/.config/GIMP/3.2/gimprc"
cp -r "$ROOT/sdata" "$REPO/sdata"
GENERAL="dots/.config/hypr/hyprland/general.lua"
git() { command git -c user.name=t -c user.email=t@example.org -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }
git -C "$REPO" init -q
sed -i 's/^        rounding = [0-9]*,/        rounding = 6,/' "$REPO/$GENERAL"
echo "# older" >> "$REPO/dots/.config/foot/foot.ini"
git -C "$REPO" add -A && git -C "$REPO" commit -qm 4.0.0 && git -C "$REPO" tag 4.0.0
cp "$ROOT/$GENERAL" "$REPO/$GENERAL"; cp "$ROOT/dots/.config/foot/foot.ini" "$REPO/dots/.config/foot/"
git -C "$REPO" commit -qam 5.0.0 && git -C "$REPO" tag 5.0.0
NEW_ROUNDING=$(sed -n 's/^        rounding = \([0-9]*\),.*/\1/p' "$REPO/$GENERAL")

# The copy half of 3.files.sh, from the first-run test to the icon theme.
lift() { sed -n "$1" "$ROOT/sdata/subcmd-install/$2"; }
FILES_FUNCS=$(lift '/^function warning_overwrite(){/,/^# The version both halves/p' 3.files.sh)
FILES_MAIN=$(lift '/^case "${INSTALL_FIRSTRUN}" in/,/^# Starter Mainstream wallpapers/p' 3.files.sh)
FILES_END=$(lift '/^if \[\[ -n "$RUN_BACKUP_DIR" && -d/,/^ms_end_notes/p' 3.files.sh)
[[ -n "$FILES_FUNCS" && -n "$FILES_MAIN" && -n "$FILES_END" ]] || { echo "3.files.sh could not be read"; exit 1; }
files() {  # $@ = variables for the run
  : > "$CALLS"
  ( cd "$REPO" && env -i PATH="$PATH" HOME="$HOME_DIR" LANG=C.UTF-8 REPO_ROOT="$REPO" OS_GROUP_ID=arch \
      FUNCS="$FILES_FUNCS" MAIN="$FILES_MAIN" END="$FILES_END" "$@" bash -c '
      set -e
      for f in environment-variables functions presentation; do source "sdata/lib/$f.sh"; done
      ask=false
      eval "$FUNCS"; eval "$MAIN"
      [[ -z "${CUT:-}" ]] || exit 0
      v gen_firstrun
      eval "$END"' </dev/null >"$WORK/log" 2>&1 ) || { echo "rc=$?"; tail -5 "$WORK/log"; }
}
C="$HOME_DIR/.config"
backups() { compgen -G "$HOME_DIR/original-dots-backup-*" | wc -l; }
rounding() { sed -n 's/^        rounding = \([0-9]*\),.*/\1/p' "$C/hypr/hyprland/general.lua"; }
fresh_home() { rm -rf "$HOME_DIR"; mkdir -p "$C" "$HOME_DIR/.local/share"; }
use() {  # a home at release 4.0.0, with choices and files of its own
  command git -C "$REPO" checkout -q 4.0.0
  rm -rf "$C/hypr" "$C/foot"; cp -r "$REPO/dots/.config/"{hypr,foot} "$C/"
  command git -C "$REPO" checkout -q main
  sed -i 's/^        gaps_in = .*/        gaps_in = 13,/; s/^        layout = .*/        layout = "master",/' "$C/hypr/hyprland/general.lua"
  sed -i 's/^    cursor = {/&\n        default_monitor = "DP-9",/' "$C/hypr/hyprland/general.lua"
  echo smooth > "$C/hypr/hyprland/animations/active"
  sed -i 's/^\( *\)-- *\(tryRequire("workspaces")\)/\1\2/' "$C/hypr/hyprland.lua"
  echo '[]' > "$C/hypr/hyprland/userrules.json"; echo '-- rules' > "$C/hypr/hyprland/userrules.lua"
  echo '-- game mode' > "$C/hypr/hyprland/shellOverrides/main.lua"
  echo '-- my workspaces' > "$C/hypr/workspaces.lua"
  mkdir -p "$C/autostart" "$C/mpv/scripts" "$C/GIMP/3.2/brushes" "$C/fish/functions" "$C/zshrc.d" "$C/kitty" "$C/systemd"
  echo app > "$C/autostart/mine.desktop"; rm -f "$C/autostart/blueman.desktop"
  echo script > "$C/mpv/scripts/mine.lua"; echo brush > "$C/GIMP/3.2/brushes/mine.gbr"; echo mine > "$C/GIMP/3.2/gimprc"
  echo f > "$C/fish/functions/mine.fish"; echo vars > "$C/fish/fish_variables"; echo z > "$C/zshrc.d/mine.zsh"; echo k > "$C/kitty/mine.conf"
  echo "# my edit" > "$C/mpv/mpv.conf"
  echo "'Papirus-Light'" > "$HOME_DIR/icon-theme"
  echo mine.desktop > "$HOME_DIR/default-inode-directory"
}
check_kept() {  # $1 = label
  local f
  for f in autostart/mine.desktop mpv/scripts/mine.lua GIMP/3.2/brushes/mine.gbr fish/functions/mine.fish \
    zshrc.d/mine.zsh kitty/mine.conf hypr/hyprland/userrules.json hypr/hyprland/userrules.lua; do
    chk "$1: $f stays" "$(has "$C/$f")" yes
  done
  chk "$1: Game mode stays" "$(cat "$C/hypr/hyprland/shellOverrides/main.lua")" "-- game mode"
  chk "$1: the per-workspace layouts stay" "$(cat "$C/hypr/workspaces.lua")" "-- my workspaces"
  chk "$1: and so does their switch" "$(grep -c '^ *tryRequire("workspaces")' "$C/hypr/hyprland.lua")" 1
  chk "$1: a decoration changed in Settings stays" "$(grep -c 'gaps_in = 13,' "$C/hypr/hyprland/general.lua")" 1
  chk "$1: an old default gives way to the new one" "$(rounding)" "$NEW_ROUNDING"
  chk "$1: the default layout stays" "$(grep -c '^        layout = "master"' "$C/hypr/hyprland/general.lua")" 1
  chk "$1: the default monitor stays" "$(grep -c 'default_monitor = "DP-9"' "$C/hypr/hyprland/general.lua")" 1
  chk "$1: the animation style stays" "$(cat "$C/hypr/hyprland/animations/active")" smooth
  chk "$1: GIMP's own settings stay" "$(cat "$C/GIMP/3.2/gimprc")" mine
  chk "$1: fish's variables stay" "$(cat "$C/fish/fish_variables")" vars
  chk "$1: a startup app switched on stays on" "$(has "$C/autostart/blueman.desktop")" no
  chk "$1: the file manager stays the default" "$(cat "$HOME_DIR/default-inode-directory")" mine.desktop
  chk "$1: Qt apps keep the icon theme" "$(grep -c '^icon_theme=Papirus-Light$' "$C/qt6ct/qt6ct.conf")" 1
  chk "$1: an edited file gets the release's copy" "$(cmp -s "$C/mpv/mpv.conf" "$REPO/dots/.config/mpv/mpv.conf" && echo same)" same
  chk "$1: nothing is left in the clone" "$(has "$REPO/.update-carry")" no
}

# The experimental file step, with empty config folders and nothing exported.
if [[ "$(yq --version 2>/dev/null)" == *mikefarah* ]]; then
  fresh_home
  chk "experimental install: it runs through" "$(files EXPERIMENTAL_FILES_SCRIPT=true)" ""
  chk "experimental install: the desktop lands in the home" "$(has "$C/quickshell/ii/scripts/themes")" yes
  chk "experimental install: and so do the apps' files" "$(has "$HOME_DIR/.local/share/applications")" yes
fi

# A first install over somebody's files.
fresh_home; mkdir -p "$C/mpv" "$C/hypr"; echo "old rice" > "$C/hypr/hyprlock.conf"; echo old > "$C/mpv/mpv.conf"
files
chk "first install: the full backup is made" "$(cat "$HOME_DIR/original-dots-backup/.config/mpv/mpv.conf")" old
chk "first install: no dated one" "$(backups)" 0
chk "first install: the lock screen's old config moves aside" "$(cat "$C/hypr/hyprlock.conf.old")" "old rice"
chk "first install: Files opens folders" "$(cat "$HOME_DIR/default-inode-directory")" org.gnome.Nautilus.desktop
chk "first install: the startup app is off" "$(has "$C/autostart/blueman.desktop")" yes
chk "first install: the stub is there" "$(has "$C/hypr/hyprland/shellOverrides/main.lua")" yes
chk "first install: updates' files are kept out of git" "$(grep -cxF '.updatems-applied-tag' "$REPO/.git/info/exclude")" 1

# Run again a release later.
use; echo "my colors" > "$HOME_DIR/linked"; ln -sf "$HOME_DIR/linked" "$C/kdeglobals"; files
check_kept rerun
chk "rerun: one dated backup" "$(backups)" 1
kept=$(compgen -G "$HOME_DIR/original-dots-backup-*")
chk "rerun: it holds the edited file" "$(cat "$kept/.config/mpv/mpv.conf")" "# my edit"
chk "rerun: a linked file is kept too, not only its link" "$(cat "$kept/.config/kdeglobals")" "my colors"
chk "rerun: and general.lua as it was" "$(grep -c 'rounding = 6,' "$kept/.config/hypr/hyprland/general.lua")" 1
chk "rerun: but nothing that did not change" "$(has "$kept/.config/kitty/kitty.conf")" no
chk "rerun: the first backup is left alone" "$(cat "$HOME_DIR/original-dots-backup/.config/mpv/mpv.conf")" old
chk "rerun: the end says where it is" "$(grep -c "The files this run replaced are saved in ~/original-dots-backup-" "$WORK/log")" 1
chk "rerun: Settings' lock files are no backup" "$(find "$kept" -name '*.lock' | wc -l)" 0
sleep 1; files
chk "a run that changes nothing leaves no backup" "$(backups)" 1
# rsync can trip over a deletion and a replacement that need the same new backup folder.
chk "deleted and replaced files are both kept, every time" "$(cd "$REPO" && HOME="$HOME_DIR" bash -c '
  ask=false; source sdata/lib/environment-variables.sh; source sdata/lib/functions.sh; eval "$1"
  INSTALLED_LISTFILE="$2/list"; good=0
  for i in {1..25}; do
    RUN_BACKUP_DIR="$2/kept/$i"; mkdir -p "$2/from/in" "$HOME/to/in"
    echo new | tee "$2/from/a" > "$2/from/in/a"; echo old | tee "$HOME/to/a" "$HOME/to/in/a" > "$HOME/to/in/b"
    rsync_dir__sync "$2/from" "$HOME/to" && [[ $(cat "$RUN_BACKUP_DIR/to/"{a,in/a,in/b} | grep -c old) == 3 && ! -e "$HOME/to/in/b" ]] && good=$((good + 1))
  done
  echo "$good"' bash "$FILES_FUNCS" "$WORK/race" </dev/null 2>/dev/null | tail -1)" 25
rm -rf "$HOME_DIR"/original-dots-backup-*
use; files SKIP_BACKUP=true
chk "--skip-backup makes none" "$(backups)" 0

# An ISO install, which has only what the shell itself wrote.
fresh_home; cp -r "$REPO/dots/.config/." "$C/"; use
mkdir -p "$C/illogical-impulse"; echo '{}' > "$C/illogical-impulse/config.json"; echo mine > "$C/hypr/hyprlock.conf"
files CUT=1
check_kept ISO
chk "ISO: the lock screen's config stays" "$(cat "$C/hypr/hyprlock.conf")" mine
chk "ISO: a run cut short still counts" "$(has "$C/illogical-impulse/installed_true")" yes
rm "$C/illogical-impulse/installed_true"; files
chk "a first run asked for with resetfirstrun is one" "$(cat "$C/hypr/hyprlock.conf.old")" mine
use; files INSTALL_FIRSTRUN=true
chk "--firstrun puts everything back to stock" "$(rounding) $(has "$C/hypr/hyprland/userrules.json")" "$NEW_ROUNDING no"

# end-4's dots, which leave the same marks as setup does.
end4() {
  fresh_home; use; mkdir -p "$C/illogical-impulse"; rm -rf "$C/autostart"/*
  echo '{}' > "$C/illogical-impulse/config.json"; touch "$C/illogical-impulse/installed_true"
  echo "$C/hypr/hyprland.lua" > "$C/illogical-impulse/installed_listfile"
  sed -i 's/^        rounding = [0-9]*,/        rounding = 18,/' "$C/hypr/hyprland/general.lua"; echo '-- my displays' > "$C/hypr/monitors.lua"
}
end4; files
chk "end-4: Mainstream's decorations go in" "$(rounding) $(grep -c 'gaps_in = 13,' "$C/hypr/hyprland/general.lua")" "$NEW_ROUNDING 0"
chk "end-4: and its startup app and file manager" "$(has "$C/autostart/blueman.desktop") $(cat "$HOME_DIR/default-inode-directory")" "yes org.gnome.Nautilus.desktop"
chk "end-4: the displays stay" "$(cat "$C/hypr/monitors.lua")" "-- my displays"
chk "end-4: everything is backed up" "$(grep -c 'rounding = 18,' "$HOME_DIR/original-dots-backup/.config/hypr/hyprland/general.lua")" 1
chk "end-4: the next run is a rerun" "$(use; files; rounding; grep -c 'gaps_in = 13,' "$C/hypr/hyprland/general.lua")" "$NEW_ROUNDING"$'\n'1
end4; files CUT=1
chk "end-4: a run cut short is no finished one" "$(has "$C/illogical-impulse/installed_true")" no
files
chk "end-4: and the displays still stay in the run after it" "$(cat "$C/hypr/monitors.lua")" "-- my displays"
chk "end-4: which is the last to look for them" "$(has "$C/illogical-impulse/installed_true") $(ls "$C/illogical-impulse" | grep -c end-4)" "yes 0"

# The system half, 2.setups.sh. Every path it writes goes to a scratch copy.
SETUP_FUNCS=$(for f in is_first_install first_install_step setup_firewall_zone setup_ufw setup_network_manager \
    setup_pacman_nopasswd teardown_pacman_nopasswd; do lift "/^function $f(){/,/^}/p" 2.setups.sh; done
  sed -n '/^function ufw_is_on(){/,/^}/p; /^function has_mainstream_desktop(){/,/^}/p' "$ROOT/sdata/lib/functions.sh")
SETUP_FUNCS="${SETUP_FUNCS//\/etc\//$ETC/}"
[[ "$SETUP_FUNCS" != *" /etc/"* && "$SETUP_FUNCS" == *"$ETC/firewalld"* && "$SETUP_FUNCS" == *"$ETC/sudoers.d"* ]] \
  || { echo "2.setups.sh still points at the real /etc, refusing to run"; exit 1; }
system() {  # $1 = what to run, the rest = variables for it
  local run=$1; shift
  : > "$CALLS"
  env -i PATH="$PATH" HOME="$HOME_DIR" REPO_ROOT="$ROOT" OS_GROUP_ID=arch LIMINE_DEFAULT_FILE="$ETC/default/limine" \
    FUNCS="$SETUP_FUNCS" RUN="$run" "$@" bash -c '
    source "$REPO_ROOT/sdata/lib/environment-variables.sh"; source "$REPO_ROOT/sdata/lib/functions.sh"
    set -e; ask=false MS_FIRST_INSTALL="${MS_FIRST_INSTALL:-false}"
    showfun() { :; }; v() { "$@"; }; x() { "$@" || exit 1; }; try() { "$@" || true; }
    sudo_stop_keepalive() { echo keepalive; }; ms_visual_end() { echo visual; }; whoami() { echo tester; }
    trap "sudo_stop_keepalive; ms_visual_end" EXIT
    eval "$FUNCS"; eval "$RUN"' </dev/null 2>"$WORK/err"
}
etc() { rm -rf "$ETC"; mkdir -p "$ETC"/{units,default,sudoers.d,ufw,firewalld/zones}; echo public > "$ETC/default-zone"; }
FIRST='is_first_install && echo first || echo existing'
first() { system "$FIRST" "$@" | head -1; }

etc; fresh_home
chk "a new home is a first install" "$(first)" first
echo 'TARGET_OS_NAME="Mainstream OS\\"' > "$ETC/default/limine"
chk "one that boots through Mainstream's Limine is not" "$(first)" existing
chk "unless --firstrun says so" "$(first INSTALL_FIRSTRUN=true)" first
rm "$ETC/default/limine"; mkdir -p "$C/illogical-impulse"; touch "$C/illogical-impulse/installed_true"
chk "end-4's dots don't count as Mainstream" "$(first)" first
mkdir "$C/mainstream"
chk "a home setup finished is no first install" "$(first)" existing
rmdir "$C/mainstream"; echo "$C/mainstream/mainstream-fetch.sh" > "$C/illogical-impulse/installed_listfile"
chk "nor when only the list of files says so" "$(first)" existing

# The default apps, the look and the login shell.
STEPS=$(lift '/^function setup_fonts(){/,/^# Optional: Limine + Snapper/p' 2.setups.sh)
STEPS="${STEPS//\/usr\/share\/applications\//$ETC/applications/}"
mkdir -p "$ETC/applications"; touch "$ETC/applications/"{chromium,org.gnome.Nautilus,org.gnome.Loupe}.desktop
person() { system "sync_google_sans_flex_systemwide() { echo sync >> '$CALLS'; }; getent() { echo t:x:1:1::/h:/usr/bin/fish; }; zsh() { :; }
  $STEPS" SUBCMD_NAME=install-setups "$@" >/dev/null; cut -d' ' -f1 "$CALLS" | sort | uniq -c | awk '{printf "%s:%s ", $2, $1}'; }
chk "a rerun leaves the default apps, the look and the shell" "$(person)" "fc-cache:1 sync:1 "
first_run=$(person MS_FIRST_INSTALL=true)
chk "a first install sets the default apps" "$(grep -c 'xdg-mime:' <<<"$first_run")" 1
chk "and the login shell" "$(grep -c 'usermod:1' <<<"$first_run")" 1
chk "and the look" "$(grep -c '^gsettings set org.gnome.desktop.interface gtk-theme' "$CALLS")" 1
chk "and no default app is set outside that" "$(grep -cE '^v (setup_default_|gsettings)' "$ROOT/sdata/subcmd-install/2.setups.sh")" 0

# The firewall.
ZONE="$ETC/firewalld/zones/MainstreamWorkstation.xml" SHIPPED_ZONE="$ROOT/sdata/firewalld/MainstreamWorkstation.xml"
zone() { system setup_firewall_zone "$@" >/dev/null; printf '%s,%s' "$(cmp -s "$ZONE" "$SHIPPED_ZONE" && echo shipped || echo own)" "$(cat "$ETC/default-zone")"; }
chk "the shipped zone's checksum is one setup knows" \
  "$(lift '/^function setup_firewall_zone(){/,/^}/p' 2.setups.sh | grep -c "$(md5sum < "$SHIPPED_ZONE" | cut -d' ' -f1)")" 1
etc; chk "a missing zone is put in and made the default" "$(zone)" "shipped,MainstreamWorkstation"
echo drop > "$ETC/default-zone"; chk "a stricter default zone stays" "$(zone)" "shipped,drop"
echo '<zone/>' > "$ZONE"; chk "a zone with closed ports stays" "$(zone)" "own,drop"
chk "and a first install over it still sets the default" "$(zone MS_FIRST_INSTALL=true)" "own,MainstreamWorkstation"

# ufw beside it.
NOTES='for n in "${MS_END_NOTES[@]}"; do echo "$n"; done'
chk "a long closing note is wrapped, not cut" "$(env -i PATH="$PATH" HOME="$HOME_DIR" LANG=C.UTF-8 REPO_ROOT="$ROOT" bash -c '
  for f in environment-variables functions presentation; do source "$REPO_ROOT/sdata/lib/$f.sh"; done
  _ms_term_width() { echo 40; }
  MS_END_NOTES=("one two three four five six seven eight nine ten" "  sudo do this"); ms_end_notes' </dev/null 2>/dev/null \
  | sed 's/\x1b\[[0-9;]*m//g; s/ *$//')" "one two three four five six seven eight"$'\n'"nine ten"$'\n'"  sudo do this"
etc; echo enabled > "$ETC/units/ufw.service"; echo 'ENABLED=yes' > "$ETC/ufw/ufw.conf"
chk "ufw that is on is named at the end" "$(system "setup_ufw; $NOTES" | grep -c 'ufw is still on')" 1
chk "and left on" "$(cat "$ETC/units/ufw.service")" enabled
chk "turned off when asked" "$(system "setup_ufw; $NOTES" MS_UFW_OFF=true | grep -c 'ufw will be off starting at the next restart') $(cat "$ETC/units/ufw.service")" "1 disabled"
chk "and never while firewalld isn't running yet" "$(grep -cE -- '--now|ufw disable' "$CALLS")" 0
etc; chk "without ufw there is nothing to say" "$(system "setup_ufw; $NOTES" | grep -c ufw)" 0

# NetworkManager.
nm() { system "setup_network_manager; $NOTES" | grep -vE '^(keepalive|visual)$'; }
etc; echo disabled > "$ETC/units/NetworkManager.service"
nm >/dev/null
chk "NetworkManager is turned on when nothing else runs the network" \
  "$(cat "$ETC/units/NetworkManager.service" "$ETC/units/NetworkManager-dispatcher.service" | tr '\n' ' ')" "enabled enabled "
chk "but not started under a live connection" "$(grep -c -- --now "$CALLS")" 0
: > "$CALLS"; nm >/dev/null; chk "one that is on is left alone" "$(grep -c '^systemctl enable' "$CALLS")" 0
etc; echo disabled > "$ETC/units/NetworkManager.service"; echo running > "$ETC/units/iwd.service"; echo enabled > "$ETC/units/systemd-networkd.service"
said=$(nm)
chk "another manager keeps the network" "$(cat "$ETC/units/NetworkManager.service")" disabled
chk "and the end says which" "$(grep -c 'your PC is using iwd and systemd-networkd\.' <<<"$said")" 1
chk "and how to switch" "$(grep -c '^  sudo systemctl' <<<"$said")" 3
touch "$ETC/chroot"; chk "in the installer's chroot too" "$(nm | grep -c 'your PC is using systemd-networkd\.')" 1
etc; chk "without the package nothing happens" "$(nm)" ""

# The pacman rule.
RULE="$ETC/sudoers.d/install-pacman-nopasswd"
etc
chk "a setup that fails takes the pacman rule with it" \
  "$(system "setup_pacman_nopasswd; [[ -f '$RULE' ]] && echo there; x false" | tr '\n' ' ')$(has "$RULE")" "there keepalive visual no"
chk "the rule also ends by itself, within hours" "$(system "setup_pacman_nopasswd; cat '$RULE'" | grep -oE 'ALL=\(ALL\) NOTAFTER=[0-9]{14}Z NOPASSWD: /usr/bin/pacman$' | tr -dc 0-9 |
  { read -r until; (( until > $(date -u +%Y%m%d%H%M%S) && until < $(date -u -d '+7 hours' +%Y%m%d%H%M%S) )) && echo yes; })" yes
chk "without an end where sudo has none" "$(system "visudo() { return 1; }; setup_pacman_nopasswd; cat '$RULE'" | head -1)" "tester ALL=(ALL) NOPASSWD: /usr/bin/pacman"
chk "a finished one removes it itself" \
  "$(system "setup_pacman_nopasswd; teardown_pacman_nopasswd; [[ -f '$RULE' ]] || echo gone" | tr '\n' ' ')$(has "$RULE")" "gone keepalive visual no"
chk "and a restart clears one a power cut left" \
  "$(grep -cxE 'r! /etc/sudoers.d/(install-pacman-nopasswd|99-mainstream-repair-active)' "$ROOT/sdata/dist-arch/mainstream-system/update-sudoers.tmpfiles")" 2

chk "nothing outside the scratch folder was asked for" "$(cat "$WORK/refused" 2>/dev/null)" ""
echo "setup-rerun: $((CASES - FAILS))/$CASES passed"
(( FAILS == 0 ))
