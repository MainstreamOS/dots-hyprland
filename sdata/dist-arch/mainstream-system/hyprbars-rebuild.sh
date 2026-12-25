#!/usr/bin/env bash
# =============================================================================
# hyprbars/rebuild.sh
#
# Rebuild the hyprbars Hyprland plugin against the currently-installed
# Hyprland headers and redistribute the resulting hyprbars.so to every
# user that already has one in ~/.local/share/hyprland/plugins/.
#
# Hyprland's plugin ABI is pinned to an exact compositor version, so a
# previously-built hyprbars.so refuses to load the moment hyprland is
# upgraded (even patch bumps). This script is invoked by the pacman hook
# /etc/pacman.d/hooks/95-hyprbars-rebuild.hook on every `hyprland`
# Install/Upgrade so the plugin tracks the compositor automatically.
#
# Source-of-truth selection (zero user interaction by default):
#
#   1. If $HYPRBARS_REF is set in /etc/hyprbars.conf, use it verbatim
#      with no fallback. Power-user override.
#
#   2. Otherwise, try this list of candidates in order, building each
#      until one succeeds:
#        a. An exact `v<HYPR_VER>` tag if upstream has shipped one.
#        b. The highest `v<MAJOR>.<MINOR>.*` tag.
#        c. The default branch (`mainstream` on the MainstreamOS fork).
#        d. The cached "last known good" commit from a prior successful
#           run (/var/cache/hyprbars/last-good-ref).
#        e. Walk backward through the default branch commit-by-commit
#           until one builds. Capped at WALK_DEPTH commits to avoid
#           runaway loops against a permanently-broken source.
#
#   3. The first working ref is cached as last-known-good, kept only as
#      the way back when nothing newer builds.
#
# This means: fixes that land on the branch reach users on the next
# rebuild, and when hyprland makes a breaking change that the branch
# cannot handle yet, the script falls back to the cached commit or
# walks history until something builds.
#
# /etc/hyprbars.conf overrides (sourced as bash, all optional):
#   HYPRBARS_REPO=<git url>   default: MainstreamOS/hyprland-plugins
#   HYPRBARS_DEFAULT_BRANCH=<name>   default: main (override alongside
#                                    HYPRBARS_REPO when building from a
#                                    fork that uses another branch)
#   HYPRBARS_REF=<tag/sha>    explicit pin; disables auto-fallback
#   WALK_DEPTH=<N>            commits to try in step 2e (default 15)
#
# Exit codes:
#   * exit 1 - operator action required: missing build deps, can't read
#              Hyprland version, or a user-pinned HYPRBARS_REF didn't build.
#   * exit 0 - either built successfully, OR no upstream commit yet builds
#              against the running Hyprland (treated as transient upstream
#              lag). The pacman transaction stays clean; the systemd timer
#              keeps retrying every 24h until upstream catches up.
#
# Status file (/var/lib/hyprbars/status):
#   Written on state transitions, read by /usr/bin/hyprbars-status-notify
#   from the user's Hyprland session to show friendly desktop notifications.
#     state=failed     - last attempt failed; title bars currently off
#     state=recovered  - succeeded after a prior failure (one-shot, cleared
#                        on next successful build)
#     (absent)         - steady state; no notification
# =============================================================================

set -euo pipefail

CONFIG_FILE=/etc/hyprbars.conf
SRC_DIR=/var/cache/hyprbars/src
LAST_GOOD_FILE=/var/cache/hyprbars/last-good-ref
BUILD_LOG=/var/cache/hyprbars/last-build.log
# State file (read by hyprbars-status-notify on Hyprland startup to surface
# friendly desktop notifications). /var/lib instead of /var/cache because
# this is state, not regenerable cache.
STATUS_DIR=/var/lib/hyprbars
STATUS_FILE="$STATUS_DIR/status"
LOG_PFX="[hyprbars-rebuild]"

HYPRBARS_REPO="https://github.com/MainstreamOS/hyprland-plugins"
HYPRBARS_REF=""
HYPRBARS_DEFAULT_BRANCH="mainstream"
WALK_DEPTH=15

