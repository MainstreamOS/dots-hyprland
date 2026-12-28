# This script is meant to be sourced.
# It's not for directly running.
printf "\n"
ms_section "Copying config files..."

# shellcheck shell=bash

function warning_overwrite(){
  printf "${STY_YELLOW}"
  printf "The command below overwrites the destination.\n"
  printf "${STY_RST}"
}
record_installed(){
  mkdir -p "$(dirname "$INSTALLED_LISTFILE")"
  realpath -sm "$1" >> "$INSTALLED_LISTFILE"
}
_rsync_to_listfile(){
  local src=$1 dst=$2; shift 2
  x mkdir -p "$dst"
  local dest; dest=$(realpath -se "$dst")
  # By content, so a copy that only has another date isn't kept as a backup.
  if [[ -n "$RUN_BACKUP_DIR" ]]; then
    set -- "$@" --checksum --backup --backup-dir="$RUN_BACKUP_DIR/${dest#"$HOME"/}"
  fi
  x mkdir -p "$(dirname "$INSTALLED_LISTFILE")"
  (
    set -o pipefail
    rsync -a "$@" --out-format='%i %n' "$src"/ "$dst"/ | awk -v d="$dest" '$1 ~ /^[>.]f/{ sub(/^[^ ]+ /,""); printf d "/" $0 "\n" }' >> "$INSTALLED_LISTFILE"
  )
}
# Set when an earlier run already filled BACKUP_DIR: whatever this run replaces or deletes is kept there.
RUN_BACKUP_DIR=""
function auto_backup_configs(){
  local backup=false target="$BACKUP_DIR"
  if [[ -d "$BACKUP_DIR" ]]; then target="${BACKUP_DIR}-$(date +%Y%m%d-%H%M%S)"; fi
  case $ask in
    false) backup=true;;
    *)
      printf "${STY_RED}"
      printf "Would you like to backup clashing dirs/files to \"$target\"?\n"
      printf "${STY_RST}"
      while true;do
        echo "  y = Yes, backup"
        echo "  n/s = No, skip to next"
        local p; read -p "====> " p
        case $p in
          [yY]) echo -e "${STY_BLUE}OK, doing backup...${STY_RST}"
            local backup=true;break ;;
          [nNsS]) echo -e "${STY_BLUE}Alright, skipping...${STY_RST}"
            local backup=false;break ;;
          *) echo -e "${STY_RED}Please enter [y/n/s].${STY_RST}";;
        esac
      done
      ;;
  esac
  if $backup && [[ "$target" != "$BACKUP_DIR" ]];then
    RUN_BACKUP_DIR="$target"
  elif $backup;then
    backup_clashing_targets dots/.config "$XDG_CONFIG_HOME" "${BACKUP_DIR}/.config"
    # The flatpak folder holds whole apps, and the installer only adds to files in it.
    backup_clashing_targets dots/.local/share "$XDG_DATA_HOME" "${BACKUP_DIR}/.local/share" flatpak
    printf "${STY_BLUE}Backup into \"${BACKUP_DIR}\" finished.${STY_RST}\n"
  fi
}
function gen_firstrun(){
  x mkdir -p "$(dirname "$FIRSTRUN_FILE")"
  x touch "${FIRSTRUN_FILE}"
  rm -f "${FIRSTRUN_FILE}.end-4"
  record_installed "${FIRSTRUN_FILE}"
}
cp_file(){
  # NOTE: This function is only for using in other functions
  x mkdir -p "$(dirname "$2")"
  if [[ -n "$RUN_BACKUP_DIR" && -f "$2" ]] && ! cmp -s "$1" "$2"; then
    local kept="$RUN_BACKUP_DIR/${2#"$HOME"/}"
    x mkdir -p "$(dirname "$kept")"
    x cp -pL "$2" "$kept"
  fi
  x cp -f "$1" "$2"
  record_installed "$2"
}
rsync_dir(){
  # NOTE: This function is only for using in other functions
  _rsync_to_listfile "$1" "$2"
}
rsync_dir__ignore_existing(){
  # NOTE: This function is only for using in other functions
  _rsync_to_listfile "$1" "$2" --ignore-existing
}
rsync_dir__sync(){
  # NOTE: This function is only for using in other functions
  # `--delete' for rsync to make sure that
  # original dotfiles and new ones in the SAME DIRECTORY
  # (eg. in ~/.config/hypr) won't be mixed together
  # Before the copy, not during it: both would make the same backup folder, and one of them fails.
  _rsync_to_listfile "$1" "$2" --delete-before
}
rsync_dir__sync_exclude(){
  # NOTE: This function is only for using in other functions
  # Same as rsync_dir__sync but with exclude patterns support
  # Usage: rsync_dir__sync_exclude <src> <dest> <exclude_pattern1> [<exclude_pattern2> ...]
  local src="$1"
  local dest_dir="$2"
  shift 2
  local excludes=()
  for pattern in "$@"; do
    excludes+=(--exclude "$pattern")
  done
  _rsync_to_listfile "$src" "$dest_dir" "${excludes[@]}" --delete-before
}
function install_file(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  local s=$1
  local t=$2
  local merged=""
  if [ -f "$t" ];then
    if ! cmp -s "$s" "$t" && single_setting_name "$s" >/dev/null; then
      v add_single_setting "$s" "$t"
      return 0
    fi
    warning_overwrite
    if [[ "$t" == *-flags.conf ]] && merged=$(flags_with_camera "$s" "$t"); then
      s="$merged"
    elif [[ "$t" == */kdeglobals ]] && merged=$(kdeglobals_with_own_colors "$s" "$t"); then
      s="$merged"
    fi
  fi
  v cp_file "$s" "$t"
  [[ -z "$merged" ]] || rm -f "$merged"
}
function install_file__auto_backup(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  local s=$1
  local t=$2
  if [ -f "$t" ];then
    echo -e "${STY_YELLOW}[$0]: \"$t\" already exists.${STY_RST}"
    if ${INSTALL_FIRSTRUN};then
      echo -e "${STY_BLUE}[$0]: It seems to be the firstrun.${STY_RST}"
      v mv "$t" "$t.old"
      v cp_file "$s" "$t"
    else
      echo -e "${STY_BLUE}[$0]: It seems not a firstrun.${STY_RST}"
      v cp_file "$s" "$t.new"
    fi
  else
    echo -e "${STY_GREEN}[$0]: \"$t\" does not exist yet.${STY_RST}"
    v cp_file "$s" "$t"
  fi
}
function install_dir(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  local s=$1
  local t=$2
  if [ -d "$t" ];then
    warning_overwrite
  fi
  v rsync_dir "$s" "$t"
}
function install_dir__sync(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  local s=$1
  local t=$2
  if [ -d "$t" ];then
    warning_overwrite
  fi
  v rsync_dir__sync "$s" "$t"
}
function install_dir__skip_ifexist(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  local s=$1
  local t=$2
  if [ -d "$t" ];then
    echo -e "${STY_BLUE}[$0]: \"$t\" already exists, will not do anything.${STY_RST}"
  else
    echo -e "${STY_YELLOW}[$0]: \"$t\" does not exist yet.${STY_RST}"
    v rsync_dir "$s" "$t"
  fi
}
function install_dir__ignore_existing(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  local s=$1
  local t=$2
  # Existing directories can be incomplete; add missing defaults while leaving
  # every file the user already has unchanged.
  v rsync_dir__ignore_existing "$s" "$t"
}
function install_dir__sync_exclude(){
  # NOTE: Do not add prefix `v` or `x` when using this function
  # Sync directory with exclude patterns
  # Usage: install_dir__sync_exclude <src> <dest> <exclude_pattern1> [<exclude_pattern2> ...]
  local s=$1
  local t=$2
  shift 2
  if [ -d "$t" ];then
    warning_overwrite
  fi
  v rsync_dir__sync_exclude "$s" "$t" "$@"
}
# The version both halves of the ABI guard are stamped with. pacman first
# because it reports pkgrel and pkg-config does not; a pkgrel-only rebuild
# changes the plugin ABI while the bare version stays put. Kept identical to
# the rebuild scripts under sdata/*/rebuild.sh — the guard in
# dots/.config/hypr/hyprland/plugins.lua compares what they write, so a format
# that drifts between them fails closed.
function _hyprland_stamp_version(){
  local _v
  _v=$(pacman -Q hyprland 2>/dev/null | awk '{print $2}')
  [[ -n "$_v" ]] || _v=$(pkg-config --modversion hyprland 2>/dev/null || echo "")
  printf '%s' "$_v"
}

