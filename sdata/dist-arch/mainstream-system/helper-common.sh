# helper-common.sh: what Mainstream's root helpers in /usr/lib/mainstream share. Each
# sources it from beside itself and sets HELPER_NAME, ROOT, ROOT_MOUNT, LOG_DIR, LOG,
# MODULES_DIR and LAST_ENTRY_VAR, as far as the functions it calls use them.

log() {
    local msg=$*
    [[ -L $LOG ]] && return 0
    [[ -d $LOG_DIR ]] || mkdir -p -m 755 -- "$LOG_DIR" 2>/dev/null || return 0
    printf '%s %s\n' "$(date '+%F %T')" "${msg//[[:cntrl:]]/?}" >>"$LOG" 2>/dev/null || true
}

die() {  # $1 = exit code, $2... = message
    local code=$1 msg
    shift
    msg=$*
    log "failed ($code): $msg"
    printf '%s: %s\n' "$HELPER_NAME" "${msg//[[:cntrl:]]/?}" >&2
    exit "$code"
}

refuse_symlinks() {
    local p
    for p in "$@"; do
        [[ -L $p ]] && die 1 "refusing to work through symlink $p"
    done
    return 0
}

is_one_of() {  # $1 = word, $2... = the words it may be
    local word=$1 w
    shift
    for w in "$@"; do
        [[ $w == "$word" ]] && return 0
    done
    return 1
}

detect_root_info() {
    local src="" fstype="" fsuuid=""
    read -r src fstype fsuuid < <(findmnt -n -o SOURCE,FSTYPE,UUID "$ROOT_MOUNT" 2>/dev/null | head -n1) || true
    ROOT_DEV="${src%%\[*}"
    ROOT_SUBVOL=""
    if [[ $src == *\[*\] ]]; then
        ROOT_SUBVOL=${src#*\[}
        ROOT_SUBVOL=${ROOT_SUBVOL%\]}
    fi
    ROOT_FSTYPE="$fstype"
    ROOT_FS_UUID="$fsuuid"
}

# Whether detect_root_info found the root on a snapshot the boot menu started.
on_snapshot() {
    [[ $ROOT_SUBVOL =~ (^|/)(@|@?\.)snapshots/[0-9]+/snapshot$ ]]
}

# A snapshot started from the boot menu runs on the read-only snapshot itself or on an
# overlay above it.
started_from_snapshot() {
    detect_root_info
    [[ $ROOT_FSTYPE == overlay ]] || on_snapshot
}

# Nothing changed on a snapshot lasts, while the EFI partition and the firmware keep the change.
require_installed_system() {
    if started_from_snapshot; then
        die 3 "started from a snapshot; restart into the installed system first"
    fi
}

# An account that can open a lock can hold it, so only root can open this one.
root_lock_file() {  # $1 = lock file
    [[ ! -L $1 ]] && ( umask 077; : >>"$1" ) 2>/dev/null && [[ -f $1 && -O $1 ]] && chmod 600 -- "$1"
}

# Returns 1 when the lock is held and 2 when its file cannot be opened.
try_lock() {  # $1 = file descriptor, $2 = lock file
    # In braces: a redirection on a bare exec stays for the rest of the run, and every
    # reason printed after it would be lost.
    { eval "exec $1>>\"\$2\""; } 2>/dev/null || return 2
    flock -n "$1" || return 1
    # Held by this shell alone: a child that outlives it must not keep the lock.
    { enable -f /usr/lib/bash/fdflags fdflags && fdflags -s +cloexec "$1"; } 2>/dev/null || true
}

# The boot image and the menu entry of a kernel are made by these tools' package hooks.
require_limine_tools() {
    local tool
    for tool in limine-update limine-mkinitcpio limine-enroll-config; do
        command -v "$tool" >/dev/null 2>&1 || \
            die 3 "this system does not use Mainstream's Limine boot tools ($tool is missing)"
    done
}