# shellcheck disable=SC1090
[[ -r "$CONFIG_FILE" ]] && . "$CONFIG_FILE"

log() { echo "$LOG_PFX $*"; }
err() { echo "$LOG_PFX ERROR: $*" >&2; }

# Skip silently inside an archiso build environment.
if [[ -f /run/archiso/bootmnt/arch/version ]] || mountpoint -q /run/archiso 2>/dev/null; then
    exit 0
fi

# Find users with an existing hyprbars.so before doing any work.
shopt -s nullglob
TARGETS=()
for home_dir in /home/*; do
    [[ -d "$home_dir" ]] || continue
    so="$home_dir/.local/share/hyprland/plugins/hyprbars.so"
    [[ -f "$so" || -f "$so.stale" ]] && TARGETS+=("$so")
done

if (( ${#TARGETS[@]} == 0 )); then
    log "No user has hyprbars.so installed — nothing to rebuild."
    exit 0
fi

for cmd in git make gcc pkg-config; do
    command -v "$cmd" >/dev/null 2>&1 || { err "missing command: $cmd"; exit 1; }
done
for pc in hyprland pixman-1 libdrm pangocairo libinput libudev wayland-server xkbcommon; do
    pkg-config --exists "$pc" 2>/dev/null || { err "missing pkg-config dep: $pc"; exit 1; }
done

NPROC=$(nproc 2>/dev/null || echo 1)

# pacman first: it reports pkgrel, pkg-config does not. A pkgrel-only rebuild
# (0.56.1-1 -> 0.56.1-2, against a newer aquamarine) changes the plugin ABI hash
# while the bare version stays identical, so a stamp without it would compare
# equal and hand back a stale .so. pkg-config stays as the fallback so a rebuild
# against a hand-built Hyprland still works.
HYPR_VER=$(pacman -Q hyprland 2>/dev/null | awk '{print $2}' || true)
[[ -n "$HYPR_VER" ]] || HYPR_VER=$(pkg-config --modversion hyprland 2>/dev/null || echo "")
[[ -n "$HYPR_VER" ]] || { err "could not read Hyprland version"; exit 1; }
log "Installed Hyprland: $HYPR_VER"
mkdir -p /var/lib/hyprland-plugins
printf '%s\n' "$HYPR_VER" > /var/lib/hyprland-plugins/hyprland-version

mkdir -p "$(dirname "$SRC_DIR")"

# ------------------------------------------------------------------
# Build helpers
# ------------------------------------------------------------------
build_at_ref() {
    local ref="$1"
    git -C "$SRC_DIR" reset --hard >/dev/null 2>&1 || true
    git -C "$SRC_DIR" clean -fdx >/dev/null 2>&1 || true

    if ! git -C "$SRC_DIR" checkout --quiet "origin/${ref}" 2>/dev/null \
       && ! git -C "$SRC_DIR" checkout --quiet "$ref" 2>/dev/null \
       && ! git -C "$SRC_DIR" checkout --quiet "tags/${ref}" 2>/dev/null; then
        return 1
    fi

    : > "$BUILD_LOG"
    make -C "$SRC_DIR/hyprbars" clean >/dev/null 2>&1 || true
    if make -C "$SRC_DIR/hyprbars" all -j"$NPROC" >>"$BUILD_LOG" 2>&1 \
       && [[ -f "$SRC_DIR/hyprbars/hyprbars.so" ]]; then
        return 0
    fi
    return 1
}

auto_detect_refs() {
    # Echo candidate refs in preferred order, separated by newlines.
    # Prefer the configured default branch (Mainstream's fork branch) first so
    # fork fixes are never shadowed by an older upstream version tag, and so
    # first_resolvable_sha tracks new commits pushed to the fork.
    echo "$HYPRBARS_DEFAULT_BRANCH"

    if git -C "$SRC_DIR" rev-parse -q --verify "refs/tags/v${HYPR_VER}" >/dev/null 2>&1; then
        echo "v${HYPR_VER}"
    fi

    local mm
    mm=$(echo "$HYPR_VER" | awk -F. '{printf "%s.%s", $1, $2}')
    local highest
    highest=$(git -C "$SRC_DIR" tag -l "v${mm}.*" | sort -V | tail -n1)
    [[ -n "$highest" ]] && echo "$highest"

    # Last, and only as a way back. A cached ref that still compiles would
    # otherwise be preferred over the branch forever, so every commit made
    # after the one that happened to be cached would never reach anybody.
    if [[ -f "$LAST_GOOD_FILE" ]]; then
        local cached
        cached=$(cat "$LAST_GOOD_FILE" 2>/dev/null || true)
        [[ -n "$cached" ]] && echo "$cached"
    fi
}

# ------------------------------------------------------------------
# Status-file helpers (read by /usr/bin/hyprbars-status-notify)
# ------------------------------------------------------------------
# The home is user-owned. Reject targets that are reached through a link
# inside it, while still accepting a quarantined plugin whose file is absent.
target_has_local_path() {
    local target="$1" home="$2" expected
    expected="$(realpath -e -- "$home" 2>/dev/null)" || return 1
    [[ "$(realpath -e -- "${target%/*}" 2>/dev/null)" == "$expected/.local/share/hyprland/plugins" && ! -L "$target" ]]
}

# A stale plugin built for an older Hyprland segfaults the compositor at
# dlopen — a missing one only produces a load-error banner. When a rebuild
# fails for a NEW Hyprland version, move version-mismatched plugins aside so
# the next login survives; a later successful rebuild reinstalls them.
quarantine_stale_targets() {
    local hypr_ver="$1" target built_for stamp
    for target in "${TARGETS[@]}"; do
        [[ -f "$target" ]] && target_has_local_path "$target" "${target%/.local/share/hyprland/plugins/hyprbars.so}" || continue
        stamp="$target.builtfor"
        built_for=""
        [[ -r "$stamp" ]] && built_for="$(sed -n '1p' "$stamp" 2>/dev/null)"
        if [[ "$built_for" != "$hypr_ver" ]]; then
            mv -fT "$target" "$target.stale" &&                 log "quarantined $target (built for ${built_for:-unknown}, Hyprland is $hypr_ver)"
        fi
    done
}

write_status_failed() {
    local hypr_ver="$1"
    mkdir -p "$STATUS_DIR"
    cat > "$STATUS_FILE" <<EOF
state=failed
hyprland_version=$hypr_ver
last_attempt=$(date -Iseconds 2>/dev/null || date)
EOF
    chmod 644 "$STATUS_FILE"
}

# Called after a successful build. Three transitions:
#   * no prior status     -> nothing to do (file stays absent)
#   * prior state=failed  -> write state=recovered (one-shot user notification)
#   * prior state=recovered (or anything unrecognized) -> remove the file so
#     the next run is a clean slate and the user-side notify script doesn't
#     re-show stale "Title bars are back" messages.
clear_or_recovered_status() {
    local hypr_ver="$1"
    [[ -f "$STATUS_FILE" ]] || return 0
    local prev_state=""
    prev_state=$(grep '^state=' "$STATUS_FILE" 2>/dev/null | head -n1 | cut -d= -f2-)
    if [[ "$prev_state" == "failed" ]]; then
        local prev_ver=""
        prev_ver=$(grep '^hyprland_version=' "$STATUS_FILE" 2>/dev/null | head -n1 | cut -d= -f2-)
        mkdir -p "$STATUS_DIR"
        cat > "$STATUS_FILE" <<EOF
state=recovered
recovered_from=$prev_ver
hyprland_version=$hypr_ver
recovered_at=$(date -Iseconds 2>/dev/null || date)
EOF
        chmod 644 "$STATUS_FILE"
    else
        rm -f "$STATUS_FILE"
    fi
}

# ------------------------------------------------------------------
# Resolve and build
# ------------------------------------------------------------------
SUCCESS_REF=""

first_resolvable_sha() {
    local ref sha spec
    while IFS= read -r ref; do
        [[ -z "$ref" ]] && continue
        for spec in "origin/$ref" "$ref" "tags/$ref"; do
            sha=$(git -C "$SRC_DIR" rev-parse -q --verify "${spec}^{commit}" 2>/dev/null) || continue
            [[ -n "$sha" ]] && { printf '%s\n' "$sha"; return 0; }
        done
    done < <(auto_detect_refs)
}

# Every target already carries this Hyprland version and this commit, so
# there is nothing a rebuild would change. Without this the timer recompiled
# the same sources on every boot: eight seconds of CPU and half a gigabyte
# of memory to arrive back where it started.
#
# A stamp written before the commit line existed reports an empty one, which
# never matches and so pulls that install onto the current sources once.
plugin_is_current() {
    local want_sha="$1" target stamp
    [[ -n "$want_sha" ]] || return 1
    (( ${#TARGETS[@]} )) || return 1
    for target in "${TARGETS[@]}"; do
        stamp="$target.builtfor"
        [[ -f "$target" && -r "$stamp" ]] || return 1
        [[ "$(sed -n '1p' "$stamp" 2>/dev/null)" == "$HYPR_VER"  ]] || return 1
        [[ "$(sed -n '2p' "$stamp" 2>/dev/null)" == "$want_sha" ]] || return 1
    done
    return 0
}

# A network failure can still leave a usable cache for this version of Hyprland.
# Only discard it when the configured remote changed or the cache is unreadable.
if [[ -d "$SRC_DIR/.git" ]]; then
    origin="$(git -C "$SRC_DIR" config --get remote.origin.url 2>/dev/null || true)"
    if [[ "${origin%.git}" != "${HYPRBARS_REPO%.git}" ]] ||
       ! git -C "$SRC_DIR" rev-parse --verify 'HEAD^{commit}' >/dev/null 2>&1; then
        log "Replacing the source cache for $HYPRBARS_REPO"
        rm -rf "$SRC_DIR"
    elif ! GIT_TERMINAL_PROMPT=0 git -C "$SRC_DIR" fetch --tags --prune origin >/dev/null; then
        log "Using cached sources because the remote could not be refreshed."
    fi
fi
if [[ ! -d "$SRC_DIR/.git" ]]; then
    rm -rf "$SRC_DIR"
    if ! GIT_TERMINAL_PROMPT=0 git clone "$HYPRBARS_REPO" "$SRC_DIR" >/dev/null; then
        err "git clone $HYPRBARS_REPO failed"
        write_status_failed "$HYPR_VER"
        quarantine_stale_targets "$HYPR_VER"
        exit 1
    fi
fi

if [[ -z "$HYPRBARS_REF" ]]; then
    WANT_SHA="$(first_resolvable_sha)"
    if plugin_is_current "$WANT_SHA"; then
        log "Already built from ${WANT_SHA:0:7} against Hyprland $HYPR_VER — nothing to do."
        clear_or_recovered_status "$HYPR_VER"
        exit 0
    fi
fi

if [[ -n "$HYPRBARS_REF" ]]; then
    log "Using explicit HYPRBARS_REF=$HYPRBARS_REF (no fallback)"
    if build_at_ref "$HYPRBARS_REF"; then
        SUCCESS_REF="$HYPRBARS_REF"
    else
        err "build failed at pinned ref $HYPRBARS_REF"
        err "full log: $BUILD_LOG"
        tail -n 20 "$BUILD_LOG" >&2
        write_status_failed "$HYPR_VER"
        quarantine_stale_targets "$HYPR_VER"
        exit 1
    fi
else
    # Stage 1: try the candidate list (cache → tags → default branch)
    seen=""
    while IFS= read -r ref; do
        [[ -z "$ref" ]] && continue
        case " $seen " in *" $ref "*) continue;; esac
        seen="$seen $ref"
        log "Trying ref: $ref"
        if build_at_ref "$ref"; then
            SUCCESS_REF="$ref"
            break
        fi
    done < <(auto_detect_refs)

    # Stage 2: walk backward through the default branch if everything above failed
    if [[ -z "$SUCCESS_REF" ]]; then
        log "All candidate refs failed — walking back through $HYPRBARS_DEFAULT_BRANCH (max $WALK_DEPTH commits)..."
        attempt=0
        while IFS= read -r commit; do
            attempt=$((attempt + 1))
            (( attempt > WALK_DEPTH )) && break
            short=$(git -C "$SRC_DIR" rev-parse --short "$commit")
            log "  [$attempt/$WALK_DEPTH] trying $short"
            if build_at_ref "$commit"; then
                SUCCESS_REF="$commit"
                break
            fi
        done < <(git -C "$SRC_DIR" log --format=%H "origin/$HYPRBARS_DEFAULT_BRANCH" 2>/dev/null \
                || git -C "$SRC_DIR" log --format=%H "$HYPRBARS_DEFAULT_BRANCH")
    fi
fi

if [[ -z "$SUCCESS_REF" ]]; then
    err "no hyprland-plugins commit builds against Hyprland $HYPR_VER yet."
    err "this is almost always because upstream hyprland-plugins hasn't"
    err "  shipped a $HYPR_VER-compatible commit yet (the API moved). The"
    err "  hyprbars-rebuild.timer retries every 24h and self-heals once"
    err "  upstream catches up — no action needed."
    err "tried up to $WALK_DEPTH commits walking back from main."
    err "full log of last attempt: $BUILD_LOG"
    err "to pin a known-good ref manually, set HYPRBARS_REF=<sha> in $CONFIG_FILE."
    tail -n 20 "$BUILD_LOG" >&2
    write_status_failed "$HYPR_VER"
    quarantine_stale_targets "$HYPR_VER"
    log "exiting 0 (transient upstream lag, not a system error)."
    exit 0
fi

BUILT_SO="$SRC_DIR/hyprbars/hyprbars.so"
# The Makefile itself builds without -g, but a CXXFLAGS from the environment
# can add it, and Hyprland never reads the debug info.
strip --strip-debug "$BUILT_SO" 2>/dev/null || true

# Persist the working ref for next time. Resolve to a full SHA so it's
# reproducible even if the original ref was a moving branch like main.
mkdir -p "$(dirname "$LAST_GOOD_FILE")"
git -C "$SRC_DIR" rev-parse HEAD > "$LAST_GOOD_FILE"
BUILT_SHA="$(git -C "$SRC_DIR" rev-parse HEAD)"

# Distribute. Preserve owner so Hyprland (running as the user) can read it.
STAMP_TMP="$(mktemp)"
for target in "${TARGETS[@]}"; do
    user_home="${target%/.local/share/hyprland/plugins/hyprbars.so}"
    if ! target_has_local_path "$target" "$user_home"; then
        log "Skipped $target: its path goes through a link"
        continue
    fi
    user="$(stat -c '%U' "$user_home")"
    group="$(id -g "$user")"
    install -m 755 -o "$user" -g "$group" "$BUILT_SO" "$target"
    # Written beside root and put in place with install, which replaces the
    # name rather than writing through a link the user left there.
    printf '%s\n%s\n' "$HYPR_VER" "$BUILT_SHA" > "$STAMP_TMP"
    install -m 644 -o "$user" -g "$group" "$STAMP_TMP" "$target.builtfor"
    # Gone means the login check set the new build aside before its stamp was written.
    [[ ! -f "$target" ]] || rm -f "$target.stale"
    log "Updated $target (owner: $user)"
done
rm -f "$STAMP_TMP"

clear_or_recovered_status "$HYPR_VER"

log "Done. ${#TARGETS[@]} user(s) updated against Hyprland $HYPR_VER."
log "Built ref: $SUCCESS_REF (resolved to $(git -C "$SRC_DIR" rev-parse --short HEAD))."
log "Note: relaunch Hyprland for the new plugin to take effect."
