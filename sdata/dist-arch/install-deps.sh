# This script is meant to be sourced.
# It's not for directly running.

# Import the MainstreamOS packages signing key and add the [mainstream] repo — a
# signed pacman repo (GitHub Releases) holding the FOSS packages the meta-packages
# used to pull from the AUR. With it in pacman.conf every dependency installs with
# plain `pacman -S` (official repos + [mainstream]), so no AUR helper is needed.
# base-devel is still required for the makepkg builds of the local mainstream-*
# meta-packages below.
MAINSTREAM_KEY_FPR=D644BEB9C1B7668E3A6C16DA8D567345B265848E
MAINSTREAM_REPO_URL=https://github.com/MainstreamOS/packages/releases/download/mainstream-repo
MAINSTREAM_MIRROR_URL=https://downloads.sourceforge.net/project/mainstreamos/mainstream-repo
MS_INSTALL_MISSING_PACKAGES=()

# Retry a command with increasing backoff. The [mainstream] repo is a single
# GitHub-hosted server (no mirrors), so a transient network blip pulling its db
# or packages would otherwise fail the whole install. pacman caches and resumes
# partial downloads, so a retry only re-attempts what didn't complete.
retry(){
  local n=1 max=5 delay=4
  until "$@"; do
    if (( n >= max )); then
      printf "${STY_RED:-}[$0]: failed after %d attempts: %s${STY_RST:-}\n" "$max" "$*"
      return 1
    fi
    printf "${STY_YELLOW:-}[$0]: attempt %d/%d failed, retrying in %ds: %s${STY_RST:-}\n" "$n" "$max" "$delay" "$*"
    sleep "$delay"; n=$((n+1)); delay=$((delay+4))
  done
}

setup-mainstream-repo(){
  x sudo pacman -S --needed --noconfirm base-devel
  x sudo pacman-key --add "${REPO_ROOT}/sdata/dist-arch/mainstream.pub"
  x sudo pacman-key --lsign-key "$MAINSTREAM_KEY_FPR"
  if ! grep -q '^\[mainstream\]' /etc/pacman.conf; then
    printf '\n[mainstream]\nSigLevel = Required\nServer = %s\nServer = %s\n' "$MAINSTREAM_REPO_URL" "$MAINSTREAM_MIRROR_URL" \
      | sudo tee -a /etc/pacman.conf >/dev/null
    # Above Arch's repositories, as on the ISO: both carry some packages, and pacman takes the first.
    try sudo bash "${REPO_ROOT}/sdata/keyring/mainstream-keyring-init" --mainstream-first
  fi
  retry x sudo pacman -Sy
}

enable-multilib-for-steam(){
  local app wants_steam=false
  case ${MS_INSTALL_PROFILE:-default} in
    default|gaming) wants_steam=true ;;
    custom)
      for app in "${MS_SELECTED_APPS[@]}"; do
        [[ $app != steam ]] || wants_steam=true
      done ;;
  esac
  if [[ $wants_steam != true || ! -r /etc/pacman.d/mirrorlist ]] ||
      pacman-conf --repo-list | grep -Fxq multilib || pacman -Si steam >/dev/null 2>&1; then
    return 0
  fi
  printf '%s\n' 'Enabling the Arch multilib repository for Steam.'
  printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' | sudo tee -a /etc/pacman.conf >/dev/null
}

