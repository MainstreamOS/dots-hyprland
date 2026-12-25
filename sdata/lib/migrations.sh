# One-time repairs to a machine's own files, shared by the install and the
# update paths.
#
# Both have to run these. A migration that lives in only one of them reaches
# only the people who take that path, and the ones who update are exactly the
# ones carrying the old state it exists to repair.
#
# Each is safe to run against a machine that does not need it, and none deletes
# anything the user could have written.

# Plugin machinery moved out of custom/general.lua and into the shipped
# hyprland/plugins.lua. custom/ is written once at install and never again, so
# anything left in the old copy goes on loading the plugins and registering its
# own config.reloaded handler beside the shipped one: the plugins are configured
# twice per reload, by two versions of the same code, and the bar ends up with
# two of every button.
#
# Only a file that still carries that machinery is touched, and it is moved
# aside rather than deleted, because it is the user's file and anything they
# added to it is theirs.
migrate_custom_general_plugin_block() {
    local repo_root="${1:-$REPO_ROOT}"
    local target="$HOME/.config/hypr/custom/general.lua"
    local shipped="${repo_root}/dots/.config/hypr/custom/general.lua"

    [[ -f "$target" ]] || return 0
    grep -q 'applyPluginConfig' "$target" 2>/dev/null || return 0
    [[ -f "$shipped" ]] || return 0

    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "[DRY-RUN] Would move $target aside, since plugin settings now ship in hyprland/plugins.lua"
        return 0
    fi

    local backup="$target.pre-plugins-move"
    [[ -e "$backup" ]] && backup="$backup.$(date +%Y%m%d%H%M%S)"
    if mv "$target" "$backup"; then
        install -Dm644 "$shipped" "$target"
        echo "Plugin settings now ship in hyprland/plugins.lua; your old custom/general.lua was kept as ${backup##*/}"
    else
        echo "Could not move $target aside; plugins may be configured twice until it is" >&2
    fi
}

# Installers also wrote a load line of their own into custom/general.lua, which runs without the
# version check in hyprland/plugins.lua. Only their own lines go; anything the person wrote stays.
migrate_custom_general_plugin_load() {
    local target="$HOME/.config/hypr/custom/general.lua" drop
    [[ -f "$target" ]] || return 0
    drop=':next; s#(^|\n)-- (hyprbars|scrolloverview) plugin (— built from source at install time|load directive( \(built from source at install time\))?)'
    drop+='(\n-- TitleBars\.qml toggles the comment prefix on this exact line\.)?'
    drop+='\nhl\.plugin\.load\("[^"\n]*/\.local/share/hyprland/plugins/\2\.so"\)\n\n?#\1#; t next'
    sed -zE "$drop" "$target" | cmp -s - "$target" && return 0
    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "[DRY-RUN] Would remove the plugin line the installer put in custom/general.lua"
    elif sed -i --follow-symlinks -zE "$drop" "$target"; then
        echo "Removed the plugin line the installer put in custom/general.lua, since hyprland/plugins.lua now loads the plugin after a version check"
    fi
}

# rust-connect moved to hyprland-session.target, so it starts once Wayland is
# exported. systemd reads [Install] only when enabling, so a machine enabled
# earlier keeps starting it from default.target until it is enabled again.
#
# Called from here rather than by name: the update that brings this in is run
# by the exp-update from before it. It runs ahead of the file copy, so the
# drop-in systemd has to read is put in place first.
migrate_rust_connect_session_target() {
    local repo_root="${1:-}"
    local old="$HOME/.config/systemd/user/default.target.wants/rust-connect.service"
    local dropin="$HOME/.config/systemd/user/rust-connect.service.d/session.conf"
    local shipped="${repo_root}/dots/.config/systemd/user/rust-connect.service.d/session.conf"

    [[ -L "$old" ]] || return 0
    [[ -f "$dropin" ]] || { [[ -f "$shipped" ]] || return 0; }

    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "[DRY-RUN] Would enable rust-connect again, so it starts with the session"
        return 0
    fi

    [[ -f "$dropin" ]] || install -Dm644 "$shipped" "$dropin" || return 0
    systemctl --user daemon-reload 2>/dev/null
    systemctl --user reenable rust-connect.service >/dev/null 2>&1 \
        || echo "Could not move rust-connect to the session target; it keeps starting early" >&2
    return 0
}
migrate_rust_connect_session_target "${REPO_ROOT:-}"

# Installs from ./setup lost the link that starts ydotool, which types for the on-screen keyboard and
# clipboard paste. Done once, so it stays off for someone who turns it off; the ISO never lost it.
migrate_ydotool_enable() {
    local checked="${XDG_STATE_HOME:-$HOME/.local/state}/mainstream/ydotool-checked"
    [[ ! -e "$checked" ]] || return 0
    case "$(systemctl --user is-enabled ydotool.service 2>/dev/null)" in
        enabled*|masked*) ;;
        disabled)
            if [[ -e "${XDG_CONFIG_HOME:-$HOME/.config}/illogical-impulse/installed_true" ]]; then
                if [[ "${DRY_RUN:-false}" == true ]]; then
                    echo "[DRY-RUN] Would turn ydotool back on so the on-screen keyboard and clipboard paste work again"
                    return 0
                fi
                if ! systemctl --user enable ydotool.service >/dev/null 2>&1; then
                    echo "Couldn't turn ydotool back on, so the on-screen keyboard and clipboard paste may not be able to type. The next update will try again." >&2
                    return 0
                fi
                systemctl --user start ydotool.service >/dev/null 2>&1 || true
                echo "Turned the ydotool service back on so the on-screen keyboard and clipboard paste can type again. An earlier setup had turned it off."
            fi ;;
        *) return 0 ;;
    esac
    [[ "${DRY_RUN:-false}" == true ]] || { mkdir -p "${checked%/*}" && : > "$checked"; } || true
    return 0
}
migrate_ydotool_enable

