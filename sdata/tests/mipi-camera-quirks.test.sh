#!/usr/bin/env bash
# Isolated tests for MIPI camera hardware quirks and WirePlumber camera-wait-access.
# Runs entirely in a temp tree with stubbed pacman/udevadm and disconnected D-Bus.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
QUIRKS="$REPO_ROOT/sdata/dist-arch/mainstream-system/mainstream-hardware-quirks"
WAIT_HELPER="$REPO_ROOT/sdata/dist-arch/mainstream-system/camera-wait-access"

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

chk_rc() {
    local name="$1" rc="$2" want="$3"
    chk "$name" "$rc" "$want"
}

# Build a clean fake root/sys/proc/bin sandbox per test case.
new_env() {
    local dir="$WORK/$1"
    mkdir -p "$dir"/{sys/bus/pci/devices,sys/bus/media/devices,sys/bus/platform/drivers,sys/class/dmi/id,sys/class/power_supply,proc,dev,bin,root/etc/skel/.config,root/usr/bin,root/var/lib/mainstream}
    printf 'Generic\n' > "$dir/sys/class/dmi/id/sys_vendor"
    printf 'Desktop\n' > "$dir/sys/class/dmi/id/product_name"
    printf 'vendor_id\t: AuthenticAMD\nmodel\t\t: 97\n' > "$dir/proc/cpuinfo"
    printf '/bin/bash\n/usr/bin/zsh\n' > "$dir/root/etc/shells"
    printf 'alice:x:1000:1000:Alice:/home/alice:/usr/bin/zsh\nnobody:x:65534:65534:Nobody:/:/usr/bin/nologin\n' > "$dir/root/etc/passwd"
    mkdir -p "$dir/root/home/alice/.config"

    cat > "$dir/bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-Si" ]]; then
    case "${2:-}" in
        pipewire-libcamera|gst-plugin-pipewire) exit 0 ;;
        *) exit 1 ;;
    esac
fi
exit 0
EOF
    chmod +x "$dir/bin/pacman"

    # Logging stubs for desktop-touching tools so nothing can ever reach the live session.
    for tool in gsettings kwriteconfig6 hyprctl notify-send dbus-send systemctl; do
        printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/$tool"
        chmod +x "$dir/bin/$tool"
    done
    printf '%s\n' "$dir"
}

run_quirks() {
    local dir="$1"; shift
    PATH="$dir/bin:$PATH" \
    MAINSTREAM_SYS_ROOT="$dir/sys" \
    MAINSTREAM_PROC_ROOT="$dir/proc" \
    MAINSTREAM_ROOT="$dir/root" \
        bash "$QUIRKS" "$@"
}

add_pci() {
    local dir="$1" slot="$2" vendor="$3" device="$4" driver="${5:-}"
    mkdir -p "$dir/sys/bus/pci/devices/$slot"
    printf '%s\n' "$vendor" > "$dir/sys/bus/pci/devices/$slot/vendor"
    printf '%s\n' "$device" > "$dir/sys/bus/pci/devices/$slot/device"
    if [[ -n "$driver" ]]; then
        mkdir -p "$dir/sys/bus/pci/drivers/$driver"
        ln -sfn "$dir/sys/bus/pci/drivers/$driver" "$dir/sys/bus/pci/devices/$slot/driver"
    fi
}

echo "=== 1. Non-MIPI desktop (UVC-only) ==="
D="$(new_env desktop)"
add_pci "$D" 0000:00:14.0 0x8086 0x51ed xhci_hcd
printf -- '--ozone-platform-hint=wayland\n--enable-features=TouchpadOverscrollHistoryNavigation\n' \
    > "$D/root/home/alice/.config/chromium-flags.conf"
pkgs="$(run_quirks "$D" --packages)"
chk "desktop --packages emits no camera packages" "$pkgs" ""
run_quirks "$D" >/dev/null
chk "desktop leaves chromium-flags.conf untouched" \
    "$(cat "$D/root/home/alice/.config/chromium-flags.conf")" \
    $'--ozone-platform-hint=wayland\n--enable-features=TouchpadOverscrollHistoryNavigation'
