#!/usr/bin/env bash
# pacman-setup.test.sh: where [mainstream] goes in pacman.conf, how setup's apps are marked, and
# what uninstalling removes. Works on scratch files with a stand-in pacman; needs pacman-conf.
# Run: bash sdata/tests/pacman-setup.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }
CONF="$WORK/pacman.conf"

# ── [mainstream] above Arch's repositories ──
# The script's functions, without the part that runs, on a scratch pacman.conf.
sed -e '/^\[\[ \$EUID -eq 0 \]\]/,$d' -e "s|^PACMAN_CONF=.*|PACMAN_CONF=$CONF|" \
  "$ROOT/sdata/keyring/mainstream-keyring-init" > "$WORK/keyring.sh"
grep -qx "PACMAN_CONF=$CONF" "$WORK/keyring.sh" || { echo "the scratch pacman.conf is not used, refusing to run"; exit 1; }
order() { ( source "$WORK/keyring.sh"; mainstream_first ) >"$WORK/log" 2>&1; echo $?; }
repos() { pacman-conf --config "$CONF" --repo-list | tr '\n' ' '; }
MS=$'[mainstream]\nSigLevel = Required\nServer = https://example.org/a\nServer = https://example.org/b'
write() { rm -f "$WORK"/pacman.conf*; printf '%s\n' "$1" > "$CONF"; chmod 644 "$CONF"; }
# A person's file: a repository above Arch's, one below, comments, a hold, and no blank lines in places.
OWN='# my notes
[options]
HoldPkg = pacman glibc
IgnorePkg = hyprland   # held on purpose
Architecture = auto
SigLevel = Required DatabaseOptional
#[core-testing]
#Include = /etc/pacman.d/mirrorlist

[mine-first]
SigLevel = Optional TrustAll
Server = file:///srv/first
#Server = file:///srv/old

# Arch itself
[core]
Server = https://example.org/$repo

[extra]
Server = https://example.org/$repo
[multilib]
Server = https://example.org/$repo

# built here
[custom]
SigLevel = Optional TrustAll
Server = file:///home/custompkgs'
write "$OWN"$'\n\n'"$MS"
chk "last: moved" "$(order)" 0
chk "last: right above Arch's, below the person's own" "$(repos)" "mine-first mainstream core extra multilib custom "
chk "last: every other line stays, in order" "$(diff <(printf '%s\n' "$OWN") <(grep -vxF "$MS" "$CONF") | grep -c '^<')" 0
chk "last: a comment stays with its section" "$(grep -A1 '^# Arch itself' "$CONF" | tail -1)" "[core]"
chk "last: the section moved whole" "$(grep -A3 '^\[mainstream\]' "$CONF")" "$MS"
chk "last: mode kept" "$(stat -c %a "$CONF")" 644
chk "last: a backup is kept" "$(repos >/dev/null; pacman-conf --config "$CONF.mainstream-order-bak" --repo-list | tail -1)" mainstream
before=$(cksum < "$CONF"); chk "again: rc" "$(order)" 0
chk "again: nothing changes" "$(cksum < "$CONF")" "$before"
chk "again: nothing said" "$(cat "$WORK/log")" ""

# What ./setup wrote on a stock Arch file, with multilib added after it.
write $'[options]\nArchitecture = auto\n\n[core]\nInclude = '"$WORK"$'/mirrors\n\n[extra]\nInclude = '"$WORK"$'/mirrors\n\n'"$MS"$'\n\n[multilib]\nInclude = '"$WORK/mirrors"
echo 'Server = https://example.org/$repo' > "$WORK/mirrors"
order >/dev/null
chk "setup's own" "$(repos)" "mainstream core extra multilib "

write "$MS"$'\n\n[core]\nServer = https://example.org/x'
before=$(cksum < "$CONF"); chk "the ISO's order: rc" "$(order)" 0
chk "the ISO's order stays" "$(cksum < "$CONF")" "$before"

write $'[options]\nArchitecture = auto\n[core]\nServer = https://example.org/x'
before=$(cksum < "$CONF"); chk "no [mainstream]: rc" "$(order)" 0
chk "no [mainstream]: nothing changes" "$(cksum < "$CONF")" "$before"

write $'[core]\nServer = https://example.org/x\n\n'"$(sed 's/^/#MSKEY#/' <<<"$MS")"
before=$(cksum < "$CONF"); chk "switched off for its key: try again later" "$(order)" 1
chk "switched off for its key: nothing changes" "$(cksum < "$CONF")" "$before"

write $'[core]\nServer = https://example.org/x\n\n'"$MS"; mv "$CONF" "$WORK/real.conf"; ln -s "$WORK/real.conf" "$CONF"
before=$(cksum < "$WORK/real.conf"); chk "a symlinked pacman.conf: rc" "$(order)" 3
chk "a symlinked pacman.conf stays as it is" "$(cksum < "$WORK/real.conf")" "$before"

