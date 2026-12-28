#!/usr/bin/env bash
# provision-user.sh — everything a Mainstream account needs before its owner
# first logs in. Sourced, never executed.
#
# Installed to /usr/local/lib/mainstream-provision-user.sh.
#
# One implementation, two callers: the installer runs it for the account
# Calamares creates, and /usr/local/bin/user-manager runs it for an account
# made later from Settings. They used to be separate, and the Settings copy
# drifted until a new user got a desktop the installer would never have
# produced.
#
# What it deliberately does NOT do is copy anything out of another user's
# home. useradd -m seeds the new home from /etc/skel, and the running release
# is then laid over it from root's own copy, or from an administrator's clone on
# a machine that has none, read as that administrator. Copying a live home
# instead would hand the new user someone else's wallpaper and, worse, someone
# else's already-consumed first-login trigger.
#
# Set PROVISION_CJK_IME before calling to lay down the input-method glue; the
# installer does this when the chosen locale needs it.

# Everything provisioning does lands here, because the account being built is
# not the account that can watch it happen: by the time anyone notices a new
# user cannot log in, the session is gone and so is its journal. One file,
# appended to, readable afterwards.
PROVISION_LOG=/var/log/mainstream/user-provision.log

_pu_log() {
    local line
    printf -v line '%s [%s] %s' "$(date '+%Y-%m-%d %H:%M:%S')" "${PROVISION_STEP:-provision}" "$*"
    line="${line//[[:cntrl:]]/?}"
    mkdir -p "$(dirname "$PROVISION_LOG")" 2>/dev/null || true
    printf '%s\n' "$line" >> "$PROVISION_LOG" 2>/dev/null || true
    printf '%s\n' "$line" >&2
}

_pu_warn() {
    _pu_log "WARN: $*"
    # A host that has its own way of reporting hears about this as well. The
    # installer's warn appends to the install health manifest its self-check
    # reads afterwards, and a step that could not finish has to stay visible
    # there rather than only in this file.
    declare -F warn >/dev/null 2>&1 && warn "$*"
    return 0
}


# Runs a step, records how long it took and whether it worked, and never lets
# one failed step abort the rest: a home missing its font cache is worth
# finishing, and the log says what was skipped.
_pu_step() {  # $1 = label, rest = command
    local label="$1"; shift
    local start rc
    start=$(date +%s)
    PROVISION_STEP="$label"
    _pu_log "start"
    if "$@"; then rc=0; else rc=$?; fi
    local took=$(( $(date +%s) - start ))
    if [[ $rc -eq 0 ]]; then _pu_log "ok in ${took}s"
    else _pu_warn "FAILED rc=$rc after ${took}s"; PROVISION_FAILED+=" $label"; fi
    PROVISION_STEP=""
    return 0
}

# Steps whose failure leaves an account that should not be handed to anyone:
# without them the home is not the user's, has no desktop config, or will
# never run its first-login setup. A missing virtualenv or plugin is repaired
# on first login instead, so neither is grounds for refusing the account.
PROVISION_REQUIRED_STEPS="groups desktop own firstrun"

provision_home_of() {  # $1 = user
    getent passwd "$1" | cut -d: -f6
}

# The home a step may write under, or nothing. Asked again by every step that
# writes under it rather than trusted from the one that looked first: an empty
# answer aims the step at the filesystem root, and provision_dotfiles would
# then mirror a tree over it with deletions on.
_pu_home() {  # $1 = user
    local h
    h="$(provision_home_of "$1")"
    [[ -n "$h" && -d "$h" && "$h" != "/" ]] || return 1
    printf '%s\n' "$h"
}

# Writes into a home go through its owner's own permissions. Done as root, a
# link the owner left at one of these paths would aim the write at any file on
# the system, and Repair runs on homes whose owners have had every chance to
# leave one. A pipe left there would never answer, so each one has a time limit.
_pu_as() {  # $1 = user, rest = command; _PU_LIMIT = seconds it may take
    local u="$1"; shift
    timeout -k 5 "${_PU_LIMIT:-60}" setpriv --reuid="$u" --regid="$(id -g "$u")" --init-groups -- "$@"
}

# What a command prints when it runs as an account. Root has limits of its own here, since the
# account can get at the other end of this pipe. Fails when the output was cut short.
_pu_read_as() {  # $1 = user  $2 = most bytes  $3 = seconds, rest = command
    local u="$1" most="$2" secs="$3" rc=0 cut=0 fd pid; shift 3
    exec {fd}< <(_PU_LIMIT="$secs" _pu_as "$u" "$@" </dev/null 2>/dev/null)
    pid=$!
    timeout -k 2 "$((secs + 5))" head -c "$most" <&"$fd" || cut=$?
    exec {fd}<&-
    wait "$pid" || rc=$?
    (( rc == 0 && cut == 0 ))
}

# The start of a small file in a home, read as the account.
_pu_head_as() {  # $1 = user  $2 = file
    _pu_read_as "$1" 512 10 sh -c '[ -f "$1" ] && head -c 512 -- "$1"' sh "$2"
}

# Copies a file of root's its new owner may not be able to reach. cat reads it, since a
# command running as the owner cannot open a /dev/stdin that belongs to root.
_pu_copy_as() {  # $1 = user  $2 = source  $3 = destination  $4 = mode
    _pu_as "$1" sh -c 'rm -f -- "$1" && cat > "$1" && chmod "$2" -- "$1"' sh "$3" "$4" < "$2"
}

# Whether a Lua file already sets something up. The shipped custom files carry
# the same lines commented out as examples, and those must not count.
_pu_lua_has() {  # $1 = user  $2 = text  $3 = file
    _pu_as "$1" grep -qE -- "^[[:space:]]*[^-[:space:]].*$2" "$3" 2>/dev/null
}