chk "desktop creates no Firefox policy" "$([[ -e "$D/root/etc/firefox/policies/policies.json" ]] && echo yes || echo no)" "no"

echo "=== 2. Intel IPU7 (HP OmniBook X 17 / Lunar Lake 8086:645d) ==="
D="$(new_env ipu7)"
add_pci "$D" 0000:00:05.0 0x8086 0x645d intel-ipu7
touch "$D/root/usr/bin/chromium" "$D/root/usr/bin/firefox" "$D/root/usr/bin/zen-browser"
chmod +x "$D/root/usr/bin/chromium" "$D/root/usr/bin/firefox" "$D/root/usr/bin/zen-browser"

# Existing flags with existing --enable-features and comment
cat > "$D/root/home/alice/.config/chromium-flags.conf" <<'EOF'
--password-store=gnome-libsecret
--enable-features=TouchpadOverscrollHistoryNavigation # keep this comment
EOF

# Existing flags without --enable-features and without trailing newline
printf -- '--password-store=gnome-libsecret' > "$D/root/home/alice/.config/chrome-flags.conf"

# Existing flags where --enable-features is only commented out
cat > "$D/root/home/alice/.config/brave-flags.conf" <<'EOF'
# --enable-features=SomeDisabledThing
--ozone-platform-hint=wayland
EOF

# Existing Firefox policy (e.g. from mpris-hyprland)
mkdir -p "$D/root/etc/firefox/policies"
cat > "$D/root/etc/firefox/policies/policies.json" <<'EOF'
{
  "policies": {
    "ExtensionSettings": {
      "firefox-mpris-hyprland@MainstreamOS": {
        "installation_mode": "force_installed"
      }
    }
  }
}
EOF

# Distribution Zen policy (no /etc/zen/policies/policies.json yet)
mkdir -p "$D/root/opt/zen-browser-bin/distribution"
cat > "$D/root/opt/zen-browser-bin/distribution/policies.json" <<'EOF'
{
  "policies": {
    "DisableAppUpdate": true,
    "DefaultSerialGuardSetting": 3
  }
}
EOF

pkgs="$(run_quirks "$D" --packages)"
chk "IPU7 --packages includes pipewire-libcamera and gst-plugin-pipewire" \
    "$pkgs" $'pipewire-libcamera\ngst-plugin-pipewire'

out="$(run_quirks "$D")"
chk "IPU7 quirk logs browser PipeWire enablement" \
    "$(grep -c 'Enabled PipeWire camera capture' <<<"$out")" "1"

chk "chromium-flags.conf appends feature before comment" \
    "$(grep '^--enable-features=' "$D/root/home/alice/.config/chromium-flags.conf")" \
    "--enable-features=TouchpadOverscrollHistoryNavigation,WebRtcPipeWireCamera # keep this comment"

chk "chrome-flags.conf adds newline and --enable-features" \
    "$(cat "$D/root/home/alice/.config/chrome-flags.conf")" \
    $'--password-store=gnome-libsecret\n--enable-features=WebRtcPipeWireCamera'

chk "brave-flags.conf ignores commented --enable-features and appends real line" \
    "$(cat "$D/root/home/alice/.config/brave-flags.conf")" \
    $'# --enable-features=SomeDisabledThing\n--ozone-platform-hint=wayland\n--enable-features=WebRtcPipeWireCamera'

chk "skel chromium-flags.conf created when Chromium is installed" \
    "$(cat "$D/root/etc/skel/.config/chromium-flags.conf")" \
    "--enable-features=WebRtcPipeWireCamera"

chk "Firefox policy preserves ExtensionSettings" \
    "$(jq -r '.policies.ExtensionSettings["firefox-mpris-hyprland@MainstreamOS"].installation_mode' "$D/root/etc/firefox/policies/policies.json")" \
    "force_installed"