# pacman refuses a file with the section twice, so there is no reading to compare with.
write $'[core]\nServer = https://example.org/x\n\n'"$MS"$'\n\n[core]\nServer = https://example.org/y\nBad Line ['
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/pacman-conf"; chmod +x "$WORK/pacman-conf"
before=$(cksum < "$CONF")
chk "pacman cannot read it: rc" "$(PATH="$WORK:$PATH" order)" 3
chk "pacman cannot read it: nothing changes" "$(cksum < "$CONF")" "$before"
chk "pacman cannot read it: nothing left behind" "$(ls "$WORK" | grep -c 'order-tmp')" 0
rm -f "$WORK/pacman-conf"

# ── The [arch-mact2] removal shares the section reader ──
write $'[options]\nArchitecture = auto\n\n[core]\nServer = https://example.org/x\n\n[arch-mact2]\nSigLevel = Never\nServer = https://mirror.example.org/t2\n\n# mine\n[custom]\nServer = file:///srv/c'
( source "$WORK/keyring.sh"; T2_REPO_RECORD="$WORK/t2-record"; PACMAN_CONF_BAK="$WORK/none"; remove_t2_repo ) >/dev/null 2>&1
chk "[arch-mact2] goes, the rest stays" "$(repos)$(grep -c '^# mine' "$CONF")" "core custom 1"

# ── The update marks setup's apps as installed on purpose, once ──
mkdir -p "$WORK/bin"
cat > "$WORK/bin/pacman" <<EOF
#!/usr/bin/env bash
case "\$1" in
  -Qqd) cat "$WORK/deps" ;;
  -D) echo "\$*" >> "$WORK/calls"; exit \$(cat "$WORK/rc") ;;
esac
EOF
chmod +x "$WORK/bin/pacman"
STEP=$(sed -n '/^SETUP_APPS_STAMP=/,/^# ── Firewall zone/p' "$ROOT/sdata/update/updatems-system" \
  | sed "s|^SETUP_APPS_STAMP=.*|SETUP_APPS_STAMP=$WORK/state/marked|")
[[ "$STEP" == *"$WORK/state/marked"* ]] || { echo "the step's stamp could not be moved, refusing to run"; exit 1; }
mark() { : > "$WORK/calls"; ( PATH="$WORK/bin:/usr/bin:/bin"; [[ "$(command -v pacman)" == "$WORK/bin/pacman" ]] || exit 1; set -u; REPO_DIR="$ROOT"; eval "$STEP" ) </dev/null 2>&1; }
printf '%s\n' chromium steam firefox vlc docker qt6-base chromium-widevine gtk4 > "$WORK/deps"
echo 1 > "$WORK/rc"; mark
chk "a busy pacman: tried again next time" "$([[ -e "$WORK/state/marked" ]] && echo stamped)" ""
echo 0 > "$WORK/rc"; mark
chk "default, chosen and native apps, by exact name" "$(cat "$WORK/calls")" "-D --asexplicit chromium steam firefox vlc docker"
mark; chk "once" "$(cat "$WORK/calls")" ""
rm -rf "$WORK/state"; echo qt6-base > "$WORK/deps"; mark
chk "nothing to mark" "$(cat "$WORK/calls")$([[ -e "$WORK/state/marked" ]] && echo stamped)" stamped

# ── Setup's own flags ──
INSTALL=$(sed -n '/^install-group() {/,/^}/p;/^install-mainstream-extras-optdepends() {/,/^}/p;/^install-local-pkgbuild() {/,/^}/p' "$ROOT/sdata/dist-arch/install-deps.sh")
calls() {  # $1 = function and arguments, $2 = what pacman -S answers
  ( : > "$WORK/calls"; REPO_ROOT="$ROOT" KDE_IGNORE_ARG=kate MS_INSTALL_PROFILE=custom MS_SELECTED_APPS=(firefox docker)
    STY_YELLOW="" STY_RST="" STY_RED="" STY_CYAN="" MS_INSTALL_MISSING_PACKAGES=()
    sudo() { case "$1 ${2:-}" in "pacman -S") shift; echo "$*" >> "$WORK/calls"; return "$ANSWER";; "pacman "*|"install "*) return 0;; *) echo "refused $*" >> "$WORK/calls"; return 97;; esac; }
    ANSWER=$2
    pacman() { case "$1" in -T) shift; [[ $1 == *vulkan-driver ]] || printf '%s\n' "$@"; [[ $1 == *vulkan-driver ]] ;; *) return 1 ;; esac; }
    makepkg() { :; }; makepkg_without_kde() { :; }; remove-previous-package-name() { :; }; rm() { :; }
    x() { "$@"; }; retry() { "$@"; }; _is_kde_blocked() { return 1; }; flatpak() { return 1; }
    eval "$INSTALL"; $1 ) </dev/null >/dev/null 2>&1; cat "$WORK/calls"; }
