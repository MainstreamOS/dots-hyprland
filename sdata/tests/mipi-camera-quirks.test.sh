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
export -f run_quirks
export QUIRKS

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

echo "=== 5. Homes hold links and pipes their users put there ==="
camera_env() {  # $1 = a name; prints a fake root with a MIPI camera and Chromium
    local dir
    dir="$(new_env "$1")"
    add_pci "$dir" 0000:00:05.0 0x8086 0x645d intel-ipu7
    touch "$dir/root/usr/bin/chromium"
    chmod +x "$dir/root/usr/bin/chromium"
    printf '%s\n' "$dir"
}
FLAG="--enable-features=WebRtcPipeWireCamera"
flags_of() { cat "$1/chromium-flags.conf" 2>/dev/null || echo missing; }

D="$(camera_env odd_files)"
H="$D/root/home"
{
    printf 'pipe:x:1001:1001::/home/pipe:/bin/bash\n'
    printf 'dangling:x:1002:1002::/home/dangling:/bin/bash\n'
    printf 'dir:x:1003:1003::/home/dir:/bin/bash\n'
    printf 'locked:x:1004:1004::/home/locked:/bin/bash\n'
    printf 'gone:x:1005:1005::/home/gone:/bin/bash\n'
    printf 'service:x:1006:1006::/home/service:/usr/bin/nologin\n'
    printf 'system:x:900:900::/home/system:/bin/bash\n'
    printf 'hard:x:1007:1007::/home/hard:/bin/bash\n'
    printf 'readonly:x:1008:1008::/home/readonly:/bin/bash\n'
    printf 'spaced:x:1009:1009:With Space:/home/with space:/bin/bash\n'
} >> "$D/root/etc/passwd"
mkdir -p "$H"/{pipe,dangling,dir,locked,service,system,hard,readonly,"with space"}/.config
mkfifo "$H/pipe/.config/chromium-flags.conf"
ln -s "$D/nowhere" "$H/dangling/.config/chromium-flags.conf"
mkdir "$H/dir/.config/chromium-flags.conf"
printf -- '--private\n' > "$H/locked/.config/chromium-flags.conf"
chmod 000 "$H/locked/.config/chromium-flags.conf"
printf -- '--shared\n' > "$D/shared"
ln "$D/shared" "$H/hard/.config/chromium-flags.conf"
chmod 555 "$H/readonly/.config"
rc=0
timeout 60 bash -c 'run_quirks "$1"' _ "$D" >/dev/null 2>&1 || rc=$?
chmod 755 "$H/readonly/.config"
chmod 644 "$H/locked/.config/chromium-flags.conf"
chk "odd homes neither hang nor fail the run" "$rc" "0"
chk "a pipe in place of the file is left alone" "$([[ -p "$H/pipe/.config/chromium-flags.conf" ]] && echo pipe)" "pipe"
chk "a dangling link is left alone" "$(readlink "$H/dangling/.config/chromium-flags.conf")" "$D/nowhere"
chk "a folder in place of the file stays empty" "$(ls -A "$H/dir/.config/chromium-flags.conf")" ""
chk "a file that can't be read keeps its content" "$(flags_of "$H/locked/.config")" "--private"
chk "a hard link's other name keeps its content" "$(cat "$D/shared")" "--shared"
chk "the hard-linked flags file gets the flag" "$(flags_of "$H/hard/.config")" $'--shared\n'"$FLAG"
chk "a home that isn't there stays that way" "$([[ -e "$H/gone" ]] && echo yes || echo no)" "no"
chk "an account without a login shell is skipped" "$(flags_of "$H/service/.config")" "missing"
chk "a system account is skipped" "$(flags_of "$H/system/.config")" "missing"
chk "a home with a space in its name gets the flag" "$(flags_of "$H/with space/.config")" "$FLAG"
chk "homes it could not edit stay out of the ledger" \
    "$(grep -E '/(pipe|dangling|dir|locked|gone|readonly)/' "$D/root/var/lib/mainstream/hardware-quirks/mipi-camera-browsers.applied" || true)" ""
chk "no temporary files stay behind" "$(find "$H" -name '.mainstream-flags.*')" ""

# As root the edit goes through setpriv. A stand-in records the call where only one id is mapped.
if unshare -r true 2>/dev/null; then
    D="$(camera_env stand_in)"
    cat > "$D/bin/setpriv" <<EOF