chk "Firefox policy adds PipeWire camera as default (unlocked)" \
    "$(jq -c '.policies.Preferences["media.webrtc.camera.allow-pipewire"]' "$D/root/etc/firefox/policies/policies.json")" \
    '{"Value":true,"Status":"default"}'

chk "Zen policy seeds DisableAppUpdate from distribution baseline" \
    "$(jq -r '.policies.DisableAppUpdate' "$D/root/etc/zen/policies/policies.json")" \
    "true"

chk "Zen policy adds PipeWire camera as default (unlocked)" \
    "$(jq -c '.policies.Preferences["media.webrtc.camera.allow-pipewire"]' "$D/root/etc/zen/policies/policies.json")" \
    '{"Value":true,"Status":"default"}'

# Re-running is idempotent and respects user opting out afterwards
printf -- '--enable-features=TouchpadOverscrollHistoryNavigation\n' \
    > "$D/root/home/alice/.config/chromium-flags.conf"
out2="$(run_quirks "$D")"
chk "re-run is silent when already applied" "$out2" ""
chk "user manual removal of WebRtcPipeWireCamera is respected on re-run" \
    "$(cat "$D/root/home/alice/.config/chromium-flags.conf")" \
    "--enable-features=TouchpadOverscrollHistoryNavigation"

echo "=== 3. Existing Firefox policy override + Intel IPU6 + driver-bound IPU8 + QCOM CAMSS ==="
D="$(new_env ipu6)"
add_pci "$D" 0000:00:05.0 0x8086 0x7d19
mkdir -p "$D/root/etc/firefox/policies"
cat > "$D/root/etc/firefox/policies/policies.json" <<'EOF'
{
  "policies": {
    "Preferences": {
      "media.webrtc.camera.allow-pipewire": {
        "Value": false,
        "Status": "locked"
      }
    }
  }
}
EOF
pkgs="$(run_quirks "$D" --packages)"
chk "IPU6 (8086:7d19) --packages requests camera stack" "$pkgs" $'pipewire-libcamera\ngst-plugin-pipewire'
run_quirks "$D" >/dev/null
chk "existing Firefox admin override is preserved" \
    "$(jq -c '.policies.Preferences["media.webrtc.camera.allow-pipewire"]' "$D/root/etc/firefox/policies/policies.json")" \
    '{"Value":false,"Status":"locked"}'

D="$(new_env ipu8)"
add_pci "$D" 0000:00:05.0 0x8086 0xffff intel-ipu8
chk "future driver-bound intel-ipu8 detected" "$(run_quirks "$D" --packages)" $'pipewire-libcamera\ngst-plugin-pipewire'

D="$(new_env qcom)"
mkdir -p "$D/sys/bus/platform/drivers/qcom-camss" "$D/sys/devices/acb3000.camss"
ln -s "$D/sys/devices/acb3000.camss" "$D/sys/bus/platform/drivers/qcom-camss/acb3000.camss"
chk "Qualcomm CAMSS platform device detected" "$(run_quirks "$D" --packages)" $'pipewire-libcamera\ngst-plugin-pipewire'

# Make sure a driver directory containing only 'module' symlink does NOT false-positive
D="$(new_env qcom_empty)"
mkdir -p "$D/sys/bus/platform/drivers/qcom-camss" "$D/sys/module/qcom_camss"
ln -s "$D/sys/module/qcom_camss" "$D/sys/bus/platform/drivers/qcom-camss/module"
chk "qcom-camss with only module symlink does not false-positive" "$(run_quirks "$D" --packages)" ""