# _build_hyprland_plugin_fresh: clone/update + build a Hyprland plugin
# from source against the *running* hyprland, install the produced .so
# to its plugin path. Returns 0 on success, 1 on any failure (missing
# deps, network, build error, etc.). Caller decides what to do with
# a failure.
#
# Args:
#   $1 plugin name (used for cache dir + log filename)
#   $2 repo URL
#   $3 branch
#   $4 path within the repo where the Makefile lives ("" for repo root)
#   $5 .so filename produced by the build
#
# Side effects on success:
#   - $HOME/.local/share/hyprland/plugins/$5 is created/replaced
#   - $HOME/.local/share/hyprland/plugins/${1}-build.log is written
function _build_hyprland_plugin_fresh(){
  local name="$1"
  local repo_url="$2"
  local branch="$3"
  local subdir="$4"
  local so_filename="$5"

  # Pkg-config sanity. hyprland itself ships hyprland.pc + headers on
  # Arch via the main package; the others come in transitively but we
  # double-check so a missing one fails clearly instead of as a cryptic
  # build error.
  local _missing=()
  for pc in hyprland pixman-1 libdrm pangocairo libinput libudev wayland-server xkbcommon; do
    pkg-config --exists "$pc" 2>/dev/null || _missing+=("$pc")
  done
  if (( ${#_missing[@]} > 0 )); then
    echo -e "${STY_YELLOW}[$0]: $name: cannot build (missing pkg-config: ${_missing[*]})${STY_RST}"
    return 1
  fi

  # Build toolchain.
  local _need_tools=()
  for t in g++ make git pkg-config; do
    command -v "$t" >/dev/null 2>&1 || _need_tools+=("$t")
  done
  if (( ${#_need_tools[@]} > 0 )); then
    echo -e "${STY_YELLOW}[$0]: $name: cannot build (missing tools: ${_need_tools[*]})${STY_RST}"
    return 1
  fi

  # Clone/update the source.
  local src_dir="$REPO_ROOT/cache/$name"
  mkdir -p "$src_dir"
  if ! (
    cd "$src_dir"
    if [[ ! -d .git ]]; then
      git init -b "$branch" >/dev/null 2>&1
      git remote add origin "$repo_url" >/dev/null 2>&1
    fi
    git fetch --depth=1 origin "$branch" && git reset --hard FETCH_HEAD
  ); then
    echo -e "${STY_YELLOW}[$0]: $name: cannot build (clone/pull failed — network issue?)${STY_RST}"
    return 1
  fi

  local build_dir="$src_dir"
  [[ -n "$subdir" ]] && build_dir="$src_dir/$subdir"

  # Build with logging. Process substitution preserves make's exit code
  # (unlike `| tee`).
  local plugin_dir="$HOME/.local/share/hyprland/plugins"
  mkdir -p "$plugin_dir"
  local build_log="$plugin_dir/${name}-build.log"
  local _hv="(hyprctl unavailable)"
  hyprctl version &>/dev/null && _hv=$(hyprctl version | head -n1)
  {
    echo "=== $name build @ $(date '+%Y-%m-%d %H:%M:%S') ==="
    echo "Hyprland:      $_hv"
    echo "pkg-config:    hyprland $(pkg-config --modversion hyprland 2>/dev/null || echo unknown)"
    echo "Plugin commit: $(git -C "$src_dir" rev-parse --short HEAD 2>/dev/null || echo unknown)"
    echo "---"
  } > "$build_log"
  echo -e "${STY_CYAN}[$0]: $name: build log → $build_log${STY_RST}"

  if ! (
    cd "$build_dir"
    make clean 2>/dev/null || true
    make all -j"$(nproc)"
  ) > >(tee -a "$build_log") 2>&1 ; then
    echo -e "${STY_YELLOW}[$0]: $name: build failed (see $build_log)${STY_RST}"
    return 1
  fi

  if [[ ! -f "$build_dir/$so_filename" ]]; then
    echo -e "${STY_YELLOW}[$0]: $name: build succeeded but $so_filename not found at $build_dir${STY_RST}"
    return 1
  fi

  # Replace via rename: a truncating copy would corrupt the mapping of a
  # plugin the running session has loaded and crash the compositor. The
  # rename swaps the inode atomically; a live session keeps the old copy
  # until relaunch.
  local _staged_so
  _staged_so=$(mktemp -p "$plugin_dir" ".${so_filename}.XXXXXX")
  cp -f "$build_dir/$so_filename" "$_staged_so"
  chmod 755 "$_staged_so"
  mv -f "$_staged_so" "$plugin_dir/$so_filename"
  printf '%s\n' "$(_hyprland_stamp_version)" > "$plugin_dir/$so_filename.builtfor"
  # Gone means the login check set the new build aside before its stamp was written.
  [[ ! -f "$plugin_dir/$so_filename" ]] || rm -f "$plugin_dir/$so_filename.stale"
  echo -e "${STY_GREEN}[$0]: $name: built freshly against current hyprland → $plugin_dir/$so_filename${STY_RST}"
  return 0
}

# _ensure_hyprland_plugin: bulletproof installer for a Hyprland plugin.
# Always *tries* to build fresh against the installed hyprland — that's
# the only way to guarantee ABI match. If the fresh build fails AND a
# prebuilt .so was shipped via /etc/skel (archiso path), keep the
# prebuilt as a best-effort fallback and warn the user. If neither path
# works, hard error.
#
# Same signature as _build_hyprland_plugin_fresh.
# Returns 0 if a .so is in place or set aside for the rebuild hook, 1 if not.
function _ensure_hyprland_plugin(){
  local name="$1"
  local repo_url="$2"
  local branch="$3"
  local subdir="$4"
  local so_filename="$5"

  local plugin_dir="$HOME/.local/share/hyprland/plugins"
  local plugin_path="$plugin_dir/$so_filename"
  local _had_prebuilt=false
  [[ -f "$plugin_path" || -f "$plugin_path.stale" ]] && _had_prebuilt=true

  # Record which Hyprland this system runs, so the guard in hyprland/plugins.lua
  # has something to compare each .so's stamp against. Written before the build
  # so a failed build still leaves the guard armed.
  local _stamp_ver
  _stamp_ver=$(_hyprland_stamp_version)
  if [[ -n "$_stamp_ver" ]]; then
    try sudo mkdir -p /var/lib/hyprland-plugins
    printf '%s\n' "$_stamp_ver" | try sudo tee /var/lib/hyprland-plugins/hyprland-version >/dev/null
  fi

  if [[ "$_had_prebuilt" == true ]]; then
    echo -e "${STY_BLUE}[$0]: $name: prebuilt $so_filename present at $plugin_path${STY_RST}"
    echo -e "${STY_BLUE}[$0]:   Will rebuild against current hyprland to guarantee ABI match.${STY_RST}"
  fi

  if _build_hyprland_plugin_fresh "$name" "$repo_url" "$branch" "$subdir" "$so_filename"; then
    return 0
  fi

  if [[ "$_had_prebuilt" == true ]]; then
    echo -e "${STY_YELLOW}[$0]: $name: keeping prebuilt $so_filename as fallback.${STY_RST}"
    echo -e "${STY_YELLOW}[$0]:   It loads only if it is stamped for hyprland $_stamp_ver; a prebuilt${STY_RST}"
    echo -e "${STY_YELLOW}[$0]:   for any other version stays disabled rather than crashing the${STY_RST}"
    echo -e "${STY_YELLOW}[$0]:   compositor. The pacman rebuild hook installed below will retry${STY_RST}"
    echo -e "${STY_YELLOW}[$0]:   from source on the next \`pacman -Syu\` that touches hyprland.${STY_RST}"
    return 0
  fi

  echo -e "${STY_RED}[$0]: $name: install failed — fresh build failed and no prebuilt fallback.${STY_RST}"
  echo -e "${STY_RED}[$0]:   Verify network connectivity and that the hyprland package + base-devel${STY_RST}"
  echo -e "${STY_RED}[$0]:   are installed, then re-run the installer.${STY_RST}"
  return 1
}

_install_plugin_rebuild_hook(){
  local name="$1"
  # mainstream-system ships /usr/share/libalpm/hooks/95-$name-rebuild.hook;
  # installing a copy in /etc/pacman.d/hooks/ would shadow the packaged hook.
  if [[ -f "/usr/share/libalpm/hooks/95-$name-rebuild.hook" ]]; then
    try sudo rm -f "/etc/pacman.d/hooks/95-$name-rebuild.hook"
    try sudo rm -rf "/usr/local/lib/$name"
    echo -e "${STY_GREEN}[$0]: Using packaged pacman rebuild hook for $name (mainstream-system).${STY_RST}"
    return 0
  fi
  local _rebuild_src="$REPO_ROOT/sdata/$name/rebuild.sh"
  local _hook_src="$REPO_ROOT/sdata/$name/95-$name-rebuild.hook"
  local _conf_src="$REPO_ROOT/sdata/$name/$name.conf"
  if [[ -f "$_rebuild_src" && -f "$_hook_src" ]]; then
    echo -e "${STY_CYAN}[$0]: Installing pacman rebuild hook for $name...${STY_RST}"
    try sudo install -Dm755 "$_rebuild_src" "/usr/local/lib/$name/rebuild.sh"
    try sudo install -Dm644 "$_hook_src"    "/etc/pacman.d/hooks/95-$name-rebuild.hook"
    if [[ -f "$_conf_src" && ! -f "/etc/$name.conf" ]]; then
      try sudo install -Dm644 "$_conf_src" "/etc/$name.conf"
    fi
    echo -e "${STY_GREEN}[$0]: Hook installed — $name will auto-rebuild on hyprland upgrades.${STY_RST}"
  else
    echo -e "${STY_YELLOW}[$0]: rebuild hook sources missing under sdata/$name/ — skipping auto-rebuild setup.${STY_RST}"
    echo -e "${STY_YELLOW}[$0]:   You will need to manually rebuild $name after each hyprland upgrade.${STY_RST}"
  fi
}
_remove_legacy_plugin_timer(){
  local name="$1"
  try sudo systemctl disable --now "$name-rebuild.timer" 2>/dev/null
  try sudo rm -f "/etc/systemd/system/$name-rebuild.timer" "/etc/systemd/system/$name-rebuild.service"
}
# The shell shows these notices itself (services/PluginNotices.qml).
_drop_plugin_status_notify(){
  local execs_lua="$HOME/.config/hypr/custom/execs.lua"
  try sudo rm -f "/usr/local/bin/$1-status-notify"
  [[ ! -f "$execs_lua" ]] || try sed -i "/hl\.exec_cmd(\"\/usr\/local\/bin\/$1-status-notify\")/d" "$execs_lua"
}

function setup_hyprland_plugins(){
  # Set up hyprbars: the .so lives at
  # ~/.local/share/hyprland/plugins/hyprbars.so, loaded by
  # hyprland/plugins.lua. No hyprpm, no systemd service, no sudoers —
  # the .so is owned by the user and Hyprland loads it as the user.
  #
  # Bulletproof flow (handled by _ensure_hyprland_plugin):
  #   1. archiso may have shipped a prebuilt hyprbars.so via /etc/skel
  #   2. Always try to rebuild fresh against the installed hyprland —
  #      that's the only way to guarantee ABI match for first-load
  #   3. If the rebuild succeeds, the freshly-built .so replaces the
  #      prebuilt
  #   4. If the rebuild fails and a prebuilt is in place, keep the
  #      prebuilt as a best-effort fallback and let the pacman rebuild
  #      hook fix it on the next hyprland upgrade
  #   5. If the rebuild fails and no prebuilt exists, hard error
  echo -e "${STY_CYAN}[$0]: Setting up hyprbars plugin...${STY_RST}"

  # Remove artifacts from earlier hyprpm-based approaches if they exist.
  # Doing this unconditionally means a reinstall always lands in a
  # clean state.
  try systemctl --user stop hyprland-plugins-setup.service 2>/dev/null
  try rm -f "$HOME/.config/systemd/user/hyprland-plugins-setup.service"
  try systemctl --user daemon-reload 2>/dev/null
  try sudo rm -f /usr/local/bin/hyprland-plugins-setup
  try sudo rm -f /etc/sudoers.d/hyprpm
  local EXECS_LUA="$HOME/.config/hypr/custom/execs.lua"
  if [[ -f "$EXECS_LUA" ]] && grep -q 'hyprland-plugins-setup' "$EXECS_LUA"; then
    sed -i '/-- Defer hyprpm to first login/d; /hyprland-plugins-setup/d' "$EXECS_LUA"
    echo -e "${STY_BLUE}[$0]: Removed old hyprland-plugins-setup trigger from $EXECS_LUA${STY_RST}"
  fi

  if ! _ensure_hyprland_plugin \
        "hyprbars" \
        "https://github.com/MainstreamOS/hyprland-plugins" \
        "mainstream" \
        "hyprbars" \
        "hyprbars.so"; then
    return 1
  fi

  local plugin_dir="$HOME/.local/share/hyprland/plugins"
  local plugin_path="$plugin_dir/hyprbars.so"
  record_installed "$plugin_path"

  # Repairs a custom/general.lua left by an earlier install; migrations.sh explains each one.
  source "${REPO_ROOT}/sdata/lib/migrations.sh"
  migrate_custom_general_plugin_block "${REPO_ROOT}"
  migrate_custom_general_plugin_load

  # No load directive is written here. hyprland/plugins.lua loads this same
  # path only when the .so was built for the running Hyprland, and a bare
  # load line written beside it would run without that check — which is how
  # a stale plugin takes the compositor down at login.
  [[ ! -e "$plugin_path" ]] || echo -e "${STY_BLUE}[$0]: hyprbars.so ready at ${plugin_path} (loaded by hyprland/plugins.lua once it matches the running Hyprland).${STY_RST}"

  # ---------------------------------------------------------------------------
  # Install rebuild hook so future `pacman -Syu` keeps hyprbars in sync.
  # Hyprland's plugin ABI is pinned to the exact compositor version, so a
  # plugin built today stops loading the moment hyprland gets a patch bump
  # (the "headers ver is not equal to running hyprland ver" error). The
  # pacman hook re-runs the build whenever the `hyprland` package is
  # installed/upgraded; the script is shared by archiso so the same logic
  # ships on freshly-installed systems too.
  # ---------------------------------------------------------------------------
  _install_plugin_rebuild_hook "hyprbars"

  # The install-time build + the pacman hook above keep hyprbars in sync on
  # hyprland upgrades. The old per-boot retry timer rebuilt on every boot even
  # when nothing changed (redundant + wasteful), so it's no longer installed —
  # matching the archiso path. Disable + remove any copy left from an earlier run.
  _remove_legacy_plugin_timer "hyprbars"

  _drop_plugin_status_notify "hyprbars"
}

function setup_scrolloverview_plugin(){
  # Set up hyprland-scroll-overview: the .so lives at
  # ~/.local/share/hyprland/plugins/scrolloverview.so, loaded by
  # hyprland/plugins.lua. No hyprpm, no systemd service, no sudoers —
  # the .so is owned by the user and Hyprland loads it as the user.
  #
  # Bulletproof flow (handled by _ensure_hyprland_plugin):
  #   1. archiso may have shipped a prebuilt scrolloverview.so via
  #      /etc/skel
  #   2. Always try to rebuild fresh against the installed hyprland —
  #      that's the only way to guarantee ABI match for first-load
  #   3. If the rebuild succeeds, the freshly-built .so replaces the
  #      prebuilt
  #   4. If the rebuild fails and a prebuilt is in place, keep the
  #      prebuilt as a best-effort fallback and let the pacman rebuild
  #      hook fix it on the next hyprland upgrade
  #   5. If the rebuild fails and no prebuilt exists, hard error
  echo -e "${STY_CYAN}[$0]: Setting up scrolloverview plugin...${STY_RST}"

  if ! _ensure_hyprland_plugin \
        "scrolloverview" \
        "https://github.com/MainstreamOS/hyprland-scroll-overview" \
        "mainstream" \
        "" \
        "scrolloverview.so"; then
    return 1
  fi

  local plugin_dir="$HOME/.local/share/hyprland/plugins"
  local plugin_path="$plugin_dir/scrolloverview.so"
  record_installed "$plugin_path"

  # As with hyprbars, no load directive is written here: hyprland/plugins.lua
  # loads this path behind the same version check, and an unguarded copy of
  # that line is what turns a stale plugin into a failed login.
  [[ ! -e "$plugin_path" ]] || echo -e "${STY_BLUE}[$0]: scrolloverview.so ready at ${plugin_path} (loaded by hyprland/plugins.lua once it matches the running Hyprland).${STY_RST}"

  # ---------------------------------------------------------------------------
  # Install rebuild hook so future `pacman -Syu` keeps scrolloverview in sync.
  # Same rationale as hyprbars: Hyprland's plugin ABI is pinned to the exact
  # compositor version, so a plugin built today stops loading the moment
  # hyprland gets a patch bump. The pacman hook re-runs the build whenever
  # the `hyprland` package is installed/upgraded.
  # ---------------------------------------------------------------------------
  _install_plugin_rebuild_hook "scrolloverview"

  # The install-time build + the pacman hook above keep scrolloverview in sync on
  # hyprland upgrades. The old per-boot retry timer rebuilt on every boot even
  # when nothing changed (redundant + wasteful), so it's no longer installed —
  # matching the archiso path. Disable + remove any copy left from an earlier run.
  _remove_legacy_plugin_timer "scrolloverview"

  _drop_plugin_status_notify "scrolloverview"
}

function install_google_sans_flex(){
  local font_name="Google Sans Flex"
  local src_name="google-sans-flex"
  local src_url="https://github.com/end-4/google-sans-flex"
  local src_dir="$REPO_ROOT/cache/$src_name"
  local target_dir="${XDG_DATA_HOME}/fonts/illogical-impulse-$src_name"
  if fc-list | grep -qi "$font_name"; then return; fi
  x mkdir -p "$src_dir"
  x cd "$src_dir"
  try git init -b main
  try git remote add origin "$src_url"
  x git fetch --depth=1 origin main
  x git reset --hard FETCH_HEAD
  x git submodule update --init --recursive --depth=1
  warning_overwrite
  rsync_dir "$src_dir" "$target_dir" 
  x cd "$REPO_ROOT"
  record_installed "$target_dir"
}

function _console_preload_steam_deck_client(){
  # Pre-fetch Steam's Deck-branch (gamescope / Big Picture) client so the first
  # boot into gaming isn't spent downloading it. Headless via Xvfb, best-effort;
  # on any failure the first-boot preload timer (mainstream-gaming) is the
  # fallback. Mirrors the ISO Console install's live download.
  local steam_dir="$HOME/.local/share/Steam"
  local manifests="$steam_dir/package/steam_client_steamdeck_stable_*.installed"
  if compgen -G "$steam_dir/package/steam_client_*.installed" >/dev/null; then
    echo -e "${STY_BLUE}[$0]: The Steam client is already installed. Skipping the pre-download.${STY_RST}"
    return 0
  fi
  # An open Steam would take the hidden one's place and be closed with it.
  if pgrep -u "$USER" -x steam >/dev/null 2>&1; then
    echo -e "${STY_BLUE}[$0]: Steam is already running. Skipping the pre-download.${STY_RST}"
    return 0
  fi
  local pulled_xvfb=0
  if ! command -v xvfb-run >/dev/null 2>&1; then
    try sudo pacman -S --needed --noconfirm xorg-server-xvfb || return 0
    pulled_xvfb=1
  fi
  mkdir -p "$steam_dir/package"
  if [[ ! -e "$steam_dir/steam.sh" && -f /usr/lib/steam/bootstraplinux_ubuntu12_32.tar.xz ]]; then
    tar -xf /usr/lib/steam/bootstraplinux_ubuntu12_32.tar.xz -C "$steam_dir" 2>/dev/null || true
  fi
  echo steamdeck_stable > "$steam_dir/package/beta"
  echo -e "${STY_CYAN}[$0]: Pre-fetching the Steam gamescope client (this can take a few minutes)...${STY_RST}"
  setsid xvfb-run -a steam -silent </dev/null >/dev/null 2>&1 &
  local _i _group=$!
  for _i in $(seq 1 180); do
    compgen -G "$manifests" >/dev/null && break
    kill -0 "$_group" 2>/dev/null || break
    sleep 5
  done
  # Only what was started here, which leads its own process group.
  kill -TERM -- "-$_group" 2>/dev/null || true
  for _i in $(seq 1 20); do
    kill -0 -- "-$_group" 2>/dev/null || break
    sleep 0.5
  done
  kill -KILL -- "-$_group" 2>/dev/null || true
  if [[ "$pulled_xvfb" -eq 1 ]]; then
    sudo pacman -Rns --noconfirm xorg-server-xvfb >/dev/null 2>&1 || true
  fi
  if compgen -G "$manifests" >/dev/null; then
    echo -e "${STY_GREEN}[$0]: Steam gamescope client ready.${STY_RST}"
  else
    echo -e "${STY_YELLOW}[$0]: Client not fully fetched — the first-boot preload will finish it.${STY_RST}"
  fi
}

function setup_console_mode(){
  # Mirror of the ISO's Console install: install Steam and the 32-bit gaming
  # stack, boot straight into the Steam gamescope session on first boot, and
  # pre-fetch the Deck client. mainstream-gaming (always installed) provides the
  # gaming-mode-* tooling and the sddm arm-check; setup_sddm_pixie and
  # setup_gamescope (2.setups.sh) already installed SDDM and the gamescope
  # runtime by the time this runs.
  [[ "${CONSOLE_MODE_INSTALL:-false}" == true ]] || return 0
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: Console mode is Arch-only. Skipping.${STY_RST}"
    return 0
  fi
  ms_section "Setting up Console (gaming) mode..."

  # 1. Steam + the 32-bit gaming stack (the heavy half kept out of the base
  #    install). gaming-mode-install ships with mainstream-gaming.
  if [[ -x /usr/bin/gaming-mode-install ]]; then
    try sudo /usr/bin/gaming-mode-install
  else
    echo -e "${STY_YELLOW}[$0]: gaming-mode-install missing — installing Steam directly.${STY_RST}"
    try sudo pacman -Sy --needed --noconfirm steam
  fi

  # 2. Controller support, like the ISO Console install: the Xbox Bluetooth
  #    driver and the game-devices udev rules, one command per package so a
  #    missing repo entry skips that package without losing the other.
  try sudo pacman -S --needed --noconfirm mainstream-xpadneo
  try sudo pacman -S --needed --noconfirm game-devices-udev

  # 3. Boot straight into the Steam gamescope session. gaming-mode-arm-check (an
  #    sddm ExecStartPre from mainstream-gaming) reads boot-target on the first
  #    cold boot and arms the autologin.
  if [[ -x /usr/bin/gaming-mode-switch ]]; then
    try sudo /usr/bin/gaming-mode-switch set boot-target gaming
  else
    echo -e "${STY_YELLOW}[$0]: gaming-mode-switch missing — cannot set boot-to-gaming (is mainstream-gaming installed?).${STY_RST}"
  fi

  # 4. Pre-provision the Deck client so the first boot isn't a download.
  if command -v steam >/dev/null 2>&1; then
    _console_preload_steam_deck_client || true
  fi
}

function _install_proton_mainstream(){
  # Mainstream's own build, which system updates keep current. GE-Proton never
  # stands in for it.
  if ! pacman -Si proton-mainstream &>/dev/null; then
    echo -e "${STY_YELLOW}[$0]: The repository does not offer Proton Mainstream, skipping it.${STY_RST}"
    return 1
  fi
  echo -e "${STY_CYAN}[$0]: Installing Proton Mainstream...${STY_RST}"
  if sudo pacman -S --needed --noconfirm proton-mainstream; then
    echo -e "${STY_GREEN}[$0]: Proton Mainstream installed.${STY_RST}"
    return 0
  fi
  echo -e "${STY_YELLOW}[$0]: Could not install Proton Mainstream, skipping it.${STY_RST}"
  return 1
}

function _install_ge_proton(){
  # Downloads the latest GE-Proton release into ~/.local/share/Steam/compatibilitytools.d
  # and sets the caller's tool_name to it; returns 1 when there is nothing to set.
  # Skips the download when the latest tag is already installed.
  echo -e "${STY_CYAN}[$0]: Checking for latest GE-Proton release...${STY_RST}"

  local _missing=()
  for cmd in curl tar python3; do
    command -v "$cmd" &>/dev/null || _missing+=("$cmd")
  done
  if (( ${#_missing[@]} > 0 )); then
    echo -e "${STY_RED}[$0]: Missing required tools: ${_missing[*]} — skipping Proton GE install.${STY_RST}"
    return 1
  fi

  # ── Resolve latest release tag (e.g. "GE-Proton10-5") ─────────────────────
  local api_url="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest"
  local release_json
  release_json=$(curl -fsSL --connect-timeout 15 --max-time 30 "$api_url") || {
    echo -e "${STY_YELLOW}[$0]: GitHub API query failed — skipping Proton GE (set a version in Steam later).${STY_RST}"
    return 1
  }

  local tag
  if command -v jq &>/dev/null; then
    tag=$(echo "$release_json" | jq -r '.tag_name')
  else
    tag=$(echo "$release_json" | python3 -c \
      "import sys,json; print(json.load(sys.stdin)['tag_name'])")
  fi

  if [[ -z "$tag" || "$tag" == "null" ]]; then
    echo -e "${STY_YELLOW}[$0]: Could not determine latest Proton GE tag — skipping.${STY_RST}"
    return 1
  fi
  # The tag names a folder that a failed run removes, so it must look like one.
  if [[ ! "$tag" =~ ^GE-Proton[0-9A-Za-z._-]+$ ]]; then
    echo -e "${STY_YELLOW}[$0]: Unexpected GE-Proton tag \"$tag\", skipping.${STY_RST}"
    return 1
  fi
  echo -e "${STY_CYAN}[$0]: Latest GE-Proton: $tag${STY_RST}"

  # ── Download + extract (skip if already present) ───────────────────────────
  # Newer releases ship "<tag>-x86_64.tar.gz", which unpacks to a folder of that
  # name; older ones drop the suffix. ARM archives and checksums never match.
  local release_name="" tarball_url=""
  IFS=$'\t' read -r release_name tarball_url < <(printf '%s' "$release_json" | python3 -c '
import sys, json
tag = sys.argv[1]
assets = {a.get("name"): a.get("browser_download_url") for a in json.load(sys.stdin).get("assets") or []}
for name in (tag + "-x86_64", tag):
    if assets.get(name + ".tar.gz"):
        print(name, assets[name + ".tar.gz"], sep="\t")
        break
' "$tag" 2>/dev/null) || true
  if [[ -z "$release_name" || -z "$tarball_url" ]]; then
    echo -e "${STY_YELLOW}[$0]: No x86_64 GE-Proton archive found for $tag, skipping.${STY_RST}"
    return 1
  fi
  _install_compat_tool GE-Proton ge-proton "$release_name" "$tarball_url" z
}

function _install_proton_cachyos(){
  # No package exists, so the latest release is unpacked once its published
  # checksum matches. Sets the caller's tool_name; returns 1 when nothing was set.
  echo -e "${STY_CYAN}[$0]: Checking for latest Proton CachyOS release...${STY_RST}"

  local _missing=() cmd
  for cmd in curl tar xz sha512sum python3; do
    command -v "$cmd" &>/dev/null || _missing+=("$cmd")
  done
  if (( ${#_missing[@]} > 0 )); then
    echo -e "${STY_RED}[$0]: Missing required tools: ${_missing[*]}, skipping Proton CachyOS.${STY_RST}"
    return 1
  fi

  local api_url="https://api.github.com/repos/CachyOS/proton-cachyos/releases/latest"
  local release_json
  release_json=$(curl -fsSL --connect-timeout 15 --max-time 30 "$api_url") || {
    echo -e "${STY_YELLOW}[$0]: GitHub API query failed, skipping Proton CachyOS (set a version in Steam later).${STY_RST}"
    return 1
  }

  # The x86_64_v3 build is faster where the CPU runs it; every x86-64 CPU runs the other.
  local levels="x86_64"
  cpu_runs_x86_64_v3 && levels="x86_64_v3 x86_64"
  local release_name="" tarball_url="" sum_url=""
  IFS=$'\t' read -r release_name tarball_url sum_url < <(printf '%s' "$release_json" | python3 -c '
import sys, json
assets = {a.get("name"): a.get("browser_download_url") for a in json.load(sys.stdin).get("assets") or []}
for level in sys.argv[1].split():
    for asset in sorted(n for n in assets if n):
        if asset.startswith("proton-cachyos-") and asset.endswith("-" + level + ".tar.xz"):
            name = asset[:-len(".tar.xz")]
            if assets[asset] and assets.get(name + ".sha512sum"):
                print(name, assets[asset], assets[name + ".sha512sum"], sep="\t")
                sys.exit(0)
' "$levels" 2>/dev/null) || true
  if [[ -z "$release_name" || -z "$tarball_url" || -z "$sum_url" ]]; then
    echo -e "${STY_YELLOW}[$0]: No x86_64 Proton CachyOS archive with a checksum found, skipping.${STY_RST}"
    return 1
  fi
  # The name becomes a folder that a failed run removes, so it must look like one.
  if [[ ! "$release_name" =~ ^proton-cachyos-[0-9A-Za-z._-]+$ ]]; then
    echo -e "${STY_YELLOW}[$0]: Unexpected Proton CachyOS release \"$release_name\", skipping.${STY_RST}"
    return 1
  fi
  echo -e "${STY_CYAN}[$0]: Latest Proton CachyOS: $release_name${STY_RST}"

  _install_compat_tool "Proton CachyOS" proton-cachyos "$release_name" "$tarball_url" J "$sum_url"
}

# Unpacks release $3 from $4 into Steam's compatibilitytools.d, unless it is there
# already, and sets the caller's tool_name to it; returns 1 when nothing was set.
# $1 names the tool in messages, $2 is its staging folder's prefix, $5 is tar's
# z or J, and $6, when given, is the address of the release's sha512 checksum.
function _install_compat_tool(){
  local label=$1 prefix=$2 release_name=$3 tarball_url=$4 unpack=$5 sum_url=${6:-}
  local compat_dir="$HOME/.local/share/Steam/compatibilitytools.d"
  local install_dir="$compat_dir/$release_name" archive=download.tar.gz
  [[ $unpack == J ]] && archive=download.tar.xz
  if [[ -f "$install_dir/compatibilitytool.vdf" ]]; then
    echo -e "${STY_BLUE}[$0]: $release_name already installed, skipping download.${STY_RST}"
  else
    # Non-fatal: these are optional gaming extras, so a download/extract
    # hiccup must skip rather than abort the whole install via x().
    mkdir -p "$compat_dir" || true
    # Unpack beside the final folder and move it in whole, so a failed run never
    # leaves a half-unpacked tool that looks installed, and /tmp (RAM) is spared.
    rm -rf "$compat_dir"/."$prefix".*
    local stage expected actual
    if ! stage=$(mktemp -d "$compat_dir/.$prefix.XXXXXX"); then
      echo -e "${STY_YELLOW}[$0]: Could not create a $label download folder, skipping.${STY_RST}"
      return 1
    fi
    echo -e "${STY_CYAN}[$0]: Downloading $release_name...${STY_RST}"
    # Gives up on a stalled transfer, not on a slow one.
    if { [[ -n $sum_url ]] \
        && ! curl -fsSL --connect-timeout 15 --max-time 60 -o "$stage/download.sha512sum" "$sum_url"; } \
      || ! curl -fL --connect-timeout 15 --speed-limit 10240 --speed-time 60 \
        --max-time 2400 --progress-bar \
        -o "$stage/$archive" "$tarball_url"; then
      echo -e "${STY_YELLOW}[$0]: $label download failed, skipping (set a Proton version in Steam later).${STY_RST}"
      rm -rf "$stage"
      return 1
    fi
    if [[ -n $sum_url ]] && { ! read -r expected _ < "$stage/download.sha512sum" \
      || [[ ! "$expected" =~ ^[0-9a-fA-F]{128}$ ]] \
      || ! actual=$(sha512sum "$stage/$archive") \
      || [[ "${actual%% *}" != "${expected,,}" ]]; }; then
      echo -e "${STY_YELLOW}[$0]: $release_name does not match its published checksum, skipping.${STY_RST}"
      rm -rf "$stage"
      return 1
    fi
    echo -e "${STY_CYAN}[$0]: Extracting to $compat_dir...${STY_RST}"
    if ! tar -x"$unpack"f "$stage/$archive" -C "$stage" \
      || [[ ! -f "$stage/$release_name/compatibilitytool.vdf" ]]; then
      echo -e "${STY_YELLOW}[$0]: $label archive did not unpack to $release_name, skipping.${STY_RST}"
      rm -rf "$stage"
      return 1
    fi
    if ! { rm -rf "$install_dir" && mv "$stage/$release_name" "$install_dir"; }; then
      echo -e "${STY_YELLOW}[$0]: Could not move $release_name into place, skipping.${STY_RST}"
      rm -rf "$stage"
      return 1
    fi
    rm -rf "$stage"
    echo -e "${STY_GREEN}[$0]: Installed $release_name to $install_dir${STY_RST}"
    record_installed "$install_dir" || true
  fi

  # Steam knows a tool by the name its compatibilitytool.vdf declares, which so
  # far has always matched the folder.
  tool_name=$(python3 -c '
import re, sys
m = re.search(r"\"compat_tools\"\s*\{\s*\"([^\"]+)\"", open(sys.argv[1], errors="replace").read())
print(m.group(1) if m else "")
' "$install_dir/compatibilitytool.vdf" 2>/dev/null) || true
  [[ -n "$tool_name" ]] || tool_name="$release_name"
}

function _steam_set_default(){
  # Sets the "0" (global default) CompatToolMapping entry only.
  # Existing per-game overrides and all other Steam settings are left alone.
  local config_dir="$1/config" tool_name="$2"
  local config_vdf="$config_dir/config.vdf"
  local created=0 rc=0
  x mkdir -p "$config_dir"
  [[ -f "$config_vdf" ]] || created=1
  echo -e "${STY_CYAN}[$0]: Setting the global Proton default in $config_vdf to $tool_name...${STY_RST}"
  python3 "${REPO_ROOT}/sdata/lib/steam-compat-default.py" set "$config_vdf" "$tool_name" || rc=$?
  if (( rc == 0 && created )); then
    echo -e "${STY_GREEN}[$0]: Created $config_vdf, global Proton default: $tool_name.${STY_RST}"
    record_installed "$config_vdf"
  elif (( rc == 0 )); then
    echo -e "${STY_GREEN}[$0]: $config_vdf updated.${STY_RST}"
  elif (( rc == 2 )); then
    echo -e "${STY_YELLOW}[$0]: $config_vdf has no compatibility tool settings yet, leaving it alone.${STY_RST}"
  else
    echo -e "${STY_YELLOW}[$0]: Could not patch $config_vdf, set the Proton version in Steam.${STY_RST}"
  fi
  return "$rc"
}

function _note_proton_choice(){
  # Updates install Proton Mainstream and make it Steam's default once, for
  # installs from before it existed. After a choice made here, neither is due.
  local state="$HOME/.local/state/mainstream/proton-mainstream-default"
  try sudo install -Dm644 /dev/null /var/lib/mainstream/proton-mainstream-offered
  mkdir -p "${state%/*}" && printf '%s %s\n' "$(date -Iseconds)" "${1:-none}" > "$state" || true
}

function setup_proton(){
  # Every chosen Proton goes in; the first of mainstream, ge, cachyos that did
  # becomes Steam's default, and an empty choice leaves Steam with its own.
  if ! command -v steam &>/dev/null; then
    echo -e "${STY_BLUE}[$0]: Steam not installed, skipping Proton.${STY_RST}"
    return 0
  fi
  local steam_store="$HOME/.local/share/Steam" tool_name="" default_tool="" proton default_rc=0
  local -a chosen=()
  read -ra chosen <<< "${MS_INSTALL_PROTONS-mainstream}"
  if (( ${#chosen[@]} == 0 )); then
    echo -e "${STY_BLUE}[$0]: No Proton was chosen; Steam keeps its own Proton.${STY_RST}"
    _note_proton_choice
    return 0
  fi
  for proton in mainstream ge cachyos; do
    [[ " ${chosen[*]} " == *" $proton "* ]] || continue
    tool_name=""
    case $proton in
      mainstream) _install_proton_mainstream && tool_name=proton-mainstream ;;
      ge) _install_ge_proton || tool_name="" ;;
      cachyos) _install_proton_cachyos || tool_name="" ;;
    esac
    [[ -n "$default_tool" || -z "$tool_name" ]] || default_tool=$tool_name
  done
  [[ -z "$default_tool" ]] || _steam_set_default "$steam_store" "$default_tool" || default_rc=$?
  # Proton Mainstream chosen but not installed, or not Steam's default yet, is
  # still due at the next update.
  if [[ " ${chosen[*]} " != *" mainstream "* ]] || { [[ "$default_tool" == proton-mainstream ]] && (( default_rc == 0 )); }; then
    _note_proton_choice "$default_tool"
  fi
  [[ -n "$default_tool" ]] || return 0

  # ── Link ~/.steam to the Steam data dir ────────────────────────────────────
  x mkdir -p "$HOME/.steam"
  # A prior Steam run can leave ~/.steam/{steam,root} as real directories, which
  # ln -sfnT can't overwrite; clear a stale one first (these only point at the
  # data in $steam_store) so the last install step doesn't abort.
  for _steam_link in "$HOME/.steam/steam" "$HOME/.steam/root"; do
    if [[ -e "$_steam_link" && ! -L "$_steam_link" ]]; then
      rmdir "$_steam_link" 2>/dev/null \
        || mv --backup=numbered -T "$_steam_link" "$_steam_link.pre-mainstream" 2>/dev/null \
        || true
    fi
  done
  x ln -sfnT "$steam_store" "$HOME/.steam/steam"
  x ln -sfnT "$steam_store" "$HOME/.steam/root"
}

function prune_missing_app_entries(){
  # Custom and OS-only installs can leave out default apps, so drop the
  # shipped .desktop overrides that would point at
  # nothing and prune the dock's pinned defaults down to apps that actually
  # resolve. Presence is only checked — nothing is ever uninstalled, so apps
  # the user already has keep their entries and pins.
  local desktop_dir="$XDG_DATA_HOME/applications"
  local cleanup_map=(
    "gimp:gimp.desktop:org.gimp.GIMP.desktop"
    "mpv:mpv.desktop"
    "spotify-launcher:spotify-launcher.desktop"
    "resources:net.nokyan.Resources.desktop"
    "impression:io.gitlab.adhami3310.Impression.desktop"
    "chromium:chromium.desktop"
  )
  local entry pkg df present
  for entry in "${cleanup_map[@]}"; do
    IFS=':' read -ra _parts <<< "$entry"
    pkg="${_parts[0]}"
    present=false
    pacman -Qq "$pkg" &>/dev/null && present=true
    if [[ "$present" == false ]]; then
      for df in "${_parts[@]:1}"; do
        if [[ -f "/var/lib/flatpak/exports/share/applications/$df" ]] || \
           [[ -f "$XDG_DATA_HOME/flatpak/exports/share/applications/$df" ]]; then
          present=true; break
        fi
      done
    fi
    if [[ "$present" == false ]]; then
      for df in "${_parts[@]:1}"; do
        if [[ -f "$desktop_dir/$df" ]]; then
          try rm -f "$desktop_dir/$df"
          echo -e "${STY_BLUE}[$0]: Removed $df ($pkg not installed)${STY_RST}"
        fi
      done
    fi
  done

  local config_qml="$XDG_CONFIG_HOME/quickshell/ii/modules/common/Config.qml"
  if [[ ! -f "$config_qml" ]]; then
    echo -e "${STY_BLUE}[$0]: OS-only: Config.qml not deployed; dock prune skipped.${STY_RST}"
    return 0
  fi
  python3 - "$config_qml" "$XDG_CONFIG_HOME/quickshell/ii/config.json" <<'PYEOF' || echo -e "${STY_YELLOW}[$0]: OS-only dock prune failed; dock defaults left as-is.${STY_RST}"
import json, os, re, sys

qml_path, json_path = sys.argv[1], sys.argv[2]
home = os.path.expanduser("~")
exempt = {"settings", "welcome-tutorial"}
app_dirs = [
    "/usr/share/applications",
    "/usr/local/share/applications",
    os.environ.get("XDG_DATA_HOME", f"{home}/.local/share") + "/applications",
    "/var/lib/flatpak/exports/share/applications",
    f"{home}/.local/share/flatpak/exports/share/applications",
]

available = set()
for directory in app_dirs:
    try:
        for entry in os.listdir(directory):
            if entry.endswith(".desktop"):
                available.add(entry[:-8].lower())
    except OSError:
        pass

# The shell shows these native pins as their Flatpak entry when only that is installed.
flatpak_pins = {"chromium": "org.chromium.chromium", "spotify-launcher": "com.spotify.client"}

def keep(app_id):
    if app_id.startswith("folder:"):
        return True
    if app_id.lower() in exempt:
        return True
    return app_id.lower() in available or flatpak_pins.get(app_id.lower()) in available

pat = re.compile(r'(property\s+list<string>\s+pinnedApps\s*:\s*\[)(.*?)(\])', re.DOTALL)
src = open(qml_path, encoding="utf-8").read()
dropped = []

def rewrite(m):
    head, body, tail = m.group(1), m.group(2), m.group(3)
    ids = re.findall(r'"([^"]+)"', body)
    if "settings" not in ids:            # dock array only; leave launcher alone
        return m.group(0)
    kept = [i for i in ids if keep(i)]
    if kept == ids:
        return m.group(0)
    dropped.extend(i for i in ids if i not in kept)
    new_body = "\n                    " + ", ".join(f'"{i}"' for i in kept) + ",\n                "
    return head + new_body + tail

new = pat.sub(rewrite, src)
if dropped:
    open(qml_path, "w", encoding="utf-8").write(new)
    print("[os-only] pruned dock defaults: " + ", ".join(dropped))
else:
    print("[os-only] dock defaults already clean")

if os.path.isfile(json_path):
    try:
        with open(json_path, encoding="utf-8") as f:
            cfg = json.load(f)
        pins = cfg.get("dock", {}).get("pinnedApps")
        if isinstance(pins, list):
            kept = [i for i in pins if keep(i)]
            if kept != pins:
                cfg["dock"]["pinnedApps"] = kept
                with open(json_path, "w", encoding="utf-8") as f:
                    json.dump(cfg, f, indent=4)
                print("[os-only] pruned existing dock pins: "
                      + ", ".join(i for i in pins if i not in kept))
    except (ValueError, OSError):
        print("[os-only] config.json unreadable; existing dock pins left as-is")
PYEOF
}

#####################################################################################
# In case some dirs does not exists
for i in "$XDG_BIN_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"; do
  if ! test -e "$i"; then
    v mkdir -p "$i"
  fi
done
case "${INSTALL_FIRSTRUN}" in
  # When specify --firstrun
  true) true ;;
  # When not specify --firstrun
  *)
    if has_mainstream_desktop; then
      INSTALL_FIRSTRUN=false
      # Marked straight away on an ISO install, so a run cut short doesn't have the next one take it for new.
      test -f "${FIRSTRUN_FILE}" || v gen_firstrun
    else
      INSTALL_FIRSTRUN=true
      # Left by end-4's dots. Renamed until this run is over, so if it's cut short the next one
      # doesn't take it for finished, and still knows whose displays are set up here.
      [[ ! -f "${FIRSTRUN_FILE}" ]] || mv -f "${FIRSTRUN_FILE}" "${FIRSTRUN_FILE}.end-4"
      [[ ! -f "${FIRSTRUN_FILE}.end-4" ]] || FROM_END4=true
    fi
    ;;
esac


showfun auto_update_git_submodule
v auto_update_git_submodule

exclude_clone_state

# Backup
if [[ ! "${SKIP_BACKUP}" == true ]]; then auto_backup_configs; fi

# Decorations, Layouts and the default monitor are saved in files the copy replaces, so
# they are read first and put back after it, as updates do.
if [[ "$INSTALL_FIRSTRUN" != true && "${SKIP_HYPRLAND}" != true ]]; then
  source "${REPO_ROOT}/sdata/lib/decorations-carry.sh"
  # Nothing says which release this home is from, so a value counts as the person's own
  # only when no earlier release shipped it.
  carry_from="HEAD,tags"
  if [[ "$(cat "${REPO_ROOT}/.updatems-applied-tag" 2>/dev/null)" =~ ^edge-([0-9a-f]{7,40})$ ]]; then
    carry_from+=",${BASH_REMATCH[1]}"
  fi
  deco_carry_begin "$carry_from"
  for i in "${DECO_USER_FILES[@]}"; do
    cmp -s "$i" "dots/${i#"$HOME"/}" || deco_carry_snapshot "$i"
  done
fi

case "${EXPERIMENTAL_FILES_SCRIPT}" in
  true)source sdata/subcmd-install/3.files-exp.sh;;
  *)source sdata/subcmd-install/3.files-legacy.sh;;
esac

# Set Nautilus as default file manager and ensure XDG user dirs exist
if [[ "$INSTALL_FIRSTRUN" == true || -z "$(xdg-mime query default inode/directory 2>/dev/null)" ]]; then
  xdg-mime default org.gnome.Nautilus.desktop inode/directory
fi
# AppImages open in Mainstream's installer unless something other than Gear Lever was chosen.
case "$(xdg-mime query default application/vnd.appimage 2>/dev/null)" in
  ""|it.mijorus.gearlever.desktop)
    xdg-mime default appimage-installer.desktop application/vnd.appimage application/x-iso9660-appimage
    ;;
esac
xdg-user-dirs-update

if declare -F deco_carry_finish >/dev/null; then deco_carry_finish; fi
# GTK apps still have the icon theme picked in Settings; the files Qt and KDE apps read it from were replaced.
if [[ "$INSTALL_FIRSTRUN" != true ]]; then
  icon_theme=$(dconf read /org/gnome/desktop/interface/icon-theme 2>/dev/null | tr -d "'") || icon_theme=""
  [[ -z "$icon_theme" ]] || try bash dots/.config/quickshell/ii/scripts/themes/apply-icon-theme.sh "$icon_theme"
fi

# Starter Mainstream wallpapers for Super+W
if [[ -d dots/Pictures/Wallpapers ]]; then
  v rsync_dir__ignore_existing dots/Pictures/Wallpapers "$HOME/Pictures/Wallpapers"
fi

if [[ "${OS_ONLY_INSTALL:-false}" == true || ${MS_INSTALL_PROFILE:-} == custom ]]; then
  showfun prune_missing_app_entries
  v prune_missing_app_entries
fi

if [[ ! "$OS_GROUP_ID" == "fedora" ]]; then
  showfun install_google_sans_flex
  v install_google_sans_flex

  # 2.setups.sh runs before this file, so retry the system-wide sync now that
  # the user font install has been created or refreshed.
  if declare -F sync_google_sans_flex_systemwide >/dev/null 2>&1; then
    showfun sync_google_sans_flex_systemwide
    v sync_google_sans_flex_systemwide
  fi
fi

# Refresh user fontconfig cache once now that fonts.conf and Google Sans Flex
# are in place (2.setups.sh defers its fc-cache run during `./setup install`).
v fc-cache -f >/dev/null 2>&1 || true

showfun setup_hyprland_plugins
v setup_hyprland_plugins

showfun setup_scrolloverview_plugin
v setup_scrolloverview_plugin

# Apply GPU-dependent hypr dotfile tweaks (NVIDIA Wayland env vars, hypridle
# dpms delays, AQ_DRM_DEVICES for hybrid NVIDIA) now that custom/env.lua and
# hypridle.conf exist on disk. Safe no-op on non-NVIDIA systems and re-runs.
# Defined in 2.setups.sh; still in scope here because both files are sourced
# by ./setup in the same shell.
if declare -F setup_gpu_hypr_tweaks >/dev/null 2>&1; then
  showfun setup_gpu_hypr_tweaks
  v setup_gpu_hypr_tweaks
fi

showfun setup_console_mode
v setup_console_mode

showfun setup_proton
v setup_proton

#####################################################################################

# Reclaim install-time caches before finishing. Purge ONLY the pacman packages
# this run downloaded — those newer than the start marker dropped in
# 0.greeting.sh — so a setup run over an existing install leaves the user's
# pre-existing cache intact. Also drop uv's wheel cache and the dotfiles build
# cache (cloned plugin/font/mpris sources + build trees, dead weight once the
# .so/packages are installed; re-runs reclone). Best-effort so a failure can't
# abort the install.
function cleanup_install_caches(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  echo -e "${STY_CYAN}[$0]: Cleaning up install caches...${STY_RST}"
  if [[ -f "$PACMAN_CACHE_MARKER" ]]; then
    try sudo find /var/cache/pacman/pkg -maxdepth 1 -type f -name '*.pkg.tar.*' -cnewer "$PACMAN_CACHE_MARKER" -delete
  fi
  try rm -rf "$HOME/.cache/uv"
  try rm -rf "$XDG_CACHE_HOME/dots-hyprland/cache"
}
v cleanup_install_caches

v gen_firstrun
v dedup_and_sort_listfile "${INSTALLED_LISTFILE}" "${INSTALLED_LISTFILE}"

# Prevent hyprland from not fully loaded
sleep 1
try hyprctl reload

#####################################################################################
printf "\n"
ms_step_raw "finalizing install..."
printf "\n"
if (( ${#MS_INSTALL_MISSING_PACKAGES[@]} > 0 )); then
  ms_ready "desktop installed; some packages could not be installed."
  while IFS= read -r missing; do
    ms_step_raw "not installed: $missing"
  done < <(printf '%s\n' "${MS_INSTALL_MISSING_PACKAGES[@]}" | sort -u)
  ms_hint "check the install log, resolve the package errors, then rerun ./setup install."
else
  ms_ready "reboot to enter Mainstream."
fi
printf "\n"
ms_hint "in Hyprland: Super+W = wallpaper · Super+Tab = keybinds"
printf "\n"
if [[ -n "$RUN_BACKUP_DIR" && -d "$RUN_BACKUP_DIR" ]]; then
  # A file with its Settings choices put back can be the same as before.
  while IFS= read -r -d '' _kept; do
    ! cmp -s "$_kept" "$HOME/${_kept#"$RUN_BACKUP_DIR"/}" || rm -f -- "$_kept"
  done < <(find "$RUN_BACKUP_DIR" -type f -print0)
  find "$RUN_BACKUP_DIR" -type d -empty -delete
fi
if [[ -n "$RUN_BACKUP_DIR" && -d "$RUN_BACKUP_DIR" ]]; then
  _tilde='~'
  MS_END_NOTES=("The files this run replaced are saved in ${RUN_BACKUP_DIR/#"$HOME"/$_tilde}" ${MS_END_NOTES[@]+"${MS_END_NOTES[@]}"})
fi
ms_end_notes

if [[ -z "${ILLOGICAL_IMPULSE_VIRTUAL_ENV}" ]]; then
  printf "\n${STY_RED}[$0]: \!! Important \!! : Please ensure environment variable ${STY_RST} \$ILLOGICAL_IMPULSE_VIRTUAL_ENV ${STY_RED} is set to proper value (by default \"~/.local/state/quickshell/.venv\"), or Quickshell config will not work. We have already provided this configuration in ~/.config/hypr/hyprland/env.lua, but you need to ensure it is included in hyprland.lua, and also a restart is needed for applying it.${STY_RST}\n"
fi
