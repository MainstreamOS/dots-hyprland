#!/usr/bin/env bash
# resolve-opencl.test.sh: which OpenCL package DaVinci Resolve gets on NVIDIA's 580xx branch, and
# the updater's way past a Resolve that asks for opencl-driver. Lifts the code out, with a
# stand-in pacman and sudo. Run: bash sdata/tests/resolve-opencl.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/sdata/dist-arch/mainstream-welcome-installer/install-davinci-resolve"
FAILS=0; CASES=0; c_b=""; c_0=""; ROCM_VERSION=""
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }

# INSTALLED holds "name" or "name=what it provides"; -Qq NAME answers for both, as pacman does.
pacman() {
  local p
  [[ $1 == -Qq || $1 == -Qqs ]] || { echo "unexpected pacman $*" >&2; return 99; }
  local op=$1; shift; [[ $1 == -- ]] && shift
  for p in $INSTALLED; do
    if [[ $op == -Qqs ]]; then [[ ${p%%=*} =~ $1 ]] && { echo "${p%%=*}"; return 0; }
    elif [[ ${p%%=*} == "$1" || ${p#*=} == "$1" ]]; then echo "${p%%=*}"; return 0; fi
  done
  return 1
}
sudo() { echo "$*"; }
info() { :; }; step() { [[ $1 != "already installed" ]] || echo "$1"; }; warn() { :; }
wait_for_package_manager() { :; }; is_rdna4() { return 1; }; rocm_pin() { :; }

BLOCK="$(awk '/^pkg_installed\(\)/{f=1} f{print} f&&/^fi$/{exit}' "$SCRIPT" | sed '/^is_rdna4() {/,/^}/d')"
[[ "$BLOCK" == *'sudo pacman -S --needed'* ]] || { echo "the OpenCL step was not found"; exit 1; }
DEPLINE="$(grep "^depends=('glu'" "$SCRIPT")"
resolve() {  # resolve <gpu> <installed> [--opencl value] [interactive]
  GPU=$1; INSTALLED=$2; OPENCL_OVERRIDE=${3:-}; NOCONFIRM=(--noconfirm); [[ -z ${4:-} ]] || NOCONFIRM=()
  set -u; eval "$BLOCK"; echo "dep ${OPENCL_DEP}"; echo "kept ${PACMAN_CL_ARGS[*]}"
}
out() { ( resolve "$@" ) | tr '\n' '|'; }
A='--assume-installed opencl-driver'
chk open-driver "$(out nvidia 'nvidia-utils')" "pacman -S --needed --noconfirm $A opencl-nvidia|dep opencl-nvidia|kept $A|"
chk open-580xx-left-over "$(out nvidia 'nvidia-utils opencl-nvidia-580xx=opencl-nvidia')" "pacman -S --needed --noconfirm --ask 4 $A opencl-nvidia|dep opencl-nvidia|kept $A|"
chk 470xx "$(out nvidia 'nvidia-470xx-utils=nvidia-utils opencl-nvidia-470xx=opencl-nvidia')" "already installed|dep opencl-nvidia|kept $A|"
chk beta "$(out nvidia 'nvidia-utils-beta=nvidia-utils opencl-nvidia-beta=opencl-nvidia')" "already installed|dep opencl-nvidia|kept $A|"
chk opencl-amd "$(out amd 'opencl-amd=rocm-opencl-runtime')" "already installed|dep opencl-driver|kept |"
chk 580xx "$(out nvidia 'nvidia-580xx-utils=nvidia-utils')" "pacman -S --needed --noconfirm $A opencl-nvidia-580xx|dep opencl-nvidia|kept $A|"
chk 580xx-wrong-one-there "$(out nvidia 'nvidia-580xx-utils=nvidia-utils opencl-nvidia')" "pacman -S --needed --noconfirm --ask 4 $A opencl-nvidia-580xx|dep opencl-nvidia|kept $A|"
chk 580xx-there "$(out nvidia 'nvidia-580xx-utils=nvidia-utils opencl-nvidia-580xx=opencl-nvidia')" "already installed|dep opencl-nvidia|kept $A|"
chk 580xx-asked-first "$(out nvidia 'nvidia-580xx-utils=nvidia-utils' '' ask)" "pacman -S --needed $A opencl-nvidia-580xx|dep opencl-nvidia|kept $A|"
chk given-by-hand "$(out nvidia 'nvidia-utils' opencl-mesa)" "pacman -S --needed --noconfirm opencl-mesa|dep opencl-driver|kept |"
chk amd "$(out amd '')" "pacman -S --needed --noconfirm rocm-opencl-runtime|dep opencl-driver|kept |"
chk recipe-depends "$(OPENCL_DEP=opencl-nvidia; eval "echo \"$DEPLINE\"" | cut -d"'" -f6)" opencl-nvidia

# ── the updater ──
source <(sed -n '/^_pkg_installed()/,/^}/p; /^opencl_580xx_args() {/,/^}/p' "$ROOT/sdata/update/mainstream-update-helper")
declare -F opencl_580xx_args _pkg_installed >/dev/null || { echo "the updater's functions were not found"; exit 1; }
upd() { INSTALLED=$1; opencl_580xx_args; echo "${OPENCL_ARGS[*]}"; }
chk upd-both "$(upd 'opencl-nvidia-580xx=opencl-nvidia davinci-resolve')" "$A"
chk upd-studio "$(upd 'opencl-nvidia-580xx=opencl-nvidia davinci-resolve-studio')" "$A"
chk upd-no-resolve "$(upd 'opencl-nvidia-580xx=opencl-nvidia')" ""
chk upd-open "$(upd 'opencl-nvidia davinci-resolve')" ""
chk upd-in-both-runs "$(grep -c '"${EAC_HOLD_ARGS\[@\]}" "${OPENCL_ARGS\[@\]}"' "$ROOT/sdata/update/mainstream-update-helper")" 2

(( FAILS == 0 )) && echo "resolve-opencl: all $CASES cases PASS" || { echo "resolve-opencl: $FAILS of $CASES FAILED"; exit 1; }
