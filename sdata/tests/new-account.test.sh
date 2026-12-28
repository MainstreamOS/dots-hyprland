#!/usr/bin/env bash
# new-account.test.sh: a new account doesn't get launcher entries and dock pins for apps that were
# left out, nor does ./setup, where a person's own pins stay; and the release a new account starts on
# is noted and read back. Works on temporary homes, with a stand-in pacman and system folders.
# Run: bash sdata/tests/new-account.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }

mkdir -p "$W/bin" "$W/sys" "$W/flatpak"
cat > "$W/bin/pacman" <<'P'
#!/usr/bin/env bash
[[ $1 == -Qq ]] || { echo "unexpected pacman $*" >&2; exit 99; }
[[ " $FAKE_PKGS " == *" $2 "* ]]
P
chmod +x "$W/bin/pacman"; export PATH="$W/bin:$PATH"
[[ "$(command -v pacman)" == "$W/bin/pacman" ]] || { echo "pacman is not the stand-in, refusing to run"; exit 1; }
sed -e "s#/usr/share/applications#$W/sys#; s#/usr/local/share/applications#$W/none#; s#/var/lib/flatpak/exports/share/applications#$W/flatpak#g" \
    "$ROOT/sdata/lib/provision-user.sh" > "$W/lib.sh"
source "$W/lib.sh"
PROVISION_LOG="$W/log"; exec 2>"$W/err"
_pu_as() { shift; "$@"; }
_pu_home() { echo "$HOMEDIR"; }
provision_has_logged_in() { [[ -n "${LOGGED_IN:-}" ]]; }

