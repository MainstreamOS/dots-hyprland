#!/usr/bin/env bash
# input-method-env.test.sh: the input method lines an account gets are ones Hyprland takes, and an
# update repairs the ones the installer used to write. Works on a temporary home only.
# Run: bash sdata/tests/input-method-env.test.sh   (exit 0 = all green)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FAILS=0; CASES=0
chk() { CASES=$((CASES + 1)); if [[ "$2" != "$3" ]]; then echo "  FAIL [$1]: got '$2' want '$3'"; FAILS=$((FAILS + 1)); fi; }
export HOME="$WORK/home"
ENV_LUA="$HOME/.config/hypr/custom/env.lua"
mkdir -p "$HOME/.config/hypr/custom" "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
WANT="GLFW_IM_MODULE=ibus QT_IM_MODULE=fcitx QT_IM_MODULES=wayland;fcitx SDL_IM_MODULE=fcitx XMODIFIERS=@im=fcitx "
OLD='hl.env({ name = "XMODIFIERS", value = "@im=fcitx" })
hl.env({ name = "QT_IM_MODULE", value = "fcitx" })
hl.env({ name = "QT_IM_MODULES", value = "wayland;fcitx" })
hl.env({ name = "SDL_IM_MODULE", value = "fcitx" })
hl.env({ name = "GLFW_IM_MODULE", value = "ibus" })'

# What the file sets, with hl.env as strict as Hyprland's.
sets() {
    lua - "$ENV_LUA" <<'LUA' | sort | tr '\n' ' '
hl = setmetatable({ env = function(k, v)
    if type(k) ~= "string" or type(v) ~= "string" then print("REFUSED") else print(k .. "=" .. v) end
end }, { __index = function() return function() end end })
dofile(arg[1])
LUA
}
stock() { cp "$ROOT/dots/.config/hypr/custom/env.lua" "$ENV_LUA"; }

# ── A new or repaired account ──
_pu_as() { shift; "$@"; }
_pu_log() { :; }
eval "$(awk '/^_pu_lua_has\(\) \{/,/^}/' "$ROOT/sdata/lib/provision-user.sh")"
BLOCK="$(sed -n '/^# The CJK input method chosen above only helps/,/^# Add hyprpolkitagent/p' "$ROOT/sdata/lib/provision-user.sh")"
provision() { local u=someone home="$HOME" _cjk_ime=mozc _kb=jp; eval "$BLOCK"; }
stock; provision
chk "new account" "$(sets)" "$WANT"
before=$(cksum < "$ENV_LUA"); provision
chk "again" "$(cksum < "$ENV_LUA")" "$before"
stock; printf '%s\n' "$OLD" >> "$ENV_LUA"; provision
chk "repaired account" "$(sets)" "$WANT"

# ── An update ──
source "$ROOT/sdata/lib/config-migrations.sh"
_CFGMIG_NOTES=()
stock; printf '%s\nhl.env("MINE", "1")\nhl.env({ name = "MINE", value = "2" })\n' "$OLD" >> "$ENV_LUA"
_cfgmig_input_method_env
chk "update" "$(sets)" "GLFW_IM_MODULE=ibus MINE=1 QT_IM_MODULE=fcitx QT_IM_MODULES=wayland;fcitx REFUSED SDL_IM_MODULE=fcitx XMODIFIERS=@im=fcitx "
chk "update says so" "${#_CFGMIG_NOTES[@]}" 1
before=$(cksum < "$ENV_LUA"); _cfgmig_input_method_env
chk "nothing left to do" "$(cksum < "$ENV_LUA") ${#_CFGMIG_NOTES[@]}" "$before 1"
stock; before=$(cksum < "$ENV_LUA"); _cfgmig_input_method_env
chk "a stock file is left alone" "$(cksum < "$ENV_LUA")" "$before"
chk "part of every update" "$(sed -n '/^config_migrations_run() {/,/^}/p' "$ROOT/sdata/lib/config-migrations.sh" | grep -c '^    _cfgmig_input_method_env$')" 1

echo "input-method-env: $CASES cases, $FAILS failed"
[[ $FAILS -eq 0 ]]
