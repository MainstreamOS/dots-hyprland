#!/usr/bin/env bash
# security-status.sh: unprivileged status probe for Secure Boot and the anti-cheat
# checklist in Settings > Gaming.
#
# Prints one JSON object to stdout and needs no root privileges. What only root can
# read (the signing keys, sbctl verification) comes from the state file the helper
# leaves at ${SECURITY_STATE_FILE:-/var/lib/mainstream/security-state.json}.
set -uo pipefail
export LC_ALL=C

SECURITY_HELPER="${SECURITY_HELPER:-/usr/lib/mainstream/system-security}"
SECURITY_STATE_FILE="${SECURITY_STATE_FILE:-/var/lib/mainstream/security-state.json}"
EFIVARS_DIR="${EFIVARS_DIR:-/sys/firmware/efi/efivars}"
LIMINE_DEFAULT_CONF="${LIMINE_DEFAULT_CONF:-/etc/default/limine}"
ROOT_MOUNT="${ROOT_MOUNT:-/}"
TPM_VERSION_FILE="${TPM_VERSION_FILE:-/sys/class/tpm/tpm0/tpm_version_major}"
TPM_PCR_DIR="${TPM_PCR_DIR:-/sys/class/tpm/tpm0/pcr-sha256}"
SYS_IOMMU_CLASS="${SYS_IOMMU_CLASS:-/sys/class/iommu}"
SYS_IOMMU_GROUPS="${SYS_IOMMU_GROUPS:-/sys/kernel/iommu_groups}"
ACPI_TABLES_DIR="${ACPI_TABLES_DIR:-/sys/firmware/acpi/tables}"
SYS_LOCKDOWN="${SYS_LOCKDOWN:-/sys/kernel/security/lockdown}"
SYS_LSM="${SYS_LSM:-/sys/kernel/security/lsm}"
PROC_KEXEC_LOAD_DISABLED="${PROC_KEXEC_LOAD_DISABLED:-/proc/sys/kernel/kexec_load_disabled}"
SBCTL_DB_KEY="${SBCTL_DB_KEY:-/var/lib/sbctl/keys/db/db.key}"
SBCTL_DB_KEY_ALT="${SBCTL_DB_KEY_ALT:-/usr/share/secureboot/keys/db/db.key}"
KEYS_KEPT_STAMP="${KEYS_KEPT_STAMP:-/var/log/mainstream/secure-boot-keys}"
SIGNING_CERT_RECORD="${SIGNING_CERT_RECORD:-/var/log/mainstream/secure-boot-cert-sha256}"
MODULES_DIR="${MODULES_DIR:-/usr/lib/modules}"
KERNEL_RELEASE="${KERNEL_RELEASE-$(uname -r 2>/dev/null)}"
AC_KERNEL=mainstream-performance-eac