# The files the Limine boot tools take their settings from, in the order they read them.
limine_confs() {
    local f
    for f in "$ROOT"/usr/share/limine-entry-tool.d/*.conf "$ROOT/etc/limine-entry-tool.conf" \
        "$ROOT"/etc/limine-entry-tool.d/*.conf "$ROOT/etc/default/limine"; do
        [[ -f $f ]] && printf '%s\n' "$f"
    done
    return 0
}

# A setting of the Limine boot tools as they see it, the last file read winning.
limine_setting() {
    local key=$1 f line val=""
    while IFS= read -r f; do
        while IFS= read -r line || [[ -n $line ]]; do
            [[ $line =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
            [[ ${BASH_REMATCH[1]} == "$key" ]] || continue
            val=${BASH_REMATCH[2]}
            val=${val%\"}
            val=${val#\"}
        done <"$f"
    done < <(limine_confs)
    printf '%s' "$val"
}

find_esp() {
    ESP=""
    local p cfg
    cfg=$(limine_setting ESP_PATH)
    if [[ -n ${cfg// /} ]]; then
        if [[ -d "$ROOT$cfg" ]]; then
            ESP="$ROOT$cfg"
            return 0
        fi
    fi
    for p in /boot/efi /efi /boot /limine; do
        [[ -d "$ROOT$p" ]] || continue
        if [[ -z $ROOT ]]; then
            if [[ $(findmnt -no FSTYPE -M "$p" 2>/dev/null | head -n1) == vfat ]]; then
                ESP="$p"
                return 0
            fi
        else
            if [[ -d "$ROOT$p/EFI" || -f "$ROOT$p/limine.conf" ]]; then
                ESP="$ROOT$p"
                return 0
            fi
        fi
    done
    return 1
}

# Every module tree with a kernel image and the name of the package that owns it, one
# "<directory>TAB<package>" per line.
kernel_trees() {
    local d base
    for d in "$MODULES_DIR"/*/; do
        [[ -f "${d}vmlinuz" && -r "${d}pkgbase" ]] || continue
        base=""
        IFS= read -r base <"${d}pkgbase" || true
        printf '%s\t%s\n' "${d%/}" "$base"
    done
    return 0
}

# The name limine-entry-tool gives a kernel's boot image in EFI/Linux: the prefix
# (CUSTOM_UKI_NAME, or the machine ID) and the kernel's name, unless the name already
# starts with the prefix, as mainstream and mainstream-performance do.
uki_file_name() {  # $1 = prefix, $2 = kernel entry name
    if [[ $2 == "$1"* ]]; then
        printf '%s.efi' "$2"
    else
        printf '%s_%s.efi' "$1" "$2"
    fi
}

# The entry Limine started, which it preselects at the next start: four bytes of
# attributes, then the entry's path in the menu, ended by a zero byte.
read_last_entry() {
    ENTRY=""
    ENTRY_ATTRS=""
    [[ -f $LAST_ENTRY_VAR && ! -L $LAST_ENTRY_VAR ]] || return 1
    ENTRY=$(tail -c +5 -- "$LAST_ENTRY_VAR" 2>/dev/null | tr -d '\0') || return 1
    ENTRY_ATTRS=$(head -c 4 -- "$LAST_ENTRY_VAR" 2>/dev/null | od -An -tx1) || return 1
    [[ -n $ENTRY && $ENTRY_ATTRS =~ ^(\ [0-9a-f]{2}){4}$ ]]
}

# efivarfs marks its files immutable and takes a variable in one write.
write_last_entry() {  # $1 = the entry's path in the menu
    local new=$1 got
    chattr -i -- "$LAST_ENTRY_VAR" 2>/dev/null || true
    # shellcheck disable=SC2059
    { printf "${ENTRY_ATTRS// /\\x}"; printf '%s\0' "$new"; } \
        | dd of="$LAST_ENTRY_VAR" bs=4096 iflag=fullblock status=none 2>/dev/null || return 1
    got=$(tail -c +5 -- "$LAST_ENTRY_VAR" 2>/dev/null | tr -d '\0') || return 1
    [[ $got == "$new" ]]
}

