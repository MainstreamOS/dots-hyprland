#!/usr/bin/env bash
set -euo pipefail
LC_NUMERIC=C

# AMD dGPU monitoring via sysfs
# Caches the card path & lspci name until the set of cards changes; steady-state polls use 0 external forks.

CACHE_DIR="${XDG_RUNTIME_DIR:-/tmp/quickshell}"
CACHE_KEY="${AMD_GPU_CARD:-auto}"
CACHE_KEY="${CACHE_KEY//[^a-zA-Z0-9._-]/_}"
CACHE_FILE="$CACHE_DIR/quickshell-amd-dgpu-${CACHE_KEY}.cache"

print_asleep() {
  printf '{"vendor": "amd", "asleep": true, "name": "%s", "usagePercent": 0, "vramUsedGB": 0, "vramTotalGB": 0, "vramPercent": 0, "tempEdgeC": null, "tempJunctionC": null, "tempMemC": null, "fanRpm": null, "fanPercent": null, "powerW": null, "powerLimitW": null}\n' "${1//\"/\\\"}"
  exit 0
}

CARD_PATH=""
gpu_name=""
# A card plugged in or removed can change which one is picked.
cards=(/sys/class/drm/card[0-9]*/device/vendor)
card_key="${cards[*]}"

if [[ -r "$CACHE_FILE" ]]; then
  cached_key=""
  {
    IFS= read -r CARD_PATH || true
    IFS= read -r gpu_name || true
    IFS= read -r cached_key || true
  } < "$CACHE_FILE"
  if [[ -n "$CARD_PATH" && ( ! -d "$CARD_PATH" || "$cached_key" != "$card_key" ) ]]; then
    CARD_PATH=""
    gpu_name=""
  fi
fi

