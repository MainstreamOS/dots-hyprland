#!/usr/bin/env bash

QUICKSHELL_CONFIG_NAME="ii"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
CONFIG_DIR="$XDG_CONFIG_HOME/quickshell/$QUICKSHELL_CONFIG_NAME"
CACHE_DIR="$XDG_CACHE_HOME/quickshell"
STATE_DIR="$XDG_STATE_HOME/quickshell"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_CONFIG_FILE="$XDG_CONFIG_HOME/illogical-impulse/config.json"
MATUGEN_DIR="$XDG_CONFIG_HOME/matugen"
terminalscheme="$SCRIPT_DIR/terminal/scheme-base.json"

# ImageMagick may otherwise take all of memory and then spill to disk, and
# /tmp is memory as well, so a picture too big to handle would freeze the
# system instead of failing. Exported so the wallpaper categorizer gets them
# too. The same values as Images.magickEnvironment in the shell.
export MAGICK_MEMORY_LIMIT=2GiB MAGICK_MAP_LIMIT=1GiB MAGICK_DISK_LIMIT=1GiB

pre_process() {
    local mode_flag="$1"
    # Set GNOME color-scheme if mode_flag is dark or light
    # Only steer the widget theme while the user is on the stock adw-gtk3
    # pair — a manual pick in Settings > Themes > System look wins.
    # Both are read in one go and written only when they differ: every write
    # reaches dconf and each app watching it, the same value included.
    local current_gtk="" current_scheme="" key value
    while read -r _ key value; do
        case "$key" in
            gtk-theme) current_gtk="${value//\'/}" ;;
            color-scheme) current_scheme="${value//\'/}" ;;
        esac
    done < <(gsettings list-recursively org.gnome.desktop.interface 2>/dev/null)
    if [[ "$mode_flag" == "dark" ]]; then
        [[ "$current_scheme" == "prefer-dark" ]] || gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
        case "$current_gtk" in adw-gtk3|"")
            gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark' ;;
        esac
    elif [[ "$mode_flag" == "light" ]]; then
        [[ "$current_scheme" == "prefer-light" ]] || gsettings set org.gnome.desktop.interface color-scheme 'prefer-light'
        case "$current_gtk" in adw-gtk3-dark|"")
            gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3' ;;
        esac
    fi
    set_colormode "$mode_flag"

    if [ ! -d "$CACHE_DIR"/user/generated ]; then
        mkdir -p "$CACHE_DIR"/user/generated
    fi
}

# The title bars keep their own colors for each mode, and plugins.lua chooses
# between them on every Hyprland reload. It cannot ask gsettings, so the mode is
# left beside the other runtime flags. Renamed into place because a reload can
# read it at any moment. A run that leaves the mode as it was has nothing new to
# show, so only a change marks the run as owing a reload; post_process makes
# that reload on the usual path.
set_colormode() {
    local mode="$1"
    [[ "$mode" == "dark" || "$mode" == "light" ]] || return 0
    local target="$XDG_CONFIG_HOME/hypr/custom/colormode"
    [[ "$(cat "$target" 2>/dev/null)" == "$mode" ]] && return 0
    mkdir -p "${target%/*}" 2>/dev/null
    local tmpfile
    tmpfile="$(mktemp "$target.XXXXXX" 2>/dev/null)" || return 0
    if printf '%s' "$mode" > "$tmpfile" && mv -f "$tmpfile" "$target"; then
        colormode_changed=1
    else
        rm -f "$tmpfile"
    fi
}

# For a run that changed the mode but will not reach the reload post_process
# makes, so the title bars still follow it.
reload_for_colormode() {
    [[ -n "${colormode_changed:-}" ]] || return 0
    # apply-theme.sh reloads once everything it writes is in place.
    [[ -z "${config_staged_flag:-}" ]] || return 0
    hyprctl reload >/dev/null 2>&1 5>&- 9>&- &
}

set_sddm_background() {
    local wallpaper_path="$1"
    [[ -z "$wallpaper_path" || ! -f "$wallpaper_path" ]] && return

    # For video wallpapers, use the thumbnail instead
    if is_video "$wallpaper_path"; then
        local thumb
        thumb="$(still_path_for "$wallpaper_path")"
        [[ -f "$thumb" ]] && wallpaper_path="$thumb" || return
    fi

    local username
    username="$(whoami)"
    local sddm_theme_dir="/usr/share/sddm/themes/pixie"
    local sddm_bg_dir="$sddm_theme_dir/assets/backgrounds"
    local dest="$sddm_bg_dir/${username}.jpg"

    [[ ! -d "$sddm_theme_dir" ]] && return

    # A light/dark toggle, an accent pick or a style pick keeps the wallpaper,
    # and re-encoding it at full size and handing it through pkexec again would
    # only produce the file that is already there. What was last copied is
    # noted beside the other generated state, since the login theme's folder
    # isn't this user's to write in.
    local stamp_file="$STATE_DIR/user/generated/sddm-background.stamp"
    local stamp
    stamp="$(cache_key_for "$1")" || stamp=""
    if [[ -n "$stamp" && -f "$dest" && "$(cat "$stamp_file" 2>/dev/null)" == "$stamp" ]]; then
        return
    fi
    local copied=""

    # Convert to jpg (or copy if already jpg) using a temp file, then move into place
    local tmpfile
    tmpfile="$(mktemp /tmp/sddm-bg-XXXXXX.jpg)"
    if command -v magick &>/dev/null; then
        magick "$wallpaper_path" -quality 90 "$tmpfile" 2>/dev/null || { rm -f "$tmpfile"; return; }
    elif command -v convert &>/dev/null; then
        convert "$wallpaper_path" -quality 90 "$tmpfile" 2>/dev/null || { rm -f "$tmpfile"; return; }
    else
        cp "$wallpaper_path" "$tmpfile" 2>/dev/null || { rm -f "$tmpfile"; return; }
    fi

    # Copy to SDDM theme dir
    # Try direct copy first, fall back to pkexec with polkit helper (no password needed)
    if cp "$tmpfile" "$dest" 2>/dev/null; then
        chmod 644 "$dest" 2>/dev/null
        copied=1
    elif command -v sddm-bg-helper &>/dev/null; then
        pkexec sddm-bg-helper "$tmpfile" "$dest" 2>/dev/null && copied=1
    fi
    rm -f "$tmpfile"

    # A moving wallpaper travels too, so the login screen moves the way the
    # desktop does. The still stays beside it: the greeter shows it until there
    # is a frame to cover it, and reads the accent colour from it either way.
    local video_dest="$sddm_bg_dir/${username}.mp4"
    if is_video "$1"; then
        if cp "$1" "$video_dest" 2>/dev/null; then
            chmod 644 "$video_dest" 2>/dev/null
        elif command -v sddm-bg-helper &>/dev/null; then
            pkexec sddm-bg-helper "$1" "$video_dest" 2>/dev/null || copied=""
        else
            copied=""
        fi
    elif [[ -e "$video_dest" ]]; then
        rm -f "$video_dest" 2>/dev/null \
            || { command -v sddm-bg-helper &>/dev/null && pkexec sddm-bg-helper --clear "$video_dest" 2>/dev/null; }
    fi

    if [[ -n "$copied" && -n "$stamp" ]]; then
        mkdir -p "${stamp_file%/*}" 2>/dev/null
        printf '%s' "$stamp" > "$stamp_file" 2>/dev/null
    else
        rm -f "$stamp_file" 2>/dev/null
    fi
}