echo "=== 4. WirePlumber camera-wait-access helper ==="
# 4a: UVC-only camera (real bus-device sysfs layout: /sys/bus/media/devices/media0 -> .../1-2:1.0/media0)
D="$(new_env wait_uvc)"
mkdir -p "$D/sys/devices/pci0000:00/usb1/1-2/1-2:1.0/media0" "$D/sys/bus/usb/drivers/uvcvideo"
ln -s "$D/sys/bus/usb/drivers/uvcvideo" "$D/sys/devices/pci0000:00/usb1/1-2/1-2:1.0/driver"
ln -s "$D/sys/devices/pci0000:00/usb1/1-2/1-2:1.0/media0" "$D/sys/bus/media/devices/media0"
touch "$D/dev/media0"
chmod 000 "$D/dev/media0"
cat > "$D/bin/udevadm" <<EOF
#!/usr/bin/env bash
touch "$D/udevadm-called"
echo ":uaccess:"
EOF
chmod +x "$D/bin/udevadm"
rc=0
PATH="$D/bin:$PATH" MAINSTREAM_SYS_ROOT="$D/sys" MAINSTREAM_DEV_ROOT="$D/dev" MAINSTREAM_CAMERA_ACCESS_TRIES=5 \
    bash "$WAIT_HELPER" || rc=$?
chmod 644 "$D/dev/media0"
chk_rc "UVC-only media device exits 0" "$rc" "0"
chk "UVC-only media device does not call udevadm" "$([[ -e "$D/udevadm-called" ]] && echo yes || echo no)" "no"

# 4b: Non-UVC (IPU7) media device waits until chmod 0600 grants access
D="$(new_env wait_ipu7)"
mkdir -p "$D/sys/devices/pci0000:00/0000:00:05.0/intel_ipu7.isys.40/media0" "$D/sys/bus/pci/drivers/intel-ipu7"
ln -s "$D/sys/bus/pci/drivers/intel-ipu7" "$D/sys/devices/pci0000:00/0000:00:05.0/driver"
ln -s "$D/sys/devices/pci0000:00/0000:00:05.0/intel_ipu7.isys.40/media0" "$D/sys/bus/media/devices/media0"
touch "$D/dev/media0"
chmod 000 "$D/dev/media0"
cat > "$D/bin/udevadm" <<'EOF'
#!/usr/bin/env bash
echo ":uaccess:seat:"
EOF
chmod +x "$D/bin/udevadm"
( sleep 0.25; chmod 0600 "$D/dev/media0" ) &
grant_pid=$!
t0=$(date +%s%3N)
rc=0
PATH="$D/bin:$PATH" MAINSTREAM_SYS_ROOT="$D/sys" MAINSTREAM_DEV_ROOT="$D/dev" MAINSTREAM_CAMERA_ACCESS_TRIES=30 \
    bash "$WAIT_HELPER" || rc=$?
t1=$(date +%s%3N)
wait "$grant_pid" || true
elapsed=$(( t1 - t0 ))
chk_rc "IPU7 wait helper exits 0 once access arrives" "$rc" "0"
chk "IPU7 wait helper waited for uaccess (>=150ms and <2000ms)" \
    "$(( elapsed >= 150 && elapsed < 2000 ? 1 : 0 ))" "1"

# 4c: Non-UVC media device that never becomes readable still exits 0 (never blocks WirePlumber)
D="$(new_env wait_timeout)"
mkdir -p "$D/sys/devices/pci0000:00/0000:00:05.0/intel_ipu7.isys.40/media0" "$D/sys/bus/pci/drivers/intel-ipu7"
ln -s "$D/sys/bus/pci/drivers/intel-ipu7" "$D/sys/devices/pci0000:00/0000:00:05.0/driver"
ln -s "$D/sys/devices/pci0000:00/0000:00:05.0/intel_ipu7.isys.40/media0" "$D/sys/bus/media/devices/media0"
touch "$D/dev/media0"
chmod 000 "$D/dev/media0"
cat > "$D/bin/udevadm" <<'EOF'
#!/usr/bin/env bash
echo ":uaccess:"
EOF
chmod +x "$D/bin/udevadm"
rc=0
PATH="$D/bin:$PATH" MAINSTREAM_SYS_ROOT="$D/sys" MAINSTREAM_DEV_ROOT="$D/dev" MAINSTREAM_CAMERA_ACCESS_TRIES=2 \
    bash "$WAIT_HELPER" || rc=$?
chmod 644 "$D/dev/media0"
chk_rc "IPU7 wait helper exits 0 on timeout" "$rc" "0"

echo
printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