here=${BASH_SOURCE[0]%/*}
[[ $here == "${BASH_SOURCE[0]}" ]] && here=.
source "$here/common.sh"

read_efivar_flag() {
    local file=$1 val=""
    [[ -r $file ]] || return 1
    val=$(od -An -t u1 -j4 -N1 -- "$file" 2>/dev/null | tr -d '[:space:]')
    [[ $val == "1" ]]
}

# Leaves a file's first line in REPLY, or nothing when the file cannot be read.
read_line() {
    REPLY=""
    [[ -r $1 ]] && { IFS= read -r REPLY <"$1"; } 2>/dev/null
    return 0
}

dir_has_entries() {
    local entry
    for entry in "$1"/*; do
        [[ -e $entry ]] && return 0
    done
    return 1
}

# Whether the firmware's db is known to lack the certificate. Only a verdict the
# parser prints counts, so a Python that fails reads as no evidence.
firmware_lacks_cert() {  # $1 = SHA-256 of the certificate, lowercase hex
    local db="$EFIVARS_DIR/db-d719b2cb-3d3a-4596-a3bc-dad00e67656f"
    # No db reads as no keys only where the firmware's other Secure Boot variables show.
    [[ -e $db ]] || { [[ -r $EFIVARS_DIR/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c ]]; return; }
    [[ $(python3 -I -S - "$db" "$1" 2>/dev/null <<'PY'
import sys, hashlib
X509 = bytes.fromhex("a159c0a5e494a74a87b5ab155c2bf072")
try:
    data = open(sys.argv[1], "rb").read()[4:]
except OSError:
    sys.exit("unreadable")
i = 0
while i < len(data):
    if i + 28 > len(data):
        sys.exit("truncated")
    size, header, sig = (int.from_bytes(data[i + n:i + n + 4], "little") for n in (16, 20, 24))
    if size < 28 or i + size > len(data) or sig <= 16 or (size - 28 - header) % sig:
        sys.exit("malformed")
    if data[i:i + 16] == X509:
        j = i + 28 + header
        while j + sig <= i + size:
            if hashlib.sha256(data[j + 16:j + sig]).hexdigest() == sys.argv[2]:
                sys.exit(0)
            j += sig
    i += size
print("absent")
PY
) == absent ]]
}

helper=false
uefi=false
secure_boot=false
setup_mode=false
sbctl_installed=false
sbctl_keys_exist=false
signing_keys_kept=false
firmware_keys_reset=false
windows_detected=false
bitlocker_detected=false
unsupported_reason=""

tpm2=false
measured_boot=false
iommu=false
iommu_passthrough=false
iommu_firmware=false
lockdown=unknown
kexec_disabled=false
bpf_lsm=false
ac_kernel=false
ac_start=false
ac_skipped=false

# What the helper last recorded, and what stands in for it until it has.
state_default='{"sbctlKeysExist":false,"sbctlVerified":false}'
state=$state_default

[[ -x $SECURITY_HELPER ]] && helper=true

if [[ -d $EFIVARS_DIR ]]; then
    uefi=true
    if read_efivar_flag "$EFIVARS_DIR/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"; then
        secure_boot=true
    fi
    if read_efivar_flag "$EFIVARS_DIR/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c"; then
        setup_mode=true
    fi
fi

command -v sbctl >/dev/null 2>&1 && sbctl_installed=true

if command -v lsblk >/dev/null 2>&1; then
    fstypes=$(lsblk -no FSTYPE 2>/dev/null || true)
    if grep -qiE '^[[:space:]]*BitLocker[[:space:]]*$' <<<"$fstypes"; then
        bitlocker_detected=true
        windows_detected=true
    fi
    if grep -qiE '^[[:space:]]*ntfs[[:space:]]*$' <<<"$fstypes"; then
        windows_detected=true
    fi
fi

if [[ $windows_detected == false ]]; then
    limine_candidates=()
    esp_from_conf=$(limine_setting ESP_PATH)
    [[ -n $esp_from_conf ]] && limine_candidates+=("${esp_from_conf%/}/limine.conf")
    limine_candidates+=("/boot/efi/limine.conf" "/efi/limine.conf" "/boot/limine.conf" "/limine/limine.conf")
    for lc in "${limine_candidates[@]}"; do
        if [[ -r $lc ]] && grep -qiE 'bootmgfw|Windows' "$lc" 2>/dev/null; then
            windows_detected=true
            break
        fi
    done
fi

if [[ -r $SECURITY_STATE_FILE && -f $SECURITY_STATE_FILE ]]; then
    state=$(jq -cs '
        (.[0] | if type == "object" then . else {} end)
        | {
            sbctlKeysExist: (.sbctlKeysExist == true),
            sbctlVerified: (.sbctlVerified == true),
            antiCheatReady: (.antiCheatReady == true),
            antiCheatCaEnrolled: (.antiCheatCaEnrolled == true)
        }' "$SECURITY_STATE_FILE" 2>/dev/null) || state=$state_default
fi

# The helper leaves this beside its log once the keys are on their own subvolume. A
# restored snapshot keeps the log, so it shows a system that lost sight of its keys.
[[ -e $KEYS_KEPT_STAMP ]] && signing_keys_kept=true

# A BIOS update can put the factory keys back: Secure Boot reads off, the firmware is
# out of Setup Mode, and the certificate the helper recorded is gone from db.
read_line "$SIGNING_CERT_RECORD"
if [[ $uefi == true && $secure_boot == false && $setup_mode == false && $REPLY =~ ^[0-9a-f]{64}$ ]]; then
    firmware_lacks_cert "$REPLY" && firmware_keys_reset=true
fi

# Override sbctlKeysExist if db.key is directly readable
if [[ -r $SBCTL_DB_KEY || -r $SBCTL_DB_KEY_ALT ]]; then
    sbctl_keys_exist=true
fi

unsupported_reason=$(boot_unsupported_reason)

# Absent while the chip is switched off in the firmware. A TPM 1.2 reads 1.
read_line "$TPM_VERSION_FILE"
[[ $REPLY == 2 ]] && tpm2=true

# The firmware fills PCR 0 to 7 by itself. These four are only extended by a boot
# manager or a kernel that measures what it starts.
for pcr in 8 9 11 12; do
    read_line "$TPM_PCR_DIR/$pcr"
    if [[ $REPLY =~ ^[0-9A-Fa-f]+$ && $REPLY == *[!0]* ]]; then
        measured_boot=true
        break
    fi
done

if dir_has_entries "$SYS_IOMMU_CLASS" && dir_has_entries "$SYS_IOMMU_GROUPS"; then
    iommu=true
fi
# The firmware lists its IOMMU (DMAR for Intel VT-d, IVRS for AMD-Vi) when it is turned on, even where
# the running kernel leaves it unused, as Intel kernels do without intel_iommu=on.
if [[ -e $ACPI_TABLES_DIR/DMAR || -e $ACPI_TABLES_DIR/IVRS ]]; then
    iommu_firmware=true
fi
for group_type in "$SYS_IOMMU_GROUPS"/*/type; do
    read_line "$group_type"
    if [[ $REPLY == identity ]]; then
        iommu_passthrough=true
        break
    fi
done

read_line "$SYS_LOCKDOWN"
if [[ $REPLY =~ \[(none|integrity|confidentiality)\] ]]; then
    lockdown=${BASH_REMATCH[1]}
fi

read_line "$PROC_KEXEC_LOAD_DISABLED"
[[ $REPLY == 1 ]] && kexec_disabled=true

read_line "$SYS_LSM"
[[ ,$REPLY, == *,bpf,* ]] && bpf_lsm=true

for pkgbase in "$MODULES_DIR"/*/pkgbase; do
    read_line "$pkgbase"
    [[ $REPLY == "$AC_KERNEL" && -f ${pkgbase%/pkgbase}/vmlinuz ]] && ac_kernel=true
done
# This start came through the anti-cheat systemd-boot, which names its own file in
# the boot loader's variables, and runs the anti-cheat kernel.
loader_image="$EFIVARS_DIR/LoaderImageIdentifier-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f"
if [[ $KERNEL_RELEASE == *-"$AC_KERNEL" && -r $loader_image ]] \
   && tail -c +5 -- "$loader_image" 2>/dev/null | tr -d '\0' | grep -qi 'mainstream-eac'; then
    ac_start=true
fi
# The restart was asked to go through it and this start did not: the firmware passed
# over the one-time choice, as Fast Boot does on some boards.
boot_next=$(od -An -t x2 -j4 -N2 -- "$EFIVARS_DIR/BootNext-8be4df61-93ca-11d2-aa0d-00e098032b8c" 2>/dev/null | tr -d '[:space:]')
if [[ $ac_start == false && $boot_next =~ ^[0-9a-f]{4}$ ]] \
   && tail -c +5 -- "$EFIVARS_DIR/Boot${boot_next^^}-8be4df61-93ca-11d2-aa0d-00e098032b8c" 2>/dev/null \
      | tr -d '\0' | grep -qF 'Mainstream OS (Anti-Cheat)'; then
    ac_skipped=true
fi

exec jq -nc \
    --argjson helper "$helper" \
    --arg unsupportedReason "$unsupported_reason" \
    --argjson uefi "$uefi" \
    --argjson secureBoot "$secure_boot" \
    --argjson setupMode "$setup_mode" \
    --argjson sbctlInstalled "$sbctl_installed" \
    --argjson sbctlKeysExist "$sbctl_keys_exist" \
    --argjson state "$state" \
    --argjson signingKeysKept "$signing_keys_kept" \
    --argjson firmwareKeysReset "$firmware_keys_reset" \
    --argjson windowsDetected "$windows_detected" \
    --argjson bitlockerDetected "$bitlocker_detected" \
    --argjson tpm2 "$tpm2" \
    --argjson measuredBoot "$measured_boot" \
    --argjson iommu "$iommu" \
    --argjson iommuPassthrough "$iommu_passthrough" \
    --argjson iommuFirmware "$iommu_firmware" \
    --arg lockdown "$lockdown" \
    --argjson kexecDisabled "$kexec_disabled" \
    --argjson bpfLsm "$bpf_lsm" \
    --argjson acKernel "$ac_kernel" \
    --argjson acStart "$ac_start" \
    --argjson acSkipped "$ac_skipped" \
    '{
        helper: $helper,
        unsupportedReason: $unsupportedReason,
        uefi: $uefi,
        secureBoot: $secureBoot,
        setupMode: $setupMode,
        sbctlInstalled: $sbctlInstalled,
        sbctlKeysExist: ($sbctlKeysExist or $state.sbctlKeysExist),
        sbctlVerified: $state.sbctlVerified,
        signingKeysKept: $signingKeysKept,
        firmwareKeysReset: $firmwareKeysReset,
        windowsDetected: $windowsDetected,
        bitlockerDetected: $bitlockerDetected,
        antiCheat: {
            tpm2: $tpm2,
            measuredBoot: $measuredBoot,
            iommu: $iommu,
            iommuPassthrough: $iommuPassthrough,
            iommuFirmware: $iommuFirmware,
            lockdown: $lockdown,
            kexecDisabled: $kexecDisabled,
            bpfLsm: $bpfLsm,
            kernelInstalled: $acKernel,
            startReady: ($state.antiCheatReady == true),
            certificateEnrolled: ($state.antiCheatCaEnrolled == true),
            startedThroughIt: $acStart,
            startSkipped: $acSkipped
        }
    }'