post_process() {
    local screen_width="$1"
    local screen_height="$2"
    local wallpaper_path="$3"

    # A theme apply holds its lock on file descriptor 9 and every child inherits
    # it, so anything still running once the apply exits would keep that lock
    # held and stall the next one. Background work closes it with 9>&-, and this
    # run's own turn with 5>&-.
    #
    # Logs rather than the caller's stdout, so a helper that misbehaves leaves
    # something to read instead of scrolling past in whatever launched us.
    local logdir="$STATE_DIR/user/generated"
    mkdir -p "$logdir"
    "$SCRIPT_DIR/code/material-code-set-color.sh" >"$logdir/material-code.log" 2>&1 5>&- 9>&- &
    # Both of these re-encode the wallpaper with ImageMagick, and between them
    # they cost more than everything the desktop actually needs. Neither result
    # is on screen while the wallpaper is being changed — one is the login
    # background, the other is only drawn once the overview is opened — so they
    # run alongside the rest instead of holding it up. Their own lock keeps two
    # runs in quick succession from finishing out of order and leaving a stale
    # image behind.
    (
        # Bounded: the section below re-encodes with ImageMagick and can reach
        # pkexec for the login background, either of which may sit there. A run
        # that gives up on the lock still does its work — the cost is a
        # derivative that may land out of order, against a subshell per
        # wallpaper change waiting for something that is never coming.
        if command -v flock >/dev/null 2>&1 && exec 8>"${XDG_RUNTIME_DIR:-/tmp}/quickshell-wallpaper-derivatives.lock"; then
            flock -w 30 8 2>/dev/null || true
        fi
        # A rotation tick asks for the palette too when recolour is on, but it is
        # still a timer. The login background is re-encoded from the full-size
        # image for something nobody sees until they log out, and the overview
        # backdrop is pushed with a reload that makes every client reconfigure —
        # neither is worth doing every interval, so the tick keeps the cheap
        # single-key push and leaves the login screen on the theme's wallpaper.
        if [[ -n "${keep_slideshow_flag:-}" ]]; then
            set_scrolloverview_wallpaper "$wallpaper_path" "$screen_width" "$screen_height" "eval"
        elif [[ -n "${config_staged_flag:-}" ]]; then
            # apply-theme.sh reloads once the rest of the theme is written, so a
            # reload here would only be a second one landing late. The overview
            # is told first, so it doesn't wait on the login background's encode.
            set_scrolloverview_wallpaper "$wallpaper_path" "$screen_width" "$screen_height" "eval"
            set_sddm_background "$wallpaper_path"
        else
            set_sddm_background "$wallpaper_path"
            set_scrolloverview_wallpaper "$wallpaper_path" "$screen_width" "$screen_height"
        fi
    ) >/dev/null 2>&1 5>&- 9>&- &
    # Under apply-theme.sh the widget theme, the icon theme and the interface
    # fonts are all still to come, so the portal is restaged at the end of that
    # run instead.
    if [[ -z "${noswitch_flag:-}" || ( -z "${for_theme_flag:-}" && -e "$RUN_LOCK.portals" ) ]]; then
        rm -f "$RUN_LOCK.portals"
        "$SCRIPT_DIR/restage-portals.sh" >/dev/null 2>&1 5>&- 9>&- &
    fi
}

CUSTOM_DIR="$XDG_CONFIG_HOME/hypr/custom"
RESTORE_SCRIPT_DIR="$CUSTOM_DIR/scripts"
RESTORE_SCRIPT="$RESTORE_SCRIPT_DIR/__restore_video_wallpaper.sh"
THUMBNAIL_DIR="$RESTORE_SCRIPT_DIR/mpvpaper_thumbnails"
# -p -a FULL on the mpvpaper calls below: pause playback whenever the wallpaper
# is covered, including by a fullscreen window, so a video wallpaper costs
# nothing while nobody can see it. Pause rather than stop keeps the decoder
# warm, so uncovering resumes instantly instead of re-opening the file.
# A capped wallpaper draws fewer frames, which is the whole cost of a video
# wallpaper once it is decoded. 0 means the file's own rate.
# Settings passes the rate on the command line because its own write of
# config.json is deferred, so reading the file here would return the rate the
# user just replaced.
VIDEO_FPS_CAP="${VIDEO_FPS_CAP_OVERRIDE:-$(jq -r '.background.videoFrameRate // 0' "$SHELL_CONFIG_FILE" 2>/dev/null || echo 0)}"
[[ "$VIDEO_FPS_CAP" =~ ^[0-9]+$ ]] || VIDEO_FPS_CAP=0
VIDEO_OPTS="no-audio loop hwdec=auto scale=bilinear interpolation=no video-sync=display-resample panscan=1.0 video-scale-x=1.0 video-scale-y=1.0 video-align-x=0.5 video-align-y=0.5 load-scripts=no"
if [[ "$VIDEO_FPS_CAP" -gt 0 ]]; then
    # display-resample exists to match the monitor, which is the opposite of a
    # cap, so a capped wallpaper is timed off the clock instead.
    VIDEO_OPTS="${VIDEO_OPTS/video-sync=display-resample/video-sync=audio}"
    VIDEO_OPTS="$VIDEO_OPTS vf=fps=$VIDEO_FPS_CAP"
fi

is_video() {
    local extension="${1##*.}"
    [[ "$extension" == "mp4" || "$extension" == "webm" || "$extension" == "mkv" || "$extension" == "avi" || "$extension" == "mov" || "$extension" == "m4v" || "$extension" == "ogv" ]] && return 0 || return 1
}

# Small tab-separated stores, newest line first, keyed on a path and the file's
# own mtime and size so an edited picture is never answered from a stale entry.
# One line per picture rather than one line total: the wallpaper slideshow asks
# about a different picture every few minutes, and a single slot meant it wiped
# whatever the theme had just paid to work out.
PALETTE_CACHE_KEEP=64
SRCCOLOR_CACHE="$STATE_DIR/user/generated/source-color-for-image.cache"
cache_key_for() {
    local meta
    meta="$(stat -c '%Y:%s' "$1" 2>/dev/null)" || return 1
    [[ -n "$meta" ]] || return 1
    # A record is one line and its fields are tab-separated, and both characters
    # are legal in a filename, so a path carrying either would split its own key
    # across the boundary.
    local safe="${1//$'\t'/ }"
    printf '%s:%s' "${safe//$'\n'/ }" "$meta"
}
# A video's first frame. Every theme calls its video wallpaper.mp4, and the shell
# only reads the still again when its path changes, so the name follows the file.
still_path_for() {
    local key
    key="$(cache_key_for "$1")" || return 1
    printf '%s/%s.%s.jpg' "$THUMBNAIL_DIR" "$(basename "$1")" "$(printf '%s' "$key" | sha256sum | cut -c1-16)"
}
# Answers through $cache_value rather than stdout: at 64 short lines the shell
# reads the whole store for less than the fork a command substitution costs.
cache_get() {
    # Two stores share these helpers and hold different kinds of value — a
    # colour in one, a scheme name in the other — so the caller says what a
    # good answer looks like. The default rejects anything with whitespace,
    # which is what a key split across the field boundary leaves behind.
    local file="$1" key="$2" pattern="${3:-^[^[:space:]]+$}" k v
    cache_value=""
    [[ -n "$key" && -f "$file" ]] || return 1
    while IFS=$'\t' read -r k v; do
        if [[ "$k" == "$key" ]]; then
            cache_value="$v"
            break
        fi
    done < "$file"
    # A value that doesn't look right reads as absent, so the miss path
    # regenerates it and writes the line again: the store repairs itself
    # instead of handing the same unusable answer back for the file's lifetime.
    [[ "$cache_value" =~ $pattern ]] || { cache_value=""; return 1; }
}
# awk is given the key through the environment because -v expands escape
# sequences in what it is assigned, and a path may contain a backslash.
cache_rewrite() {
    local file="$1" key="$2" value="${3:-}" tmp
    [[ -n "$key" ]] || return 0
    mkdir -p "${file%/*}" 2>/dev/null || return 0
    tmp="$(mktemp "$file.XXXXXX" 2>/dev/null)" || return 0
    {
        [[ -n "$value" ]] && printf '%s\t%s\n' "$key" "$value"
        [[ -f "$file" ]] && CACHE_KEY="$key" awk -F'\t' '$1 != ENVIRON["CACHE_KEY"]' "$file" 2>/dev/null
    } | head -n "$PALETTE_CACHE_KEEP" > "$tmp" 2>/dev/null \
        && mv -f "$tmp" "$file" 2>/dev/null || rm -f "$tmp" 2>/dev/null
}
cache_put() {
    [[ -n "${3:-}" ]] || return 0
    cache_rewrite "$1" "$2" "$3"
}

