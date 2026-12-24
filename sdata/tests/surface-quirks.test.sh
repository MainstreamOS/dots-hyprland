#!/usr/bin/env bash
# Isolated tests for the Microsoft Surface parts of mainstream-hardware-quirks: iptsd for the
# touchscreen. Runs in a temp tree with stubs.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
QUIRKS="$REPO_ROOT/sdata/dist-arch/mainstream-system/mainstream-hardware-quirks"

export DBUS_SESSION_BUS_ADDRESS="unix:path=/nonexistent"
export GSETTINGS_BACKEND="memory"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0

chk() {
    local name="$1" got="$2" want="$3"
    if [[ "$got" == "$want" ]]; then
        printf '  PASS  %s\n' "$name"
        PASS=$((PASS + 1))
    else
        printf '  FAIL  %s\n    got:  %q\n    want: %q\n' "$name" "$got" "$want" >&2
        FAIL=$((FAIL + 1))
    fi
}

# new_env <name> <vendor> <product> [pci device ids...]
new_env() {
    local dir="$WORK/$1" vendor="$2" product="$3" slot=0 id tool
    shift 3
    mkdir -p "$dir"/{sys/bus/pci/devices,sys/class/dmi/id,sys/class/power_supply,proc,bin,root/etc}
    printf '%s\n' "$vendor" > "$dir/sys/class/dmi/id/sys_vendor"
    printf '%s\n' "$product" > "$dir/sys/class/dmi/id/product_name"
    printf 'vendor_id\t: GenuineIntel\nmodel\t\t: 140\n' > "$dir/proc/cpuinfo"
    printf '# MODULES\nMODULES=()\nHOOKS=(base systemd autodetect keyboard sd-vconsole sd-encrypt)\n' > "$dir/root/etc/mkinitcpio.conf"
    for id in "$@"; do
        mkdir -p "$dir/sys/bus/pci/devices/0000:00:1$slot.0"
        printf '0x8086\n' > "$dir/sys/bus/pci/devices/0000:00:1$slot.0/vendor"
        printf '0x%s\n' "$id" > "$dir/sys/bus/pci/devices/0000:00:1$slot.0/device"
        slot=$((slot + 1))
    done
    printf '#!/usr/bin/env bash\n[[ "$1" != -Si || " ${REPO_PACKAGES:-iptsd} " == *" $2 "* ]]\n' > "$dir/bin/pacman"
    for tool in systemctl gsettings hyprctl notify-send sudo mkinitcpio limine-mkinitcpio; do
        printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/calls"\n' "$tool" "$dir" > "$dir/bin/$tool"
    done
    chmod +x "$dir"/bin/*
    printf '%s\n' "$dir"
}

run_quirks() {
    local dir="$1"; shift
    PATH="$dir/bin:$PATH" MAINSTREAM_SYS_ROOT="$dir/sys" MAINSTREAM_PROC_ROOT="$dir/proc" \
        MAINSTREAM_ROOT="$dir/root" bash "$QUIRKS" "$@"
}

packages() { run_quirks "$1" --packages | grep -x iptsd || echo none; }

echo "=== Touch and pen ==="
SP8="$(new_env sp8 'Microsoft Corporation' 'Surface Pro 8' a0d0 9a19)"
chk "a Surface Pro 8 gets iptsd" "$(packages "$SP8")" "iptsd"
chk "a repository without iptsd adds nothing" "$(REPO_PACKAGES=other packages "$SP8")" "none"
chk "another maker's laptop with the same touch controller gets nothing" \
    "$(packages "$(new_env dell 'Dell Inc.' 'XPS 13 9310' a0d0)")" "none"
chk "a Hyper-V machine gets nothing" \
    "$(packages "$(new_env hyperv 'Microsoft Corporation' 'Virtual Machine' a0d0)")" "none"
chk "a Surface without that controller gets nothing" \
    "$(packages "$(new_env go 'Microsoft Corporation' 'Surface Go 3' 9b41)")" "none"

echo
printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