export FAKE_PKGS
home() {  # a home as the release lays it down
    HOMEDIR="$W/home"; rm -rf -- "${HOMEDIR:?}"
    mkdir -p "$HOMEDIR"/{.local/share/applications,.config/quickshell/ii/modules/common,.config/illogical-impulse}
    cp "$ROOT/dots/.local/share/applications/"*.desktop "$HOMEDIR/.local/share/applications/"
    cp "$ROOT/dots/.config/quickshell/ii/modules/common/Config.qml" "$HOMEDIR/.config/quickshell/ii/modules/common/"
}
installed() {  # installed <packages> <system entries> <flatpak entries>
    FAKE_PKGS="$1"; rm -f "$W"/sys/* "$W"/flatpak/*
    local f; for f in $2; do : > "$W/sys/$f.desktop"; done; for f in $3; do : > "$W/flatpak/$f.desktop"; done
}
entry() { [[ -f "$HOMEDIR/.local/share/applications/$1.desktop" ]] && echo there || echo gone; }
dock() { grep -o '"[^"]*"' <(awk '/property list<string> pinnedApps: \[/{f=1; b=""} f{b=b $0} f&&/\]/{if (b ~ /"settings"/) print b; f=0}' "$HOMEDIR/.config/quickshell/ii/modules/common/Config.qml") | tr -d '"' | tr '\n' ' '; }
BASE="org.gnome.Nautilus org.gnome.TextEditor kitty org.gnome.Software"
ALL="chromium org.gnome.Nautilus org.gnome.TextEditor mpv spotify-launcher settings kitty org.gnome.Software "

home; installed "chromium mpv spotify-launcher" "chromium mpv spotify-launcher $BASE" ""
before="$(dock)"; chk default-dock "$before" "$ALL"
provision_apps someone
chk all-there "$(dock)$(entry chromium)$(entry spotify-launcher)$(entry mpv)" "${ALL}theretherethere"
home; installed "mpv" "mpv $BASE" ""
provision_apps someone
chk left-out-dock "$(dock)" "org.gnome.Nautilus org.gnome.TextEditor mpv settings kitty org.gnome.Software "
chk left-out-entries "$(entry chromium)$(entry spotify-launcher)$(entry mpv)$(entry settings)" "gonegonetherethere"
chk left-out-mode "$(stat -c %a "$HOMEDIR/.config/quickshell/ii/modules/common/Config.qml")" "$(stat -c %a "$ROOT/dots/.config/quickshell/ii/modules/common/Config.qml")"
chk left-out-only-dock "$(diff "$ROOT/dots/.config/quickshell/ii/modules/common/Config.qml" "$HOMEDIR/.config/quickshell/ii/modules/common/Config.qml" | grep -c '^>')" 3
chk left-out-logged "$(grep -c 'Removed spotify-launcher.desktop' "$W/log")" 1
# Only the Flatpak: its own entry opens it, so the native one goes and the pin stays.
home; installed "mpv" "mpv $BASE" "org.chromium.Chromium com.spotify.Client"
provision_apps someone
chk flatpak "$(dock)$(entry chromium)$(entry spotify-launcher)" "${ALL}gonegone"
home; installed "" "$BASE" ""; LOGGED_IN=1 provision_apps someone
chk used-account "$(dock)$(entry chromium)" "${ALL}there"

# ── ./setup ──
eval "$(awk '/^function prune_missing_app_entries\(\)\{/{f=1} f{print} f&&/^}/{exit}' "$ROOT/sdata/subcmd-install/3.files.sh")"
mkdir -p "$W/repo/sdata/lib"; cp "$W/lib.sh" "$W/repo/sdata/lib/provision-user.sh"
STY_YELLOW="" STY_RST=""
setup() { ( REPO_ROOT="$W/repo"; HOME="$HOMEDIR"; XDG_CONFIG_HOME="$HOMEDIR/.config"; XDG_DATA_HOME="$HOMEDIR/.local/share"; prune_missing_app_entries ) > "$W/out"; }
saved() { jq -r '.dock.pinnedApps | join(" ")' "$HOMEDIR/.config/illogical-impulse/config.json"; }
home; installed "mpv" "mpv $BASE" ""
CFG="$HOMEDIR/.config/illogical-impulse/config.json"
echo '{"bar": {"x": "é"}, "dock": {"pinnedApps": ["chromium", "my-own-app", "folder:Work", "mpv", "spotify-launcher", "settings"]}}' > "$CFG"; chmod 600 "$CFG"
setup
chk setup-pins "$(saved)" "my-own-app folder:Work mpv settings"
chk setup-rest "$(jq -c .bar "$CFG") $(stat -c %a "$CFG")" '{"x":"é"} 600'
chk setup-dock "$(dock)" "org.gnome.Nautilus org.gnome.TextEditor mpv settings kitty org.gnome.Software "
before="$(stat -c '%i %Y' "$CFG")"; setup
chk setup-again "$(stat -c '%i %Y' "$CFG")" "$before"
echo '{ not json' > "$CFG"; setup
chk setup-broken "$(<"$CFG")" '{ not json'
rm -f "$CFG"; setup
chk setup-no-config "$(ls "$HOMEDIR/.config/illogical-impulse")" ""

# ── the release an account starts on ──
note() { _pu_note_release someone "$HOMEDIR" "$(cat "$1" 2>/dev/null)"; cat "$HOMEDIR/.local/state/mainstream/dotfiles-tag" 2>/dev/null || echo none; }
home; echo 5.0.0 > "$W/tag"; chk noted "$(note "$W/tag")" 5.0.0
echo edge-1a2b3c4 > "$W/tag"; chk noted-edge "$(note "$W/tag")" edge-1a2b3c4
home; echo '5.0.0; x' > "$W/tag"; chk not-a-release "$(note "$W/tag")" none
chk no-tag-file "$(note "$W/nothing")" none
# What each reader makes of it, from its own lines: the clone's tag first, then this one, then the image's.
echo 4.1.2 > "$W/image-tag"
reader() {  # reader <script>
    local lines
    lines="$(awk '/^APPLIED_TAG=""$/{f=1} f{print} f&&/APPLIED_TAG=.*mainstream-dotfiles-tag/{exit}' "$ROOT/$1" | sed "s#/etc/mainstream-dotfiles-tag#$W/image-tag#g")"
    ( HOME="$HOMEDIR"; ORIG_HOME="$HOMEDIR"; CLONE_DIR="$HOMEDIR/clone"; MARKER="$CLONE_DIR/.updatems-applied-tag"
      run_as_user() { "$@"; }; eval "$lines"; echo "$APPLIED_TAG" )
}
facts() { HOME="$HOMEDIR" bash <(awk '/^tag=""$/{f=1} f{print} /^echo "tag=/{if (f) exit}' "$ROOT/dots/.config/quickshell/ii/scripts/update/auto-update-facts.sh" \
    | sed "s#/etc/mainstream-dotfiles-tag#$W/image-tag#g; 1i dir='$HOMEDIR/.local/state/mainstream' tagfile='$HOMEDIR/clone/.updatems-applied-tag'"); }
lyrics() { HOME="$HOMEDIR" MAINSTREAM_DOTFILES_DIR="$HOMEDIR/clone" python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); sys.dont_write_bytecode = True; import lyrics; print(lyrics._installed_version())' "$ROOT/dots/.config/quickshell/ii/scripts/lyrics"; }
readers() { echo "$(reader sdata/update/updatems) $(reader sdata/dist-arch/mainstream-system/mainstream-repair) $(facts)"; }
home; chk read-image "$(readers)" "4.1.2 4.1.2 tag=4.1.2"
echo 5.0.0 > "$W/tag"; note "$W/tag" >/dev/null; chk read-account "$(readers) $(lyrics)" "5.0.0 5.0.0 tag=5.0.0 5.0.0"
mkdir "$HOMEDIR/clone"; echo 5.0.1 > "$HOMEDIR/clone/.updatems-applied-tag"; chk read-clone "$(readers) $(lyrics)" "5.0.1 5.0.1 tag=5.0.1 5.0.1"

(( FAILS == 0 )) && echo "new-account: all $CASES cases PASS" || { echo "new-account: $FAILS of $CASES FAILED"; exit 1; }
