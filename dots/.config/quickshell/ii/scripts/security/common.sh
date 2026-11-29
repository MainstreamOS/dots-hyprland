# common.sh: what kernel-status.sh and security-status.sh both read, sourced by
# them. Each sets LIMINE_DEFAULT_CONF and ROOT_MOUNT before sourcing this.

LIMINE_CONF_ROOT="${LIMINE_CONF_ROOT:-}"

# A Limine setting as mainstream-kernels reads it: the same files in the same
# order, the last one to set it winning.
limine_setting() {
    local key=$1 f line val=""
    for f in "$LIMINE_CONF_ROOT"/usr/share/limine-entry-tool.d/*.conf \
             "$LIMINE_CONF_ROOT/etc/limine-entry-tool.conf" \
             "$LIMINE_CONF_ROOT"/etc/limine-entry-tool.d/*.conf \
             "$LIMINE_DEFAULT_CONF"; do
        [[ -f $f && -r $f ]] || continue
        while IFS= read -r line || [[ -n $line ]]; do
            [[ $line =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
            [[ ${BASH_REMATCH[1]} == "$key" ]] || continue
            val=${BASH_REMATCH[2]}
            val=${val%\"}
            val=${val#\"}
        done <"$f"
    done
    printf '%s' "$val"
}

# Why the helpers would refuse to change this system's boot setup, in the order
# they check, or nothing.
boot_unsupported_reason() {
    local fstype="" subvol=""
    if command -v findmnt >/dev/null 2>&1; then
        read -r fstype subvol < <(findmnt -n -o FSTYPE,FSROOT "$ROOT_MOUNT" 2>/dev/null | head -n1) || true
    fi
    if [[ $fstype == overlay || $subvol =~ (^|/)(@|@?\.)snapshots/[0-9]+/snapshot$ ]]; then
        printf 'snapshot'
    elif ! command -v limine-update >/dev/null 2>&1 || ! command -v limine-mkinitcpio >/dev/null 2>&1 \
            || ! command -v limine-enroll-config >/dev/null 2>&1; then
        printf 'boot-tools'
    fi
}