# Everything that reads colours out of a picture shrinks it first: matugen to
# 112 pixels square, the stylesheet generator and the scheme detector to about
# 128. Each of them decoding the full picture to get there was three full
# decodes of every new wallpaper, so they are handed one small copy instead,
# made once. Named for the picture's path, date and size rather than its file
# name, since two pictures can share a name. SVG and AVIF are flattened on the
# way, which is also what lets matugen and PIL read them at all. The picture
# itself is the answer when there is no magick or the copy can't be made.
COLORSRC_DIR="$CACHE_DIR/user/generated/colorsrc"
colour_source() {
    local src="$1" key copy
    if [[ ! -f "$src" ]] || ! command -v magick >/dev/null 2>&1; then
        printf '%s' "$src"
        return
    fi
    key="$(cache_key_for "$src")" || { printf '%s' "$src"; return; }
    copy="$COLORSRC_DIR/$(printf '%s' "$key" | sha256sum | cut -c1-32).png"
    if [[ ! -s "$copy" ]]; then
        mkdir -p "$COLORSRC_DIR" 2>/dev/null
        local flatten=()
        case "${src,,}" in *.svg|*.svgz|*.avif) flatten=(-flatten) ;; esac
        # [0] is the first frame, so an animated picture makes one copy.
        if magick -define jpeg:size=1024x1024 "${src}[0]" -resize '512x512>' "${flatten[@]}" \
                "$copy.$$.png" 2>/dev/null && [[ -s "$copy.$$.png" ]]; then
            mv -f "$copy.$$.png" "$copy"
            ls -1t "$COLORSRC_DIR"/*.png 2>/dev/null | tail -n "+$((PALETTE_CACHE_KEEP + 1))" \
                | while IFS= read -r stale; do rm -f "$stale"; done
            # The copies from before were named after the picture alone.
            rm -f "$CACHE_DIR"/user/generated/colorsrc-*.png 2>/dev/null
        else
            rm -f "$copy.$$.png"
            printf '%s' "$src"
            return
        fi
    fi
    printf '%s' "$copy"
}

# The copy for this run's picture, made the first time something needs it, so
# a run whose colours all come from the caches never makes one.
ensure_palette_src() {
    [[ -n "${palette_src:-}" ]] || palette_src="$(colour_source "$palette_img")"
}
cache_drop() {
    [[ -f "$1" ]] || return 0
    cache_rewrite "$1" "$2" ""
}

# pkill/pgrep read every /proc/*/cmdline, which hangs whenever any task is
# wedged in the kernel holding its mm lock (an amdgpu HMM oops leaves one
# behind). Matching /proc/*/comm directly avoids cmdline reads entirely, so
# wallpaper switching keeps working through such a wedge.
kill_existing_mpvpaper() {
    local p comm
    for p in /proc/[0-9]*; do
        read -r comm < "$p/comm" 2>/dev/null || continue
        [[ "$comm" == "mpvpaper" ]] && kill -9 "${p#/proc/}" 2>/dev/null
    done
    rm -f "$MPVPAPER_STATE" 2>/dev/null
    return 0
}

# What the running mpvpaper instances were started with: the video, the
# options and the monitors, one per line. A run that would start exactly the
# same again (a light/dark toggle, a style pick, re-applying the theme, the
# shell coming up after the restore script) leaves them playing instead of
# tearing every one down for a blank frame and a fresh decoder. The restore
# script writes the same record. Kept in the runtime directory, so it goes with
# the session the processes belong to.
MPVPAPER_STATE="${XDG_RUNTIME_DIR:-/tmp}/quickshell-mpvpaper.${UID:-0}.state"
mpvpaper_running() {
    local p comm
    for p in /proc/[0-9]*; do
        read -r comm < "$p/comm" 2>/dev/null || continue
        [[ "$comm" == "mpvpaper" ]] && return 0
    done
    return 1
}

create_restore_script() {
    # Quoted for the script it goes into, since a name can hold $ or a backtick.
    local video_path
    printf -v video_path %q "$1"
    cat > "$RESTORE_SCRIPT.tmp" << EOF
#!/bin/bash
# Generated by switchwall.sh - Don't modify it by yourself.
# Time: $(date)

for p in /proc/[0-9]*; do
    read -r comm < "\$p/comm" 2>/dev/null || continue
    [ "\$comm" = "mpvpaper" ] && kill -9 "\${p#/proc/}" 2>/dev/null
done

monitors=\$(hyprctl monitors -j | jq -r '.[] | .name')
for monitor in \$monitors; do
    mpvpaper -p -a FULL -o "$VIDEO_OPTS" "\$monitor" $video_path &
    sleep 0.1
done
printf '%s\\n%s\\n%s' $video_path "$VIDEO_OPTS" "\$monitors" > "$MPVPAPER_STATE"
EOF
    mv "$RESTORE_SCRIPT.tmp" "$RESTORE_SCRIPT"
    chmod +x "$RESTORE_SCRIPT"
}

remove_restore() {
    cat > "$RESTORE_SCRIPT.tmp" << EOF
#!/bin/bash
# The content of this script will be generated by switchwall.sh - Don't modify it by yourself.
EOF
    mv "$RESTORE_SCRIPT.tmp" "$RESTORE_SCRIPT"
}

# Every edit to config.json here is a read-modify-write of a file the shell's
# own adapter also writes. The temp is unique and sits beside the target, so two
# writers can't publish each other's half-finished output and the rename a
# reader sees is atomic. The lock only decides which of two edits survives; it
# is bounded and skippable, since a rewrite that raced is better than one that
# never happened.
CONFIG_WRITE_LOCK="${XDG_RUNTIME_DIR:-/tmp}/quickshell-config-write.${UID:-0}.lock"
config_jq() {
    [ -f "$SHELL_CONFIG_FILE" ] || return 0
    (
        if command -v flock >/dev/null 2>&1 && { exec 6>"$CONFIG_WRITE_LOCK"; } 2>/dev/null; then
            flock -w 5 6 2>/dev/null
        fi
        local tmp
        tmp="$(mktemp "$SHELL_CONFIG_FILE.XXXXXX" 2>/dev/null)" || return 0
        if jq "$@" "$SHELL_CONFIG_FILE" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
            # An edit that changes nothing is not written: every rewrite has
            # each Quickshell process reload the file. Compared as jq prints
            # it, since the shell indents the file differently.
            if cmp -s "$tmp" <(jq . "$SHELL_CONFIG_FILE" 2>/dev/null); then
                rm -f "$tmp"
                return 0
            fi
            chmod --reference="$SHELL_CONFIG_FILE" "$tmp" 2>/dev/null
            mv -f "$tmp" "$SHELL_CONFIG_FILE"
        else
            rm -f "$tmp"
        fi
    )
}

# Palette runs write the same files, so they take turns, and one that finds a later run
# waiting stops: that one reads the same config. Descriptors 4, 5 and 7 hold the locks.
RUN_LOCK="${XDG_RUNTIME_DIR:-/tmp}/quickshell-switchwall.${UID:-0}"
run_number=""