remove_deprecated_dependencies(){
  printf "${STY_CYAN}[$0]: Removing deprecated dependencies:${STY_RST}\n"
  local list=()
  list+=(illogical-impulse-{microtex,pymyc-aur,oneui4-icons-git})
  # Dropped in this fork with no mainstream-* counterpart, so the replaces[]
  # sweep in install-local-pkgbuild never names them: the KDE meta-package is
  # gone for good, and microtex builds with !debug now, leaving its old debug
  # split with nothing to remove it.
  list+=(illogical-impulse-{kde,microtex-git-debug})
  list+=(hyprland-qtutils)
  list+=({quickshell,hyprutils,hyprpicker,hyprlang,hypridle,hyprland-qt-support,hyprland-qtutils,hyprlock,xdg-desktop-portal-hyprland,hyprcursor,hyprwayland-scanner,hyprland}-git)
  list+=(matugen-bin)
  for i in "${list[@]}"; do
    [[ "$(pacman -Qq "$i" 2>/dev/null)" == "$i" ]] || continue
    try sudo pacman --noconfirm -Rdd "$i"
  done
}
# NOTE: `implicitize_old_dependencies()` was for the old days when we just switch from dependencies.conf to local PKGBUILDs.
# However, let's just keep it as references for other distros writing their `sdata/dist-<OS_GROUP_ID>/install-deps.sh`, if they need it.
implicitize_old_dependencies(){
# Convert old dependencies to non explicit dependencies so that they can be orphaned if not in meta packages
  remove_bashcomments_emptylines ./sdata/dist-arch/previous_dependencies.conf ./cache/old_deps_stripped.conf
  readarray -t old_deps_list < ./cache/old_deps_stripped.conf
  pacman -Qeq > ./cache/pacman_explicit_packages
  readarray -t explicitly_installed < ./cache/pacman_explicit_packages

  echo "Attempting to set previously explicitly installed deps as implicit..."
  for i in "${explicitly_installed[@]}"; do for j in "${old_deps_list[@]}"; do
    [ "$i" = "$j" ] && sudo pacman -D --asdeps "$i"
  done; done

  return 0
}

#####################################################################################
# Packages that must never be installed, regardless of what PKGBUILDs request.
# These are blocked at three layers:
#   1. The depends[] loop checks this list and skips any matching entry explicitly.
#   2. Every pacman -S call passes --ignore with this list so pacman won't pull
#      them in as transitive dependencies.
#   3. pacman.conf IgnorePkg is temporarily set around makepkg so that
#      makepkg's own internal pacman -S calls also respect the block.
#
# Notable omissions (intentional):
#   - kdialog          : small standalone utility, no Plasma chain risk
#   - plasma-browser-integration : handled separately below (hard skip)
KDE_PLASMA_BLOCKLIST=(
  kio-extras
  dolphin
  konsole
  kate
  plasma-workspace
  kdeconnect
  kde-cli-tools
)

# Build a comma-separated string for --ignore flags
KDE_IGNORE_ARG=$(IFS=,; echo "${KDE_PLASMA_BLOCKLIST[*]}")

# Helper: returns 0 (true) if the given package name is on the blocklist
_is_kde_blocked() {
  local pkg="$1"
  for b in "${KDE_PLASMA_BLOCKLIST[@]}"; do
    [[ "$pkg" == "$b" ]] && return 0
  done
  return 1
}

# makepkg's own pacman calls only respect the KDE block when pacman.conf names
# it. The hold is a marked pair of lines of its own, so it can be taken off
# exactly, and an IgnorePkg line the person keeps is never touched.
KDE_HOLD_MARK='# Mainstream setup: held while a package builds, removed when it ends'

_pacman_conf_block_kde() {
  _pacman_conf_restore_kde
  sudo sed -i "/^\[options\]/a ${KDE_HOLD_MARK}\nIgnorePkg = ${KDE_IGNORE_ARG//,/ }" /etc/pacman.conf
}

# Also clears a hold an interrupted earlier run left behind, in either form it
# has been written in.
_pacman_conf_restore_kde() {
  sudo sed -i -e "/^${KDE_HOLD_MARK}\$/,+1d" \
    -e "/^IgnorePkg = ${KDE_IGNORE_ARG//,/ }\$/d" /etc/pacman.conf
}

# The hold comes off before this returns, so nothing the caller does with a
# failed build, exiting included, can leave it in place.
makepkg_without_kde() {
  local rc=0
  _pacman_conf_block_kde
  makepkg "$@" || rc=$?
  _pacman_conf_restore_kde
  return "$rc"
}

#####################################################################################
if ! command -v pacman >/dev/null 2>&1; then
  printf "${STY_RED}[$0]: pacman not found, it seems that the system is not ArchLinux or Arch-based distros. Aborting...${STY_RST}\n"
  exit 1
fi

# Keep makepkg from resetting sudo credentials
if [[ -z "${PACMAN_AUTH:-}" ]]; then
  export PACMAN_AUTH="sudo"
fi

showfun remove_deprecated_dependencies
v remove_deprecated_dependencies

# Issue #363
case $SKIP_SYSUPDATE in
  true) true;;
  *) v enable-multilib-for-steam
     v sudo env MAINSTREAM_UPDATE_PACMAN=1 pacman -Syu --noconfirm;;
