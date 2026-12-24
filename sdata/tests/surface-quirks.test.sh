#!/usr/bin/env bash
# Isolated tests for the Microsoft Surface parts of mainstream-hardware-quirks: iptsd for the
# touchscreen, and the Type Cover's drivers in the boot image. Runs in a temp tree with stubs.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
QUIRKS="$REPO_ROOT/sdata/dist-arch/mainstream-system/mainstream-hardware-quirks"
MODULES=(pinctrl_tigerlake intel_lpss_pci 8250_dw surface_aggregator surface_aggregator_registry
    surface_aggregator_hub surface_hid)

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
module_line() { grep '^MODULES=' "$1/root/etc/mkinitcpio.conf"; }
module_list() { sed -nE 's/^MODULES=\((.*)\)$/\1/p' "$1/root/etc/mkinitcpio.conf" | tr ' ' '\n' | sed '/^$/d' | sort; }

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

echo "=== Type Cover at the disk password ==="
out="$(run_quirks "$SP8")"
chk "a Surface Pro 8 gets each driver once" "$(module_list "$SP8")" "$(printf '%s?\n' "${MODULES[@]}" | sort)"
chk "the change is named in the log" "$(grep -c 'Surface' <<<"$out")" "1"
before="$(< "$SP8/root/etc/mkinitcpio.conf")"
out="$(run_quirks "$SP8")"
chk "a second run changes nothing" "$(< "$SP8/root/etc/mkinitcpio.conf")" "$before"
chk "and says nothing" "$(grep -c 'Surface' <<<"$out" || true)" "0"
chk "the other settings stay" "$(sed 1,2d "$SP8/root/etc/mkinitcpio.conf")" \
    "HOOKS=(base systemd autodetect keyboard sd-vconsole sd-encrypt)"
chk "no boot image is rebuilt here" "$(cat "$SP8/calls" 2>/dev/null | grep mkinitcpio || true)" ""

OWN="$(new_env own 'Microsoft Corporation' 'Surface Pro 8' a0d0)"
sed -i 's/^MODULES=.*/MODULES=(btrfs surface_aggregator surface_hid)/' "$OWN/root/etc/mkinitcpio.conf"
run_quirks "$OWN" >/dev/null
chk "drivers someone added themselves are not doubled" "$(module_list "$OWN" | tr -d '?' | sort)" \
    "$(printf '%s\n' btrfs "${MODULES[@]}" | sort)"

for other in 'Microsoft Corporation|Surface Pro 9' 'Microsoft Corporation|Virtual Machine' 'Dell Inc.|Surface Pro 8'; do
    D="$(new_env "other-${other//[^A-Za-z0-9]/-}" "${other%|*}" "${other#*|}" a0d0)"
    run_quirks "$D" >/dev/null
    chk "${other/|/, } keeps its boot image as it is" "$(module_line "$D")" "MODULES=()"
done

rm "$OWN/root/etc/mkinitcpio.conf"
run_quirks "$OWN" >/dev/null
chk "a missing mkinitcpio.conf is not created" "$([[ -e "$OWN/root/etc/mkinitcpio.conf" ]] && echo yes || echo no)" "no"

echo
printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
