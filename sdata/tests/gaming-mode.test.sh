#!/usr/bin/env bash
# gaming-mode.test.sh: which screen and graphics card Gaming Mode comes up on, and how long a switch
# keeps the PC from sleeping. Works on temporary folders with stand-ins for lspci, hyprctl, systemctl
# and systemd-run. Run: bash sdata/tests/gaming-mode.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PKG="$ROOT/sdata/dist-arch/mainstream-gaming"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }

mkdir -p "$W/bin"
printf '#!/bin/bash\ncat "%s/lspci"\n' "$W" > "$W/bin/lspci"
# Every screen with something plugged in, but the ones in "off", unless the desktop is gone.
cat > "$W/bin/hyprctl" <<EOF
#!/bin/bash
[[ ! -e "$W/no-desktop" ]] || { echo "HYPRLAND_INSTANCE_SIGNATURE not set!"; exit 1; }
f=\$(cat "$W/focused"); grep -lx connected "$W"/drm/*/status 2>/dev/null | sed -E 's#.*/card[0-9]+-(.*)/status#\1#' | grep -vxF -f "$W/off" \
    | jq -Rn --arg f "\$f" '[inputs | {name: ., focused: (. == \$f)}]'
EOF
for c in systemctl systemd-run; do printf '#!/bin/bash\necho "%s $*" >> "%s/calls"\n' "$c" "$W" > "$W/bin/$c"; done
chmod +x "$W"/bin/*; export PATH="$W/bin:$PATH"
for c in lspci hyprctl systemctl systemd-run; do
    [[ "$(command -v "$c")" == "$W/bin/$c" ]] || { echo "$c is not the stand-in, refusing to run"; exit 1; }
done

# ── the screen and its card ──
STEP="$( { sed -n '/^conf_dir=/,/^# --choose-screen: /p' "$PKG/gaming-mode"; sed -n '/^if \[\[ ! -f "$conf" \]\]; then/,/^# Maintain existing configs/p' "$PKG/gaming-mode"; } \
    | sed "s#/sys/class/drm#$W/drm#g; s#/proc/acpi#$W/acpi#g")"
[[ "$STEP" == *'> "$output_conf"'* && "$STEP" == *"$W/drm/card"* && "$STEP" == *"$W/acpi/button"* && "$STEP" != */sys/* && "$STEP" != */proc/* ]] || { echo "the step was not found"; exit 1; }
NV="01:00.0 3D controller [0302]: NVIDIA Corporation AD107M [GeForce RTX 4060 Max-Q] [10de:28A0] (rev a1)"
INTEL="00:02.0 VGA compatible controller [0300]: Intel Corporation Raptor Lake-P [Iris Xe Graphics] [8086:a7a0] (rev 04)"
AMD="03:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 48 [1002:7550] (rev c0)"
APU="0c:00.0 Display controller [0380]: Advanced Micro Devices, Inc. [AMD/ATI] Granite Ridge [1002:13c0] (rev c9)"
pc() {  # pc <focused screen> <lspci lines>; resets everything
    rm -rf -- "${W:?}/drm" "$W/home" "$W/acpi" "$W/no-desktop"; mkdir -p "$W/drm" "$W/home"; echo none > "$W/off"; echo "$1" > "$W/focused"; printf '%s\n' "$2" > "$W/lspci"
}
screen() {  # screen <card> <connector> <status> <vendor> <device>
    mkdir -p "$W/drm/$1-$2" "$W/drm/$1/device"; echo "$3" > "$W/drm/$1-$2/status"
    ln -sfn "../$1" "$W/drm/$1-$2/device"; echo "$4" > "$W/drm/$1/device/vendor"; echo "$5" > "$W/drm/$1/device/device"
}
ENVD="$W/home/.config/environment.d"
default_screen() { mkdir -p "$W/home/.config/hypr/custom"; echo "    default_monitor = \"$1\"," > "$W/home/.config/hypr/custom/general.lua"; }
run() { ( unset XDG_CONFIG_HOME; HOME="$W/home"; set -u; eval "$STEP"; choose_screen "$@" ) 2>"$W/err"; cat "$W/err" >&2; }
start() { touch "$W/no-desktop"; run starting; rm "$W/no-desktop"; }  # the session's own start, with no desktop
lid() { mkdir -p "$W/acpi/button/lid/LID0"; echo "state:      $1" > "$W/acpi/button/lid/LID0/state"; [[ $1 == open ]] && echo none > "$W/off" || echo eDP-1 > "$W/off"; }
plug() { echo "$2" > "$(echo "$W"/drm/card?-"$1")/status"; }
session() { ( set -a; for f in "$ENVD"/*.conf; do source "$f"; done; echo "${OUTPUT_CONNECTOR:-none} ${VULKAN_ADAPTER:-none}" ); }
laptop() {
    pc "${1:-eDP-1}" "$INTEL"$'\n'"$NV"
    screen card0 eDP-1 connected 0x8086 0xa7a0; screen card0 DP-1 disconnected 0x8086 0xa7a0
    screen card1 HDMI-A-1 "${2:-disconnected}" 0x10de 0x28a0
}

laptop; run; chk laptop-panel "$(session)" "eDP-1,* 8086:a7a0"
chk laptop-first-file "$(grep VULKAN "$ENVD/50-mainstream-gaming.conf")" "VULKAN_ADAPTER=10de:28a0"
run; chk laptop-again "$(session)" "eDP-1,* 8086:a7a0"
laptop HDMI-A-1 connected; run; chk laptop-external "$(session)" "HDMI-A-1,* 10de:28a0"
laptop eDP-1 connected; default_screen HDMI-A-1; run; chk laptop-default-screen "$(session)" "HDMI-A-1,* 10de:28a0"
laptop; default_screen HDMI-A-1; run; chk default-screen-unplugged "$(session)" "HDMI-A-1,eDP-1,* 8086:a7a0"
pc DP-1 "$AMD"; screen card1 DP-1 connected 0x1002 0x7550; run; chk one-card "$(session)" "DP-1,* 1002:7550"
pc DP-1 "$APU"$'\n'"$AMD"; screen card1 DP-1 connected 0x1002 0x7550; screen card0 HDMI-A-2 disconnected 0x1002 0x13c0
run; chk apu-listed-first "$(session)" "DP-1,* 1002:7550"
# Docked with the lid shut, the panel stays connected.
laptop HDMI-A-1 connected; default_screen eDP-1; lid closed; run; chk lid-shut "$(session)" "HDMI-A-1,* 10de:28a0"
laptop HDMI-A-1 connected; mkdir -p "$ENVD"; echo 'OUTPUT_CONNECTOR=eDP-1,*' > "$ENVD/60-mine.conf"; lid closed; run
chk lid-shut-own-screen "$(session)" "eDP-1,* 10de:28a0"
# The session starting: as the launch left it, unless the screens changed since.
laptop HDMI-A-1 connected; run; start; chk start-same "$(session)" "HDMI-A-1,* 10de:28a0"
plug HDMI-A-1 disconnected; start; chk start-undocked "$(session)" "HDMI-A-1,eDP-1,* 8086:a7a0"
plug HDMI-A-1 connected; start; chk start-docked-again "$(session)" "HDMI-A-1,* 10de:28a0"
laptop; run; plug HDMI-A-1 connected; lid open; start; chk start-docked-open "$(session)" "eDP-1,* 8086:a7a0"
lid closed; start; chk start-docked-shut "$(session)" "HDMI-A-1,* 10de:28a0"
laptop eDP-1 connected; start; chk start-never-launched "$(session)" "HDMI-A-1,* 10de:28a0"
laptop; start; chk start-never-launched-alone "$(session)" "eDP-1,* 8086:a7a0"
# At another dock, with the lid shut and the default screen at home.
laptop DP-3; screen card0 DP-3 connected 0x8086 0xa7a0; default_screen DP-1; lid closed
run; chk other-dock "$(session)" "DP-1,DP-3,* 8086:a7a0"
start; chk start-other-dock "$(session)" "DP-1,DP-3,* 8086:a7a0"
# The default screen turned off in Settings > Display but still plugged in.
laptop HDMI-A-1 connected; default_screen eDP-1; echo eDP-1 > "$W/off"
printf 'hl.monitor({\n    output = "HDMI-A-1",\n    mode = "preferred",\n})\nhl.monitor({\n    output = "eDP-1",\n    disabled = true,\n})\n' > "$W/home/.config/hypr/monitors.lua"
run; chk turned-off "$(session)" "HDMI-A-1,* 10de:28a0"
start; chk start-turned-off "$(session)" "HDMI-A-1,* 10de:28a0"
chk start-in-session "$(grep -c -- '^ExecStartPre=-/usr/bin/gaming-mode --choose-screen$' "$PKG/gamescope-steam-bluetooth.conf")" 1
# A display adapter with no PCI card, and a session with nothing to ask.
pc DVI-I-1 "$AMD"; screen card1 DVI-I-1 connected 0x1002 0x7550; rm "$W/drm/card1/device/vendor"; screen card0 DP-1 connected 0x1002 0x7550
run; chk no-pci-card "$(session)" "DVI-I-1,* 1002:7550"
pc "" "$NV"; run; chk nothing-known "$(session) $(ls "$ENVD")" "none 10de:28a0 50-mainstream-gaming.conf"
# What the person set stays.
laptop; mkdir -p "$ENVD"; echo 'VULKAN_ADAPTER="10de:28a0"' > "$ENVD/60-mine.conf"; run; chk own-card "$(session)" "eDP-1,* 10de:28a0"
chk own-card-not-written "$(grep -c VULKAN_ADAPTER= "$ENVD/55-mainstream-gaming-output.conf")" 0
laptop; mkdir -p "$ENVD"; echo 'VULKAN_ADAPTER=1002:73df' > "$ENVD/50-mainstream-gaming.conf"; run; chk own-card-in-first-file "$(session)" "eDP-1,* 1002:73df"
laptop eDP-1 connected; mkdir -p "$ENVD"; echo "OUTPUT_CONNECTOR='*,HDMI-A-1'" > "$ENVD/60-mine.conf"; run; chk own-screen "$(session)" "*,HDMI-A-1 10de:28a0"
chk own-screen-not-written "$(grep -c OUTPUT_CONNECTOR= "$ENVD/55-mainstream-gaming-output.conf")" 0
laptop; mkdir -p "$ENVD"; printf '# VULKAN_ADAPTER=1:2\n#OUTPUT_CONNECTOR=x\n' > "$ENVD/60-mine.conf"; run; chk commented "$(session)" "eDP-1,* 8086:a7a0"

# ── sleep during a switch ──
sed -e "s#/etc/#$W/etc/#g; s#/run/#$W/run/#g" "$PKG/gaming-mode-switch" > "$W/switch"
grep -qE '(^|[^a-z0-9])/(etc|run)/' <(sed "s#$W/[a-z]*/##g; s/#.*//" "$W/switch") && { echo "the switch still names a system folder, refusing to run"; exit 1; }
mkdir -p "$W/etc/mainstream-gaming" "$W/run"
switch() { : > "$W/calls"; SUDO_USER="$(id -un)" bash "$W/switch" "$@" >/dev/null 2>&1; sed "s/ sleep.target suspend.target hibernate.target hybrid-sleep.target/ SLEEP/; s/gaming-mode-sleep-back/T/g" "$W/calls" | tr '\n' '|'; }
STOP="systemctl stop T.timer T.service|"
MASK="${STOP}systemctl mask --runtime SLEEP|systemd-run --quiet --collect --unit=T --on-active=60 --timer-property=AccuracySec=5 systemctl unmask --runtime SLEEP|"
chk gaming "$(switch gaming)" "${MASK}systemctl --no-block restart sddm|"
chk desktop "$(switch desktop)" "${STOP}systemctl unmask --runtime SLEEP|systemctl --no-block restart sddm|"
chk logout "$(switch logout)" "${STOP}systemctl unmask --runtime SLEEP|systemctl --no-block restart sddm|"
chk reset "$(switch reset)" "${STOP}systemctl unmask --runtime SLEEP|"

(( FAILS == 0 )) && echo "gaming-mode: all $CASES cases PASS" || { echo "gaming-mode: $FAILS of $CASES FAILED"; exit 1; }