# Gives a home to its owner. A drive or network share mounted inside it, a
# second disk for games say, is not part of the account: its ownership is
# somebody's decision, and chown on a network share fails and would fail the
# whole step.
_pu_own_home() {  # $1 = user
    local u="$1" home mp
    local -a prune=()
    home="$(_pu_home "$u")" || return 1
    while IFS= read -r mp; do
        [[ "$mp" == "$home"/* ]] && prune+=( -path "$mp" -prune -o )
    done < <(findmnt -J -o TARGET 2>/dev/null | jq -r '.. | .target? // empty' 2>/dev/null)
    # Run inside each folder on bare names, so one swapped for a link midway
    # cannot aim chown elsewhere. Only what is not theirs, as that is slow.
    find "$home" "${prune[@]}" \( ! -user "$u" -o ! -gid "$(id -g "$u")" \) \
        -execdir chown -h "$u:" {} +
}

# The per-machine parts of a home: built rather than copied. The virtualenv
# records absolute paths, the plugin binaries carry a build stamp good for one
# compositor version, and the greeted marker decides whether the welcome
# screen appears. build.sh leaves the same set out when it seeds the image.
PROVISION_SKEL_EXCLUDES=(
    '/.bash_profile'
    '/.bashrc'
    '/.bash_logout'
    '/.zshrc'
    '/.profile'
    '/.config/gtk-3.0/settings.ini'
    '/.config/gtk-4.0/settings.ini'
    '/.local/share/hyprland/plugins/'
    '/.local/share/icons/hicolor/scalable/apps/auto-drive-mount.svg'
    '/.local/share/quickshell/sdata/uv/'
    '/.local/state/quickshell/.venv/'
    '/.local/state/quickshell/user/first_run.txt'
)

# Test and bytecode paths that nothing in a home runs. Hide rules, so they are
# never copied and --delete removes any stale copies.
PROVISION_DEV_HIDES=(
    '*/tests/'
    '__pycache__/'
    '*.pyc'
)

# skel is what the next account is seeded from. An empty exclusion list would
# mirror the tree over it with deletions and nothing held back, taking the
# pre-baked virtualenv and the plugin binaries with it, so that returns 2
# without touching skel.
provision_refresh_skel() {  # $1 = dotfiles tree, one only root can change
    local ex args=()
    for ex in "${PROVISION_SKEL_EXCLUDES[@]+"${PROVISION_SKEL_EXCLUDES[@]}"}"; do args+=( --exclude="$ex" ); done
    (( ${#args[@]} )) || return 2
    for ex in "${PROVISION_DEV_HIDES[@]+"${PROVISION_DEV_HIDES[@]}"}"; do args+=( --filter="H $ex" ); done
    rsync -a --delete "${args[@]}" "$1/" /etc/skel/ >/dev/null 2>&1 || return 1
    chown -R root:root /etc/skel 2>/dev/null || true
}

# Root's own copy of the release, which the system half of an update installs from, and the
# commit it installed last.
_PU_RELEASE=/var/lib/mainstream/update/dots-hyprland
_PU_RELEASE_STAMP=/var/lib/mainstream/update/system-commit

_pu_git() {
    env -i PATH=/usr/bin:/bin HOME=/root LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 \
        git -c core.hooksPath=/dev/null -C "$_PU_RELEASE" "$@" 2>/dev/null
}

# The name of the release in root's own copy, or a failure when that is not what this PC runs:
# an update may have stopped halfway through it, or ./setup installed another release since.
_pu_own_release() {
    local head stamp="" changed pair tag
    [[ -d "$_PU_RELEASE/.git" && ! -L "$_PU_RELEASE" && "$(stat -c %u "$_PU_RELEASE" 2>/dev/null)" == 0 ]] || return 1
    [[ -f "$_PU_RELEASE/dots/.config/quickshell/ii/shell.qml" && ! -e "$_PU_RELEASE/.git/index.lock" ]] || return 1
    [[ -r "$_PU_RELEASE_STAMP" ]] && read -r stamp < "$_PU_RELEASE_STAMP"
    head="$(_pu_git rev-parse -q --verify 'HEAD^{commit}')" || return 1
    [[ "$stamp" == "$head" ]] || return 1
    changed="$(_pu_git status --porcelain -- dots)" && [[ -z "$changed" ]] || return 1
    for pair in sdata/lib/provision-user.sh:lib/mainstream-provision-user.sh sdata/polkit/user-manager:bin/user-manager \
                sdata/update/updatems-system:bin/updatems-system sdata/update/updatems:bin/updatems; do
        cmp -s "$_PU_RELEASE/${pair%%:*}" "/usr/local/${pair#*:}" || return 1
    done
    tag="$(_pu_git tag --points-at HEAD | grep -E '^[0-9]{1,2}\.[0-9]+\.[0-9]+$' | sort -V | tail -n1 || true)"
    printf '%s\n' "${tag:-edge-$(_pu_git rev-parse --short HEAD)}"
}

# An account that could already change the system, so what its home holds may go into another's.
_pu_is_admin() {  # $1 = user
    local uid
    uid="$(id -u "$1" 2>/dev/null)" || return 1
    (( uid == 0 )) && return 0
    (( uid >= 1000 && uid < 65534 )) && [[ " $(id -nG "$1" 2>/dev/null) " == *" wheel "* ]]
}

# The administrators whose homes may be read, as "user<TAB>home" lines. The one who asked for
# this comes first: theirs is what this machine has been updating from, and naming it makes the
# answer the same every time instead of whichever home happens to sort first. A home's own folder
# names its account, since only root can put another in its place.
_pu_admin_homes() {
    local caller home uid name
    caller="$(id -un "${PKEXEC_UID:-}" 2>/dev/null || true)"
    if [[ -n "$caller" ]] && _pu_is_admin "$caller"; then
        printf '%s\t%s\n' "$caller" "$(provision_home_of "$caller")"
    fi
    for home in /home/*; do
        [[ -d "$home" ]] || continue
        uid="$(stat -Lc %u -- "$home" 2>/dev/null)" && (( uid >= 1000 )) || continue
        name="$(id -un "$uid" 2>/dev/null)" && [[ "$name" != "$caller" ]] && _pu_is_admin "$name" || continue
        printf '%s\t%s\n' "$name" "$home"
    done
}

# When the clone in a folder was last updated, or a failure when it holds no usable one: a link,
# or a tree others can write, is how a checkout that looks like a release turns into something else.
_pu_clone_time() {  # $1 = user to read it as  $2 = clone
    _pu_read_as "$1" 32 20 sh -c '[ -f "$1/dots/.config/quickshell/ii/shell.qml" ] \
        && [ -n "$(find -P "$1" -maxdepth 0 -type d \( -user 0 -o -user "$(id -u)" \) ! -perm /022)" ] \
        && { stat -c %Y -- "$1/.git" || echo 0; }' sh "$2"
}

# The clone updatems keeps current in an administrator's home, for a PC with no copy of root's:
# one installed from the image that has not had an update yet. Prints "user<TAB>dots folder".
_pu_find_clone() {
    local name home d t best="" best_time=-1 owner caller
    if [[ -n "${MAINSTREAM_DOTS_DIR:-}" ]]; then
        owner="$(stat -c %U -- "$MAINSTREAM_DOTS_DIR" 2>/dev/null || true)"
        # Named by its owner, so only a path nobody but root can change may name root.
        if [[ "$owner" != root ]] || _pu_root_path "$MAINSTREAM_DOTS_DIR"; then
            if _pu_is_admin "$owner" && _pu_read_as "$owner" 1 20 sh -c '[ -f "$1/.config/quickshell/ii/shell.qml" ] \
                && [ -n "$(find -P "$1" -maxdepth 0 -type d ! -perm /022)" ]' sh "$MAINSTREAM_DOTS_DIR"; then
                printf '%s\t%s\n' "$owner" "$MAINSTREAM_DOTS_DIR"
                return 0
            fi
        fi
        _pu_warn "MAINSTREAM_DOTS_DIR is not a usable dotfiles tree, ignoring it"
    fi
    caller="$(id -un "${PKEXEC_UID:-}" 2>/dev/null || true)"
    while IFS=$'\t' read -r name home; do
        d="$home/.cache/dots-hyprland"
        t="$(_pu_clone_time "$name" "$d")" && [[ "$t" =~ ^[0-9]{1,12}$ ]] || continue
        (( 10#$t > best_time )) && best="$name"$'\t'"$d/dots" best_time=$((10#$t))
        [[ "$name" != "$caller" ]] || break
    done < <(_pu_admin_homes; printf 'root\t/root\n')
    [[ -n "$best" ]] || return 1
    printf '%s\n' "$best"
}

# Whether only root can change where a path leads.
_pu_root_path() {  # $1 = path
    local p
    p="$(realpath -e -- "$1" 2>/dev/null)" && [[ "$p" == "$1" ]] || return 1
    while :; do
        [[ "$(stat -c %u -- "$p")" == 0 && $(( 8#$(stat -c %a -- "$p") & 8#022 )) -eq 0 ]] || return 1
        [[ "$p" != / ]] || return 0
        p="$(dirname -- "$p")"
    done
}

# Unpacks a tar stream an account made into an empty folder of root's. Only plain files, folders
# and links that stay inside come out, with the modes a checkout has.
_PU_UNPACK='
import os, shutil, sys, tarfile
os.umask(0o022)
dest, left, folders, count = sys.argv[1], 512 << 20, {""}, 0
tar = tarfile.open(fileobj=sys.stdin.buffer, mode="r|")
for m in tar:
    parts = [p for p in m.name.split("/") if p != "."]
    path, count = "/".join(parts), count + 1
    if not parts and m.isdir():
        continue
    folder = "/".join(parts[:-1])
    if count > 100000 or not parts or ".." in parts or "" in parts or folder not in folders:
        sys.exit(1)
    out = os.path.join(dest, path)
    if m.isdir():
        os.mkdir(out)
        folders.add(path)
    elif m.type in (tarfile.REGTYPE, tarfile.AREGTYPE) and not m.issparse():
        left -= m.size
        if left < 0:
            sys.exit(1)
        with open(out, "xb") as f:
            shutil.copyfileobj(tar.extractfile(m), f)
        os.chmod(out, 0o755 if m.mode & 0o100 else 0o644)
        os.utime(out, (m.mtime, m.mtime))
    elif m.issym():
        to = [p for p in m.linkname.split("/") if p != "."]
        up = 0
        while up < len(to) and to[up] == "..":
            up += 1
        if "" not in to and ".." not in to[up:] and up < len(parts):
            os.symlink(m.linkname, out)
'

# Puts the release this PC runs where root and the account being set up can read it and no
# account can change it, and says where and which release it is.
_pu_get_release() {  # $1 = folder of root's to unpack in; sets _PU_SRC and _PU_TAG
    local found reader tree
    local -a rc
    _PU_SRC="" _PU_TAG=""
    if _PU_TAG="$(_pu_own_release)"; then
        _PU_SRC="$_PU_RELEASE/dots"
        return 0
    fi
    _PU_TAG=""
    found="$(_pu_find_clone)" || return 1
    IFS=$'\t' read -r reader tree <<< "$found"
    mkdir -m 755 -- "$1/dots" || return 2
    _pu_log "reading $tree as $reader"
    # Hard links are stored as the files they are, since the unpacking takes no links to files.
    _pu_read_as "$reader" $((1 << 30)) 600 tar --hard-dereference --format=posix -C "$tree" -cf - . \
        | python3 -I -c "$_PU_UNPACK" "$1/dots" 2>/dev/null
    rc=("${PIPESTATUS[@]}")
    if (( rc[0] || rc[1] )) || [[ ! -f "$1/dots/.config/quickshell/ii/shell.qml" ]]; then
        _pu_warn "could not read the dotfiles in $tree"
        return 2
    fi
    _PU_TAG="$(_pu_head_as "$reader" "$(dirname -- "$tree")/.updatems-applied-tag" || true)"
    _PU_SRC="$1/dots"
}

# A home seeded from skel is only as current as the day the machine was
# installed: an older bar layout, plugins built for a compositor that has since
# moved on, and none of the fixes in between. Laying the running release over
# it means someone added today gets today's desktop on a machine of any age.
#
# Only for an account whose owner has never finished a first login. Over a home
# in use this would overwrite the settings its owner had chosen.
# Whether anyone has ever opened a session as this account. A repair run must
# not lay the release over a home in use, and when the answer cannot be read
# the cautious reading is the one that leaves the home alone.
provision_has_logged_in() {  # $1 = user
    local row
    if command -v lastlog2 >/dev/null 2>&1; then
        # lastlog2 prints a row for the account either way, and says so in
        # words, so the row's presence answers nothing: only its content does.
        row="$(lastlog2 -u "$1" 2>/dev/null | awk -v u="$1" '$1 == u')"
        [[ -n "$row" ]] || return 1
        [[ "$row" == *"Never logged in"* ]] && return 1
        return 0
    fi
    if command -v last >/dev/null 2>&1; then
        # Compared as a whole field rather than matched as a pattern, since a
        # login name may end in the dollar sign useradd allows.
        last -w -n1 "$1" 2>/dev/null | awk -v u="$1" '$1 == u {found=1} END {exit !found}' && return 0
        return 1
    fi
    return 0
}

# Which release a home was laid down from, for the update check. Outside the account's clone folder:
# git makes no clone in a folder that already holds a file.
_pu_note_release() {  # $1 = user  $2 = home  $3 = the release
    local tag="${3%%$'\n'*}"
    [[ "$tag" =~ ^([0-9]{1,2}\.[0-9]+\.[0-9]+|edge-[0-9a-f]{7,40})$ ]] || return 0
    _pu_as "$1" sh -c 'mkdir -p -- "$1" && printf "%s\n" "$2" > "$1/dotfiles-tag"' sh "$2/.local/state/mainstream" "$tag" \
        || _pu_warn "could not note that $1 starts on $tag"
}

provision_dotfiles() {  # $1 = user  $2 = "fresh" when the account was just created
    local u="$1" fresh="${2:-}" home stage rc=0
    home="$(_pu_home "$u")" || { _pu_warn "no home for $u"; return 1; }
    if [[ "$fresh" != fresh && "${PROVISION_FORCE_DOTFILES:-0}" != 1 ]] \
       && provision_has_logged_in "$u"; then
        _pu_log "$u has been logged into; leaving its settings alone"
        return 0
    fi
    command -v rsync >/dev/null 2>&1 || { _pu_warn "rsync is missing; the home stays as skel left it"; return 0; }
    stage="$(mktemp -d /var/tmp/mainstream-dotfiles.XXXXXX)" || { _pu_warn "no room to unpack the dotfiles"; return 1; }
    _pu_lay_dotfiles "$u" "$home" "$fresh" "$stage" || rc=$?
    rm -rf -- "$stage"
    return "$rc"
}

_pu_lay_dotfiles() {  # $1 = user  $2 = home  $3 = "fresh" or empty  $4 = folder of root's to unpack in
    local u="$1" home="$2" fresh="$3" ex rc=0 args=()
    # The account reads what is unpacked here, and nobody else has to.
    chgrp "$(id -g "$u")" "$4" && chmod 710 "$4" || return 1
    _pu_get_release "$4" || rc=$?
    if (( rc == 1 )); then
        _pu_warn "no dotfiles clone on this machine; the home stays as skel left it"
        # The system half of an update brings skel along.
        [[ "$fresh" != fresh ]] || _pu_note_release "$u" "$home" "$(cat /var/lib/mainstream/system-applied-tag 2>/dev/null)"
        return 0
    fi
    (( rc == 0 )) || return 1
    for ex in "${PROVISION_SKEL_EXCLUDES[@]}"; do args+=( --exclude="$ex" ); done
    for ex in "${PROVISION_DEV_HIDES[@]+"${PROVISION_DEV_HIDES[@]}"}"; do args+=( --filter="H $ex" ); done

    # A home that useradd seeded moments ago holds nothing but skel's copy of
    # it, so a file skel has and the release does not is stale rather than the
    # owner's, and deleting it is what makes the account match the release
    # exactly. Excluded paths are protected from the delete, which is what
    # keeps the virtualenv and the plugin binaries. Any other home keeps
    # everything it has.
    if [[ "$fresh" == fresh ]] && ! provision_has_logged_in "$u"; then
        args+=( --delete )
        _pu_log "new account, so anything skel left behind goes too"
    fi

    _pu_log "laying $_PU_SRC over $home"
    # Written as the account, which has to hold the home first: one kept from an
    # earlier account of this name is still closed to everyone but root.
    _pu_own_home "$u"
    # The file list goes nowhere: a delete that stops at an excluded path says
    # so on stdout, which is expected here and is not worth the noise. Real
    # trouble still arrives on stderr and in the exit code. The cd is for rsync,
    # which stops when the account can't enter the folder it is started in.
    ( cd / && _PU_LIMIT=1800 _pu_as "$u" rsync -a --no-owner --no-group "${args[@]}" "$_PU_SRC/" "$home/" ) >/dev/null \
        || { _pu_warn "could not lay the dotfiles over $home"; return 1; }
    _pu_own_home "$u"
    _pu_note_release "$u" "$home" "$_PU_TAG"

    # skel is what the next account is seeded from, so bring it along rather
    # than leaving the next user to land in the same place.
    if provision_refresh_skel "$_PU_SRC"; then
        _pu_log "/etc/skel refreshed to match"
    else
        _pu_warn "could not refresh /etc/skel"
    fi
}

# Groups the desktop cannot work without: video and render for the GPU, i2c
# for external-monitor brightness over DDC/CI, input for the virtual input
# devices, and the rest for sound, networking, printing and removable media.
# sambashare, where mainstream-system has created it, is what lets the account
# share folders from Files: a session that starts in it can write the usershare
# directory without the extra access the Sharing page grants a running one.
# gamemode, where GameMode is installed, is the only group its polkit rules let
# change the CPU governor and game priorities; outside it GameMode does little
# more than keep the screen awake.
# wheel is not among them, because being an administrator is a choice someone
# makes about an account rather than part of setting one up.
provision_groups() {  # $1 = user
    local u="$1" g
    id "$u" >/dev/null 2>&1 || { _pu_warn "no such user: $u"; return 1; }
    for g in render video i2c; do groupadd -f "$g"; done
    for g in network audio video input power storage lp optical render i2c sambashare gamemode; do
        getent group "$g" >/dev/null 2>&1 && usermod -aG "$g" "$u" || true
    done
    # Administrator is the caller's decision, not a consequence of being set
    # up: granting it here would make the Accounts page's own switch mean
    # nothing and would quietly promote a standard account on every repair.
    # The installer's first account sets PROVISION_ADMIN; Settings uses the
    # set-admin subcommand.
    if [[ "${PROVISION_ADMIN:-0}" == 1 ]] && getent group wheel >/dev/null 2>&1; then
        usermod -aG wheel "$u" || true
        _pu_log "granted administrator"
    fi
    # ddcutil reaches an external monitor's brightness over the DDC/CI bus,
    # which needs the i2c-dev module present from boot.
    echo i2c-dev > /etc/modules-load.d/i2c-dev.conf
    # A first-time default, like the ones in provision_desktop: someone who
    # has used the account may have picked another shell.
    if [[ -x /usr/bin/zsh ]] && ! provision_has_logged_in "$u"; then
        _pu_log "Setting default shell to Zsh for $u..."
        chsh -s /usr/bin/zsh "$u" >/dev/null 2>&1 || _pu_warn "could not change the shell for $u"
    fi
}

# A virtualenv records absolute paths through its bin/ scripts and
# pyvenv.cfg, and skel's carries a placeholder rather than any real home, so
# it has to be rewritten per account. uv puts that path on line 2 of a
# console script, which is why this cannot be anchored to the shebang.
provision_venv() {  # $1 = user
    local u="$1" home venv target_ver baked_ver
    home="$(_pu_home "$u")" || { _pu_warn "no home for $u"; return 1; }
    venv="$home/.local/state/quickshell/.venv"
    [[ -d "$venv" ]] || return 0
    # Rewritten or deleted below, so it has to be the folder it looks like
    # rather than a link to somewhere else.
    if [[ -L "$venv" || "$(realpath -e -- "$venv" 2>/dev/null)" != "$(realpath -e -- "$home" 2>/dev/null)/.local/state/quickshell/.venv" ]]; then
        _pu_warn "the Python environment of $u goes through a link, leaving it alone"
        return 0
    fi

    # The cd is for find, which runs sed from the directory it was started in,
    # and the owner cannot enter the one this was called from.
    if [[ -r /usr/local/lib/mainstream-venv-common.sh ]]; then
        _PU_LIMIT=600 _pu_as "$u" bash -c 'cd / && source /usr/local/lib/mainstream-venv-common.sh && repair_venv_paths "$1"' bash "$venv" \
            || _pu_warn "venv: could not repair the paths in $venv"
    fi

    # A venv built against a Python that has since moved on cannot be
    # repaired by rewriting paths, so it is thrown away and first-login
    # rebuilds it rather than leaving a subtly broken one in place.
    target_ver="$(/usr/bin/python3.12 -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || true)"
    # Read as the owner, since the file is theirs to point at anything and its
    # content goes into the log.
    baked_ver="$(_pu_head_as "$u" "$venv/.python-version" || true)"
    # An interpreter that is not there at all is the other way this venv goes
    # stale, and it reads as an empty version rather than a different one.
    if [[ -z "$target_ver" || ( -n "$baked_ver" && "$baked_ver" != "$target_ver" ) ]]; then
        # First login builds a new one, but only for an account nobody has
        # used yet; an established home would be left with none at all.
        if provision_has_logged_in "$u"; then
            _pu_warn "venv: $venv was built for Python ${baked_ver:-?} and this machine has ${target_ver:-none}; run Update or Repair Install to rebuild it"
            return 0
        fi
        _pu_warn "venv: $venv does not match Python ${target_ver:-3.12}, leaving it to first login to rebuild"
        _PU_LIMIT=600 _pu_as "$u" rm -rf -- "$venv"
        return 0
    fi
}

# Two gates stand between a new account and a themed desktop. first_run.txt
# ships inside skel already written, which tells the shell it has greeted
# this user; removing it lets the shell generate colors on its own if the
# script below never runs. The marker is what dotfiles-first-login checks
# before it will do anything at all.
provision_first_run() {  # $1 = user
    local u="$1" home
    home="$(_pu_home "$u")" || { _pu_warn "no home for $u"; return 1; }
    # Only an account that has never logged in gets the marker. Re-arming it on
    # an established home makes the next login run first-login setup again,
    # which ends by deleting the dotfiles directory it thinks it created, and
    # that is $HOME/dots-hyprland for anyone who followed upstream's README.
    if provision_has_logged_in "$u"; then
        _pu_log "first run: $u has logged in before, leaving the marker alone"
        return 0
    fi
    _pu_as "$u" rm -f -- "$home/.local/state/quickshell/user/first_run.txt"
    _pu_as "$u" touch "$home/.dotfiles-pending-user-setup"
}

# Fetches a pair built for one Hyprland into a folder of root's and says where it is from. An
# administrator's is read as them, since they can swap either file for a link at any moment.
_pu_fetch_plugin() {  # $1 = plugin file  $2 = Hyprland version  $3 = folder of root's  $4 = account it is for
    local so="$1" want="$2" out="$3/$1" own="" name home dir stamp
    case "$so" in
        hyprbars.so) own=/var/cache/hyprbars/src/hyprbars/hyprbars.so ;;
        scrolloverview.so) own=/var/cache/scrolloverview/src/scrolloverview.so ;;
    esac
    # A rebuild drops the stamp before it touches the plugin, so one still there after the copy fits it.
    if [[ -n "$own" && "$(head -n1 "$own.builtfor" 2>/dev/null)" == "$want" ]] \
       && cp -- "$own" "$out" 2>/dev/null && cp -- "$own.builtfor" "$out.builtfor" 2>/dev/null \
       && [[ -s "$out" ]] && cmp -s "$own.builtfor" "$out.builtfor"; then
        printf '%s\n' "$own"
        return 0
    fi
    while IFS=$'\t' read -r name home; do
        [[ "$name" != "$4" ]] || continue
        dir="$home/.local/share/hyprland/plugins"
        # A folder others can write could hold anyone's plugin.
        _pu_read_as "$name" 512 10 sh -c '[ -n "$(find -P "$1" -maxdepth 0 -type d ! -perm /022)" ] && [ ! -L "$1/$2" ] \
            && [ ! -L "$1/$2.builtfor" ] && [ -f "$1/$2.builtfor" ] && head -c 512 -- "$1/$2.builtfor"' \
            sh "$dir" "$so" > "$out.builtfor" || continue
        stamp="$(head -n1 "$out.builtfor" | tr -d '\0')"
        [[ "$stamp" == "$want" ]] || continue
        _pu_read_as "$name" $(((64 << 20) + 1)) 60 sh -c '[ -f "$1" ] && cat -- "$1"' sh "$dir/$so" > "$out" || continue
        [[ -s "$out" && $(stat -c %s "$out") -le $((64 << 20)) ]] || continue
        printf '%s\n' "$dir/$so"
        return 0
    done < <(_pu_admin_homes)
    return 1
}

# The plugins in an account's folder, under the name they load by: the login check or a failed
# rebuild may have set one aside.
_pu_plugin_names() {  # $1 = user  $2 = folder
    _pu_read_as "$1" 65536 20 find -P "$2/" -maxdepth 1 ! -name $'*\n*' \( -name '[A-Za-z0-9_]*.so' -o -name '[A-Za-z0-9_]*.so.stale' \) \
        -printf '%f\n' | sed 's/\.stale$//' | sort -u
}

# Hyprland refuses a plugin whose .builtfor stamp does not name the Hyprland
# it is loading into, and an unstamped .so counts as unknown provenance. A home
# seeded from a skel older than the installed compositor therefore gets plugins
# that stop the session starting at all, which presents as being bounced back
# to the login screen with nothing to read.
#
# A matching pair is copied from root's own build or an account that already has
# one. Where none exists the plugin is set aside rather than left in place: a
# desktop without title bars is a far better outcome than an account nobody can
# log in to.
provision_plugins() {  # $1 = user
    local u="$1" home want dir so name stamp found stage unit
    local -a names
    home="$(_pu_home "$u")" || { _pu_warn "no home for $u"; return 1; }
    dir="$home/.local/share/hyprland/plugins"
    [[ -d "$dir" ]] || { _pu_log "no plugin directory, nothing to check"; return 0; }
    if [[ "$(realpath -e -- "$dir" 2>/dev/null)" != "$(realpath -e -- "$home" 2>/dev/null)/.local/share/hyprland/plugins" ]]; then
        _pu_warn "the plugin folder of $u goes through a link, leaving it alone"
        return 0
    fi

    # Judged exactly the way plugins.lua judges it at login: the first line of
    # each file, from the same version file the guard reads. A stamp carries
    # the source commit on its second line, so comparing whole files never
    # matches and every plugin looks stale.
    want="$(head -n1 /var/lib/hyprland-plugins/hyprland-version 2>/dev/null || true)"
    [[ -n "$want" ]] || want="$(pacman -Q hyprland 2>/dev/null | awk '{print $2}')"
    if [[ -z "$want" ]]; then
        _pu_log "no recorded hyprland version, leaving plugins alone"
        return 0
    fi
    _pu_log "hyprland is $want"

    stage="$(mktemp -d)" || return 1
    mapfile -t names < <(_pu_plugin_names "$u" "$dir")
    for name in "${names[@]}"; do
        so="$dir/$name"
        # Read as the owner, since the stamp is theirs to point at anything and
        # its first line goes into the log.
        stamp="$(_pu_head_as "$u" "$so.builtfor" 2>/dev/null || true)"
        stamp="${stamp%%$'\n'*}"
        if [[ "$stamp" == "$want" ]]; then
            _pu_log "$name: stamped $stamp, keeping"
            continue
        fi
        _pu_log "$name: stamp is ${stamp:-absent}, wanted $want"
        # Kept under this name, since a rebuild only looks at accounts that have one or the other.
        [[ ! -e "$so" ]] || _pu_as "$u" mv -fT -- "$so" "$so.stale"
        found="$(_pu_fetch_plugin "$name" "$want" "$stage" "$u" || true)"
        if [[ -n "$found" ]]; then
            if _pu_copy_as "$u" "$stage/$name" "$so" 755 && _pu_copy_as "$u" "$stage/$name.builtfor" "$so.builtfor" 644; then
                # Gone means the login check set the new build aside before its stamp was written.
                [[ ! -e "$so" ]] || _pu_as "$u" rm -f -- "$so.stale"
                _pu_log "$name: replaced from $found"
                continue
            fi
            _pu_as "$u" rm -f -- "$so" "$so.builtfor"
            _pu_warn "$name: could not be replaced from $found, removed so the session can start"
        else
            _pu_log "$name: no matching build anywhere, set aside so the session can start"
        fi
        # Ask the rebuild that owns this plugin to run now rather than leaving
        # the account without it until the timer's next daily tick. Started
        # without blocking, because that rebuild clones and compiles and an
        # account should not be held open for minutes waiting on it.
        unit="${name%.so}-rebuild.service"
        if command -v systemctl >/dev/null 2>&1 && systemctl cat "$unit" >/dev/null 2>&1; then
            systemctl start --no-block "$unit" 2>/dev/null \
                && _pu_log "$unit asked to rebuild it" \
                || _pu_warn "could not ask $unit to run"
        fi
    done
    rm -rf -- "$stage"
}

provision_desktop() {  # $1 = user
    local u="$1" home
    home="$(_pu_home "$u")" || { _pu_warn "no home for $u"; return 1; }
    # Everything below is declared here because this file is sourced into
    # other scripts: a name left global would reach into whatever sourced it.
    local _cjk_ime="${PROVISION_CJK_IME:-}" _kb=""
    local _ime_env _ime_execs _ime_profile _ime_layout _gtkv _gtkini mime
    local EXECS_LUA SYSTEMD_USER_DIR AUTOSTART_DIR
    local IMAGE_TYPES VIDEO_TYPES AUDIO_TYPES TEXT_TYPES WEB_TYPES DOCUMENT_TYPES
    local _lang _gs_script _gs_err _gs_line

    # The console keymap, read here rather than passed in: the variable that
    # used to carry it belonged to the installer.
    _kb="$(grep -oP 'XkbLayout"?\s+"\K[^"]+' /etc/X11/xorg.conf.d/00-keyboard.conf 2>/dev/null | head -1 || true)"
    [[ -n "$_kb" ]] || _kb="$(grep -oP '^KEYMAP=\K.*' /etc/vconsole.conf 2>/dev/null | tr -d '"' | head -1 || true)"

    # Worked out from the machine when the caller did not say. The installer
    # names the engine it chose for the first account; nothing else knew to,
    # so a second account on a Japanese, Korean or Chinese machine was left
    # unable to type its own language while the first one could.
    if [[ -z "$_cjk_ime" ]]; then
        _lang="$(grep -oP '^LANG=\K.*' /etc/locale.conf 2>/dev/null | tr -d '"')"
        case "$_lang" in
            ja_*) _cjk_ime=mozc ;;
            ko_*) _cjk_ime=hangul ;;
            zh_*) _cjk_ime=pinyin ;;
        esac
        [[ -n "$_cjk_ime" ]] || case "$_kb" in
            jp*) _cjk_ime=mozc ;;
            kr*) _cjk_ime=hangul ;;
            cn*) _cjk_ime=pinyin ;;
        esac
    fi
    # An install that does not use CJK has had the whole stack removed, so
    # there is nothing for this to configure.
    if [[ -n "$_cjk_ime" ]] && ! command -v fcitx5 >/dev/null 2>&1; then
        _pu_log "no fcitx5 on this machine, leaving the $_cjk_ime input method alone"
        _cjk_ime=""
    fi

# The CJK input method chosen above only helps if the session loads it.
# Env vars follow the fcitx5 Wayland guidance: no GTK_IM_MODULE, since
# GTK talks text-input-v3 natively and the module causes the blinking
# candidate window; X11 GTK apps get the module through settings.ini.
# GLFW speaks only the ibus protocol, which fcitx5 serves, and the
# wrong value there is a documented way to break input entirely.
if [[ -n "$_cjk_ime" ]]; then
    _pu_log "Configuring the $_cjk_ime input method for $u..."
    _ime_env="$home/.config/hypr/custom/env.lua"
    if [[ -f "$_ime_env" ]]; then
        # hl.env takes the name and value as two strings. The table earlier
        # versions wrote here sets nothing and errors on every config load.
        _pu_as "$u" sed -i --follow-symlinks -E 's/^hl\.env\(\{ name = "(XMODIFIERS|QT_IM_MODULES?|SDL_IM_MODULE|GLFW_IM_MODULE)", value = "(@im=fcitx|(wayland;)?fcitx|ibus)" \}\)$/hl.env("\1", "\2")/' "$_ime_env"
        _pu_lua_has "$u" 'im=fcitx' "$_ime_env" || _pu_as "$u" tee -a "$_ime_env" >/dev/null << 'IMEENVEOF'
hl.env("XMODIFIERS", "@im=fcitx")
hl.env("QT_IM_MODULE", "fcitx")
hl.env("QT_IM_MODULES", "wayland;fcitx")
hl.env("SDL_IM_MODULE", "fcitx")
hl.env("GLFW_IM_MODULE", "ibus")
IMEENVEOF
    fi
    _ime_execs="$home/.config/hypr/custom/execs.lua"
    if [[ -f "$_ime_execs" ]] && ! _pu_lua_has "$u" 'fcitx5' "$_ime_execs"; then
        echo 'hl.on("hyprland.start", function() hl.exec_cmd("fcitx5 -d") end)' | _pu_as "$u" tee -a "$_ime_execs" >/dev/null
    fi
    for _gtkv in gtk-3.0 gtk-4.0; do
        _gtkini="$home/.config/$_gtkv/settings.ini"
        if [[ -f "$_gtkini" ]]; then
            _pu_as "$u" grep -q '^gtk-im-module=' "$_gtkini" || _pu_as "$u" sed -i '/^\[Settings\]/a gtk-im-module=fcitx' "$_gtkini"
        else
            printf '[Settings]\ngtk-im-module=fcitx\n' | _pu_as "$u" tee "$_gtkini" >/dev/null
        fi
    done
    # A profile with the engine already in the group is the difference
    # between typing at first boot and a trip through the config tool.
    _ime_profile="$home/.config/fcitx5/profile"
    _ime_layout=us
    case "$_kb" in jp*) _ime_layout=jp ;; kr*) _ime_layout=kr ;; esac
    if [[ ! -f "$_ime_profile" ]]; then
        _pu_as "$u" mkdir -p "$home/.config/fcitx5"
        _pu_as "$u" tee "$_ime_profile" >/dev/null << IMEPROFEOF
[Groups/0]
Name=Default
Default Layout=$_ime_layout
DefaultIM=$_cjk_ime

[Groups/0/Items/0]
Name=keyboard-$_ime_layout
Layout=

[Groups/0/Items/1]
Name=$_cjk_ime
Layout=

[GroupOrder]
0=Default
IMEPROFEOF
    fi
fi

# Add hyprpolkitagent autostart if not already present in dotfiles
EXECS_LUA="$home/.config/hypr/custom/execs.lua"
if [[ -f "$EXECS_LUA" ]] && ! _pu_lua_has "$u" 'hyprpolkitagent' "$EXECS_LUA"; then
    _pu_log "Adding hyprpolkitagent to Hyprland autostart..."
    echo 'hl.on("hyprland.start", function() hl.exec_cmd("hyprpolkitagent") end)' | _pu_as "$u" tee -a "$EXECS_LUA" >/dev/null
elif [[ ! -f "$EXECS_LUA" ]]; then
    _pu_warn "Could not find $EXECS_LUA — hyprpolkitagent will not autostart."
fi

# ---------------------------------------------------------------------------
# Deploy dotfiles-first-login using Hyprland + user systemd.
# XDG autostart depends on a session helper being present and running; the
# one thing we know the installed desktop will parse is Hyprland's exec-once.
# Hyprland starts the user service so the setup has journal visibility, and
# falls back to the script directly if the user systemd manager is not ready.
# ---------------------------------------------------------------------------
if [[ -f /usr/local/bin/dotfiles-first-login ]]; then
    _pu_log "Deploying dotfiles-first-login first-session triggers..."
    SYSTEMD_USER_DIR="$home/.config/systemd/user"
    _pu_as "$u" mkdir -p "$SYSTEMD_USER_DIR"
    _pu_as "$u" tee "$SYSTEMD_USER_DIR/dotfiles-first-login.service" >/dev/null << 'SERVICEEOF'
[Unit]
Description=Dotfiles first graphical login setup
Documentation=man:systemd.service(5)
ConditionPathExists=%h/.dotfiles-pending-user-setup
After=graphical-session.target

[Service]
Type=oneshot
KillMode=process
Environment=DOTFILES_FIRST_LOGIN_FOREGROUND=1
ExecStart=/usr/local/bin/dotfiles-first-login
SERVICEEOF

    EXECS_LUA="$home/.config/hypr/custom/execs.lua"
    _pu_as "$u" mkdir -p "$(dirname "$EXECS_LUA")"
    _pu_as "$u" touch "$EXECS_LUA"
    _pu_as "$u" sed -i \
        -e '\|dotfiles-first-login.service|d' \
        -e '\|/usr/local/bin/dotfiles-first-login|d' \
        "$EXECS_LUA" 2>/dev/null || true
    _pu_as "$u" tee -a "$EXECS_LUA" >/dev/null << 'EXECSEOF'
hl.on("hyprland.start", function() hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE XDG_CURRENT_DESKTOP XDG_SESSION_TYPE && systemctl --user start dotfiles-first-login.service || /usr/local/bin/dotfiles-first-login") end)
EXECSEOF

    # Keep an XDG autostart entry as a harmless backup for sessions that do
    # run an autostart helper.
    AUTOSTART_DIR="$home/.config/autostart"
    _pu_as "$u" mkdir -p "$AUTOSTART_DIR"
    _pu_as "$u" tee "$AUTOSTART_DIR/dotfiles-first-login.desktop" >/dev/null << 'AUTOSTARTEOF'
[Desktop Entry]
Type=Application
Name=Dotfiles First-Login Setup
Exec=sh -c 'dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE XDG_CURRENT_DESKTOP XDG_SESSION_TYPE && systemctl --user start dotfiles-first-login.service || /usr/local/bin/dotfiles-first-login'
X-GNOME-Autostart-enabled=true
NoDisplay=true
AUTOSTARTEOF
else
    _pu_warn "dotfiles-first-login not found in /usr/local/bin — skipping first-session trigger deploy."
fi

# Everything from here is a first-time default: folders, default apps and the
# look. An account someone has used holds their own choices there, and Repair
# says it is safe to run on one.
if provision_has_logged_in "$u"; then
    _pu_log "$u has logged in before, keeping their default apps and appearance"
    return 0
fi

# ---------------------------------------------------------------------------
# Fix Nautilus home directory and set as default file manager
# ---------------------------------------------------------------------------
_pu_log "Configuring Nautilus as default file manager..."

# Generate XDG user directories (creates ~/Downloads, ~/Documents etc.)
# Run as the real user so paths resolve correctly
su -s /bin/bash "$u" -c "xdg-user-dirs-update --force" || true

# Set Nautilus as default file manager
su -s /bin/bash "$u" -c "xdg-mime default org.gnome.Nautilus.desktop inode/directory" || true
su -s /bin/bash "$u" -c "xdg-mime default appimage-installer.desktop application/vnd.appimage application/x-iso9660-appimage" || true

# Set Loupe as default image viewer for all common image types.
# xdg-mime takes a list, and one call per type meant a hundred-odd forks of su,
# a login shell and xdg-mime's own shell-outs for every account created.
IMAGE_TYPES=(
    image/png image/jpeg image/gif image/bmp image/webp image/tiff
    image/svg+xml image/svg+xml-compressed image/x-icon image/vnd.microsoft.icon
    image/avif image/heif image/heic image/jxl
)
su -s /bin/bash "$u" -c "xdg-mime default org.gnome.Loupe.desktop ${IMAGE_TYPES[*]}" || true
_pu_log "Loupe set as default image viewer."

FONT_TYPES=(
    font/ttf font/otf font/woff font/collection
    application/x-font-ttf application/x-font-otf application/x-font-pcf application/x-font-type1
)
su -s /bin/bash "$u" -c "xdg-mime default org.gnome.font-viewer.desktop ${FONT_TYPES[*]}" || true
_pu_log "Fonts set as default font viewer."

# Set mpv as default video player for all the video types it handles
VIDEO_TYPES=(
    video/3gp video/3gpp video/3gpp2 video/avi video/divx video/dv
    video/fli video/flv video/mkv video/mp2t video/mp4 video/mp4v-es
    video/mpeg video/msvideo video/ogg video/quicktime video/vnd.avi
    video/vnd.divx video/vnd.mpegurl video/vnd.rn-realvideo video/webm
    video/x-avi video/x-flc video/x-flic video/x-flv video/x-m4v
    video/x-matroska video/x-mpeg2 video/x-mpeg3 video/x-ms-afs
    video/x-ms-asf video/x-msvideo video/x-ms-wmv video/x-ms-wmx
    video/x-ms-wvxvideo video/x-ogm video/x-ogm+ogg video/x-theora
    video/x-theora+ogg
    application/x-matroska application/x-ogm application/x-ogm-video
    application/vnd.rn-realmedia application/vnd.rn-realmedia-vbr
)
su -s /bin/bash "$u" -c "xdg-mime default mpv.desktop ${VIDEO_TYPES[*]}" || true
_pu_log "mpv set as default video player."

# Audio too. Left unset the type falls to whatever desktop entry claims it,
# which on a machine with Spotify installed is a streaming client being
# handed a local file it cannot really play.
AUDIO_TYPES=(
    audio/aac audio/ac3 audio/flac audio/mp4 audio/mpeg audio/ogg
    audio/opus audio/vorbis audio/wav audio/webm audio/x-aac audio/x-aiff
    audio/x-ape audio/x-flac audio/x-m4a audio/x-matroska audio/x-mp3
    audio/x-mpeg audio/x-ms-wma audio/x-musepack audio/x-opus+ogg
    audio/x-scpls audio/x-vorbis+ogg audio/x-wav audio/x-wavpack
)
su -s /bin/bash "$u" -c "xdg-mime default mpv.desktop ${AUDIO_TYPES[*]}" || true
_pu_log "mpv set as default audio player."

# The setup run has always done this one and the installed system never did,
# so a text file opened in whatever had claimed it.
TEXT_TYPES=(
    text/plain text/markdown text/csv text/x-log text/x-readme
    text/x-changelog text/x-copying text/x-makefile text/x-patch
    text/x-diff text/x-qml text/xml application/xml application/json
)
su -s /bin/bash "$u" -c "xdg-mime default org.gnome.TextEditor.desktop ${TEXT_TYPES[*]}" || true
_pu_log "GNOME Text Editor set as default text editor."

# Nothing set a browser on either install path, so https and mailto went to
# whichever entry registered them first, and whatever browser that was
# became the mail client too.
WEB_TYPES=(
    x-scheme-handler/http x-scheme-handler/https
    text/html application/xhtml+xml
)
# A Flatpak Chromium has its own desktop id. The ISO installs apps after this
# runs, so its cleanup step corrects the choice once they are in.
BROWSER_DESKTOP=chromium.desktop
if [[ ! -f /usr/share/applications/chromium.desktop \
      && -f /var/lib/flatpak/exports/share/applications/org.chromium.Chromium.desktop ]]; then
    BROWSER_DESKTOP=org.chromium.Chromium.desktop
fi
su -s /bin/bash "$u" -c "env -u BROWSER xdg-settings set default-web-browser $BROWSER_DESKTOP" || true
su -s /bin/bash "$u" -c "xdg-mime default $BROWSER_DESKTOP ${WEB_TYPES[*]}" || true
_pu_log "Chromium set as default browser."

# Set Papers as default document viewer. Without this a PDF opens in the
# browser, which is what claims the type when nothing else does.
DOCUMENT_TYPES=(
    application/pdf application/x-bzpdf application/x-gzpdf application/x-xzpdf
    application/postscript application/x-bzpostscript application/x-gzpostscript
    image/x-eps application/x-dvi application/x-bzdvi application/x-gzdvi
    image/vnd.djvu+multipage
    application/oxps application/vnd.ms-xpsdocument
    application/vnd.comicbook+zip application/vnd.comicbook-rar
    application/x-cbz application/x-cbr application/x-cb7 application/x-cbt
)
su -s /bin/bash "$u" -c "xdg-mime default org.gnome.Papers.desktop ${DOCUMENT_TYPES[*]}" || true
_pu_log "Papers set as default document viewer."

# Compile dconf system database so dark mode is default before first login
dconf update 2>/dev/null || true

# Set gsettings defaults — dark mode + Nautilus preferences.
# /run/user/<uid> does not exist for an account that has never logged in, so a
# session bus address pointing there leaves dconf unable to commit and every
# write below silently lost. dbus-run-session gives the batch a bus of its own;
# the keys land in the user's own dconf database either way. The batch goes
# through a file so the quoting survives two levels of shell, and fails when
# any one write does.
_gs_script="$(mktemp)"
_gs_err="$(mktemp)"
cat > "$_gs_script" << 'GSETTINGSEOF'
rc=0
s() { gsettings set "$@" || rc=1; }
s org.gnome.desktop.interface color-scheme 'prefer-dark'
s org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
s org.gnome.desktop.interface icon-theme 'Papirus-Dark'
s org.gnome.desktop.interface font-name 'Google Sans Flex Medium 11 @opsz=11,wght=500'
s org.gnome.desktop.interface document-font-name 'Readex Pro 11'
s org.gnome.desktop.interface monospace-font-name 'JetBrains Mono NF 11'
s org.gnome.desktop.interface cursor-theme 'Bibata-Modern-Classic'
s org.gnome.desktop.interface cursor-size 24
# Files is one of the apps chosen in the installer, which installs them after
# this runs, so its settings may not exist. The two values are its defaults.
if gsettings list-schemas | grep -qx org.gnome.nautilus.preferences; then
    s org.gnome.nautilus.preferences default-folder-viewer 'icon-view'
    s org.gnome.nautilus.preferences show-hidden-files false
fi
exit "$rc"
GSETTINGSEOF
chmod 0644 "$_gs_script"
if su -s /bin/bash "$u" -c "dbus-run-session -- bash '$_gs_script'" 2>"$_gs_err"; then
    _pu_log "desktop settings written for $u"
else
    _pu_warn "desktop settings could not be written for $u"
    # What the failing write said, without the session bus's own chatter.
    grep -v '^dbus-daemon\[' "$_gs_err" | head -n 20 | while IFS= read -r _gs_line; do
        _pu_log "  $_gs_line"
    done
fi
rm -f "$_gs_script" "$_gs_err"
}

# The release ships launcher entries and dock pins for apps an install can leave out. This drops the
# ones for apps this PC doesn't have. It works in $HOME as whoever runs it, so setup uses it too.
_pu_drop_missing_apps() {  # $1 = config.json whose saved pins to go over too, if any
    local data="${XDG_DATA_HOME:-$HOME/.local/share}" config="${XDG_CONFIG_HOME:-$HOME/.config}" entry df
    local -a parts
    for entry in gimp:gimp.desktop:org.gimp.GIMP.desktop mpv:mpv.desktop spotify-launcher:spotify-launcher.desktop \
                 resources:net.nokyan.Resources.desktop impression:io.gitlab.adhami3310.Impression.desktop \
                 chromium:chromium.desktop; do
        IFS=: read -ra parts <<< "$entry"
        pacman -Qq "${parts[0]}" &>/dev/null && continue
        # The app can be there as a Flatpak with an entry of the same name.
        for df in "${parts[@]:1}"; do
            [[ -f "/var/lib/flatpak/exports/share/applications/$df" || -f "$data/flatpak/exports/share/applications/$df" ]] && continue 2
        done
        for df in "${parts[@]:1}"; do
            [[ -f "$data/applications/$df" ]] || continue
            rm -f -- "$data/applications/$df" && echo "Removed $df (${parts[0]} not installed)"
        done
    done

    [[ -f "$config/quickshell/ii/modules/common/Config.qml" ]] || { echo "Config.qml not deployed; dock pins left as they are."; return 0; }
    python3 -I - "$config/quickshell/ii/modules/common/Config.qml" "$data" "${1:-}" <<'PYEOF'
import json, os, re, sys, tempfile

qml_path, data, json_path = sys.argv[1:4]
exempt = {"settings", "welcome-tutorial"}
app_dirs = [
    "/usr/share/applications",
    "/usr/local/share/applications",
    f"{data}/applications",
    "/var/lib/flatpak/exports/share/applications",
    f"{data}/flatpak/exports/share/applications",
]

available = set()
for directory in app_dirs:
    try:
        for entry in os.listdir(directory):
            if entry.endswith(".desktop"):
                available.add(entry[:-8].lower())
    except OSError:
        pass

# The shell shows these native pins as their Flatpak entry when only that is installed.
flatpak_pins = {"chromium": "org.chromium.chromium", "spotify-launcher": "com.spotify.client"}

def keep(app_id):
    if app_id.startswith("folder:"):
        return True
    if app_id.lower() in exempt:
        return True
    return app_id.lower() in available or flatpak_pins.get(app_id.lower()) in available

def save(path, text):
    # A new file in its place: the shell may be reading this one.
    path = os.path.realpath(path)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)

pat = re.compile(r'(property\s+list<string>\s+pinnedApps\s*:\s*\[)(.*?)(\])', re.DOTALL)
src = open(qml_path, encoding="utf-8").read()
defaults, dropped = [], []

def rewrite(m):
    head, body, tail = m.group(1), m.group(2), m.group(3)
    ids = re.findall(r'"([^"]+)"', body)
    if "settings" not in ids:            # dock array only; leave launcher alone
        return m.group(0)
    defaults.extend(ids)
    kept = [i for i in ids if keep(i)]
    if kept == ids:
        return m.group(0)
    dropped.extend(i for i in ids if i not in kept)
    new_body = "\n                    " + ", ".join(f'"{i}"' for i in kept) + ",\n                "
    return head + new_body + tail

new = pat.sub(rewrite, src)
if dropped:
    save(qml_path, new)
    print("Left out of the dock, since they aren't installed: " + ", ".join(dropped))

if json_path and os.path.isfile(json_path):
    try:
        with open(json_path, encoding="utf-8") as f:
            cfg = json.load(f)
        pins = cfg.get("dock", {}).get("pinnedApps")
        if isinstance(pins, list):
            # Only pins the release put there: anything else is the person's own.
            gone = [i for i in pins if i in defaults and not keep(i)]
            if gone:
                cfg["dock"]["pinnedApps"] = [i for i in pins if i not in gone]
                save(json_path, json.dumps(cfg, indent=4, ensure_ascii=False))
                print("Removed from the saved dock, since they aren't installed: " + ", ".join(gone))
    except (ValueError, AttributeError, OSError):
        print("config.json could not be read; its dock pins are left as they are.")
PYEOF
}

# Not for an account someone has used: by then the entries and the dock are theirs.
provision_apps() {  # $1 = user
    local u="$1" home line
    home="$(_pu_home "$u")" || { _pu_warn "no home for $u"; return 1; }
    if provision_has_logged_in "$u"; then
        _pu_log "$u has been logged into; leaving its launcher and dock alone"
        return 0
    fi
    while IFS= read -r line; do _pu_log "$line"; done \
        < <(_pu_read_as "$u" 65536 60 env -u XDG_CONFIG_HOME -u XDG_DATA_HOME HOME="$home" \
            bash -c "exec 2>&1; cd /; $(declare -f _pu_drop_missing_apps); _pu_drop_missing_apps")
}

# The order matters. Groups first because they are cheap and root-only, then
# ownership, since every step after it works in the home as its owner, and the
# first-run gates last so nothing arms a login before the home is ready for one.
provision_user_home() {  # $1 = user  $2 = "fresh" when the account was just created
    local u="$1" fresh="${2:-}" home
    home="$(provision_home_of "$u")"
    if [[ -z "$home" || ! -d "$home" ]]; then
        PROVISION_STEP="provision"; _pu_log "no home for $u, refusing to provision"
        return 1
    fi
    PROVISION_STEP="provision"
    PROVISION_FAILED=""
    _pu_log "=== provisioning $u ($home) ==="
    _pu_log "shell=$(getent passwd "$u" | cut -d: -f7) uid=$(id -u "$u")"

    _pu_step dotfiles provision_dotfiles "$u" "$fresh"
    _pu_step groups   provision_groups   "$u"
    # Before the steps that write as the owner: a home kept from an earlier
    # account of this name is still closed to everyone but root.
    _pu_step own      _pu_own_home       "$u"
    _pu_step venv     provision_venv     "$u"
    _pu_step plugins  provision_plugins  "$u"
    _pu_step desktop  provision_desktop  "$u"
    _pu_step apps     provision_apps     "$u"
    _pu_step firstrun provision_first_run "$u"

    # A short account of what the new user will actually find, so a session
    # that fails to start can be compared against a home that was built right.
    PROVISION_STEP="verify"
    _pu_log "groups: $(id -nG "$u" 2>/dev/null)"
    local f
    for f in .config/hypr/hyprland.lua .config/hypr/custom/execs.lua \
             .config/quickshell/ii/shell.qml .local/state/quickshell/.venv/bin/python \
             .dotfiles-pending-user-setup; do
        if [[ -e "$home/$f" ]]; then
            _pu_log "present  $f  ($(stat -c '%U:%G %a' "$home/$f" 2>/dev/null))"
        else
            _pu_log "MISSING  $f"
        fi
    done
    _pu_log "root-owned paths left in home: $(find "$home" ! -user "$u" -printf . 2>/dev/null | wc -c)"
    local name plugins="$home/.local/share/hyprland/plugins"
    while IFS= read -r name; do
        f="$name"; [[ -e "$plugins/$name" ]] || f+=.stale
        _pu_log "plugin   $f builtfor=$(_pu_head_as "$u" "$plugins/$name.builtfor" | head -n1 | grep . || echo NONE)"
    done < <(_pu_plugin_names "$u" "$plugins")
    # The caller decides what to do about a half-built home, and it can only
    # decide if it is told. Until this said so, a provision that failed
    # outright still came back as success and the account was handed over.
    local failed_required="" step
    for step in $PROVISION_FAILED; do
        case " $PROVISION_REQUIRED_STEPS " in
            *" $step "*) failed_required+=" $step" ;;
        esac
    done
    if [[ -n "$failed_required" ]]; then
        _pu_log "=== FAILED $u: required step(s)$failed_required did not complete ==="
        PROVISION_STEP=""
        return 1
    fi
    [[ -n "$PROVISION_FAILED" ]] && _pu_log "finished with recoverable failures:$PROVISION_FAILED"
    _pu_log "=== done $u ==="
    PROVISION_STEP=""
    return 0
}