# One step on a Hyprland plugin in a home. It runs alone in another shell as the account the home
# belongs to (plugin_step_as), so it uses nothing else from this file. Returns 3 when there is
# nothing to do and 4 when the plugin's path goes through a link.
_plugin_step() {  # $1 = step, $2 = the plugin's path, $3 = Hyprland version, $4 = source commit
    local step=$1 so=${2##*/} home=${2%/.local/share/hyprland/plugins/*} version=$3 commit=$4 built=()
    # Names from here on are in the folder entered, whatever its path is made to lead to.
    cd -P -- "${2%/*}" || return 3
    if [[ $step == find ]]; then
        [[ -f $so || -f $so.stale ]] || return 3
        return 0
    fi
    [[ ! -f $so.builtfor ]] || mapfile -t built < <(head -c 512 -- "$so.builtfor")
    if [[ $step == current ]]; then
        [[ -f $so && ${built[0]:-} == "$version" && ${built[1]:-} == "$commit" ]] || return 3
        return 0
    fi

    home=$(realpath -e -- "$home") || return 1
    [[ $PWD == "$home/.local/share/hyprland/plugins" && ! -L $so ]] || return 4
    case $step in
        set-aside)
            [[ -f $so && ${built[0]:-} != "$version" ]] || return 3
            mv -fT -- "$so" "$so.stale" && printf '%s\n' "${built[0]:-}"
            ;;
        place)
            tmp=""
            trap '[[ -z $tmp ]] || rm -f -- "$tmp"' EXIT
            trap 'exit 1' TERM
            put() {  # $1 = mode, $2 = name; the content comes on standard input
                tmp=$(mktemp ".$so.new.XXXXXX") && cat >"$tmp" && [[ -s $tmp ]] \
                    && chmod "$1" -- "$tmp" && mv -fT -- "$tmp" "$2" && tmp=""
            }
            put 755 "$so" || return 1
            put 644 "$so.builtfor" < <(printf '%s\n%s\n' "$version" "$commit") || return 1
            # Gone means the login check set the new build aside before its stamp was written.
            [[ ! -f $so ]] || rm -f -- "$so.stale"
            ;;
        *) return 1 ;;
    esac
}

