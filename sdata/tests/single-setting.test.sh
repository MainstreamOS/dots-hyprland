#!/usr/bin/env bash
# single-setting.test.sh: a release file that holds one setting for an app never costs a person the
# rest of their own copy, on an install, an update, and the update that first brings the rule in. An
# unattended update also keeps an edited copy of the few files people and their apps add to.
# Run: bash sdata/tests/single-setting.test.sh   (exit 0 = all green)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0 FAIL=0
chk() {
    if [[ "$2" == "$3" ]]; then PASS=$((PASS + 1)); echo "  PASS  $1"
    else FAIL=$((FAIL + 1)); echo "  FAIL  $1"; printf '        got:  %q\n        want: %q\n' "$2" "$3"; fi
}
FLAG='--password-store=gnome-libsecret'
ENVS=$'[Environment]\nGNOME_DESKTOP_SESSION_ID=this-is-deprecated'
mkdir -p "$WORK"/{bin,tmp,home,repo/dots}
ln -s "$ROOT/sdata" "$WORK/repo/sdata"
for tool in qs hyprctl systemctl systemd-run notify-send gsettings sudo pkexec run0; do
    printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/bin/$tool"; chmod +x "$WORK/bin/$tool"
done

put() {  # $1 = path under the home, $2 = the home copy or "-" for none, $3 = the release's copy
    rm -rf "$WORK/home" "$WORK/repo/dots" "$WORK/repo/.update-backups"
    mkdir -p "$WORK/home/$(dirname "$1")" "$WORK/repo/dots/$(dirname "$1")"
    [[ "$2" == - ]] || printf '%s' "$2" > "$WORK/home/$1"
    printf '%s\n' "$3" > "$WORK/repo/dots/$1"
}
run() { env -i PATH="$WORK/bin:$PATH" HOME="$WORK/home" TMPDIR="$WORK/tmp" XDG_RUNTIME_DIR="$WORK/tmp" REPO_ROOT="$WORK/repo" DRY="${DRY:-false}" RUNNER="${RUNNER:-$WORK/repo}" STOCK="${STOCK:-}" TOTAL="${TOTAL:-0}" ASK="${ASK:-false}" AUTO="${AUTO:-true}" ICONS="${ICONS:-}" bash -c "$1" bash "$2" >"$WORK/log" 2>&1 || cat "$WORK/log" >&2; cat "$WORK/home/$2" 2>/dev/null; }
update() {  # with this tree's updater, or the one in $RUNNER; $STOCK marks the home copy as never edited
    put "$@"
    run '
        FORCE_CHECK=false CHECK_PACKAGES=false DRY_RUN=$DRY VERBOSE=false SKIP_NOTICE=true
        NON_INTERACTIVE=$AUTO DEFAULT_CHOICE=8 SOURCE_ONLY=true
        source "$REPO_ROOT/sdata/lib/environment-variables.sh"
        source "$RUNNER/sdata/lib/functions.sh"
        source "$RUNNER/sdata/subcmd-exp-update/0.run.sh"
        source "$REPO_ROOT/sdata/lib/migrations.sh"
        [[ -z "$STOCK" ]] || EXP_BASE_BLOBS["dots/$1"]=" $(git hash-object --no-filters "$HOME/$1")"
        [[ "$STOCK" != */* ]] || { git -C "$REPO_ROOT" init -q; EXP_BASE_BLOBS["dots/$1"]=" $(git -C "$REPO_ROOT" hash-object -w --no-filters "$STOCK")"; }
        total_files=$TOTAL
        apply_repo_file "$REPO_ROOT/dots/$1" "$HOME/$1"' "$1"
}
older_update() { RUNNER="$WORK/older" update "$@"; }
install() {
    put "$@"
    run '
        source "$REPO_ROOT/sdata/lib/functions.sh"
        eval "$(sed -n "/^function install_file()/,/^}/p" "$REPO_ROOT/sdata/subcmd-install/3.files.sh")"
        warning_overwrite() { :; }; ask=$ASK; exec < <(echo s)
        x() { "$@"; }; cp_file() { mkdir -p "$(dirname "$2")"; cp -f "$1" "$2"; echo "$2" >> "$HOME/installed"; }
        install_file "$REPO_ROOT/dots/$1" "$HOME/$1"' "$1"
}
backups() { [[ -e "$WORK/repo/.update-backups" ]] && echo yes || echo no; }

F=.config/codium-flags.conf O=.local/share/flatpak/overrides/com.visualstudio.code
OWN=$'# mine\n--ozone-platform=x11'
FLATSEAL=$'[Context]\nfilesystems=~/Work;\n\n[Environment]\nGTK_THEME=Adwaita\n'
rules() {  # $1 = install, update or older_update
    chk "$1: a missing flags file is created" "$("$1" "$F" - "$FLAG")" "$FLAG"
    chk "$1: a missing Flatpak file is created" "$("$1" "$O" - "$ENVS")" "$ENVS"
    chk "$1: the person's flags stay and gain the setting" "$("$1" "$F" "$OWN" "$FLAG")" "$OWN"$'\n'"$FLAG"
    chk "$1: so does a file that ends in a newline" "$("$1" "$F" "$OWN"$'\n' "$FLAG")" "$OWN"$'\n'"$FLAG"
    chk "$1: an empty file gets only the setting" "$("$1" "$F" "" "$FLAG")" "$FLAG"
    chk "$1: another password store stays chosen" "$("$1" "$F" $'--password-store=kwallet6\n' "$FLAG")" "--password-store=kwallet6"
    chk "$1: a setting turned off with # stays off" "$("$1" "$F" "#$FLAG" "$FLAG")" "#$FLAG"
    chk "$1: the person's Flatpak permissions stay" "$("$1" "$O" "$FLATSEAL" "$ENVS")" "$FLATSEAL$ENVS"
    chk "$1: a variable the person removed stays removed" \
        "$("$1" "$O" $'[Context]\nunset-environment=GNOME_DESKTOP_SESSION_ID;' "$ENVS")" $'[Context]\nunset-environment=GNOME_DESKTOP_SESSION_ID;'
}
echo "=== 1. An install ==="; rules install
"install" "$F" "$OWN" "$FLAG" >/dev/null
chk "install: the person's file isn't listed as Mainstream's, so uninstalling keeps it" "$(cat "$WORK/home/installed" 2>/dev/null)" ""
chk "install: it asks first when every step is confirmed" "$(ASK=true install "$F" "$OWN" "$FLAG")" "$OWN"
mkdir -p "$WORK/home/.local/share"/{flatpak/repo,icons} "$WORK/backup"
touch "$WORK/home/.local/share"/{flatpak/repo/object,icons/mine.svg}
(cd "$ROOT" && env -i PATH="$PATH" HOME="$WORK/home" bash -c '
    source sdata/lib/environment-variables.sh; source sdata/lib/functions.sh
    eval "$(sed -n "/^function auto_backup_configs()/,/^}/p" sdata/subcmd-install/3.files.sh)"
    ask=false BACKUP_DIR="$1"; auto_backup_configs' bash "$WORK/backup/home") >/dev/null 2>&1
chk "install: the backup leaves out the Flatpak apps" "$(cd "$WORK/backup/home/.local/share" && find . -type f)" "./icons/mine.svg"
echo "=== 2. An update ==="; rules update
update "$F" "$OWN" "$FLAG" >/dev/null
chk "update: adding a line leaves no backup behind" "$(backups)" "no"
chk "update: a dry run changes nothing" "$(DRY=true update "$F" "$OWN" "$FLAG")" "$OWN"
chk "update: the camera flag doesn't cost the person their own" \
    "$(update "$F" $'--x\n--enable-features=WebRtcPipeWireCamera\n' "$FLAG")" $'--x\n--enable-features=WebRtcPipeWireCamera\n'"$FLAG"
chk "update: a file with more settings is still replaced" "$(update "$F" $'--old\n' "$FLAG"$'\n--other')" "$FLAG"$'\n--other'
chk "update: so is one with two flags on a line" "$(update "$F" $'--old\n' "$FLAG --other=1")" "$FLAG --other=1"
chk "update: and the old one is backed up" "$(backups)" "yes"
chk "update: a one-section file with two variables is still replaced" "$(update "$O" $'[Environment]\nA=1' "$ENVS"$'\nB=2')" "$ENVS"$'\nB=2'
chk "update: a copy nobody edited gets a new value" "$(STOCK=1 update "$F" "$FLAG" "--password-store=other")" "--password-store=other"
chk "update: an edited one doesn't" "$(update "$F" "$FLAG" "--password-store=other")" "$FLAG"
TOTAL=40 update "$F" "$OWN" "$FLAG" >/dev/null
chk "update: the progress line is cleared before the message" "$(tr '\r' '\n' < "$WORK/log" | grep -c '^Added --password-store')" "1"
chmod_test() { put "$F" "$OWN" "$FLAG"; chmod 600 "$WORK/home/$F"; bash -c 'source "$1/sdata/lib/functions.sh"; add_single_setting "$2" "$3"' bash "$ROOT" "$WORK/repo/dots/$F" "$WORK/home/$F" >/dev/null; stat -c %a "$WORK/home/$F"; }
chk "the file keeps its permissions" "$(chmod_test)" "600"

echo "=== 3. Files people and their apps add to ==="
cat > "$WORK/bin/gsettings" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "get org.gnome.desktop.interface icon-theme" && -n "$ICONS" ]] && echo "'$ICONS'"
STUB
cat > "$WORK/bin/kwriteconfig6" <<'STUB'
#!/usr/bin/env bash
[[ "$1 $3 $4 $5 $6" == "--file --group Icons --key Theme" ]] && sed -i "/^\[Icons\]/,/^\[/ s/^Theme=.*/Theme=$7/" "$2"
STUB
chmod +x "$WORK/bin/kwriteconfig6"
C=.config/fish/config.fish E=.config/electron-flags.conf K=.config/kdeglobals
for file in "$C" "$E" "$K"; do
    chk "update: an edited $file stays" "$(update "$file" $'theirs\n' $'new\nnew too')" "theirs"
    chk "update: with no backup of it" "$(backups)" "no"
    chk "update: and says so" "$(grep -c "Kept $WORK/home/$file: it has changes of your own" "$WORK/log")" "1"
    chk "update: a copy of $file nobody edited is replaced" "$(STOCK=1 update "$file" $'old\n' $'new\nnew too')" $'new\nnew too'
    chk "update: a missing $file is created" "$(update "$file" - $'new\nnew too')" $'new\nnew too'
    chk "update: a dry run leaves $file alone" "$(DRY=true update "$file" $'theirs\n' $'new\nnew too')" "theirs"
done
chk "update: a file beside them is still replaced" "$(update .config/fish/other.fish $'theirs\n' $'new\nnew too')" $'new\nnew too'
chk "update: a run with someone to ask still asks" "$(AUTO=false update "$C" $'theirs\n' $'new\nnew too' >/dev/null </dev/null; grep -c 'Found difference in' "$WORK/log")" "1"
CAMERA=--enable-features=WebRtcPipeWireCamera
printf -- '--old\n' > "$WORK/stock"
chk "update: the camera flag alone isn't an edit" "$(STOCK="$WORK/stock" update "$E" $'--old\n'"$CAMERA"$'\n' $'--new\n--other')" $'--new\n--other\n'"$CAMERA"
chk "update: the camera flag beside an edit is" "$(STOCK="$WORK/stock" update "$E" $'--old\n--mine\n'"$CAMERA"$'\n' $'--new\n--other')" $'--old\n--mine\n'"$CAMERA"
theirs() { printf '[General]\nColorScheme=Mine\nTheme=not-this\n\n[Icons]\nTheme=%s\n\n[KDE]\nTheme=nor-this' "$1"; }
RELEASE=$'[Icons]\nTheme=Papirus-Dark\n\n[KDE]\nSingleClick=false'
chk "update: a kept kdeglobals leaves breeze-dark for the icons in use" "$(ICONS=Papirus-Light update "$K" "$(theirs breeze-dark)" "$RELEASE")" "$(theirs Papirus-Light)"
chk "update: or for the release's when they can't be read" "$(update "$K" "$(theirs breeze-dark)" "$RELEASE")" "$(theirs Papirus-Dark)"
chk "update: icons the person picked stay" "$(ICONS=Papirus-Light update "$K" "$(theirs Tela)" "$RELEASE")" "$(theirs Tela)"
chk "update: a dry run leaves the icons alone" "$(DRY=true ICONS=Papirus-Light update "$K" "$(theirs breeze-dark)" "$RELEASE")" "$(theirs breeze-dark)"
kde() { printf '[General]\nColorScheme=%s\n\n[Colors:View]\nBackgroundNormal=%s\n\n[Icons]\nTheme=%s\n' "$@"; }
kde MaterialYouDark '#111111' breeze-dark > "$WORK/stock"
KNEW=$(kde MaterialYouDark '#111111' Papirus-Dark)
chk "update: the wallpaper's colors in kdeglobals aren't an edit, and stay" "$(STOCK="$WORK/stock" update "$K" "$(kde MaterialYouDark '#fafafa' breeze-dark)"$'\n' "$KNEW")" "$(kde MaterialYouDark '#fafafa' Papirus-Dark)"
chk "update: with no backup of it" "$(backups)" "no"
NEWCOLOR=$(kde MaterialYouDark '#222222' Papirus-Dark)
chk "update: also when the release has other colors" "$(STOCK="$WORK/stock" update "$K" "$(kde MaterialYouDark '#fafafa' breeze-dark)"$'\n' "$NEWCOLOR")" "$(kde MaterialYouDark '#fafafa' Papirus-Dark)"
chk "update: or the file is as it was shipped" "$(STOCK="$WORK/stock" update "$K" "$(cat "$WORK/stock")"$'\n' "$NEWCOLOR")" "$(kde MaterialYouDark '#111111' Papirus-Dark)"
chk "update: with no backup of that either" "$(backups)" "no"
chk "update: a release that changed nothing leaves such a file alone" "$(STOCK="$WORK/stock" update "$K" "$(kde MaterialYouDark '#fafafa' breeze-dark)"$'\n' "$(cat "$WORK/stock")"; cat "$WORK/log")" "$(kde MaterialYouDark '#fafafa' breeze-dark)"
chk "update: an edit beside those colors is one" "$(STOCK="$WORK/stock" update "$K" "$(kde MaterialYouDark '#fafafa' Tela)"$'\n' "$KNEW")" "$(kde MaterialYouDark '#fafafa' Tela)"
chk "update: so is a scheme picked in KDE's settings" "$(STOCK="$WORK/stock" update "$K" "$(kde Mine '#fafafa' Tela)"$'\n' "$KNEW")" "$(kde Mine '#fafafa' Tela)"
chk "update: an install keeps those colors too" "$(install "$K" "$(kde MaterialYouDark '#fafafa' breeze-dark)"$'\n' "$KNEW")" "$(kde MaterialYouDark '#fafafa' Papirus-Dark)"

echo "=== 4. The update that brings this in, run by the 4.1.2 updater ==="
mkdir -p "$WORK/older"
if git -C "$ROOT" archive 4.1.2 sdata/lib sdata/subcmd-exp-update 2>/dev/null | tar -x -C "$WORK/older" 2>/dev/null \
    && [[ -f "$WORK/older/sdata/subcmd-exp-update/0.run.sh" ]]; then
    rules older_update
    older_update "$F" "$OWN" "$FLAG" >/dev/null
    chk "older_update: adding a line leaves no backup behind" "$(backups)" "no"
    chk "older_update: other files are still replaced" "$(older_update "$F" $'--old\n' "$FLAG"$'\n--other')" "$FLAG"$'\n--other'
    chk "older_update: and backed up" "$(backups)" "yes"
else
    echo "  SKIP  the 4.1.2 tag isn't in this clone"
fi

echo "=== 5. What this release ships ==="
legacy="$ROOT/sdata/subcmd-install/3.files-legacy.sh"
mkdir -p "$WORK/data"
(cd "$ROOT" && XDG_DATA_HOME="$WORK/data" bash -c '
    install_file() { mkdir -p "$(dirname "$2")"; cp "$1" "$2"; }
    eval "$(sed -n "/for i in dots\/.local\/share\/flatpak/,/done/p" "$1")"' bash "$legacy")
while IFS= read -r file; do
    name="${file#"$ROOT"/dots/}"
    : > "$WORK/empty"
    bash -c 'source "$1"; add_single_setting "$2" "$3"' bash "$ROOT/sdata/lib/single-setting.sh" "$file" "$WORK/empty" >/dev/null
    chk "$name holds one setting" "$(cat "$WORK/empty")" "$(cat "$file")"
    chk "$name is in the experimental installer, which keeps the person's own" \
        "$(grep -A2 -F "from: \"dots/$name\"" "$ROOT/sdata/subcmd-install/3.files-exp.yaml" | sed -n 's/.*mode: //p')" '"skip-if-exists"'
    [[ "$name" == .config/* ]] || chk "$name is copied by the installer" "$(cat "$WORK/data/${name#.local/share/}" 2>/dev/null)" "$(cat "$file")"
done < <(printf '%s\n' "$ROOT"/dots/.local/share/flatpak/overrides/* "$ROOT"/dots/.config/{claude-desktop,codium,antigravity-ide}-flags.conf)

echo; printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