# A pick is recorded and numbered under one lock, so the last pick in the config
# belongs to the last number.
begin_recording() {
    command -v flock >/dev/null 2>&1 || return 0
    # A theme apply owns config.json until it ends, so a pick made meanwhile
    # waits for it. It named the mode of the theme before, not the new one's.
    if [[ -z "$for_theme_flag" ]] && { exec 7>>"${XDG_RUNTIME_DIR:-/tmp}/quickshell-theme-apply.lock"; } 2>/dev/null \
        && ! flock -n -s 7; then
        flock -w 60 -s 7
        [[ -n "$imgpath" && -n "$mode_flag" ]] && mode_flag="$(cat "$XDG_CONFIG_HOME/hypr/custom/colormode" 2>/dev/null)"
    fi
    { exec 4>>"$RUN_LOCK.order"; } 2>/dev/null && flock -w 10 4
    return 0
}

take_number() {
    command -v flock >/dev/null 2>&1 || return 0
    run_number=$(( $(cat "$RUN_LOCK.number" 2>/dev/null) + 1 ))
    printf '%s' "$run_number" 2>/dev/null > "$RUN_LOCK.number" || run_number=""
}

end_recording() {
    exec 4>&- 7>&-
}

take_turn() {
    command -v flock >/dev/null 2>&1 && { exec 5>>"$RUN_LOCK.turn"; } 2>/dev/null && flock -w 30 5
    return 0
}

# apply-theme.sh checks what its run made, so that one always finishes.
superseded() {
    [[ -n "$run_number" && -z "$for_theme_flag" && "$(cat "$RUN_LOCK.number" 2>/dev/null)" != "$run_number" ]]
}

# Whoever started this run may be waiting for the colors, so it ends once the
# later run is done rather than straight away.
step_aside() {
    reload_for_colormode
    # The later run may be a light or dark click, which leaves the file dialogs alone.
    [[ -n "${noswitch_flag:-}" ]] || : > "$RUN_LOCK.portals"
    exec 5>&-
    sleep 0.3
    take_turn
}

set_wallpaper_path() {
    local path="$1"
    # Ending a rotation rides along in the write that records the picture, so
    # the shell reads one change rather than two. Said outright rather than by
    # dropping the key: the config adapter keeps a value whose key has gone.
    local stop_slideshow="${2:-}"
    local filter='.background.wallpaperPath = $path'
    if [[ -n "$stop_slideshow" ]]; then
        filter+=' | (if ((.background.slideshow.enable)? // false) == true then .background.slideshow.enable = false else . end)'
    fi
    config_jq --arg path "$path" "$filter"
}

set_thumbnail_path() {
    local path="$1"
    config_jq --arg path "$path" '.background.thumbnailPath = $path'
}

