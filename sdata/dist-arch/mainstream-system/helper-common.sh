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