#!/bin/bash
opts=()
while [[ "\${1:-}" == --* ]]; do opts+=("\$1"); shift; done
printf '%s | %s | %s\n' "\${opts[*]}" "\$1" "\$(env | grep -vE '^(PATH|PWD|SHLVL|_)=' | tr '\n' ' ')" >> "$D/setpriv.log"
[[ "\${opts[*]}" != *--reuid=1002* ]] || exec sleep 100
exec "\$@"
EOF
    chmod +x "$D/bin/setpriv"
    printf 'stalled:x:1002:1002::/home/stalled:/bin/bash\nbob:x:1003:100:Bob:/home/bob:/bin/bash\n' >> "$D/root/etc/passwd"
    mkdir -p "$D"/root/home/{stalled,bob}/.config
    t0=$SECONDS
    # The real limit is 10 seconds, which this only has to reach once.
    printf '#!/bin/bash\nshift 3\nexec /usr/bin/timeout -k 1 1 "$@"\n' > "$D/bin/timeout"
    chmod +x "$D/bin/timeout"
    SECRET=leak unshare -r bash -c 'run_quirks "$1"' _ "$D" >/dev/null
    drop="--clear-groups --inh-caps=-all --no-new-privs | bash | "
    chk "root edits each home as its user, with no groups, capabilities or environment" \
        "$(sort -u "$D/setpriv.log" 2>/dev/null)" \
        "--reuid=1000 --regid=1000 $drop"$'\n'"--reuid=1002 --regid=1002 $drop"$'\n'"--reuid=1003 --regid=100 $drop"
    chk "a home that stalls is given up on after one try" \
        "$(grep -c 'reuid=1002' "$D/setpriv.log" 2>/dev/null) $(( SECONDS - t0 < 20 ))" "1 1"
    chk "the user after it still gets the flag" "$(flags_of "$D/root/home/bob/.config")" "$FLAG"
else
    echo "  SKIP  no unprivileged user namespaces"
fi

# With a range of ids mapped, setpriv really switches user, and a folder only root can write
# stands in for one under /etc.
if unshare --map-auto --map-root-user setpriv --reuid=1000 --regid=1000 --clear-groups true 2>/dev/null; then
    D="$(camera_env real_ids)"
    printf 'mallory:x:1001:1001::/home/mallory:/bin/bash\neve:x:1002:1002::/home/eve:/bin/bash\n' >> "$D/root/etc/passwd"
    mkdir -p "$D/rootonly" "$D/root/home/mallory" "$D/root/home/eve/.config"
    ln -s "$D/rootonly" "$D/root/home/mallory/.config"
    printf -- '--root-secret\n' > "$D/secret"
    chmod 600 "$D/secret"
    ln -s "$D/secret" "$D/root/home/eve/.config/chromium-flags.conf"
    cat > "$D/inside.sh" <<EOF
chmod 755 '$WORK'
chown -R 1000:1000 '$D/root/home/alice'
chown -hR 1001:1001 '$D/root/home/mallory'
chown -hR 1002:1002 '$D/root/home/eve'
run_quirks '$D' >/dev/null
ls -A '$D/rootonly' > '$D/rootonly.list'
stat -c '%u:%g %a' '$D/root/home/alice/.config/chromium-flags.conf' > '$D/alice.owner'
readlink '$D/root/home/eve/.config/chromium-flags.conf' > '$D/eve.link'
stat -c %u '$D/root/var/lib/mainstream/hardware-quirks/mipi-camera-browsers.applied' > '$D/ledger.owner'
chown -hR 0:0 '$D'
EOF
    unshare --map-auto --map-root-user bash "$D/inside.sh" || true
    chk "a linked .config puts nothing in a folder of root's" "$(cat "$D/rootonly.list")" ""
    chk "a flags file linked to a file of root's is left alone" "$(cat "$D/eve.link")" "$D/secret"
    chk "a new flags file belongs to its user" "$(cat "$D/alice.owner")" "1000:1000 644"
    chk "the user's own home still gets the flag" "$(flags_of "$D/root/home/alice/.config")" "$FLAG"
    chk "the ledger stays root's" "$(cat "$D/ledger.owner")" "0"
else
    echo "  SKIP  no mapped id range to switch users in"
fi

echo "=== 6. An update keeps the camera flag in the flags files it replaces ==="
D="$WORK/sync"
mkdir -p "$D"/{bin,home/.config,repo/dots/.config,tmp}
ln -s "$REPO_ROOT/sdata" "$D/repo/sdata"
for tool in qs hyprctl systemctl systemd-run notify-send gsettings; do
    printf '#!/usr/bin/env bash\nexit 1\n' > "$D/bin/$tool"
    chmod +x "$D/bin/$tool"