if [[ -z "$CARD_PATH" ]]; then
  # Check for manual card override via AMD_GPU_CARD env var
  if [[ -n "${AMD_GPU_CARD:-}" ]]; then
    if [[ -d "/sys/class/drm/${AMD_GPU_CARD}/device" ]]; then
      CARD_PATH="/sys/class/drm/${AMD_GPU_CARD}/device"
    else
      echo '{}'
      exit 0
    fi
  else
    best_vram_total=-1
    best_boot_vga=1
    for d in /sys/class/drm/card[0-9]*/device; do
      [[ -r "$d/vendor" ]] || continue
      vendor=$(<"$d/vendor")
      [[ "${vendor,,}" == "0x1002" ]] || continue

      vtot=0
      [[ -r "$d/mem_info_vram_total" ]] && vtot=$(<"$d/mem_info_vram_total")
      [[ "$vtot" =~ ^[0-9]+$ ]] && (( vtot > 0 )) || continue

      boot=1
      [[ -r "$d/boot_vga" ]] && boot=$(<"$d/boot_vga")

      if (( vtot > best_vram_total )) || { (( vtot == best_vram_total )) && [[ "$boot" == "0" && "$best_boot_vga" != "0" ]]; }; then
        CARD_PATH="$d"
        best_vram_total=$vtot
        best_boot_vga=$boot
      fi
    done
  fi

  if [[ -z "$CARD_PATH" ]]; then
    echo '{}'
    exit 0
  fi

  # lspci reads the card's config space, which wakes a sleeping card.
  if [[ -r "$CARD_PATH/power_state" ]]; then
    state=$(<"$CARD_PATH/power_state")
    [[ "${state,,}" != "d3cold" ]] || print_asleep "AMD GPU"
  fi

  # Extract clean GPU name from lspci once and cache it
  gpu_name="AMD GPU"
  if command -v lspci >/dev/null 2>&1; then
    bdf="$(readlink -f "$CARD_PATH")"
    bdf="${bdf##*/}"
    desc="$(LC_ALL=C lspci -s "$bdf" 2>/dev/null || true)"

    if [[ -n "$desc" ]]; then
      if [[ "$desc" =~ \[([^\]]*Radeon[^\]]*)\] ]]; then
        bracket="${BASH_REMATCH[1]}"
        IFS='/' read -r -a _parts <<< "$bracket"
        parts=()
        for p in "${_parts[@]}"; do
          p="${p#"${p%%[![:space:]]*}"}"
          p="${p%"${p##*[![:space:]]}"}"
          parts+=( "$p" )
        done

        first="${parts[0]}"
        series_prefix="$first"
        if [[ "$series_prefix" =~ ^(.*[^0-9[:space:]])[[:space:]]*[0-9]+[[:space:]]*$ ]]; then
          series_prefix="${BASH_REMATCH[1]}"
        fi

        choose=""
        for p in "${parts[@]}"; do [[ "$p" =~ XTX ]] && choose="$p" && break; done
        if [[ -z "$choose" ]]; then
          for p in "${parts[@]}"; do [[ "$p" =~ XT ]] && choose="$p" && break; done
        fi
        if [[ -z "$choose" ]]; then
          for p in "${parts[@]}"; do [[ "$p" =~ GRE ]] && choose="$p" && break; done
        fi
        if [[ -z "$choose" ]]; then
          choose="${parts[0]}"
        fi

        if [[ "$choose" != *Radeon* ]]; then
          gpu_name="$series_prefix $choose"
        else
          gpu_name="$choose"
        fi
      else
        tmp="${desc#*: }"
        tmp="${tmp%%"(rev "*}"
        tmp="${tmp%"${tmp##*[![:space:]]}"}"
        if [[ "$tmp" =~ \[([^\]]*Radeon[^\]]*)\] ]]; then
          gpu_name="${BASH_REMATCH[1]}"
        else
          gpu_name="AMD GPU"
        fi
      fi
    fi
  fi

  if [[ -d "$CACHE_DIR" ]] || mkdir -p "$CACHE_DIR" 2>/dev/null; then
    printf '%s\n%s\n%s\n' "$CARD_PATH" "$gpu_name" "$card_key" > "$CACHE_FILE" 2>/dev/null || true
  fi
fi

# A sleeping card stays listed without being read.
if [[ -r "$CARD_PATH/power_state" ]]; then
  state=$(<"$CARD_PATH/power_state")
  if [[ "${state,,}" == "d3cold" ]]; then
    print_asleep "$gpu_name"
  fi
fi

gpu_name_json=${gpu_name//\"/\\\"}

# Read GPU usage percentage
usage=0
[[ -r "$CARD_PATH/gpu_busy_percent" ]] && usage=$(<"$CARD_PATH/gpu_busy_percent")
[[ "$usage" =~ ^[0-9]+$ ]] || usage=0

# Read VRAM usage
vram_used_b=0
vram_total_b=0
[[ -r "$CARD_PATH/mem_info_vram_used" ]] && vram_used_b=$(<"$CARD_PATH/mem_info_vram_used")
[[ -r "$CARD_PATH/mem_info_vram_total" ]] && vram_total_b=$(<"$CARD_PATH/mem_info_vram_total")
[[ "$vram_used_b" =~ ^[0-9]+$ ]] || vram_used_b=0
[[ "$vram_total_b" =~ ^[0-9]+$ ]] || vram_total_b=0

if (( vram_total_b > 0 )); then
  vram_percent=$(( vram_used_b * 100 / vram_total_b ))
else
  vram_percent=0
fi

used_tenths=$(( (vram_used_b / 1048576 * 10 + 512) / 1024 ))
total_tenths=$(( (vram_total_b / 1048576 * 10 + 512) / 1024 ))
printf -v vram_used_gb '%d.%d' $(( used_tenths / 10 )) $(( used_tenths % 10 ))
printf -v vram_total_gb '%d.%d' $(( total_tenths / 10 )) $(( total_tenths % 10 ))

# Read temperature sensors, fan speed, and power in a single hwmon pass (zero external forks)
edge="null"; junc="null"; mem="null"; rpm="null"
power_w="null"; power_limit_w="null"

shopt -s nullglob
for hm in "$CARD_PATH"/hwmon/hwmon*; do
  [[ -d "$hm" ]] || continue

  for lbl in "$hm"/temp*_label; do
    base="${lbl%_label}"
    IFS= read -r labeltxt < "$lbl" || continue
    labeltxt="${labeltxt,,}"
    if [[ -r "${base}_input" ]]; then
      raw=$(<"${base}_input")
      if [[ "$raw" =~ ^-?[0-9]+$ ]]; then
        val=$(( (raw + 500) / 1000 ))
        case "$labeltxt" in
          *edge*) edge=$val ;;
          *junction*|*hotspot*|*junc*) junc=$val ;;
          *mem*|*vram*) mem=$val ;;
        esac
      fi
    fi
  done

  if [[ "$rpm" == "null" ]]; then
    for fin in "$hm"/fan*_input; do
      if [[ -r "$fin" ]]; then
        cand=$(<"$fin")
        if [[ "$cand" =~ ^[0-9]+$ ]]; then
          rpm=$cand
          break
        fi
      fi
    done
  fi

  if [[ "$power_w" == "null" && -r "$hm/power1_average" ]]; then
    power_uw=$(<"$hm/power1_average")
    [[ "$power_uw" =~ ^[0-9]+$ ]] && power_w=$(( (power_uw + 500000) / 1000000 ))
  fi
  if [[ "$power_limit_w" == "null" && -r "$hm/power1_cap" ]]; then
    power_cap_uw=$(<"$hm/power1_cap")
    [[ "$power_cap_uw" =~ ^[0-9]+$ ]] && power_limit_w=$(( (power_cap_uw + 500000) / 1000000 ))
  fi
done

# Output JSON
printf '{"vendor": "amd", "name": "%s", "usagePercent": %d, "vramUsedGB": %s, "vramTotalGB": %s, "vramPercent": %d, "tempEdgeC": %s, "tempJunctionC": %s, "tempMemC": %s, "fanRpm": %s, "fanPercent": null, "powerW": %s, "powerLimitW": %s}\n' \
  "$gpu_name_json" "$usage" "$vram_used_gb" "$vram_total_gb" "$vram_percent" \
  "$edge" "$junc" "$mem" "$rpm" "$power_w" "$power_limit_w"