# Earlier releases exported LIBVA_DRIVER_NAME=nvidia, GBM_BACKEND=nvidia-drm,
# NVD_BACKEND=direct, and (pre-Jun-2026) __GLX_VENDOR_LIBRARY_NAME=nvidia
# session-wide in custom/env.lua. Exporting them globally corrupts
# Chrome/Chromium/Edge video playback (cross-GPU DMA-BUF import on hybrid/MUX
# laptops and libva-nvidia-driver short-surface Chromium bugs) and breaks
# XWayland/multi-GPU sessions, while GBM_BACKEND=nvidia-drm is obsolete on
# modern egl-wayland and Firefox does not use nvidia-vaapi-driver without
# manual opt-in anyway. Retire those exact Mainstream-written lines on all
# systems while preserving any custom user values.
migrate_hybrid_nvidia_env() {
    local repo_root="${1:-}" env_lua="$HOME/.config/hypr/custom/env.lua"
    [[ -f "$env_lua" && -r "$repo_root/sdata/lib/gpu-config.sh" ]] || return 0
    grep -qE 'LIBVA_DRIVER_NAME|GBM_BACKEND|NVD_BACKEND|__GLX_VENDOR_LIBRARY_NAME' "$env_lua" || return 0
    local rc=0
    (
        # shellcheck source=/dev/null
        source "$repo_root/sdata/lib/gpu-config.sh" || exit 0
        nvidia_has_offload_env "$HOME" || exit 0
        if [[ "${DRY_RUN:-false}" == true ]]; then
            echo "[DRY-RUN] Would remove legacy NVIDIA video/GBM/GLX env lines from custom/env.lua"
            exit 0
        fi
        nvidia_retire_offload_env "$HOME" || exit 0
        if ! nvidia_has_offload_env "$HOME"; then
            exit 10
        fi
        exit 0
    ) || rc=$?
    if [[ $rc -eq 10 ]] && declare -F exp_note_relogin >/dev/null 2>&1; then
        exp_note_relogin "The session environment changed"
    fi
    return 0
}
migrate_hybrid_nvidia_env "${REPO_ROOT:-}"

# Earlier versions of mainstream-gaming wrote GBM_BACKEND=nvidia-drm and
# __GLX_VENDOR_LIBRARY_NAME=nvidia into ~/.config/environment.d/50-mainstream-gaming.conf.
# systemd --user loads every environment.d/*.conf file into desktop sessions too,
# leaking both variables into Hyprland, XWayland, and browsers (defeating
# gpu-config.sh's retirement of both). gamescope drives Vulkan + DRM directly
# via VULKAN_ADAPTER and modern libgbm auto-selects nvidia-drm_gbm.so, so strip
# those two exact lines while preserving BACKEND, VULKAN_ADAPTER,
# HIDE_CURSOR_DELAY_MS, and any user-chosen values.
migrate_gaming_nvidia_env() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/50-mainstream-gaming.conf"
    [[ -f "$conf" ]] || return 0
    local re='^[[:space:]]*(GBM_BACKEND=("nvidia-drm"|'\''nvidia-drm'\''|nvidia-drm)|__GLX_VENDOR_LIBRARY_NAME=("nvidia"|'\''nvidia'\''|nvidia))([[:space:]]+#.*)?[[:space:]]*$'
    grep -qE "$re" "$conf" || return 0
    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "[DRY-RUN] Would remove legacy NVIDIA GBM/GLX env lines from $conf"
        return 0
    fi
    if sed -i --follow-symlinks -E "/${re}/d" "$conf" && ! grep -qE "$re" "$conf"; then
        if declare -F exp_note_relogin >/dev/null 2>&1; then
            exp_note_relogin "The session environment changed"
        fi
    fi
    return 0
}
migrate_gaming_nvidia_env

# The update that brings single-setting.sh in is run by an exp-update that doesn't know it and would
# replace a person's own file, so it is put around that runner here, before anything is copied.
if declare -F handle_file_conflict >/dev/null 2>&1 \
   && ! declare -F add_single_setting >/dev/null 2>&1 \
   && [[ -r "${REPO_ROOT:-}/sdata/lib/single-setting.sh" ]]; then
  # shellcheck source=/dev/null
  if source "${REPO_ROOT}/sdata/lib/single-setting.sh"; then
    single_setting_wrap_older_runner || true
  fi
fi

# The update that brings the Decorations carry in is run by the exp-update from
# before it, which read its own script before the pull. That runner sources
# this file after the pull and before it copies anything, which makes this the
# one place the pass can reach it; decorations-carry.sh says how. The install
# path has no handle_file_conflict, and a current exp-update has the pass
# already, so neither is touched.
if declare -F handle_file_conflict >/dev/null 2>&1 \
   && ! declare -F deco_carry_begin >/dev/null 2>&1 \
   && [[ -r "${REPO_ROOT:-}/sdata/lib/decorations-carry.sh" ]]; then
  # shellcheck source=/dev/null
  if source "${REPO_ROOT}/sdata/lib/decorations-carry.sh"; then
    deco_carry_wrap_older_runner || true
  fi
fi