# The pixel box one shared wallpaper copy has to cover so that it serves every
# monitor at that monitor's own resolution. `hyprctl monitors -j` states a mode in
# the panel's own orientation, so a quarter turned output has its axes exchanged
# before anything is compared: the odd transforms are the quarter turns, 1 and 3
# being 90 and 270 and 5 and 7 those two mirrored, and a mirror never changes
# which axis is which. The largest of each axis rather than the smallest, because
# the resize is shrink only and so the box is a ceiling, and a ceiling set by the
# smallest monitor is one every larger monitor has to blow up from. Emits nothing
# when there are no monitors to read, which leaves the caller's variables empty
# and skips the scaling rather than guessing at it.
desired_wallpaper_box() {
    hyprctl monitors -j 2>/dev/null | jq -r '
        [ .[] | if (((.transform // 0) % 2) == 1)
                then { w: .height, h: .width }
                else { w: .width,  h: .height }
                end ]
        | (([ .[].w ] | max) // empty), (([ .[].h ] | max) // empty)
    ' 2>/dev/null | xargs
}

# Rewrite the `wallpaper_path = ...` line that the scrolloverview plugin
# (built from sdata/scrolloverview/) reads, then poke Hyprland to reload
# its config. The plugin keys its texture cache off the configured path,
# so on the next overview render it will rebuild both the sharp texture
# and the CPU-pre-blurred copy from the new image. We only update when
# the line already exists — the install script is responsible for first
# insertion.
set_scrolloverview_wallpaper() {
    local path="$1"
    local screen_width="$2"
    local screen_height="$3"
    # How the running compositor is told: a full reload picks up matugen's
    # colour templates alongside this value, which is what a colour change
    # needs. `eval` sets this one key and nothing else — the plugin reads the
    # path through a pointer into the config, so it rebuilds its textures on
    # the next overview render either way. A reload makes every Wayland client
    # re-configure, so it isn't something to run on a timer.
    local push_mode="${4:-reload}"
    # Saved beside the other runtime flags rather than spliced into the Lua.
    # The plugin config that reads it is shipped and refreshed on update, so a
    # path written into that file would be replaced by the stock one the next
    # time it was.
    local target="$XDG_CONFIG_HOME/hypr/custom/overview.wallpaper"
    [[ -z "$path" ]] && { reload_for_colormode; return; }
    mkdir -p "$(dirname "$target")"

    # The plugin uploads its wallpaper twice (sharp + pre-blurred), so hand it a
    # monitor-sized copy rather than the raw source (often 4K, and a video the
    # plugin can't decode). The plugin covers the screen with whatever it is given,
    # so the box is a floor and not a ceiling: '^' fills it instead of fitting
    # inside it, which is what stops the axis the box did not constrain from
    # falling short. '>' keeps it shrink only, so a small picture is never blown up.
    local plugin_path="$path"
    local src="$path"
    if is_video "$src"; then
        local thumb
        thumb="$(still_path_for "$src")"
        [[ -f "$thumb" ]] && src="$thumb"
    fi
    if [[ -f "$src" && "$screen_width" =~ ^[0-9]+$ && "$screen_height" =~ ^[0-9]+$ ]]; then
        # Named for where the picture is, not what it is called. Every theme
        # keeps its wallpaper as `wallpaper.jpg`, so a name-only key put all of
        # them in one entry and each theme was served whichever one got there
        # first — the freshness check below compares timestamps, and a newer
        # entry from a different theme passes it. The size is in the key too,
        # so a copy scaled for another monitor is not mistaken for this one.
        local key
        key="$(printf '%s|%sx%s' "$(realpath -- "$src" 2>/dev/null || printf '%s' "$src")" \
                                  "$screen_width" "$screen_height" | sha256sum | cut -c1-16)"
        local scaled="$CACHE_DIR/user/generated/scrolloverview_$(basename "$src")_$key.jpg"
        mkdir -p "$CACHE_DIR/user/generated"
        if [[ -s "$scaled" && "$scaled" -nt "$src" ]]; then
            # Already scaled from this very picture. A rotation revisits the same
            # folder for as long as it runs, and this is a full decode and encode.
            plugin_path="$scaled"
        elif command -v magick &>/dev/null; then
            # The size hint has a JPEG decoded at no more than about the screen
            # size, which keeps a very large photo inside the memory cap above.
            magick -define "jpeg:size=${screen_width}x${screen_height}" "$src" \
                -resize "${screen_width}x${screen_height}^>" "$scaled" 2>/dev/null && plugin_path="$scaled"
        elif command -v convert &>/dev/null; then
            convert "$src" -resize "${screen_width}x${screen_height}^>" "$scaled" 2>/dev/null && plugin_path="$scaled"
        fi
        # One monitor-sized copy per picture, and a rotation is pointed at whole
        # folders, so the oldest are dropped rather than kept for a wallpaper
        # nobody has chosen in months.
        ls -1t "$CACHE_DIR"/user/generated/scrolloverview_*.jpg 2>/dev/null \
            | tail -n +33 | while IFS= read -r stale; do rm -f "$stale"; done
    fi

    # One line, written whole. Placed beside the target and renamed, because a
    # reload can be reading it at any moment and half a path reads as none.
    local tmpfile
    tmpfile="$(mktemp "$target.XXXXXX" 2>/dev/null)" || { reload_for_colormode; return; }
    if printf '%s\n' "$plugin_path" > "$tmpfile" && [ -s "$tmpfile" ]; then
        mv -f "$tmpfile" "$target"
    else
        rm -f "$tmpfile"
        reload_for_colormode
        return
    fi

    # Push the new value into the running compositor (and thus the plugin's
    # cached copy). Run async so the rest of post_process is not held up. The
    # escaping stays here: this one is read as Lua.
    local lua_path="$plugin_path"
    lua_path="${lua_path//\\/\\\\}"
    lua_path="${lua_path//\"/\\\"}"
    # A run that changed the mode reloads all the same: the title bars only
    # take up the other mode's colors on a reload. Under apply-theme.sh that
    # reload is the one it makes at the end.
    if [[ "$push_mode" == "eval" && ( -z "${colormode_changed:-}" || -n "${config_staged_flag:-}" ) ]]; then
        hyprctl eval "hl.config({ plugin = { scrolloverview = { wallpaper_path = \"$lua_path\" } } })" >/dev/null 2>&1 &
    else
        hyprctl reload >/dev/null 2>&1 &
    fi
}

# A slideshow tick: refresh what else draws the same picture, without the
# palette work. The login background is deliberately not among them — it is
# re-encoded from the full-size image and would keep a rotation busy for
# something nobody sees until they log out, so it stays on the wallpaper the
# theme was applied with.
picture_only_post_process() {
    local wallpaper_path="$1"
    (
        if command -v flock >/dev/null 2>&1 && exec 8>"${XDG_RUNTIME_DIR:-/tmp}/quickshell-wallpaper-derivatives.lock"; then
            flock -w 30 8 2>/dev/null || true
        fi
        local screen_width screen_height
        read -r screen_width screen_height < <(desired_wallpaper_box)
        set_scrolloverview_wallpaper "$wallpaper_path" "$screen_width" "$screen_height" "eval"
    ) >/dev/null 2>&1 5>&- 9>&- &
}

# The category belongs to the picture, so it is asked for once per file rather
# than on every run: a light/dark toggle, an accent pick or the login re-apply
# would otherwise send the same wallpaper to Gemini again and re-style the
# clock for nothing. The file it was worked out for is noted beside it.
categorize_wallpaper() {
    local dir="$STATE_DIR/user/generated/wallpaper"
    local key
    key="$(cache_key_for "$1")" || key=""
    if [[ -n "$key" && -s "$dir/category.txt" && "$(cat "$dir/category.key" 2>/dev/null)" == "$key" ]]; then
        return 0
    fi
    img_cat=$("$SCRIPT_DIR/../ai/gemini-categorize-wallpaper.sh" "$1")
    # notify-send "Wallpaper category" "$img_cat"
    mkdir -p "$dir" 2>/dev/null
    echo "$img_cat" > "$dir/category.txt"
    if [[ -n "$img_cat" && -n "$key" ]]; then
        printf '%s' "$key" > "$dir/category.key" 2>/dev/null
    else
        rm -f "$dir/category.key" 2>/dev/null
    fi
}

switch() {
    imgpath="$1"
    mode_flag="$2"
    type_flag="$3"
    color_flag="$4"
    color="$5"
    # apply-theme.sh has already staged wallpaperPath atomically via its own
    # jq/mv. Rewriting it here adds an extra fs-event that quickshell processes
    # reload from, which worsens the write race, so that caller says so and the
    # write is skipped.
    #
    # Keyed on saying so rather than on --noswitch, which ten other callers pass
    # while staging nothing. The variant resolution below can swap the picture
    # for its -dark or -light sibling, and wallpaperPath is the only one of the
    # things downstream that is actually drawn, so it has to end up naming
    # whatever the palette was built from.
    local skip_config_writes="${config_staged_flag:-}"

    # Without a picture there is nothing to put up and only an accent to build
    # colours from.
    if [[ -z "$imgpath" && "$color_flag" != "1" ]]; then
        echo 'Aborted'
        exit 0
    fi

    missing_deps=()
    if is_video "$imgpath"; then
        if ! command -v mpvpaper &> /dev/null; then
            missing_deps+=("mpvpaper")
        fi
        if ! command -v ffmpeg &> /dev/null; then
            missing_deps+=("ffmpeg")
        fi
    fi
    # A picked accent needs no video for its colours, so it goes ahead.
    if [[ ${#missing_deps[@]} -gt 0 && "$color_flag" != "1" ]]; then
        end_recording
        echo "Missing deps: ${missing_deps[*]}"
        echo "Arch: sudo pacman -S ${missing_deps[*]}"
        action=$(notify-send \
            -a "Wallpaper switcher" \
            -c "im.error" \
            -A "install_arch=Install (Arch)" \
            "Can't switch to video wallpaper" \
            "Missing dependencies: ${missing_deps[*]}")
        if [[ "$action" == "install_arch" ]]; then
            kitty -1 sudo pacman -S "${missing_deps[@]}"
            if command -v mpvpaper &>/dev/null && command -v ffmpeg &>/dev/null; then
                notify-send 'Wallpaper switcher' 'Alright, try again!' -a "Wallpaper switcher"
            fi
        fi
        exit 0
    fi

    # What was picked goes on record before anything below may stop this run for
    # a later one. The path is skipped if apply-theme.sh already staged it.
    [[ -z "$picture_only_flag" ]] && take_number
    if [[ -n "$imgpath" && -z "$skip_config_writes" ]]; then
        [[ -n "${clear_accent_color:-}" ]] && set_accent_color ""
        set_wallpaper_path "$imgpath" "${stop_slideshow:-}"
    fi
    if [[ -z "$picture_only_flag" ]]; then
        # Determine mode if not set
        if [[ -z "$mode_flag" ]]; then
            current_mode=$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | tr -d "'")
            if [[ "$current_mode" == "prefer-dark" ]]; then
                mode_flag="dark"
            else
                mode_flag="light"
            fi
        fi
        pre_process "$mode_flag"
    fi
    end_recording

    take_turn
    if superseded; then
        step_aside
        return 0
    fi
    # A rotation tick has no number, so it asks whether its picture still counts.
    if [[ -n "$picture_only_flag" && "$(jq -r '.background.wallpaperPath' "$SHELL_CONFIG_FILE" 2>/dev/null)" != "$imgpath" ]]; then
        return 0
    fi

    # Start Gemini auto-categorization if enabled. Only the Yes policy allows online models.
    if [[ "${cfg_ai_styling:-}" == "true" && "${cfg_ai_policy:-}" == "1" ]]; then
        categorize_wallpaper "$imgpath" 5>&- &
    fi

    matugen_args=(--source-color-index 0)
    # Only set on the picture path; a hand-picked accent colour needs no cache
    # because there is no picture to read.
    palette_key=""
    palette_hex=""
    palette_img=""
    palette_src=""

    # An accent decides where the colours come from and nothing else: the
    # wallpaper below still has to go up, start or stop.
    if [[ "$color_flag" == "1" ]]; then
        matugen_args+=(color hex "$color")
        generate_colors_material_args=(--color "$color")
    fi

    if is_video "$imgpath"; then
        if [[ ${#missing_deps[@]} -eq 0 ]]; then
            mkdir -p "$THUMBNAIL_DIR"

            # Set video wallpaper
            local video_path="$imgpath"
            monitors=$(hyprctl monitors -j | jq -r '.[] | .name')
            local playing
            playing="$(printf '%s\n%s\n%s' "$video_path" "$VIDEO_OPTS" "$monitors")"
            if [[ "$(cat "$MPVPAPER_STATE" 2>/dev/null)" != "$playing" ]] || ! mpvpaper_running; then
                kill_existing_mpvpaper
                for monitor in $monitors; do
                    nohup mpvpaper -p -a FULL -o "$VIDEO_OPTS" "$monitor" "$video_path" >/dev/null 2>&1 5>&- &
                    sleep 0.1
                done
                printf '%s' "$playing" > "$MPVPAPER_STATE" 2>/dev/null
            fi

            # Extract first frame for color generation, once per video. A video
            # that is gone keeps the still it last had.
            local named_still
            named_still="$(jq -r '.background.thumbnailPath // ""' "$SHELL_CONFIG_FILE" 2>/dev/null)"
            thumbnail="$(still_path_for "$imgpath")" || thumbnail="$named_still"
            if [[ ! -s "$thumbnail" ]]; then
                # Moved into place whole, since a run can be stopped halfway.
                ffmpeg -y -i "$imgpath" -vframes 1 "$thumbnail.tmp.jpg" 2>/dev/null \
                    && mv -f "$thumbnail.tmp.jpg" "$thumbnail"
                ls -1t "$THUMBNAIL_DIR"/*.jpg 2>/dev/null | grep -vxF -e "$thumbnail" -e "$named_still" \
                    | tail -n +33 | while IFS= read -r stale; do rm -f "$stale" "$stale.src"; done
            fi

            # Written under apply-theme.sh as well, which can't stage a still that isn't made yet.
            # Bringing the video back as the shell starts leaves config.json alone.
            if [[ -z "$picture_only_flag" || -z "$noswitch_flag" || ! -s "$named_still" ]]; then
                set_thumbnail_path "$thumbnail"
            fi

            if [ -f "$thumbnail" ]; then
                create_restore_script "$video_path"
                if [[ "$color_flag" != "1" ]]; then
                    palette_img="$thumbnail"
                    # Keyed on the video rather than the thumbnail, which says
                    # nothing about the video it came from.
                    palette_key="$(cache_key_for "$video_path")"
                    generate_colors_material_args=(--path "$thumbnail")
                fi
            else
                echo "Cannot create image to colorgen"
                remove_restore
                [[ "$color_flag" == "1" ]] || exit 1
            fi
        fi
    elif [[ -n "$imgpath" ]]; then
        kill_existing_mpvpaper
        remove_restore
        if [[ "$color_flag" != "1" ]]; then
            palette_img="$imgpath"
            # The cache is keyed on the original, never on the small copy the
            # colours are read from (colour_source), which is remade whenever
            # the picture changes.
            palette_key="$(cache_key_for "$imgpath")"
            generate_colors_material_args=(--path "$imgpath")
        fi
    fi

    # Handing matugen the picture means decoding it, which on anything
    # camera-sized is most of the wait. All it takes from the picture is
    # one colour, and the scheme it builds from that colour is the same
    # either way — so once that colour is known, the picture never has
    # to be opened again.
    if [[ -n "$palette_img" ]] && cache_get "$SRCCOLOR_CACHE" "$palette_key" '^#[0-9a-fA-F]{6}$'; then
        palette_hex="$cache_value"
        matugen_args+=(color hex "$palette_hex")
    fi

    # The picture is on screen and every path that draws it has been told; the
    # rest of this function is the palette, which a slideshow leaves alone.
    if [[ -n "${picture_only_flag:-}" ]]; then
        picture_only_post_process "$imgpath"
        return 0
    fi

    # A picture whose colour isn't cached yet is read from its small copy.
    if [[ -n "$palette_img" && -z "$palette_hex" ]]; then
        ensure_palette_src
        matugen_args+=(image "$palette_src")
    fi

    # enforce dark mode for terminal
    force_dark_mode=""
    if [[ -n "$mode_flag" ]]; then
        matugen_args+=(--mode "$mode_flag")
        force_dark_mode="${cfg_force_dark_mode:-}"
        if [[ "$force_dark_mode" == "true" ]]; then
            generate_colors_material_args+=(--mode "dark")
        else
            generate_colors_material_args+=(--mode "$mode_flag")
        fi
    fi
    # Deciding which scheme suits the picture means decoding it at full size,
    # which is a noticeable wait on a machine that has just been asked to change
    # the wallpaper. Nothing above needs the answer, and the picture is already
    # on screen by now, so it is worked out here rather than beforehand.
    # If type_flag is 'auto', detect scheme type from image (after imgpath is set)
    if [[ "$type_flag" == "auto" ]]; then
        if [[ -n "$imgpath" && -f "$imgpath" ]]; then
            detect_scheme_type_from_image "$imgpath"
            # Only use detected_type if it's valid
            valid_detected=0
            for t in "${allowed_types[@]}"; do
                if [[ "$detected_type" == "$t" && "$detected_type" != "auto" ]]; then
                    valid_detected=1
                    break
                fi
            done
            if [[ $valid_detected -eq 1 ]]; then
                type_flag="$detected_type"
            else
                echo "[switchwall] Warning: Could not auto-detect a valid scheme, defaulting to 'scheme-tonal-spot'" >&2
                type_flag="scheme-tonal-spot"
            fi
        else
            echo "[switchwall] Warning: No image to auto-detect scheme from, defaulting to 'scheme-tonal-spot'" >&2
            type_flag="scheme-tonal-spot"
        fi
    fi

    [[ -n "$type_flag" ]] && matugen_args+=(--type "$type_flag") && generate_colors_material_args+=(--scheme "$type_flag")
    generate_colors_material_args+=(--termscheme "$terminalscheme" --blend_bg_fg)

    # Check if app and shell theming is enabled in config
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        enable_apps_shell="${cfg_enable_apps_shell:-}"
        if [ "$enable_apps_shell" == "false" ]; then
            echo "App and shell theming disabled, skipping matugen and color generation"
            reload_for_colormode
            return
        fi
    fi

    # Set harmony and related properties
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        harmony="${cfg_harmony:-}"
        harmonize_threshold="${cfg_harmonize_threshold:-}"
        term_fg_boost="${cfg_term_fg_boost:-}"
        [[ "$harmony" != "null" && -n "$harmony" ]] && generate_colors_material_args+=(--harmony "$harmony")
        [[ "$harmonize_threshold" != "null" && -n "$harmonize_threshold" ]] && generate_colors_material_args+=(--harmonize_threshold "$harmonize_threshold")
        [[ "$term_fg_boost" != "null" && -n "$term_fg_boost" ]] && generate_colors_material_args+=(--term_fg_boost "$term_fg_boost")
    fi

    if superseded; then
        step_aside
        return 0
    fi

    source "$(eval echo $ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate"
    mkdir -p "$STATE_DIR"/user/generated
    # These two read the same wallpaper and neither reads anything the other
    # writes, so running one after the other only made the wait longer.
    # The colour the editor theme is set from stays matugen's alone: the two
    # extractors disagree, and while the stylesheet generator was also writing
    # it, which one you got depended on whether the cache had been hit. Start
    # the stylesheet first and let matugen work at the same time; the result is
    # collected below before anything depends on it.
    # The stylesheet cannot be rebuilt from a single colour the way matugen's
    # scheme can — its terminal colours come out of the picture itself — so what
    # gets kept is the finished stylesheet, under everything that went into it.
    scss_cache_key=""
    scss_cache_file=""
    # What the stylesheet is built from: the picture, or a picked accent colour,
    # which needs no picture and so is its own key.
    local scss_source="${palette_key:-}"
    [[ "$color_flag" == "1" && -n "$color" ]] && scss_source="color:${color,,}"
    # The mode the generator is actually run in. forceDarkMode runs it dark
    # whatever the desktop's mode, so a light/dark toggle has nothing new to
    # build and is served the same entry.
    local scss_mode="${mode_flag:-}"
    [[ "$force_dark_mode" == "true" ]] && scss_mode="dark"
    if [[ -n "$scss_source" ]]; then
        # forceDarkMode belongs in here: it decides whether the generator is
        # run against the dark palette or the current one, so it changes what
        # the cached stylesheet contains without changing anything else here.
        scss_cache_key="$(printf '%s|%s|%s|%s|%s|%s|%s|%s|%s' \
            "$scss_source" "$scss_mode" "${type_flag:-}" "${harmony:-}" \
            "${harmonize_threshold:-}" "${term_fg_boost:-}" "${force_dark_mode:-}" \
            "$(cache_key_for "$terminalscheme")" \
            "$(cache_key_for "$SCRIPT_DIR/generate_colors_material.py")" | sha256sum 2>/dev/null)"
        scss_cache_key="${scss_cache_key:0:32}"
        [[ -n "$scss_cache_key" ]] && scss_cache_file="$CACHE_DIR/user/generated/palette-scss/$scss_cache_key.scss"
    fi
    # Nothing is written for the stylesheet until it is ready to be checked and
    # moved into place. matugen is most of the wait, and a run can be killed
    # outright during it (the Quick settings page is rebuilt as soon as the new
    # colors land, and takes the run it started down with it), which leaves no
    # chance to clean up a file held across it.
    generated_colors_fd=""
    generated_colors_pid=""
    if [[ -n "$scss_cache_file" && -s "$scss_cache_file" ]]; then
        # Held open from here, so another run pruning the store before this
        # one reads it cannot take it away.
        { exec {generated_colors_fd}<"$scss_cache_file"; } 2>/dev/null
    fi
    if [[ -z "$generated_colors_fd" ]]; then
        # Handed the small copy too; its --path is always the first pair.
        if [[ -n "$palette_img" && "${generate_colors_material_args[0]:-}" == "--path" ]]; then
            ensure_palette_src
            generate_colors_material_args[1]="$palette_src"
        fi
        exec {generated_colors_fd}< <(python3 "$SCRIPT_DIR/generate_colors_material.py" "${generate_colors_material_args[@]}" </dev/null)
        generated_colors_pid=$!
    fi

    matugen_status=0
    matugen "${matugen_args[@]}" 5>&- || matugen_status=$?

    # matugen records the colour it settled on, so the next apply of this same
    # picture can be handed the answer instead of the picture.
    if [[ $matugen_status -eq 0 && -n "${palette_key:-}" && -z "${palette_hex:-}" ]]; then
        extracted_hex="$(jq -r '.source_color // empty' "$STATE_DIR/user/generated/colors.json" 2>/dev/null)"
        [[ "$extracted_hex" =~ ^#[0-9a-fA-F]{6}$ ]] && cache_put "$SRCCOLOR_CACHE" "$palette_key" "$extracted_hex"
    fi

    # The picture behind the current palette, recorded here rather than by a
    # matugen template: matugen only knows it when it was handed the picture, and
    # wrote the string Null the rest of the time — over an accent pick, which
    # changes no wallpaper at all, as much as over a cached one.
    if [[ $matugen_status -eq 0 && -n "${palette_img:-}" ]]; then
        mkdir -p "$STATE_DIR/user/generated/wallpaper" 2>/dev/null \
            && printf '%s\n' "$palette_img" > "$STATE_DIR/user/generated/wallpaper/path.txt" 2>/dev/null
    fi

    # Read in full first, so the file below exists only for as long as writing,
    # checking and moving it takes, however long the generator runs past
    # matugen. The x keeps the trailing newlines a command substitution drops.
    generated_colors="$(cat <&"$generated_colors_fd"; printf x)"
    exec {generated_colors_fd}<&-
    generated_colors_status=0
    [[ -n "$generated_colors_pid" ]] && { wait "$generated_colors_pid"; generated_colors_status=$?; }
    # A failed matugen leaves the previous colors.json in place, and every check
    # downstream would pass on it — so stop here rather than let the theme apply
    # with the old palette under the new theme's name.
    if [[ $matugen_status -ne 0 ]]; then
        # A stored colour matugen won't take is dropped, so the next run reads
        # the picture again instead of being handed the same refusal.
        [[ -n "${palette_hex:-}" && -n "${palette_key:-}" ]] && cache_drop "$SRCCOLOR_CACHE" "$palette_key"
        echo "[switchwall] matugen failed (exit $matugen_status); keeping the previous colors." >&2
        deactivate
        reload_for_colormode
        return 1
    fi
    # A run killed outright leaves its copy behind and nothing else would ever
    # remove it. Only copies old enough that no run still going could own one.
    find "$STATE_DIR"/user/generated -maxdepth 1 -type f -name 'material_colors.scss.??????' -mmin +10 -delete 2>/dev/null
    generated_colors_tmp=$(mktemp "$STATE_DIR"/user/generated/material_colors.scss.XXXXXX)
    # Moved into place only once it has been checked, so a run that ends in
    # between would otherwise leave the half-written copy behind.
    trap 'rm -f "$generated_colors_tmp"' EXIT INT TERM HUP
    printf '%s' "${generated_colors%x}" > "$generated_colors_tmp"
    if [[ $generated_colors_status -eq 0 ]] \
        && grep -Eq '^\$onBackground: #[[:xdigit:]]{6};$' "$generated_colors_tmp"; then
        # Kept only once it has passed the same check the live copy has to pass,
        # so a half-written stylesheet can never be served back later.
        if [[ -n "$scss_cache_file" && ! -s "$scss_cache_file" ]]; then
            mkdir -p "${scss_cache_file%/*}" 2>/dev/null \
                && cp -f "$generated_colors_tmp" "$scss_cache_file.tmp" 2>/dev/null \
                && mv -f "$scss_cache_file.tmp" "$scss_cache_file" 2>/dev/null \
                || rm -f "$scss_cache_file.tmp" 2>/dev/null
            ls -1t "$CACHE_DIR/user/generated/palette-scss"/*.scss 2>/dev/null \
                | tail -n "+$((PALETTE_CACHE_KEEP + 1))" | xargs -r rm -f 2>/dev/null
        fi
        mv "$generated_colors_tmp" "$STATE_DIR"/user/generated/material_colors.scss
        # Nothing is left to clean up, so a signal from here on ends the run
        # instead of being absorbed by the trap.
        trap - EXIT INT TERM HUP
    else
        rm -f "$generated_colors_tmp"
        echo "[switchwall] Failed to generate material_colors.scss; keeping the previous colors." >&2
        deactivate
        reload_for_colormode
        return 1
    fi
    deactivate
    if superseded; then
        step_aside
        return 0
    fi
    "$SCRIPT_DIR"/applycolor.sh 5>&-

    # Pass screen width, height, and wallpaper path to post_process
    read -r max_width_desired max_height_desired < <(desired_wallpaper_box)
    post_process "$max_width_desired" "$max_height_desired" "$imgpath"
}

main() {
    imgpath=""
    mode_flag=""
    type_flag=""
    color_flag=""
    color=""
    noswitch_flag=""
    config_staged_flag=""
    picture_only_flag=""
    keep_slideshow_flag=""
    stop_slideshow=""
    for_theme_flag=""
    local accent_given="" accent=""

    # Every setting the run goes by, in one pass over config.json rather than a
    # jq each.
    read_config_settings() {
        local cfg=()
        mapfile -t cfg < <(jq -r '[.appearance.palette.type, .appearance.palette.accentColor,
            .background.widgets.clock.cookie.aiStyling,
            .appearance.wallpaperTheming.terminalGenerationProps.forceDarkMode,
            .appearance.wallpaperTheming.enableAppsAndShell,
            .appearance.wallpaperTheming.terminalGenerationProps.harmony,
            .appearance.wallpaperTheming.terminalGenerationProps.harmonizeThreshold,
            .appearance.wallpaperTheming.terminalGenerationProps.termFgBoost,
            (.policies.ai? // 0)]
            | .[] | tostring | gsub("\n"; " ")' "$SHELL_CONFIG_FILE" 2>/dev/null)
        # Unreadable reads as it did one jq at a time: the type as auto and
        # the rest as unset.
        cfg_palette_type="${cfg[0]:-auto}"
        cfg_accent_color="${cfg[1]:-}"
        cfg_ai_styling="${cfg[2]:-}"
        cfg_force_dark_mode="${cfg[3]:-}"
        cfg_enable_apps_shell="${cfg[4]:-}"
        cfg_harmony="${cfg[5]:-}"
        cfg_harmonize_threshold="${cfg[6]:-}"
        cfg_term_fg_boost="${cfg[7]:-}"
        cfg_ai_policy="${cfg[8]:-}"
    }
    set_accent_color() {
        local color="$1"
        config_jq --arg color "$color" '.appearance.palette.accentColor = $color'
    }

    # Sets detected_type rather than printing it, so the small copy made on
    # the way (ensure_palette_src) is still there for the readers after it.
    detect_scheme_type_from_image() {
        local img="$1"
        detected_type=""
        # The answer is one of two scheme names decided by a single number
        # measured off the picture, so it can't change while the file doesn't.
        # Arriving at it means starting a Python interpreter and decoding the
        # image, and the same unchanged wallpaper gets asked about on every
        # theme apply and every light/dark toggle, so keep the last answer and
        # the file it belongs to.
        local cache="$STATE_DIR/user/generated/scheme-for-image.cache"
        local key
        key="$(cache_key_for "$img")"
        # A video used to be handed to the detector as it is, which it cannot
        # open, so every answer stored for one is the fallback. Its answers are
        # kept under a key of their own now, read off the thumbnail.
        is_video "$img" && key+="|frame"
        if cache_get "$cache" "$key"; then
            detected_type="$cache_value"
            return 0
        fi

        # Keyed on the wallpaper, read off the small copy of the picture the
        # palette comes from: the thumbnail's, for a video.
        local read="$img"
        if [[ -n "$palette_img" ]]; then
            ensure_palette_src
            read="$palette_src"
        fi
        source "$(eval echo $ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate"
        local detected status=0
        detected="$("$SCRIPT_DIR"/scheme_for_image.py "$read" 2>/dev/null)" || status=$?
        deactivate
        detected="${detected//$'\n'/}"

        # The detector names a fallback when it cannot read the picture, and
        # that is no answer to keep: the next run should try again.
        [[ $status -eq 0 && -n "$detected" ]] && cache_put "$cache" "$key" "$detected"
        detected_type="$detected"
    }

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --mode)
                mode_flag="$2"
                shift 2
                ;;
            --type)
                type_flag="$2"
                shift 2
                ;;
            --color)
                accent_given=1
                if [[ "$2" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
                    accent="$2"
                    shift 2
                elif [[ "$2" == "clear" ]]; then
                    accent=""
                    shift 2
                else
                    accent="$(hyprpicker --no-fancy)"
                    shift
                fi
                ;;
            --image)
                imgpath="$2"
                shift 2
                ;;
            --noswitch)
                noswitch_flag="1"
                shift
                ;;
            # "I have already written wallpaperPath myself; don't write it
            # again." Only apply-theme.sh, which stages the whole config.
            --config-staged)
                config_staged_flag="1"
                shift
                ;;
            # Both of apply-theme.sh's runs, the one that puts the old theme's
            # colours back included. It holds the lock other runs wait for.
            --for-theme)
                for_theme_flag="1"
                shift
                ;;
            --picture-only)
                picture_only_flag="1"
                shift
                ;;
            # Everything that changes the wallpaper without the user having
            # chosen it passes this: the rotation's own ticks, the re-apply of a
            # video wallpaper as the shell comes up, and the first-run seed.
            --keep-slideshow)
                keep_slideshow_flag="1"
                shift
                ;;
            *)
                if [[ -z "$imgpath" ]]; then
                    imgpath="$1"
                fi
                shift
                ;;
        esac
    done

    # Only prompt for wallpaper if not using --color and not using --noswitch and no imgpath set
    if [[ -z "$imgpath" && -z "$accent_given" && -z "$noswitch_flag" && -z "$picture_only_flag" ]]; then
        cd "$(xdg-user-dir PICTURES)/Wallpapers/showcase" 2>/dev/null || cd "$(xdg-user-dir PICTURES)/Wallpapers" 2>/dev/null || cd "$(xdg-user-dir PICTURES)" || return 1
        imgpath="$(zenity --file-selection --filename="$PWD/" --title='Choose wallpaper')"
        if [[ -z "$imgpath" ]]; then
            echo 'Aborted'
            return 0
        fi
    fi

    begin_recording
    [[ -n "$accent_given" ]] && set_accent_color "$accent"
    if [[ -n "$noswitch_flag" ]]; then
        imgpath=$(jq -r '.background.wallpaperPath // ""' "$SHELL_CONFIG_FILE" 2>/dev/null || echo "")
    fi
    read_config_settings

    # If accentColor is set in config, use it
    config_color="$cfg_accent_color"
    if [[ "$config_color" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
        color_flag="1"
        color="$config_color"
    fi

    # Nothing here is going to generate colours, so a picked accent has no say.
    if [[ -n "$picture_only_flag" ]]; then
        color_flag=""
        color=""
    fi

    # If type_flag is not set, get it from config
    if [[ -z "$type_flag" ]]; then
        type_flag="$cfg_palette_type"
    fi

    # Validate type_flag (allow 'auto' as well)
    allowed_types=(scheme-content scheme-expressive scheme-fidelity scheme-fruit-salad scheme-monochrome scheme-neutral scheme-rainbow scheme-tonal-spot auto)
    valid_type=0
    for t in "${allowed_types[@]}"; do
        if [[ "$type_flag" == "$t" ]]; then
            valid_type=1
            break
        fi
    done
    if [[ $valid_type -eq 0 ]]; then
        echo "[switchwall.sh] Warning: Invalid type '$type_flag', defaulting to 'auto'" >&2
        type_flag="auto"
    fi

    # Settle on which file is actually going to be used before anything reads
    # it. This used to run after the scheme had already been worked out, so a
    # wallpaper with a matching -dark or -light sibling had its colours taken
    # from whichever one the caller happened to name rather than the one that
    # ends up on screen.
    # If mode_flag is dark or light, try to find a variant with that mode suffix
    if [[ "$mode_flag" == "dark" || "$mode_flag" == "light" ]]; then
        # Get directory, filename without extension, and extension
        local imgdir="$(dirname "$imgpath")"
        local imgbase="$(basename "$imgpath")"
        local imgname="${imgbase%.*}"
        local imgext="${imgbase##*.}"

        # Strip existing -dark or -light suffix
        local stripped_name="${imgname%-dark}"
        stripped_name="${stripped_name%-light}"

        # Construct the new path with the requested mode suffix
        local new_imgpath="${imgdir}/${stripped_name}-${mode_flag}.${imgext}"
        local new_stripped_imgpath="${imgdir}/${stripped_name}.${imgext}"

        # If the variant exists, use it
        if [[ -f "$new_imgpath" ]]; then
            imgpath="$new_imgpath"
        elif [[ -f "$new_stripped_imgpath" ]]; then
            imgpath="$new_stripped_imgpath"
        fi
    fi

    if [[ -n "$imgpath" && -z "$noswitch_flag" && -z "$picture_only_flag" ]]; then
        # Recorded rather than written here: the write happens next to the
        # wallpaper path so the two land together and the shell reads the file
        # once instead of twice.
        clear_accent_color=1
        color_flag=""
        color=""
    fi

    # A picture chosen on purpose is the end of a rotation. Kept apart from the
    # accent rule above so the rotation's own ticks, which do want the accent
    # cleared when they regenerate the palette, are not caught by it.
    if [[ -n "$imgpath" && -z "$noswitch_flag" && -z "$picture_only_flag" && -z "$keep_slideshow_flag" ]]; then
        stop_slideshow=1
    fi

    switch "$imgpath" "$mode_flag" "$type_flag" "$color_flag" "$color"
}

main "$@"