chk "chosen apps are installed on purpose" "$(calls "install-mainstream-extras-optdepends $ROOT/sdata/dist-arch/mainstream-extras --needed" 0)" "-S --needed --ignore kate firefox docker"
chk "their retries too" "$(calls "install-mainstream-extras-optdepends $ROOT/sdata/dist-arch/mainstream-extras --needed" 1 | grep -c asdeps)" 0
chk "a recipe's dependencies stay dependencies" "$(calls "install-local-pkgbuild $ROOT/sdata/dist-arch/mainstream-portal --needed" 0 | grep -c -- '--needed --asdeps ')" 1
chk "and their retries" "$(calls "install-local-pkgbuild $ROOT/sdata/dist-arch/mainstream-portal --needed" 1 | grep -vc asdeps)" 0

# ── The list of old dependencies names only what a recipe still needs ──
needed=$(for d in "$ROOT"/sdata/dist-arch/mainstream-*/; do ( cd "$d"; unset depends; source ./PKGBUILD >/dev/null 2>&1; printf '%s\n' "${depends[@]%%[<>=]*}" ); done | sort -u)
chk "previous_dependencies.conf" "$(grep -v -e '^#' -e '^$' -e '^illogical-impulse-' "$ROOT/sdata/dist-arch/previous_dependencies.conf" | grep -vxF "$needed" | tr '\n' ' ')" ""

# ── Uninstall ──
uninstall() {  # $1 = installed, then what the PC uses: keys, zsh, network, apps; "explicit" = nothing is a dependency
  ( : > "$WORK/calls"; STY_CYAN="" STY_RST=""
    INSTALLED=$1 USES=" ${*:2} "
    uses() { [[ $USES == *" $1 "* ]]; }
    pacman() { case "$1" in -Qqd) ! uses explicit ;; -Qq) grep -qxF -- "$2" <<<"$INSTALLED" ;; esac; }
    sudo() { case "$1" in test) uses keys && [[ $3 == /var/lib/sbctl/keys ]] ;; pacman) echo "$*" >> "$WORK/calls" ;; *) return 97 ;; esac; }
    getent() { local s; echo "root:x:0:0::/root:/usr/bin/bash"; for s in zsh fish; do ! uses $s || echo "me:x:1000:1000::/home/me:/usr/bin/$s"; done; }
    systemctl() { case "$*" in *NetworkManager*) uses network ;; *sddm*) uses login-screen ;; *) return 1 ;; esac; }
    # The login screen's settings, from this release unless the PC has another one.
    grep() { if [[ $* == *CompositorCommand* ]]; then ! uses other-sddm && command grep -q '^CompositorCommand=.*start-hyprland' "$ROOT/sdata/sddm/10-wayland.conf"; else command grep "$@"; fi; }
    flatpak() { ! uses apps || echo org.example.App; }
    x() { "$@"; }; v() { "$@"; }; set -e; source "$ROOT/sdata/dist-arch/uninstall-deps.sh"; echo finished >> "$WORK/calls" ) </dev/null >/dev/null 2>&1; cat "$WORK/calls"; }
ALL=$'mainstream-extras\nmainstream-system\nmainstream-gaming\nmainstream-welcome-installer\nmainstream-basic'
got=$(uninstall "$ALL")
for p in system gaming welcome-installer; do chk "uninstall: mainstream-$p goes" "$(grep -cx "pacman -Rns mainstream-$p" <<<"$got")" 1; done
chk "uninstall: extras before system" "$(grep -n -e extras -e system <<<"$got" | cut -d- -f3 | tr '\n' ' ')" "extras system "
kept() { uninstall "$ALL" "$@" | sed -n 's/^pacman -D --asexplicit //p' | tr '\n' ' '; }
chk "uninstall: everything may go when nothing uses it" "$(kept)$(tail -1 <<<"$got")" "finished"
chk "uninstall: Secure Boot keeps its signing" "$(kept keys)" "sbctl "
chk "uninstall: a login shell stays" "$(kept zsh)" "zsh "
chk "uninstall: so does fish" "$(kept fish)" "fish "
chk "uninstall: Hyprland stays for the login screen" "$(kept login-screen)" "hyprland "
chk "uninstall: but not for another one's" "$(kept login-screen other-sddm)" ""
chk "uninstall: the network stays" "$(kept network)" "networkmanager "
chk "uninstall: Flatpak stays with its apps" "$(kept apps)" "flatpak "
chk "uninstall: kept before anything goes" "$(uninstall "$ALL" keys zsh network apps | head -4 | grep -c -- --asexplicit)" 4
chk "uninstall: what was installed on purpose needs nothing" "$(kept keys zsh network apps explicit)" ""

echo "pacman-setup: $((CASES - FAILS))/$CASES passed"
(( FAILS == 0 ))
