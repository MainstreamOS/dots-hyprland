#!/usr/bin/env bash
set -euo pipefail

# dGPU router - detects vendor (cached until the set of cards changes) and calls appropriate script

SCRIPT_DIR="${BASH_SOURCE[0]%/*}"
[[ "$SCRIPT_DIR" == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR="."
CACHE_DIR="${XDG_RUNTIME_DIR:-/tmp/quickshell}"
CACHE_FILE="$CACHE_DIR/quickshell-dgpu-vendor.cache"

# A card plugged in or a driver bound or installed changes this, which drops the cache.
cards=(/sys/class/drm/card[0-9]*/device/vendor)
card_key="${cards[*]}"
command -v nvidia-smi >/dev/null 2>&1 && card_key+=" nvidia-smi"

write_cache() {
  [[ -d "$CACHE_DIR" ]] || mkdir -p "$CACHE_DIR" 2>/dev/null || return 0
  printf '%s\n%s\n' "$card_key" "$1" > "$CACHE_FILE" 2>/dev/null || true
}

# Fast path: use cached vendor unless manual card override env vars are set
cached_key=""
cached_vendor=""
if [[ -z "${AMD_GPU_CARD:-}" && -z "${INTEL_GPU_CARD:-}" && -r "$CACHE_FILE" ]]; then
  {
    IFS= read -r cached_key || true
    IFS= read -r cached_vendor || true
  } < "$CACHE_FILE"
fi
if [[ "$cached_key" == "$card_key" ]]; then
  case "$cached_vendor" in
    nvidia)
      exec "$SCRIPT_DIR/get_nvidia_dgpu.sh"
      ;;
    amd)
      exec "$SCRIPT_DIR/get_amd_dgpu.sh"
      ;;
    intel)
      exec "$SCRIPT_DIR/get_intel_dgpu.sh"
      ;;
    none)
      echo '{}'
      exit 0
      ;;
  esac
fi

# Single pure-bash sysfs scan (zero external forks)
found_nvidia=0
found_amd=0
found_intel=0

for d in /sys/class/drm/card[0-9]*/device; do
  [[ -r "$d/vendor" ]] || continue
  vendor=$(<"$d/vendor")
  case "${vendor,,}" in
    0x10de)
      found_nvidia=1
      ;;
    0x1002)
      if [[ -r "$d/mem_info_vram_total" ]]; then
        vtot=$(<"$d/mem_info_vram_total")
        if [[ "$vtot" =~ ^[0-9]+$ ]] && (( vtot > 0 )); then
          found_amd=1
        fi
      fi
      ;;
    0x8086)
      if [[ -r "$d/lmem_total_bytes" ]]; then
        vtot=$(<"$d/lmem_total_bytes")
        if [[ "$vtot" =~ ^[0-9]+$ ]] && (( vtot > 0 )); then
          found_intel=1
        fi
      fi
      ;;
  esac
done

# Check NVIDIA dGPU (its script reads the power state before any nvidia-smi call)
if (( found_nvidia )) && command -v nvidia-smi >/dev/null 2>&1; then
  write_cache "nvidia"
  exec "$SCRIPT_DIR/get_nvidia_dgpu.sh"
fi

if (( found_amd )); then
  write_cache "amd"
  exec "$SCRIPT_DIR/get_amd_dgpu.sh"
fi

if (( found_intel )); then
  write_cache "intel"
  exec "$SCRIPT_DIR/get_intel_dgpu.sh"
fi

# Fallback: NVIDIA card without a DRM node (rare headless/non-modeset setups)
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
  write_cache "nvidia"
  exec "$SCRIPT_DIR/get_nvidia_dgpu.sh"
fi

write_cache "none"
echo '{}'
exit 0