esac

# Set up the [mainstream] signed pacman repo (replaces the AUR helper) so the
# meta-package dependencies install with plain pacman.
showfun setup-mainstream-repo
v setup-mainstream-repo

# A -S dependency install does not process replaces[], and its conflict prompt
# defaults to no under --noconfirm. Request our replacements explicitly: a
# higher-priority repo containing the stock name prevents -Syu from discovering
# replaces[] in a later repo. Keep the replacements and full upgrade in one
# transaction so installed apps always have a working toolkit. Seed missing
# Mainstream packages on fresh installs too, before an earlier meta-package's
# dependencies can pull in the stock implementation.
replace-mainstream-system-packages() {
  local old replacement pair
  local pending=() targets=() transaction=(-Syu)
  local -A selected=()
  # Queries can resolve provides[]: gtk4 also finds an installed gtk4-live-css.
  # Only the exact stock package name needs replacement.
  for pair in \
    kdeconnect:rust-connect \
    gtk4:gtk4-live-css \
    firefox-mpris-hyprland:mpris-hyprland \
    ttf-material-symbols-variable:ttf-material-symbols-variable-git \
    adw-gtk-theme:adw-gtk-theme-git \
    adw-gtk3:adw-gtk-theme-git; do
    old=${pair%%:*}
    replacement=${pair#*:}
    [[ "$(pacman -Qq "$old" 2>/dev/null)" == "$old" ]] && pending+=("$pair")
    if [[ "$(pacman -Qq "$replacement" 2>/dev/null)" != "$replacement" && -z "${selected[$replacement]:-}" ]]; then
      targets+=("mainstream/$replacement")
      selected[$replacement]=1
    fi
  done
  [ "${#targets[@]}" -gt 0 ] || return 0
  if [[ "${SKIP_SYSUPDATE:-false}" == true ]]; then
    if (( ${#pending[@]} > 0 )); then
      printf '%s\n' 'Stock packages need Mainstream replacements. Retry setup without skipping the system update so they can be replaced in one transaction.' >&2
      return 1
    fi
    transaction=(-S)
  fi
  for replacement in "${!selected[@]}"; do
    if ! pacman -Si "mainstream/$replacement" >/dev/null 2>&1; then
      printf 'Cannot find %s in the Mainstream repository. Check the repository refresh output above, then retry setup.\n' "$replacement" >&2
      return 1
    fi
  done
  # --ask 4 permits the conflicting stock package to leave in this transaction.
  retry x sudo env MAINSTREAM_UPDATE_PACMAN=1 pacman "${transaction[@]}" --needed --noconfirm --ask 4 "${targets[@]}" || return 1
  for replacement in "${!selected[@]}"; do
    if [[ "$(pacman -Qq "$replacement" 2>/dev/null)" != "$replacement" ]]; then
      printf 'Could not install %s. Review the pacman output above before retrying setup.\n' "$replacement" >&2
      return 1
    fi
  done
  for pair in "${pending[@]}"; do
    old=${pair%%:*}; replacement=${pair#*:}
    if [[ "$(pacman -Qq "$old" 2>/dev/null)" == "$old" || "$(pacman -Qq "$replacement" 2>/dev/null)" != "$replacement" ]]; then
      printf 'Could not replace %s with %s. Review the pacman output above before retrying setup.\n' "$old" "$replacement" >&2
      return 1
    fi
  done
}
showfun replace-mainstream-system-packages
v replace-mainstream-system-packages

showfun implicitize_old_dependencies
v implicitize_old_dependencies

# Build each local meta-package directly: cd into its dir, source the PKGBUILD,
# install its deps with pacman, then makepkg.
# (https://github.com/end-4/dots-hyprland/issues/581 — yay -Bi was unreliable.)
# pacman reads replaces[] only during a sysupgrade, but the meta-packages arrive
# through pacman -U (makepkg -i) and pacman -S (the [mainstream] prebuilt), so
# the previous illogical-impulse-* name keeps owning its files and the install
# dies on a file conflict. Declaring conflicts[] is not a way out: that prompt
# defaults to no, which --noconfirm then answers.
# Read replaces[] in a fresh scope so recipes without it cannot inherit another
# recipe's previous name.
remove-previous-package-name() {
  local location=$1
  local previous
  while read -r previous; do
    [ -n "$previous" ] || continue
    [[ "$(pacman -Qq "$previous" 2>/dev/null)" == "$previous" ]] || continue
    printf "${STY_CYAN}[$0]: Removing previous package name '%s'${STY_RST}\n" "$previous"
    if ! sudo pacman --noconfirm -Rdd "$previous"; then
      printf "${STY_YELLOW}[$0]: WARNING: could not remove '%s', the install may fail on file conflicts.${STY_RST}\n" "$previous"
    fi
  done < <(unset replaces; source "$location/PKGBUILD"; printf '%s\n' "${replaces[@]:-}")
}

# One pacman run for a whole group, so a package in it can provide for the rest and the hooks run
# once. If that run fails, each is tried alone, and what still fails goes to the caller's failed_deps.
# A dependency's flags carry --asdeps; an app's do not, or an orphan cleanup would remove it.
install-group() {
  local installflags=$1; shift
  (( $# > 0 )) || return 0
  sudo pacman -S $installflags --ignore "$KDE_IGNORE_ARG" "$@" && return 0
  printf "${STY_YELLOW}[$0]: Installing these packages one at a time instead.${STY_RST}\n"
  local dep
  for dep in "$@"; do
    if ! retry sudo pacman -S $installflags --ignore "$KDE_IGNORE_ARG" "$dep"; then
      printf "${STY_YELLOW}[$0]: WARNING: Failed to install dependency '%s', will retry after others.${STY_RST}\n" "$dep"
      failed_deps+=("$dep")
    fi
  done
}

# The default or chosen apps (mainstream-extras optdepends), shared by the batch and the
# per-package path so both install the same apps.
install-mainstream-extras-optdepends() {
  local location=$1
  local installflags=$2
  local pkgname
  local depends=() optdepends=() conflicts=() replaces=() failed_deps=()

  x pushd "$location"
  source ./PKGBUILD

  # Drop pacman hooks BEFORE the optdepends loop so they're in place
  # when the corresponding packages get installed below. Currently
  # only one — nautilus-copy-path's bundled config.json defaults to
  # 4 menu items; the hook flips uri to false after every
  # install/upgrade so "Copy URI" is hidden (Path / Name / Content remain).
  x sudo install -Dm 644 \
      "${REPO_ROOT}/sdata/nautilus-copy-path/95-nautilus-copy-path-config.hook" \
      /etc/pacman.d/hooks/95-nautilus-copy-path-config.hook

  # A vulkan-driver provider must exist before the default apps (Steam etc.)
  # install: those transactions run --noconfirm, so an unmet (lib32-)vulkan-
  # driver silently resolves to the alphabetically-first provider,
  # (lib32-)nvidia-utils, dragging the NVIDIA stack onto AMD/Intel systems.
  # setup_gpu_drivers installs the real driver later; seed the software
  # fallback now so pacman can never default to nvidia. (Mirrors archiso.)
  if ! pacman -T vulkan-driver >/dev/null 2>&1; then
    sudo pacman -S --needed --noconfirm vulkan-swrast || true
  fi
  if ! pacman -T lib32-vulkan-driver >/dev/null 2>&1 && pacman -Si lib32-vulkan-swrast >/dev/null 2>&1; then
    sudo pacman -S --needed --noconfirm lib32-vulkan-swrast || true
  fi

  local _flathub_added=false
  if [[ "${OS_ONLY_INSTALL:-false}" == true ]]; then
    printf "${STY_CYAN}[$0]: OS-only install — skipping default apps (mainstream-extras optdepends).${STY_RST}\n"
    optdepends=()
  elif [[ ${MS_INSTALL_PROFILE:-} == custom ]]; then
    printf '%s\n' 'Installing selected apps...'
    optdepends=("${MS_SELECTED_APPS[@]}")
  else
    printf "${STY_CYAN}[$0]: Installing default apps from mainstream-extras optdepends...${STY_RST}\n"
  fi
  local natives=() dep
  for dep in "${optdepends[@]}"; do
    local pkg="${dep%%:*}"
    [[ "$pkg" == *.* ]] || _is_kde_blocked "$pkg" || natives+=("$pkg")
  done
  install-group "$installflags" "${natives[@]}"
  for dep in "${optdepends[@]}"; do
    local pkg="${dep%%:*}"
    if _is_kde_blocked "$pkg"; then
      printf "${STY_YELLOW}[$0]: Skipping blocked KDE/Plasma extras dep '%s'${STY_RST}\n" "$pkg"
      continue
    fi
    # Flatpak ref → reverse-DNS app ID (dot in name).
    if [[ "$pkg" == *.* ]]; then
      if ! command -v flatpak >/dev/null 2>&1; then
        printf "${STY_YELLOW}[$0]: WARNING: flatpak not installed yet, deferring '%s'${STY_RST}\n" "$pkg"
        failed_deps+=("$pkg")
        continue
      fi
      # One-shot flathub remote-add the first time we see a Flatpak ref.
      # --if-not-exists is idempotent, but caching saves a fork per package.
      if ! $_flathub_added; then
        x sudo flatpak remote-add --if-not-exists --system flathub \
            https://flathub.org/repo/flathub.flatpakrepo || true
        _flathub_added=true
      fi
      if ! sudo flatpak install --system --noninteractive --assumeyes \
              flathub "$pkg"; then
        printf "${STY_YELLOW}[$0]: WARNING: Failed to install Flatpak '%s', will retry after others.${STY_RST}\n" "$pkg"
        failed_deps+=("$pkg")
      fi
    fi
  done

  # Retry failed deps once (they may have failed due to ordering/transient
  # issues — e.g. a Flatpak ref hit before `flatpak` itself was installed).
  # Route Flatpak refs to flatpak install on the retry too; without this,
  # com.spotify.Client would get tried as a pacman package and fail twice.
  for dep in "${failed_deps[@]}"; do
    if _is_kde_blocked "$dep"; then continue; fi
    if [[ "$dep" == *.* ]] && command -v flatpak >/dev/null 2>&1; then
      if ! $_flathub_added; then
        x sudo flatpak remote-add --if-not-exists --system flathub \
            https://flathub.org/repo/flathub.flatpakrepo || true
        _flathub_added=true
      fi
      if ! sudo flatpak install --system --noninteractive --assumeyes \
              flathub "$dep"; then
        # A Flatpak the chosen app source swapped in falls back to its native
        # package, as the ISO's installer does.
        local native=""
        if [[ " ${MS_SWAPPED_FLATPAKS[*]-} " == *" $dep "* && -r "$REPO_ROOT/sdata/lib/app-variants.sh" ]]; then
          # shellcheck source=sdata/lib/app-variants.sh
          source "$REPO_ROOT/sdata/lib/app-variants.sh"
          native=$(app_variant_swap native "$dep")
        fi
        if [[ -n $native && $native != "$dep" ]] \
            && retry sudo pacman -S $installflags --ignore "$KDE_IGNORE_ARG" "$native"; then
          printf "${STY_YELLOW}[$0]: Installed the native package '%s' in place of Flatpak '%s'.${STY_RST}\n" "$native" "$dep"
        else
          printf "${STY_RED}[$0]: ERROR: Failed to install Flatpak '%s'. You may need to install it manually.${STY_RST}\n" "$dep"
          MS_INSTALL_MISSING_PACKAGES+=("$dep")
        fi
      fi
      continue
    fi
    if ! retry sudo pacman -S $installflags --ignore "$KDE_IGNORE_ARG" "$dep"; then
      printf "${STY_RED}[$0]: ERROR: Failed to install dependency '%s'. You may need to install it manually.${STY_RST}\n" "$dep"
      MS_INSTALL_MISSING_PACKAGES+=("$dep")
    fi
  done

  x popd
}

install-local-pkgbuild() {
  local location=$1
  local installflags=$2
  # Each recipe owns its metadata; absent arrays must not inherit the previous
  # recipe's dependencies or conflicts when this function is called again.
  local pkgname
  local depends=() optdepends=() conflicts=() replaces=()

  x pushd $location

  source ./PKGBUILD

  # optdepends[] is only installed for mainstream-extras (default apps).
  # For all other packages optdepends are intentionally skipped.
  local failed_deps=() wanted=() missing=()
  # pacman -T prints only what nothing installed provides yet, so a provider already in place stays.
  (( ${#depends[@]} > 0 )) && mapfile -t missing < <(pacman -T "${depends[@]}" 2>/dev/null)
  for dep in "${missing[@]}"; do
    # Block anything on the KDE/Plasma blocklist
    if _is_kde_blocked "$dep"; then
      printf "${STY_YELLOW}[$0]: Skipping blocked KDE/Plasma dep '%s'${STY_RST}\n" "$dep"
      continue
    fi
    wanted+=("$dep")
  done
  install-group "$installflags --asdeps" "${wanted[@]}"

  # Retry failed native depends once before makepkg.
  for dep in "${failed_deps[@]}"; do
    if _is_kde_blocked "$dep"; then continue; fi
    if ! retry sudo pacman -S $installflags --ignore "$KDE_IGNORE_ARG" --asdeps "$dep"; then
      printf "${STY_RED}[$0]: ERROR: Failed to install dependency '%s'. You may need to install it manually.${STY_RST}\n" "$dep"
      MS_INSTALL_MISSING_PACKAGES+=("$dep")
    fi
  done

  remove-previous-package-name .

  # man makepkg:
  # -A, --ignorearch: Ignore a missing or incomplete arch field in the build script.
  # -s, --syncdeps: Install missing dependencies using pacman. When build-time or run-time
  #                 dependencies are not found, pacman will try to resolve them.
  # -f, --force: build a package even if it already exists in the PKGDEST
  # -i, --install: Install or upgrade the package after a successful build using pacman(8).
  # In https://github.com/end-4/dots-hyprland/issues/823#issuecomment-3394774645 it's suggested
  # to use `sudo pacman -U --noconfirm *.pkg.tar.zst` instead of `makepkg -i`, however it's
  # possible that multiple *.pkg.tar.zst exist, which makes this command not reliable.
  if (( ${#conflicts[@]} > 0 )); then
    # Install recipes with declared replacements separately so pacman can remove
    # the conflicting package atomically. makepkg -i refuses that prompt under
    # --noconfirm, including existing Quickshell and Bibata cursor packages.
    x makepkg_without_kde -Afs --noconfirm
    local built_packages=()
    mapfile -t built_packages < <(makepkg --packagelist)
    (( ${#built_packages[@]} > 0 )) || return 1
    x sudo pacman -U --noconfirm --ask 4 --ignore "$KDE_IGNORE_ARG" "${built_packages[@]}"
  else
    x makepkg_without_kde -Afsi --noconfirm
  fi
  rm -rf -- src pkg ./*.pkg.tar.* 2>/dev/null || true

  x popd

  if [[ "$pkgname" == "mainstream-extras" ]]; then
    install-mainstream-extras-optdepends "$location" "$installflags"
  fi
}

# Quickshell and MicroTeX are the only compiles here: install the signed [mainstream] prebuilts as the
# ISO does, building from source only when one is missing or broken (e.g. by an Arch soname bump).
install-prebuilt() {
  local location=$1
  local installflags=$2
  local bin=$3
  local pkg linkage
  pkg=$(basename "$location")

  remove-previous-package-name "$location"

  if pacman -Si "$pkg" >/dev/null 2>&1; then
    # --ask 4 removes a conflicting package such as another Quickshell, which --noconfirm refuses.
    if retry sudo pacman -S $installflags --ask 4 --ignore "$KDE_IGNORE_ARG" "$pkg"; then
      if [[ -x "$bin" ]] && linkage="$(LC_ALL=C ldd "$bin" 2>&1)" && [[ "$linkage" != *"not found"* ]]; then
        printf "${STY_CYAN}[$0]: Installed prebuilt $pkg from [mainstream].${STY_RST}\n"
        return 0
      fi
      printf "${STY_YELLOW}[$0]: Prebuilt $pkg has broken linkage — building from source...${STY_RST}\n"
    else
      printf "${STY_YELLOW}[$0]: Prebuilt $pkg install failed — building from source...${STY_RST}\n"
    fi
  else
    printf "${STY_CYAN}[$0]: $pkg not in [mainstream] — building from source...${STY_RST}\n"
  fi

  install-local-pkgbuild "$location" "$installflags"
}

# Install core dependencies from the meta-packages
metapkgs=(./sdata/dist-arch/mainstream-{assistance,audio,backlight,basic,fonts-themes,gnome,portal,python,screencapture,toolkit,widgets})
metapkgs+=(./sdata/dist-arch/mainstream-hyprland)
metapkgs+=(./sdata/dist-arch/mainstream-microtex-git)
metapkgs+=(./sdata/dist-arch/mainstream-quickshell-git)
metapkgs+=(./sdata/dist-arch/mainstream-system)
metapkgs+=(./sdata/dist-arch/mainstream-extras)
metapkgs+=(./sdata/dist-arch/mainstream-bibata-modern-classic-bin)
metapkgs+=(./sdata/dist-arch/mainstream-gaming)
metapkgs+=(./sdata/dist-arch/mainstream-welcome-installer)

metainstallflags="--needed"
$ask || metainstallflags="$metainstallflags --noconfirm"

# A recipe whose [mainstream] build is the same version as this checkout goes into one pacman
# transaction, so the hooks run once; anything else takes the per-package path below, as before.
declare -A _ms_repo_ver=() _ms_unbatched=() _ms_batched=()
while read -r _ _p _v _; do
  [[ -n "${_p:-}" ]] && _ms_repo_ver[$_p]=$_v
done < <(pacman -Sl mainstream 2>/dev/null)

_batch=()
for i in "${metapkgs[@]}"; do
  _pkg=$(basename "$i")
  mapfile -t _recipe < <(cd "$i" && unset epoch pkgver pkgrel depends &&
    source ./PKGBUILD >/dev/null 2>&1 && printf '%s\n' "${epoch:+$epoch:}$pkgver-$pkgrel" "${depends[@]}")
  _ok=true
  # Interactive runs confirm each package, and Quickshell and MicroTeX keep their linkage check.
  case $_pkg in mainstream-quickshell-git|mainstream-microtex-git) _ok=false ;; esac
  $ask && _ok=false
  [[ -n "${_recipe[0]:-}" && "${_ms_repo_ver[$_pkg]:-}" == "${_recipe[0]}" ]] || _ok=false
  # A recipe built here must be in place before one that depends on it, as in the old order.
  for _dep in "${_recipe[@]:1}"; do
    _dep=${_dep%%[<>=]*}
    [[ -z "$_dep" || -z "${_ms_unbatched[$_dep]:-}" ]] || _ok=false
  done
  if $_ok; then _batch+=("$i"); else _ms_unbatched[$_pkg]=1; fi
done

if [[ ${#_batch[@]} -gt 0 ]]; then
  _targets=()
  for i in "${_batch[@]}"; do
    remove-previous-package-name "$i"
    _targets+=("mainstream/$(basename "$i")")
    if declare -F ms_step >/dev/null 2>&1; then
      ms_step installing "$(basename "$i")"
    fi
  done
  # No --ask 4: a conflict fails the batch, and each package then goes the old way. No --needed:
  # makepkg -i reinstalled every recipe too, which reruns its install script.
  if sudo pacman -S --noconfirm --ignore "$KDE_IGNORE_ARG" "${_targets[@]}"; then
    for i in "${_batch[@]}"; do _ms_batched[$(basename "$i")]=1; done
  else
    printf "${STY_YELLOW}[$0]: Installing these packages one at a time instead.${STY_RST}\n"
  fi
fi

for i in "${metapkgs[@]}"; do
  if [[ -n "${_ms_batched[$(basename "$i")]:-}" ]]; then
    if [[ "$(basename "$i")" == mainstream-extras ]]; then
      v install-mainstream-extras-optdepends "$i" "$metainstallflags"
    fi
    continue
  fi
  installfn=install-local-pkgbuild
  prebuiltbin=
  case "$(basename "$i")" in
    mainstream-quickshell-git) installfn=install-prebuilt; prebuiltbin=/usr/bin/quickshell ;;
    mainstream-microtex-git) installfn=install-prebuilt; prebuiltbin=/opt/MicroTeX/LaTeX ;;
  esac
  $ask && showfun "$installfn"
  if declare -F ms_step >/dev/null 2>&1; then
    ms_step installing "$(basename "$i")"
  fi
  v "$installfn" "$i" "$metainstallflags" "$prebuiltbin"
done

## plasma-browser-integration is intentionally not installed.
## It pulls ~600MiB of KDE/Plasma packages on a system without KDE present.
## We use mpris-hyprland instead (per-tab MPRIS bridge, ~2MB binary,
## no KDE deps) — set up automatically by `setup_mpris_hyprland` in
## the next step.
printf "${STY_CYAN}[$0]: Skipping plasma-browser-integration (using mpris-hyprland instead).${STY_RST}\n"
