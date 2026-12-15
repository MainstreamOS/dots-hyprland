#!/usr/bin/env bash
# setup-limine-snapper.sh
# Post-install script for Arch Linux with btrfs
# Sets up limine bootloader + snapper snapshots selectable from boot menu
# Requirements: Fresh Arch install on btrfs with subvolume layout (@, @home, etc.)

set -euo pipefail

# --- Options ---
AUTO_YES=false
if [[ "${1:-}" == "--yes" ]]; then
  AUTO_YES=true
fi
snapper_cmd=(snapper)
timer_args=(--now)
if systemd-detect-virt --quiet --chroot; then
    snapper_cmd+=(--no-dbus)
    timer_args=()
fi

# --- Configuration ---
# EFI System Partition mount point — detect it (an install-alongside / dual-boot
# system shares the pre-existing ESP at /boot/efi; a whole-disk install uses /boot).
ESP="$(bootctl --print-esp-path 2>/dev/null || true)"
[[ -n "$ESP" ]] || ESP="$([[ -d /boot/efi ]] && echo /boot/efi || echo /boot)"

# --- Colors ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

# Source the shared GPU library for the canonical base kernel cmdline
# (gpu_base_cmdline_tokens) and the single cmdline writer (cmdline_upsert),
# shared with the dots ./setup GPU path. This script runs as root, so the
# library writes directly (GPU_SUDO='').
_LSN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$_LSN_DIR/../../sdata/lib/gpu-config.sh"
GPU_SUDO=''

