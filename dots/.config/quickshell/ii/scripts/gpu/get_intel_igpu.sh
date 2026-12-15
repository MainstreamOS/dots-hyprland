#!/usr/bin/env bash
set -euo pipefail
LC_NUMERIC=C

# Intel iGPU (Iris Xe, UHD Graphics) monitoring
# Caches static card path & lspci name once per session and trims awk/grep/tr forks.

if ! command -v intel_gpu_top >/dev/null 2>&1; then
  echo '{}'
  exit 0
fi

CACHE_DIR="${XDG_RUNTIME_DIR:-/tmp/quickshell}"
CACHE_KEY="${INTEL_GPU_CARD:-auto}"
CACHE_KEY="${CACHE_KEY//[^a-zA-Z0-9._-]/_}"
CACHE_FILE="$CACHE_DIR/quickshell-intel-igpu-${CACHE_KEY}.cache"

CARD_PATH=""
gpu_name=""

if [[ -r "$CACHE_FILE" ]]; then
  {
    IFS= read -r CARD_PATH || true
    IFS= read -r gpu_name || true
  } < "$CACHE_FILE"
  if [[ -n "$CARD_PATH" && ! -d "$CARD_PATH" ]]; then
    CARD_PATH=""
    gpu_name=""
  fi
fi

if [[ -z "$CARD_PATH" ]]; then
  if [[ -n "${INTEL_GPU_CARD:-}" ]]; then
    if [[ -d "/sys/class/drm/${INTEL_GPU_CARD}/device" ]]; then
      CARD_PATH="/sys/class/drm/${INTEL_GPU_CARD}/device"
    else
      echo '{}'
      exit 0
    fi
  else
    for d in /sys/class/drm/card[0-9]*/device; do
      [[ -r "$d/vendor" ]] || continue
      vendor=$(<"$d/vendor")
      [[ "${vendor,,}" == "0x8086" ]] || continue
      # iGPU: should NOT have lmem_total_bytes (Arc dGPUs have this)
      if [[ ! -r "$d/lmem_total_bytes" ]]; then
        CARD_PATH="$d"
        break
      fi
    done
  fi

  if [[ -z "$CARD_PATH" ]]; then
    echo '{}'
    exit 0
  fi

  # Extract GPU name from lspci once and cache it
  gpu_name="Intel Graphics"
  if command -v lspci >/dev/null 2>&1; then
    bdf="$(readlink -f "$CARD_PATH")"
    bdf="${bdf##*/}"
    desc="$(LC_ALL=C lspci -s "$bdf" 2>/dev/null || true)"
    if [[ -n "$desc" ]]; then
      re='(Iris[^(]+|UHD Graphics[^(]*)'
      if [[ "$desc" =~ $re ]]; then
        gpu_name="${BASH_REMATCH[0]}"
        gpu_name="${gpu_name#"${gpu_name%%[![:space:]]*}"}"
        gpu_name="${gpu_name%"${gpu_name##*[![:space:]]}"}"
      fi
    fi
  fi

  if [[ -d "$CACHE_DIR" ]] || mkdir -p "$CACHE_DIR" 2>/dev/null; then
    printf '%s\n%s\n' "$CARD_PATH" "$gpu_name" > "$CACHE_FILE" 2>/dev/null || true
  fi
fi

gpu_name_json=${gpu_name//\"/\\\"}

# Read GPU usage via intel_gpu_top (parse 3rd line in pure bash, no head/tail/awk/tr)
usage=0
line_no=0
while IFS= read -r line; do
  line_no=$((line_no + 1))
  if (( line_no == 3 )); then
    read -r _ _ _ _ _ _ _ _ f9 _ <<< "$line" || true
    f9="${f9%%%}"
    f9="${f9%%.*}"
    [[ "$f9" =~ ^[0-9]+$ ]] && usage="$f9"
    break
  fi
done < <(timeout 1s intel_gpu_top -o - 2>/dev/null || true)

# Read VRAM (iGPU uses system RAM) in pure bash (zero grep/awk forks)
vram_total_kib=0
vram_available_kib=0
while IFS=': ' read -r key val _; do
  case "$key" in
    MemTotal) vram_total_kib="$val" ;;
    MemAvailable) vram_available_kib="$val" ;;
  esac
  (( vram_total_kib > 0 && vram_available_kib > 0 )) && break
done < /proc/meminfo

vram_used_kib=$(( vram_total_kib > vram_available_kib ? vram_total_kib - vram_available_kib : 0 ))
used_tenths=$(( (vram_used_kib * 10 + 524288) / 1048576 ))
total_tenths=$(( (vram_total_kib * 10 + 524288) / 1048576 ))
printf -v vram_used_gb '%d.%d' $(( used_tenths / 10 )) $(( used_tenths % 10 ))
printf -v vram_total_gb '%d.%d' $(( total_tenths / 10 )) $(( total_tenths % 10 ))

if (( vram_total_kib > 0 )); then
  vram_percent=$(( vram_used_kib * 100 / vram_total_kib ))
else
  vram_percent=0
fi

# Read temperature (iGPU shares CPU package temp) in pure bash (zero grep/awk forks)
temperature="null"
shopt -s nullglob
for tz in /sys/class/thermal/thermal_zone*/type; do
  [[ -r "$tz" ]] || continue
  tname=$(<"$tz")
  if [[ "$tname" == *x86_pkg_temp* ]]; then
    temp_file="${tz%/type}/temp"
    if [[ -r "$temp_file" ]]; then
      raw=$(<"$temp_file")
      if [[ "$raw" =~ ^-?[0-9]+$ ]]; then
        temperature=$(( (raw + 500) / 1000 ))
        break
      fi
    fi
  fi
done

if [[ "$temperature" == "null" ]]; then
  for hm in /sys/class/hwmon/hwmon*; do
    [[ -r "$hm/name" ]] || continue
    hname=$(<"$hm/name")
    if [[ "$hname" == *coretemp* ]]; then
      for tin in "$hm"/temp*_input; do
        [[ -r "$tin" ]] || continue
        raw=$(<"$tin")
        if [[ "$raw" =~ ^-?[0-9]+$ ]]; then
          temperature=$(( (raw + 500) / 1000 ))
          break
        fi
      done
      [[ "$temperature" != "null" ]] && break
    fi
  done
fi

# Output JSON
printf '{"vendor": "intel", "name": "%s", "usagePercent": %d, "vramUsedGB": %s, "vramTotalGB": %s, "vramPercent": %d, "tempEdgeC": %s, "tempJunctionC": null, "tempMemC": null, "fanRpm": null, "fanPercent": null, "powerW": null, "powerLimitW": null}\n' \
  "$gpu_name_json" "$usage" "$vram_used_gb" "$vram_total_gb" "$vram_percent" "$temperature"