done
sync_flags() {  # $1 = the file's name, $2 = the home copy, $3 = the release's copy, $4 = the choice
    printf '%s' "$2" > "$D/home/.config/$1"
    printf '%s' "$3" > "$D/repo/dots/.config/$1"
    env -i PATH="$D/bin:$PATH" HOME="$D/home" TMPDIR="$D/tmp" XDG_RUNTIME_DIR="$D/tmp" REPO_ROOT="$D/repo" \
        bash -c '
            FORCE_CHECK=false CHECK_PACKAGES=false DRY_RUN=false VERBOSE=false SKIP_NOTICE=true
            NON_INTERACTIVE=true DEFAULT_CHOICE="$2" SOURCE_ONLY=true
            source "$REPO_ROOT/sdata/lib/environment-variables.sh"
            source "$REPO_ROOT/sdata/lib/functions.sh"
            source "$REPO_ROOT/sdata/subcmd-exp-update/0.run.sh"
            apply_repo_file "$REPO_ROOT/dots/.config/$1" "$HOME/.config/$1"
        ' bash "$1" "${4:-8}" >"$D/log" 2>&1 || cat "$D/log" >&2
    cat "$D/home/.config/$1"
}
NEW=$'--password-store=gnome-libsecret\n--enable-wayland-ime'
LIST=$'--gtk-version=4\n--enable-features=TouchpadOverscrollHistoryNavigation\n--enable-wayland-ime'
LIST_ON="${LIST/Navigation/Navigation,WebRtcPipeWireCamera}"
chk "a flags file keeps the flag when the release has no feature list" \
    "$(sync_flags brave-flags.conf $'--ozone-platform-hint=wayland\n'"$FLAG"$'\n' "$NEW"$'\n')" "$NEW"$'\n'"$FLAG"
chk "a release's file without a final newline gets the flag on its own line" \
    "$(sync_flags brave-flags.conf "$FLAG" "$NEW")" "$NEW"$'\n'"$FLAG"
chk "chromium-flags.conf gets the flag in the release's feature list" \
    "$(sync_flags chromium-flags.conf $'--enable-features=Old,WebRtcPipeWireCamera # mine\n' "$LIST"$'\n')" "$LIST_ON"
chk "the choice that keeps an .old copy carries the flag too" \
    "$(sync_flags chrome-flags.conf "--x $FLAG" "$LIST" 3)" "$LIST_ON"
chk "a release that ships the flag doesn't get it twice" \
    "$(sync_flags thorium-flags.conf "$FLAG" "--new $FLAG,Other")" "--new $FLAG,Other"
chk "a file without the flag gets the release's copy as is" "$(sync_flags code-flags.conf $'--old\n' "$LIST")" "$LIST"
chk "a flag that is commented out isn't brought back" "$(sync_flags brave-flags.conf "# $FLAG" "$NEW")" "$NEW"
chk "a feature with a longer name doesn't count" "$(sync_flags brave-flags.conf "${FLAG}Extra" "$NEW")" "$NEW"
chk "an electron-flags.conf with changes of its own is kept" \
    "$(sync_flags electron-flags.conf $'--mine\n'"$FLAG" "$NEW")" $'--mine\n'"$FLAG"
install_flags() {  # $1 = the file's name, $2 = the home copy, $3 = the release's copy
    printf '%s' "$2" > "$D/home/.config/$1"
    printf '%s' "$3" > "$D/repo/dots/.config/$1"
    env -i PATH="$D/bin:$PATH" HOME="$D/home" TMPDIR="$D/tmp" REPO_ROOT="$REPO_ROOT" bash -c '
        source "$REPO_ROOT/sdata/lib/functions.sh"
        eval "$(sed -n "/^function install_file()/,/^}/p" "$REPO_ROOT/sdata/subcmd-install/3.files.sh")"
        warning_overwrite() { :; }
        v() { "$@"; }
        cp_file() { cp -f "$1" "$2"; }
        install_file "$2" "$HOME/.config/$1"
    ' bash "$1" "$D/repo/dots/.config/$1" >"$D/log" 2>&1 || cat "$D/log" >&2
    cat "$D/home/.config/$1"
}
chk "./setup install over an existing system keeps the flag" "$(install_flags electron-flags.conf "$FLAG" "$NEW")" "$NEW"$'\n'"$FLAG"
chk "./setup install adds nothing to a file that had no flag" "$(install_flags code-flags.conf $'--old\n' "$LIST")" "$LIST"
rm -rf "$D/repo/.update-backups"
sync_flags electron-flags.conf "$NEW"$'\n'"$FLAG"$'\n' "$NEW"$'\n' >/dev/null
chk "a copy that only adds the flag needs no backup" "$([[ -e "$D/repo/.update-backups" ]] && echo yes || echo no)" "no"
chk "the carried copy leaves nothing in the temp folder" "$(ls -A "$D/tmp")" ""

echo
printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