upsert_shell_setting() {
    local file="$1"
    local key="$2"
    local value="$3"
    local tmpfile
    local line
    local found=false

    tmpfile=$(mktemp)
    if [[ -f "$file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            if [[ "$line" =~ ^[[:space:]]*#?[[:space:]]*${key}[[:space:]]*= ]]; then
                printf '%s=%s\n' "$key" "$value" >> "$tmpfile"
                found=true
            else
                printf '%s\n' "$line" >> "$tmpfile"
            fi
        done < "$file"
    fi
    if ! $found; then
        [[ -s "$tmpfile" ]] && printf '\n' >> "$tmpfile"
        printf '%s=%s\n' "$key" "$value" >> "$tmpfile"
    fi
    install -D -m 644 "$tmpfile" "$file"
    rm -f "$tmpfile"
}

relabel_limine_nvram_entry() {
    # Rename the NVRAM boot entry that `limine-install` registers (hardcoded
    # label "Limine") to a custom label. Scoped to entries whose device path
    # references this ESP's PARTUUID AND our limine_x64.efi loader, so we
    # never touch entries pointing to other disks / partitions.
    #
    # Persistent across upgrades: `limine-install` checks for an existing
    # entry by PARTUUID + loader path, not label, so future runs will leave
    # the renamed entry alone.
    local new_label="$1"
    local esp_path="$2"
    local loader_path="/EFI/limine/limine_x64.efi"

    command -v efibootmgr >/dev/null 2>&1 || { warn "efibootmgr not found — skipping NVRAM relabel."; return 0; }

    local source part_uuid disk part
    source=$(findmnt -n -o SOURCE "$esp_path" 2>/dev/null) || { warn "findmnt failed for $esp_path — skipping NVRAM relabel."; return 0; }
    part_uuid=$(findmnt -n -o PARTUUID "$esp_path" 2>/dev/null) || { warn "PARTUUID lookup failed for $esp_path — skipping NVRAM relabel."; return 0; }
    [[ -n "$part_uuid" ]] || { warn "Empty PARTUUID for $esp_path — skipping NVRAM relabel."; return 0; }

    if [[ "$source" =~ ^(/dev/nvme[0-9]+n[0-9]+)p([0-9]+)$ ]]; then
        disk="${BASH_REMATCH[1]}"; part="${BASH_REMATCH[2]}"
    elif [[ "$source" =~ ^(/dev/mmcblk[0-9]+)p([0-9]+)$ ]]; then
        disk="${BASH_REMATCH[1]}"; part="${BASH_REMATCH[2]}"
    elif [[ "$source" =~ ^(/dev/[a-z]+)([0-9]+)$ ]]; then
        disk="${BASH_REMATCH[1]}"; part="${BASH_REMATCH[2]}"
    else
        warn "Could not parse disk/partition from $source — skipping NVRAM relabel."
        return 0
    fi

    local efibootmgr_output
    efibootmgr_output=$(efibootmgr -v 2>/dev/null) || { warn "efibootmgr read failed — skipping NVRAM relabel."; return 0; }

    # If an entry with the target label already points at our PARTUUID, we're done.
    if grep -E "^Boot[0-9A-Fa-f]{4}\*? ${new_label}[[:space:]]" <<< "$efibootmgr_output" | grep -Fqi "$part_uuid"; then
        return 0
    fi

    # Delete any existing entries on this partition that point at our limine loader.
    local line bootnum
    while IFS= read -r line; do
        [[ "$line" =~ ^Boot([0-9A-Fa-f]{4})\* ]] || continue
        bootnum="${BASH_REMATCH[1]}"
        if grep -Fqi "$part_uuid" <<< "$line" && grep -Fqi "limine_x64.efi" <<< "$line"; then
            efibootmgr -b "$bootnum" -B >/dev/null 2>&1 || true
        fi
    done <<< "$efibootmgr_output"

    if efibootmgr --create \
        --disk "$disk" \
        --part "$part" \
        --label "$new_label" \
        --loader "$loader_path" \
        --unicode >/dev/null 2>&1; then
        info "Renamed NVRAM entry to '$new_label' (PARTUUID=$part_uuid)."
    else
        warn "Failed to create '$new_label' NVRAM entry — leaving default 'Limine' label in place."
    fi
}

print_limine_header() {
    cat <<'EOF'
timeout: 5
remember_last_entry: yes
hash_mismatch_panic: no

# ── Mainstream OS brand palette (see brand.html) ──────────────────────────
# Background: Night (#191A1F, Surface/01).
# interface_branding_colour / interface_help_colour now take RRGGBB hex
# (breaking change in Limine 12.0.0 — old 0-7 index removed).
# interface_help_colour_bright controls the auto-boot countdown digit accent
# (new in Limine 12.0.0).
#
# Stream A  oklch(0.62 0.13 200)  ≈  #18A0BE  (cyan-teal accent)
# Stream B  oklch(0.60 0.14 230)  ≈  #2196C5  (ocean blue accent)
# Bone      #C9CCD4               — primary foreground / branding text
# Mist      #9397A0               — secondary / help text
term_background:        191A1F
term_foreground:        C9CCD4
term_background_bright: 2A2B32
term_foreground_bright: ECE9E3
term_margin:            0
term_margin_gradient:   0
interface_branding:            Mainstream OS
interface_branding_colour:     18A0BE
interface_help_colour:         9397A0
interface_help_colour_bright:  2196C5
term_palette:          191A1F;D98888;7FA88C;D9B373;008DC3;8A7FB2;009CA5;C9CCD4
term_palette_bright:   40434A;EAA0A0;9EC9AA;EFCB94;00B3D4;A99DC9;00B3D4;ECE9E3
backdrop:              191A1F
EOF
}

limine_default_path() {
    awk '
        function escape_title(title, result, i, c) {
            for (i = 1; i <= length(title); i++) {
                c = substr(title, i, 1)
                if (c == "\\" || c == "/" || c == "#") result = result "\\"
                result = result c
            }
            return result
        }
        /^[[:space:]]*\// {
            entry = $0
            sub(/^[[:space:]]*/, "", entry)
            match(entry, /^\/+/)
            depth = RLENGTH
            title[depth] = substr(entry, depth + 1)
            sub(/^\+/, "", title[depth])
        }
        depth && tolower($0) ~ /^[[:space:]]*protocol[[:space:]]*:/ {
            path = escape_title(title[1])
            for (i = 2; i <= depth; i++) path = path "/" escape_title(title[i])
            if (fallback == "") fallback = path
            if (index(title[1], "Mainstream OS") == 1) { preferred = path; exit }
        }
        END {
            if (preferred != "") print preferred
            else if (fallback != "") print fallback
        }
    ' "$1"
}

write_limine_header() {
    # Only seed a fresh header when there is no limine.conf yet. If one already
    # exists (a re-run, or Windows/limine-update wrote one), refresh the header
    # in place WITHOUT dropping its boot entries — an unconditional overwrite
    # here would leave the config header-only ("no valid entries") until
    # limine-update repopulated it.
    if [[ -f "$ESP/limine.conf" ]]; then
        ensure_limine_header
    else
        print_limine_header > "$ESP/limine.conf"
    fi
}

ensure_limine_header() {
    local limine_conf="$ESP/limine.conf"
    local tmpfile default_path

    [[ -f "$limine_conf" ]] || return 0
    tmpfile=$(mktemp)
    print_limine_header > "$tmpfile"
    default_path=$(limine_default_path "$limine_conf")
    [[ -z "$default_path" ]] || printf 'default_entry: %s\n' "$default_path" >> "$tmpfile"
    printf '\n' >> "$tmpfile"
    awk '
        BEGIN { in_header = 1 }
        in_header && /^[[:space:]]*$/ { next }
        in_header && /^[[:space:]]*#/ { next }
        in_header && /^[[:space:]]*\// { in_header = 0 }
        in_header {
            key = tolower($0)
            sub(/^[[:space:]]*/, "", key)
            sub(/[[:space:]]*:.*/, "", key)
            if (key ~ /^(timeout|remember_last_entry|default_entry|hash_mismatch_panic|wallpaper|wallpaper_style|term_background|term_foreground|term_background_bright|term_foreground_bright|term_margin|term_margin_gradient|interface_branding|interface_branding_colou?r|interface_help_colou?r|interface_help_colou?r_bright|term_palette|term_palette_bright|backdrop)$/) next
        }
        { print }
    ' "$limine_conf" >> "$tmpfile"
    install -m 644 "$tmpfile" "$limine_conf"
    rm -f "$tmpfile"
}

# limine.conf keeps its entries across runs by design: ensure_limine_header
# refreshes the header and leaves everything below it alone. So an entry that
# FIND_BOOTLOADERS generated on an earlier run outlives the setting being turned
# off, and turning the probe off only stops new ones being written.
#
# Two of them never boot anything. EFI/BOOT/BOOTX64.EFI is Limine's own
# removable-media copy, so an entry aiming there chainloads this menu back into
# itself; the file has to stay, because some firmware looks nowhere else, but
# nothing should offer it as a destination. The other points at a systemd-boot
# this install replaced.
#
# Matched on where an entry points rather than on its label, which Limine writes
# in its own words and which a user may have renamed. Windows and any real OS
# entry are chainloads too, so only these two paths are named.
prune_chainload_entries() {
    local limine_conf="$ESP/limine.conf" tmpfile
    [[ -f "$limine_conf" ]] || return 0
    tmpfile=$(mktemp)
    awk '
        function flush(   i) {
            if (n > 0 && !drop) for (i = 1; i <= n; i++) print buf[i]
            n = 0; drop = 0
        }
        /^[[:space:]]*\// { flush(); buf[++n] = $0; next }
        {
            if (n > 0) {
                buf[++n] = $0
                low = tolower($0)
                if (low ~ /path:/ && (low ~ /efi\/boot\/bootx64\.efi/ || low ~ /efi\/systemd\//)) drop = 1
            } else print
        }
        END { flush() }
    ' "$limine_conf" > "$tmpfile"
    # Never hand back a menu with nothing left to boot. Nothing should be able
    # to drop every entry, since the OS entry was verified present further up and
    # is not one of the paths matched here, but this file decides whether the
    # machine comes back and a cheap check is worth more than the assumption.
    if [[ -s "$tmpfile" ]] && grep -qi 'path:' "$tmpfile" && ! cmp -s "$limine_conf" "$tmpfile"; then
        install -m 644 "$tmpfile" "$limine_conf"
        info "Removed boot entries that lead nowhere"
    fi
    rm -f "$tmpfile"
}

# The header and prune edits change limine.conf after limine-update saved it, so
# an enrolled checksum must be renewed or Limine halts at boot.
prune_and_enroll() {
    prune_chainload_entries
    command -v limine-enroll-config >/dev/null 2>&1 || return 0
    limine-enroll-config >/dev/null || warn "limine-enroll-config failed; run it again before restarting."
}

# limine.conf edits hold the lock limine-entry-tool and limine-snapper-sync use,
# so a snapshot sync never writes into a copy that is being replaced.
with_boot_lock() {
    mkdir -p /run/lock
    ( flock -w 60 9 || error "The boot partition stayed busy; run this again in a minute."; "$@" ) 9>/run/lock/boot-partition.lock
}

# Prints "<file><TAB><value>" for the line limine-snapper-sync uses for a key: the
# last one, reading /etc/default/limine after its own config, value trimmed and unquoted.
lss_setting() {
    local key="$1" file line value hit=""
    for file in /etc/limine-snapper-sync.conf /etc/default/limine; do
        [[ -f "$file" ]] || continue
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ ^[[:space:]]*${key}[[:space:]]*=(.*)$ ]] || continue
            value="${BASH_REMATCH[1]}"
            value="${value#"${value%%[![:space:]]*}"}"
            value="${value%"${value##*[![:space:]]}"}"
            [[ ${#value} -ge 2 && "$value" == \"*\" ]] && value="${value:1:${#value}-2}"
            hit="$file"$'\t'"$value"
        done < "$file"
    done
    [[ -z "$hit" ]] || printf '%s\n' "$hit"
}

# Snapshot entries stop where about 32 MiB of the ESP stays free. An unset value
# or the package's default 85 is replaced; any other is only lowered.
limit_snapshot_esp_usage() {
    local blocks bsize esp_mib limit file conf="" current="" esp="$ESP" esp_path=""
    IFS=$'\t' read -r file esp_path < <(lss_setting ESP_PATH) || true
    [[ -n "$esp_path" && -d "$esp_path" ]] && esp="$esp_path"
    read -r blocks bsize < <(stat -f -c '%b %S' "$esp" 2>/dev/null) || return 0
    esp_mib=$(( blocks * bsize / 1048576 ))
    (( esp_mib > 0 )) || return 0
    limit=$(( 100 - (3200 + esp_mib - 1) / esp_mib ))
    limit=$(( limit > 90 ? 90 : limit < 1 ? 1 : limit ))

    IFS=$'\t' read -r conf current < <(lss_setting LIMIT_USAGE_PERCENT) || true
    [[ "$current" == "$limit" ]] && return 0
    if [[ -n "$conf" && ! ( "$conf" == "/etc/limine-snapper-sync.conf" && "$current" == 85 ) ]]; then
        # Unreadable values count as 85, as limine-snapper-sync falls back to it.
        awk -v c="$current" -v l="$limit" 'BEGIN {
            gsub(/^[ \t]+|[ \t]+$/, "", c)
            if (c !~ /^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?[fFdD]?$/ || c + 0 <= 0 || c + 0 >= 100) c = 85
            exit !(l < c + 0)
        }' || return 0
    fi
    upsert_shell_setting "${conf:-/etc/limine-snapper-sync.conf}" "LIMIT_USAGE_PERCENT" "$limit"
    info "Snapshot boot entries stop at ${limit}% of the ${esp_mib} MiB EFI partition"
}

# --- Checks ---
[[ $EUID -eq 0 ]] || error "This script must be run as root"
[[ -d /sys/firmware/efi ]] || error "System must be booted in UEFI mode"

# Verify btrfs root
ROOT_FSTYPE=$(findmnt -n -o FSTYPE /)
[[ "$ROOT_FSTYPE" == "btrfs" ]] || error "Root filesystem must be btrfs (found: $ROOT_FSTYPE)"

# Get root device and subvolume
ROOT_DEV=$(findmnt -n -o SOURCE /)
ROOT_PART=$(findmnt -n -o SOURCE -T / | sed 's/\[.*\]//')
ROOT_UUID=$(blkid -s UUID -o value "$ROOT_PART")
# A LUKS mapper has a filesystem UUID but no partition UUID of its own.
ROOT_PARTUUID=$(blkid -s PARTUUID -o value "$ROOT_PART" || true)
ROOT_SUBVOL=$(findmnt -n -o OPTIONS / | grep -oP 'subvol=\K[^,]+')

info "Root device: $ROOT_PART"
info "Root UUID: $ROOT_UUID"
info "Root subvolume: $ROOT_SUBVOL"
info "ESP mount: $ESP"

echo ""
echo -e "${YELLOW}This will:${NC}"
echo "  1. Install limine as the UEFI bootloader"
echo "  2. Remove any existing bootloader (GRUB/systemd-boot) once limine is verified"
echo "  3. Install and configure snapper to keep the last 5 updates and a week of history"
echo "  4. Install hooks to auto-generate limine boot entries from snapshots"
echo ""
if [[ "$AUTO_YES" != true ]]; then
  read -rp "Continue? [y/N] " confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || exit 0
fi

# --- Step 1: Install and configure limine FIRST (before removing old bootloader) ---
info "Installing limine..."
pacman -S --needed --noconfirm limine

# Configure the generator-owned Limine setup before we touch any old bootloader.
info "Installing limine entry automation packages..."
if ! command -v limine-mkinitcpio >/dev/null 2>&1 || ! command -v limine-snapper-sync >/dev/null 2>&1; then
    if pacman -Sp limine-snapper-sync limine-mkinitcpio-hook >/dev/null 2>&1; then
        pacman -S --needed --noconfirm limine-snapper-sync limine-mkinitcpio-hook
    else
        error "limine-snapper-sync and limine-mkinitcpio-hook are required for the managed Limine setup but aren't available from any configured repo. Ensure the [mainstream] repo is set up (the MainstreamOS dotfiles installer adds it)."
    fi
fi
command -v limine-update >/dev/null 2>&1 || error "limine-update not found after installing limine-mkinitcpio-hook."
command -v limine-mkinitcpio >/dev/null 2>&1 || error "limine-mkinitcpio not found after installing limine-mkinitcpio-hook."
command -v limine-snapper-sync >/dev/null 2>&1 || error "limine-snapper-sync not found after installation."

info "Seeding Limine header and generator config..."
with_boot_lock write_limine_header
# Before the rename, so the generator keeps updating the entry already here.
bash "$_LSN_DIR/mark-os-entry.sh"
upsert_shell_setting "/etc/default/limine" "TARGET_OS_NAME" '"Mainstream OS\\"'
# Off. The probe reads this ESP only, so the entries it generated were the
# systemd-boot this script had just superseded and an "EFI fallback" pointing at
# $ESP/EFI/BOOT/BOOTX64.EFI, which is Limine itself and chainloads back into
# this menu. Neither boots anything. Another OS worth offering is registered
# explicitly below with limine-entry-tool --add-efi, as Windows already is.
upsert_shell_setting "/etc/default/limine" "FIND_BOOTLOADERS" "no"

ROOT_TOKEN="root=UUID=$ROOT_UUID"
if [[ -n "$ROOT_PARTUUID" ]]; then
    ROOT_TOKEN="root=PARTUUID=$ROOT_PARTUUID"
fi
# Canonical base cmdline from the shared library (Plymouth splash, zswap
# disabled, rd.udev.log_level=3, subvol normalized) written via the single
# cmdline_upsert. Replaces the old per-token seed: drops the now-redundant
# loglevel=0 / systemd.show_status silencing (splash covers it) and adds the
# locked zswap.enabled=0.
read -r -a _base_cmdline <<< "$(gpu_base_cmdline_tokens "$ROOT_TOKEN" "$ROOT_SUBVOL")"
LIMINE_CONF="$ESP/limine.conf" cmdline_upsert "${_base_cmdline[@]}"

info "Generating Limine boot entries from /etc/default/limine and /etc/kernel/cmdline..."
limine-update
with_boot_lock ensure_limine_header
[[ -f "$ESP/limine.conf" ]] || error "Failed to generate $ESP/limine.conf"
# This gate stands between a good menu and removing whatever bootloader was
# here before, so it has to recognise our entry in either form it can take.
# limine-entry-tool marks its own entries with a machine-id comment only while
# it names UKIs after the machine-id. CUSTOM_UKI_NAME replaces that name, and
# post-install sets it, so on those machines the entry is identified by the UKI
# it points at instead and no machine-id ever appears in the file.
_lm_machine_id="$(tr -d '\n' < /etc/machine-id)"
# Read the same layered settings as the generator. Kernel-specific cmdline
# entries are configuration data, not shell array assignments to execute here.
_lm_uki_name="$(
    source /usr/lib/limine/limine-common-functions || exit 1
    load_config || exit 1
    printf '%s' "${CUSTOM_UKI_NAME:-}"
)" || error "Could not read the Limine generator configuration."
_lm_found=0
grep -q "machine-id=${_lm_machine_id}" "$ESP/limine.conf" && _lm_found=1
if [[ $_lm_found -eq 0 && -n "$_lm_uki_name" ]] \
   && grep -q "${_lm_uki_name}_" "$ESP/limine.conf" \
   && compgen -G "$ESP/EFI/Linux/${_lm_uki_name}_*.efi" >/dev/null; then
    _lm_found=1
fi
[[ $_lm_found -eq 1 ]] || error "limine-update did not generate an OS entry for this system."

relabel_limine_nvram_entry "Mainstream OS" "$ESP"

# Register every Windows install on the machine, not just one sharing this ESP.
# limine's FIND_BOOTLOADERS never probes Microsoft's bootmgfw.efi at all.
_LIMINE_WINDOWS="$_LSN_DIR/../../sdata/boot/mainstream-limine-windows"
if [[ -x "$_LIMINE_WINDOWS" ]]; then
    info "Looking for Windows installs to add to the boot menu..."
    "$_LIMINE_WINDOWS" || warn "The Windows boot entry scan did not finish."
fi

info "Limine installed and boot entries generated"

# --- Step 2: Now safe to remove old bootloaders ---
info "Removing old bootloaders..."

if pacman -Qi grub &>/dev/null; then
    pacman -Rns --noconfirm grub 2>/dev/null || true
    rm -rf "$ESP/grub" 2>/dev/null || true
    rm -f "$ESP/EFI/BOOT/grubx64.efi" 2>/dev/null || true
    info "Removed GRUB"
fi

# bootctl only finds the ESP by itself on the layouts it likes, which is why
# $ESP above carries a fallback for when --print-esp-path comes back empty.
# Asking it again here without saying where to look is how a machine with its
# ESP at /boot/efi kept its systemd-boot: is-installed answered no, this branch
# never ran, and the loader Limine had just superseded stayed on the disk to be
# listed back to the user as a boot option that goes nowhere.
_sdb_removed=0
if bootctl --esp-path="$ESP" is-installed &>/dev/null; then
    bootctl --esp-path="$ESP" remove &>/dev/null || true
    _sdb_removed=1
    info "Removed systemd-boot"
fi

# Whatever bootctl declined to claim. The loader binary is what makes a
# superseded systemd-boot appear as an entry, so removing it is enough; its
# $ESP/loader directory is inert without it and may belong to another system
# sharing this ESP, so it is left alone.
#
# $ESP/EFI/BOOT/BOOTX64.EFI is deliberately never touched. Limine installs
# itself there as the removable-media fallback, so deleting it would cost the
# machine a boot path on firmware that looks nowhere else.
if [[ -d "$ESP/EFI/systemd" ]]; then
    rm -rf "$ESP/EFI/systemd" 2>/dev/null || true
    _sdb_removed=1
    info "Removed leftover systemd-boot files from the ESP"
fi

# The NVRAM entry outlives the files it points at, and the firmware keeps
# offering it. Match the entry to this ESP since other installations can
# register the same "Linux Boot Manager" label on their own EFI partitions.
if [[ $_sdb_removed -eq 1 ]] && command -v efibootmgr >/dev/null 2>&1; then
    _esp_partuuid=$(findmnt -n -o PARTUUID "$ESP" 2>/dev/null || true)
    if [[ -n "$_esp_partuuid" ]]; then
        while read -r _bootnum; do
            efibootmgr -b "$_bootnum" -B >/dev/null 2>&1 || true
            info "Removed the systemd-boot NVRAM entry (Boot$_bootnum)"
        done < <(efibootmgr -v 2>/dev/null \
            | grep -Fi ",GPT,${_esp_partuuid}," \
            | sed -nE 's/^Boot([0-9A-Fa-f]{4})\*?[[:space:]]+Linux Boot Manager[[:space:]]+HD\(.*/\1/p')
    fi
fi

# Say the menu over again now that the old loader is gone, then take out the
# entries that lead nowhere. Regeneration first, so the prune has the last word.
# The prune runs either way: an install can carry the fallback entry from an
# earlier run without having had systemd-boot on it at all.
# When called from ./setup install with MAINSTREAM_DEFER_INITRAMFS=1, skip this
# second limine-update pass because 2.setups.sh runs one consolidated
# limine-mkinitcpio right after Plymouth and GPU autoconfig finish.
if [[ $_sdb_removed -eq 1 && "${MAINSTREAM_DEFER_INITRAMFS:-0}" != 1 ]] && command -v limine-update >/dev/null 2>&1; then
    limine-update >/dev/null 2>&1 || warn "limine-update failed after removing systemd-boot."
fi
with_boot_lock prune_and_enroll

# --- Step 3: Install and configure snapper ---
info "Installing snapper..."
pacman -S --needed --noconfirm snapper snap-pac

# Keep an existing snapshot layout mounted and intact when resuming setup.
if [[ -f /etc/snapper/configs/root ]]; then
    "${snapper_cmd[@]}" -c root list >/dev/null || error "The existing root snapshot configuration could not be read."
    info "Using the existing root snapshot configuration."
else
    # Only prepare an empty snapshot location when creating a new config.
    # Check before unmounting: an unmounted directory can hide saved snapshots.
    if [[ -d /.snapshots ]]; then
        _snapshot_contents=$(find /.snapshots -mindepth 1 -maxdepth 1 -print -quit) \
            || error "Could not check the existing snapshot directory."
        [[ -z "$_snapshot_contents" ]] \
            || error "The snapshot directory is not empty but has no root configuration; restore its Snapper configuration before rerunning setup."
    fi
    if findmnt /.snapshots &>/dev/null; then
        umount /.snapshots
    fi
    if btrfs subvolume show /.snapshots &>/dev/null 2>&1; then
        btrfs subvolume delete /.snapshots
    fi
    if [[ -d /.snapshots ]]; then
        rmdir /.snapshots
    fi
    "${snapper_cmd[@]}" -c root create-config /
fi

# snapper creates its own .snapshots subvolume, but we may want to manage it ourselves
# For snapshot booting, we need /.snapshots accessible

# The ISO's limits: the last 5 updates (a pre and a post snapshot each) and a week of history.
info "Configuring snapper to keep the last 5 updates and a week of history..."
"${snapper_cmd[@]}" -c root set-config "NUMBER_LIMIT=10" "NUMBER_LIMIT_IMPORTANT=5" \
    "TIMELINE_CREATE=yes" "TIMELINE_CLEANUP=yes" "TIMELINE_LIMIT_HOURLY=5" "TIMELINE_LIMIT_DAILY=7" \
    "TIMELINE_LIMIT_WEEKLY=0" "TIMELINE_LIMIT_MONTHLY=0" "TIMELINE_LIMIT_QUARTERLY=0" "TIMELINE_LIMIT_YEARLY=0"

# Enable snapper timers
systemctl enable "${timer_args[@]}" snapper-timeline.timer snapper-cleanup.timer

info "Snapper configured"

# --- Step 4: Enable snapshot sync now that Limine is generator-managed ---
limit_snapshot_esp_usage
systemctl enable "${timer_args[@]}" limine-snapper-sync.service

# --- Step 5: Create initial snapshot ---
info "Creating initial snapshot..."
"${snapper_cmd[@]}" -c root create --description "Fresh install" --type single
if (( ${#timer_args[@]} )); then
    limine-snapper-sync || warn "limine-snapper-sync failed after creating the initial snapshot. You can rerun it manually once the system is up."
fi

info "Setup complete!"
echo ""
echo -e "${GREEN}Summary:${NC}"
echo "  Bootloader: limine (UEFI)"
echo "  Snapshots:  snapper (root config)"
echo "  Keeps: the last 5 updates and a week of history"
echo "  Config: $ESP/limine.conf"
echo ""
echo "  Snapshot boot entries are managed automatically by limine-snapper-sync."
echo "  snap-pac triggers snapshots on package installs/removals."
echo ""
echo "  Run 'snapper -c root list' to view snapshots"
echo "  Run 'snapper -c root create -d \"description\"' to create a manual snapshot"
