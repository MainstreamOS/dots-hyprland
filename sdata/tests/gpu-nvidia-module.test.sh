#!/usr/bin/env bash
# gpu-nvidia-module.test.sh: the packages ./setup asks pacman for on a Turing or newer NVIDIA
# card, by the kernels and module packages a PC already has. pacman is a stand-in that refuses
# conflicting packages as the real one does with --noconfirm.
# Run: bash sdata/tests/gpu-nvidia-module.test.sh   (exit 0 = all green)
set -uo pipefail
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/modules"
for tool in sudo pkexec run0 systemctl dkms modinfo lspci; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/escaped"\nexit 1\n' "$tool" "$TMP" >"$TMP/bin/$tool"
done
# Installed packages are lines in $TMP/installed. The names each one provides and conflicts
# with are what pacman -Si says of them.
cat >"$TMP/bin/pacman" <<'PACMAN'
#!/usr/bin/env bash
declare -A PROVIDES=(
    [nvidia-open]=NVIDIA-MODULE [nvidia-open-lts]=NVIDIA-MODULE
    [nvidia-open-dkms]="nvidia-open NVIDIA-MODULE nvidia-dkms"
) CONFLICTS=([nvidia-open]=nvidia [nvidia-open-lts]=nvidia-lts [nvidia-open-dkms]="nvidia-open NVIDIA-MODULE")
list="$(dirname "$0")/../installed"
answers() { [[ " $1 ${PROVIDES[$1]:-} " == *" $2 "* ]]; }
case "$1" in
    -Q|-Qq)
        name="${*: -1}"
        grep -qx -- "$name" "$list" && { echo "$name"; exit 0; }
        while read -r p; do answers "$p" "$name" && { echo "$p"; exit 0; }; done <"$list"
        exit 1 ;;
    -S)
        for new in "${@:2}"; do
            [[ "$new" == -* ]] && continue
            while read -r p; do
                [[ "$p" == "$new" ]] && continue
                for c in ${CONFLICTS[$new]:-}; do
                    answers "$p" "$c" && { echo "error: $new and $p are in conflict"; exit 1; }
                done
            done <"$list"
        done
        exit 0 ;;
esac
echo "pacman $*" >>"$(dirname "$0")/../escaped"
exit 1
PACMAN
chmod +x "$TMP"/bin/*
PATH="$TMP/bin:$PATH"
for tool in pacman sudo pkexec run0 systemctl dkms modinfo lspci; do
    [[ "$(command -v "$tool")" == "$TMP/bin/$tool" ]] || { echo "$tool is not the stand-in; nothing was run"; exit 1; }
done

# shellcheck source=../lib/gpu-config.sh
source "$LIB/gpu-config.sh"
_gpu_module_dirs() { printf '%s\n' "$TMP"/modules/*/; }

FAILS=0 CASES=0
# check <name> <kernels> <installed packages> <first package asked for>
check() {
    local k
    CASES=$((CASES + 1))
    rm -rf "${TMP:?}/modules"; mkdir -p "$TMP/modules"
    for k in $2; do mkdir "$TMP/modules/7.3-$k"; : >"$TMP/modules/7.3-$k/vmlinuz"; echo "$k" >"$TMP/modules/7.3-$k/pkgbase"; done
    printf '%s\n' $3 >"$TMP/installed"
    NVIDIA_GEN=turing
    gpu_classify_nvidia_driver
    if [[ "$NVIDIA_DRIVER_FAMILY ${NVIDIA_REPO_PKGS[0]}" != "nvidia-open $4" ]]; then
        echo "  FAIL [$1]: got '$NVIDIA_DRIVER_FAMILY ${NVIDIA_REPO_PKGS[*]}', want 'nvidia-open $4 ...'"; FAILS=$((FAILS + 1))
    fi
    if [[ " ${NVIDIA_REPO_PKGS[*]} " != *" nvidia-utils nvidia-settings lib32-nvidia-utils libva-nvidia-driver libva-utils " ]]; then
        echo "  FAIL [$1]: the rest of the driver is missing: ${NVIDIA_REPO_PKGS[*]}"; FAILS=$((FAILS + 1))
    fi
    if ! pacman -S --needed --noconfirm "${NVIDIA_REPO_PKGS[@]}" >"$TMP/said"; then
        echo "  FAIL [$1]: pacman refuses: $(<"$TMP/said")"; FAILS=$((FAILS + 1))
    fi
}

check lts-prebuilt          "linux-lts"            "linux-lts nvidia-open-lts nvidia-utils" nvidia-utils
check lts-prebuilt-and-zen  "linux-lts linux-zen"  "linux-lts linux-zen nvidia-open-lts"    nvidia-utils
check lts-no-module         "linux-lts"            "linux-lts"                              nvidia-open-dkms
check lts-dkms              "linux-lts"            "linux-lts dkms nvidia-open-dkms"        nvidia-open-dkms
check stock-and-lts         "linux linux-lts"      "linux linux-lts nvidia-open-lts"        nvidia-open
check stock-both-prebuilt   "linux linux-lts"      "linux linux-lts nvidia-open nvidia-open-lts" nvidia-open
check stock-dkms            "linux"                "linux dkms nvidia-open-dkms"            nvidia-open-dkms

if [[ -e "$TMP/escaped" ]]; then echo "  FAIL: unexpected calls:"; cat "$TMP/escaped"; FAILS=$((FAILS + 1)); fi
if (( FAILS > 0 )); then echo "gpu-nvidia-module: $FAILS failure(s) in $CASES cases"; exit 1; fi
echo "gpu-nvidia-module: all $CASES cases PASS"