# An account can turn any path in its home into a link or a pipe at any moment, so root opens
# nothing there: the step runs as the account, and one that stalls is given up on for the rest
# of the run (124). The line the step printed, or for "place" the reason it failed, ends up in
# PLUGIN_SAID.
plugin_step_as() {  # $1 = step, $2 = the plugin's path, $3 = version, $4 = commit, $5 = file for its standard input
    local uid gid rc=0 waited=0 LC_ALL=C
    PLUGIN_SAID=""
    [[ -n ${PLUGIN_IDS[$2]:-} ]] || return 124
    read -r uid gid <<<"${PLUGIN_IDS[$2]}"
    # Read with limits of its own: the account can get at the other end of this pipe. The rest is
    # read too, since a step cut off while it still prints would look like a stalled one.
    {
        IFS= read -r -t 30 -n 200 PLUGIN_SAID || waited=$?
        (( waited > 128 )) || timeout -k 2 20 cat >/dev/null || true
    } < <(exec 2>/dev/null
        [[ $1 != place ]] || exec 2>&1
        exec timeout -k 2 20 env -i PATH="$PATH" \
        setpriv --reuid="$uid" --regid="$gid" --clear-groups --inh-caps=-all --no-new-privs \
        bash -c "$(declare -f _plugin_step)"$'\n_plugin_step "$@"' bash "$1" "$2" "${3:-}" "${4:-}" \
        <"${5:-/dev/null}")
    wait "$!" || rc=$?
    PLUGIN_SAID=${PLUGIN_SAID//[^[:print:]]/?}
    if (( waited > 128 || rc == 124 || rc > 128 )); then
        rc=124
        PLUGIN_IDS[$2]=""
        log "Skipped $2: its account took too long to answer"
    fi
    return "$rc"
}

# The accounts in /home that have the plugin, or a copy of it that was set aside: the plugin's
# path in TARGETS, and the uid and gid behind each path in PLUGIN_IDS.
find_plugin_targets() {  # $1 = the plugin's file name
    local home so uid gid
    TARGETS=()
    declare -gA PLUGIN_IDS=()
    for home in /home/*; do
        [[ -d $home ]] || continue
        # Root and system accounts have no session to load a plugin in.
        uid=$(stat -Lc %u -- "$home" 2>/dev/null) && (( uid >= 1000 && uid != 65534 )) || continue
        gid=$(id -g -- "+$uid" 2>/dev/null) || continue
        so="$home/.local/share/hyprland/plugins/$1"
        PLUGIN_IDS[$so]="$uid $gid"
        ! plugin_step_as find "$so" || TARGETS+=("$so")
    done
}

# From here on: what only hyprbars-rebuild.sh and scrolloverview-rebuild.sh use. They define log
# and err after sourcing this file, and set SRC_DIR, STATUS_DIR, STATUS_FILE and HYPR_VER.

# A stale plugin built for an older Hyprland segfaults the compositor at
# dlopen — a missing one only produces a load-error banner. When a rebuild
# fails for a NEW Hyprland version, move version-mismatched plugins aside so
# the next login survives; a later successful rebuild reinstalls them.
quarantine_stale_targets() {
    local hypr_ver="$1" target
    for target in "${TARGETS[@]}"; do
        if plugin_step_as set-aside "$target" "$hypr_ver"; then
            log "quarantined $target (built for ${PLUGIN_SAID:-unknown}, Hyprland is $hypr_ver)"
        fi
    done
}

write_status_failed() {
    local hypr_ver="$1"
    mkdir -p "$STATUS_DIR"
    cat > "$STATUS_FILE" <<EOF
state=failed
hyprland_version=$hypr_ver
last_attempt=$(date -Iseconds 2>/dev/null || date)
EOF
    chmod 644 "$STATUS_FILE"
}

# Called after a successful build. Three transitions:
#   * no prior status     -> nothing to do (file stays absent)
#   * prior state=failed  -> write state=recovered (one-shot user notification)
#   * prior state=recovered (or anything unrecognized) -> remove the file so
#     the next run is a clean slate.
clear_or_recovered_status() {
    local hypr_ver="$1"
    [[ -f "$STATUS_FILE" ]] || return 0
    local prev_state=""
    prev_state=$(grep '^state=' "$STATUS_FILE" 2>/dev/null | head -n1 | cut -d= -f2-)
    if [[ "$prev_state" == "failed" ]]; then
        local prev_ver=""
        prev_ver=$(grep '^hyprland_version=' "$STATUS_FILE" 2>/dev/null | head -n1 | cut -d= -f2-)
        mkdir -p "$STATUS_DIR"
        cat > "$STATUS_FILE" <<EOF
state=recovered
recovered_from=$prev_ver
hyprland_version=$hypr_ver
recovered_at=$(date -Iseconds 2>/dev/null || date)
EOF
        chmod 644 "$STATUS_FILE"
    else
        rm -f "$STATUS_FILE"
    fi
}

# The commit the first buildable candidate names, or "" when none of them
# resolves. Only reads refs — the build itself still decides what works.
first_resolvable_sha() {
    local ref sha spec
    while IFS= read -r ref; do
        [[ -z "$ref" ]] && continue
        for spec in "origin/$ref" "$ref" "tags/$ref"; do
            sha=$(git -C "$SRC_DIR" rev-parse -q --verify "${spec}^{commit}" 2>/dev/null) || continue
            [[ -n "$sha" ]] && { printf '%s\n' "$sha"; return 0; }
        done
    done < <(auto_detect_refs)
}

# Every target already carries this Hyprland version and this commit, so a rebuild would only
# compile the same sources again. A stamp from before the commit line existed never matches.
plugin_is_current() {
    local want_sha="$1" target rc
    [[ -n "$want_sha" ]] || return 1
    for target in "${TARGETS[@]}"; do
        rc=0
        plugin_step_as current "$target" "$HYPR_VER" "$want_sha" || rc=$?
        # A stalled account gets nothing this run, so it is no reason to build.
        (( rc == 0 || rc == 124 )) || return 1
    done
    return 0
}

# Each copy is written by the account it is for. Sets updated and failed.
place_plugin_targets() {  # $1 = the built plugin, $2 = the commit it was built from
    local target rc
    updated=0
    failed=0
    for target in "${TARGETS[@]}"; do
        rc=0
        plugin_step_as place "$target" "$HYPR_VER" "$2" "$1" || rc=$?
        if (( rc == 0 )); then
            updated=$((updated + 1))
            log "Updated $target (owner: $(id -un -- "+${PLUGIN_IDS[$target]% *}"))"
        elif (( rc == 4 )); then
            log "Skipped $target: its path goes through a link"
        elif (( rc == 3 )); then
            log "Skipped $target: its folder is gone"
        elif (( rc != 124 )); then
            failed=1
            err "could not write $target${PLUGIN_SAID:+ ($PLUGIN_SAID)}"
        fi
    done
}
