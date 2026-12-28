#!/usr/bin/env bash
set -euo pipefail
LC_NUMERIC=C

# NVIDIA dGPU monitoring via nvidia-smi

# Check if nvidia-smi is available
if ! command -v nvidia-smi >/dev/null 2>&1; then
  echo '{}'
  exit 0
fi

CACHE_DIR="${XDG_RUNTIME_DIR:-/tmp/quickshell}"
CACHE_FILE="$CACHE_DIR/quickshell-nvidia-dgpu.cache"

# Check if GPU is suspended/powered off without forking cat.
# Querying nvidia-smi would wake a runtime-suspended Optimus card from D3cold,
# so a sleeping card reports itself asleep with what it last showed.
for dev in /sys/class/drm/card[0-9]*/device; do
  [[ -r "$dev/vendor" ]] || continue
  vendor=$(<"$dev/vendor")
  [[ "${vendor,,}" == "0x10de" ]] || continue
  if [[ -r "$dev/power_state" ]]; then
    state=$(<"$dev/power_state")
    if [[ "${state,,}" == "d3cold" ]]; then
      name="" vram_total=0 power_limit=null
      if [[ -r "$CACHE_FILE" ]]; then
        {
          IFS= read -r name || true
          IFS= read -r vram_total || true
          IFS= read -r power_limit || true
        } < "$CACHE_FILE"
      fi
      [[ "$vram_total" =~ ^[0-9]+(\.[0-9]+)?$ ]] || vram_total=0
      [[ "$power_limit" =~ ^[0-9]+(\.[0-9]+)?$ ]] || power_limit=null
      printf '{"vendor": "nvidia", "asleep": true, "name": "%s", "usagePercent": 0, "vramUsedGB": 0, "vramTotalGB": %s, "vramPercent": 0, "tempEdgeC": null, "tempJunctionC": null, "tempMemC": null, "fanRpm": null, "fanPercent": 0, "powerW": 0, "powerLimitW": %s}\n' \
        "${name//\"/\\\"}" "$vram_total" "$power_limit"
      exit 0
    fi
  fi
done

# Query all GPU info in one call. nvidia-smi prints its failure text to
# stdout, so gate on the exit code rather than the output.
if ! query_out=$(nvidia-smi \
  --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,power.limit,fan.speed \
  --format=csv,noheader,nounits 2>/dev/null); then
  echo '{}'
  exit 0
fi
query_out=${query_out%%$'\n'*}
if [[ -z "$query_out" ]]; then
  echo '{}'
  exit 0
fi
IFS=',' read -r gpu_name gpu_usage vram_used_mib vram_total_mib temperature power_draw power_limit fan_speed <<< "$query_out"

# Trim leading/trailing whitespace and map non-numeric "[N/A]"/"[Not Supported]" values without subshells
num_or() {
  local -n _dst=$1
  local v="${2//[[:space:]]/}"
  if [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    _dst="$v"
  else
    _dst="$3"
  fi
}

gpu_name="${gpu_name#"${gpu_name%%[![:space:]]*}"}"
gpu_name="${gpu_name%"${gpu_name##*[![:space:]]}"}"
gpu_name="${gpu_name:-NVIDIA GPU}"
num_or gpu_usage "${gpu_usage:-}" 0
num_or vram_used_mib "${vram_used_mib:-}" 0
num_or vram_total_mib "${vram_total_mib:-}" 0
num_or temperature "${temperature:-}" null
num_or power_draw "${power_draw:-}" null
num_or power_limit "${power_limit:-}" null
num_or fan_speed "${fan_speed:-}" null

# Pure-bash MiB -> GB (1 decimal place) and percentage (zero awk forks)
vram_used_int=${vram_used_mib%%.*}
vram_total_int=${vram_total_mib%%.*}
gpu_usage_int=${gpu_usage%%.*}

used_tenths=$(( (vram_used_int * 10 + 512) / 1024 ))
total_tenths=$(( (vram_total_int * 10 + 512) / 1024 ))
printf -v vram_used_gb '%d.%d' $(( used_tenths / 10 )) $(( used_tenths % 10 ))
printf -v vram_total_gb '%d.%d' $(( total_tenths / 10 )) $(( total_tenths % 10 ))

if (( vram_total_int > 0 )); then
  vram_percent=$(( (vram_used_int * 100 + vram_total_int / 2) / vram_total_int ))
else
  vram_percent=0
fi

# Escape GPU name for JSON
gpu_name_json=${gpu_name//\"/\\\"}

# What a sleeping card keeps showing; written only when it changes.
printf -v cache_text '%s\n%s\n%s' "$gpu_name" "$vram_total_gb" "$power_limit"
cached_text=""
[[ -r "$CACHE_FILE" ]] && cached_text=$(<"$CACHE_FILE")
if [[ "$cached_text" != "$cache_text" ]] && { [[ -d "$CACHE_DIR" ]] || mkdir -p "$CACHE_DIR" 2>/dev/null; }; then
  printf '%s\n' "$cache_text" > "$CACHE_FILE" 2>/dev/null || true
fi

# Output JSON
printf '{"vendor": "nvidia", "name": "%s", "usagePercent": %d, "vramUsedGB": %s, "vramTotalGB": %s, "vramPercent": %d, "tempEdgeC": %s, "tempJunctionC": null, "tempMemC": null, "fanRpm": null, "fanPercent": %s, "powerW": %s, "powerLimitW": %s}\n' \
  "$gpu_name_json" "$gpu_usage_int" "$vram_used_gb" "$vram_total_gb" "$vram_percent" \
  "$temperature" "$fan_speed" "$power_draw" "$power_limit"
