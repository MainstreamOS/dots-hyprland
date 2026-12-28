# This script is meant to be sourced.
# It's not for directly running.

printf "\n"
ms_section "Configuring..."

# Shared GPU detection + config library -- the single source of truth for both
# the dots ./setup and archiso install paths (sdata/lib/gpu-config.sh). Sourced
# up top so setup_gpu_drivers and every later GPU helper have gpu_detect /
# gpu_classify_nvidia_driver available. On the live system writes go through
# sudo. The small-ESP early-KMS guard is disabled here: dots installs use the
# host's existing boot setup (no UKI on the ESP), so ESP size doesn't constrain
# the initramfs.
source "${REPO_ROOT}/sdata/lib/gpu-config.sh"
source "${REPO_ROOT}/sdata/lib/gpu-driver-install.sh"
source "${REPO_ROOT}/sdata/lib/mac-config.sh"
source "${REPO_ROOT}/sdata/lib/wifi-country.sh"
GPU_SUDO=sudo
GPU_EARLY_KMS_ESP_THRESHOLD=0

# A first install is one on a home without the desktop, on a system that does
# not already boot through Mainstream's Limine setup. --firstrun asks for one.
function is_first_install(){
  [[ "${INSTALL_FIRSTRUN:-}" != true ]] || return 0
  ! has_mainstream_desktop \
    && ! grep -qE '^[[:space:]]*TARGET_OS_NAME=.*Mainstream OS' "${LIMINE_DEFAULT_FILE:-/etc/default/limine}" 2>/dev/null
}
# Asked once, here, since the Limine step below changes the answer.
MS_FIRST_INSTALL=false
if is_first_install; then MS_FIRST_INSTALL=true; fi

# For what belongs to the person once Mainstream is installed.
function first_install_step(){
  [[ "$MS_FIRST_INSTALL" == true ]] || return 0
  showfun "$1"
  v "$1"
}
if [[ "$MS_FIRST_INSTALL" != true ]]; then
  echo -e "${STY_BLUE}[$0]: Mainstream is already installed, so the fonts, look, default apps, and login shell stay as they are.${STY_RST}"
fi

function prepare_systemd_user_service(){
  if [[ ! -e "/usr/lib/systemd/user/ydotool.service" ]]; then
    x sudo ln -s /usr/lib/systemd/{system,user}/ydotool.service
  fi
}

function setup_user_group(){
  if [[ -z $(getent group i2c) ]] && [[ "$OS_GROUP_ID" != "fedora" ]]; then
    # On Fedora this is not needed. Tested with desktop computer with NVIDIA video card.
    x sudo groupadd i2c
  fi

  # Match the archiso/Calamares default group set so both install paths grant
  # the user the same device access (render for GPU compute, audio, storage, lp,
  # optical, …). Only add groups that exist so a missing one can't fail the whole
  # usermod call. sambashare comes from mainstream-system, which install-deps
  # installs before this runs; when it has not, the Sharing page's own setup
  # adds the group later.
  local _want=(wheel network audio video input power storage lp optical render i2c sambashare)
  [[ "$OS_GROUP_ID" == "fedora" ]] && _want=(wheel network audio video input power render)
  local _add=() _g
  for _g in "${_want[@]}"; do getent group "$_g" >/dev/null 2>&1 && _add+=("$_g"); done
  if [[ ${#_add[@]} -gt 0 ]]; then
    x sudo usermod -aG "$(IFS=,; echo "${_add[*]}")" "$(whoami)"
  fi
}

function setup_sddm_bg_polkit(){
  # Install polkit policy and rule so wallpaper changes can update SDDM background without a password
  local helper_src="${REPO_ROOT}/dots/.config/quickshell/ii/scripts/colors/sddm-bg-helper.sh"
  x sudo cp "$helper_src" /usr/local/bin/sddm-bg-helper
  x sudo chmod 755 /usr/local/bin/sddm-bg-helper
  x sudo cp "${REPO_ROOT}/sdata/polkit/org.illogicalimpulse.sddm-bg.policy" /usr/share/polkit-1/actions/
  x sudo cp "${REPO_ROOT}/sdata/polkit/50-sddm-bg.rules" /usr/share/polkit-1/rules.d/
}

function setup_keyboard_layout_polkit(){
  # Settings → Keyboard hands the enabled layouts to systemd-localed, which the login screen reads, so both type in the same ones
  x sudo cp "${REPO_ROOT}/sdata/polkit/50-keyboard-layout.rules" /usr/share/polkit-1/rules.d/
}

function setup_power_key_polkit(){
  # Install helper script and polkit policy/rule so the settings panel can change HandlePowerKey without a password
  x sudo cp "${REPO_ROOT}/sdata/polkit/power-key-helper.sh" /usr/local/bin/power-key-helper
  x sudo chmod 755 /usr/local/bin/power-key-helper
  x sudo cp "${REPO_ROOT}/sdata/polkit/org.illogicalimpulse.power-key.policy" /usr/share/polkit-1/actions/
  x sudo cp "${REPO_ROOT}/sdata/polkit/50-power-key.rules" /usr/share/polkit-1/rules.d/
  gpu_detect >/dev/null 2>&1 || true
  x gpu_write_power_key_default
}

function setup_disk_mounter(){
  # Install the privileged helper + polkit policy used by the
  # ~/.config/quickshell/ii/disk-mounter.qml app ("Auto Drive Mount").
  #
  # The policy declares allow_active=auth_admin_keep, which caches the
  # admin authentication for ~5 minutes after the first prompt. Without
  # this, every mount/unmount triggers a fresh polkit dialog.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/disk-mounter" \
      /usr/local/bin/disk-mounter
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.disk-mounter.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.disk-mounter.policy

  # Privileged half of Settings > Gaming: the scheduler service and the two
  # kernel options. auth_admin_keep caches the prompt, so flipping both kernel
  # switches in one visit asks once rather than twice.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/gaming-tuning" \
      /usr/local/bin/gaming-tuning
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.gaming-tuning.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.gaming-tuning.policy

  # Enable avahi-daemon so the app's Network tab can discover SMB hosts
  # on the LAN via avahi-browse. Idempotent; --now also starts it.
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl list-unit-files avahi-daemon.service >/dev/null 2>&1; then
      x sudo systemctl enable --now avahi-daemon.service || true
    fi
  fi
}

function setup_wifi_country(){
  # Settings > Wi-Fi's country helper, and a first guess from the time zone.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/mainstream-wifi-country" \
      /usr/local/bin/mainstream-wifi-country
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.wifi-country.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.wifi-country.policy
  local cc
  if cc="$(WIFI_COUNTRY_SUDO=sudo wifi_country_seed)" && [[ -n "$cc" ]]; then
    if [[ "$cc" == 00 ]]; then
      echo -e "${STY_CYAN}[$0]: Wi-Fi country cleared because the time zone no longer names one.${STY_RST}"
    else
      echo -e "${STY_CYAN}[$0]: Wi-Fi country set to ${cc} from the time zone.${STY_RST}"
    fi
    WIFI_COUNTRY_SUDO=sudo wifi_country_apply "$cc" || true
  fi
}

function setup_user_manager(){
  # Install the privileged helpers and their polkit policies for the Accounts
  # page in Settings, plus the provisioning library user-manager shares with
  # the installer, so a new account is built the same way the first one was.
  #
  # Its rules file grants nothing: unlike removing an app, creating an account
  # and granting it administrator is worth one authentication even for a member
  # of wheel. It only stops a standard account's session from keeping an
  # administrator's authentication for later.
  #
  # change-own-password's policy does let an active local session change its
  # own password with no administrator, since the helper checks the current one.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/user-manager" \
      /usr/local/bin/user-manager
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.user-manager.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.user-manager.policy
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/50-user-manager.rules" \
      /usr/share/polkit-1/rules.d/50-user-manager.rules
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/50-admin-self.rules" \
      /usr/share/polkit-1/rules.d/50-admin-self.rules
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/change-own-password" \
      /usr/local/bin/change-own-password
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.change-own-password.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.change-own-password.policy
  x sudo install -Dm644 "${REPO_ROOT}/sdata/lib/provision-user.sh" \
      /usr/local/lib/mainstream-provision-user.sh
  x sudo install -Dm644 "${REPO_ROOT}/sdata/lib/venv-common.sh" \
      /usr/local/lib/mainstream-venv-common.sh
  x sudo install -Dm755 "${REPO_ROOT}/sdata/provision/dotfiles-first-login" \
      /usr/local/bin/dotfiles-first-login
}

function setup_app_remover(){
  # Install the privileged helper + polkit policy used by the
  # ~/.config/quickshell/ii/app-remover.qml app ("Uninstall Apps").
  #
  # Listing and previewing a removal are read-only and run unprivileged;
  # only the `remove` subcommand is invoked via pkexec, so the policy's
  # allow_active=auth_admin_keep caches the first admin prompt when the
  # user removes several apps in a row.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/app-remover" \
      /usr/local/bin/app-remover
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.app-remover.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.app-remover.policy
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/50-app-remover.rules" \
      /usr/share/polkit-1/rules.d/50-app-remover.rules
}

function setup_ollama_setup(){
  # Install the privileged helper + polkit policy used by the AI sidebar to
  # start the local model server.
  #
  # The ollama package ships its unit disabled, so the sidebar's offer to
  # turn it on is the only thing standing between an installed-but-silent
  # server and a user who thinks local AI is broken. No .rules file here on
  # purpose: enabling a listening service is worth one password prompt, and
  # it is only ever asked once per machine.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/ollama-setup" \
      /usr/local/bin/ollama-setup
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.ollama-setup.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.ollama-setup.policy
  # The plan CLIs install themselves from their vendors without privilege, and
  # this is the way out when that download will not come. Without it the
  # sidebar's only remaining answer is a command to go and type somewhere else,
  # which is the thing a settings window exists to avoid.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/ai-cli-install" \
      /usr/local/bin/ai-cli-install
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.ai-cli-install.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.ai-cli-install.policy
}

function setup_efi_resize(){
  # Install the privileged helper + polkit policy used by Settings -> Storage
  # to safely resize the EFI system partition.
  x sudo install -Dm755 "${REPO_ROOT}/sdata/polkit/mainstream-efi-resize" \
      /usr/local/bin/mainstream-efi-resize
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/mainstream-efi-resize-recover.service" \
      /usr/lib/systemd/system/mainstream-efi-resize-recover.service
  x sudo install -Dm644 "${REPO_ROOT}/sdata/polkit/org.mainstreamos.efi-resize.policy" \
      /usr/share/polkit-1/actions/org.mainstreamos.efi-resize.policy
}

function setup_kill_fprintd_service(){
  # Fix fingerprint bug when sleeping
  # Fprintd waits 30 seconds after a successful login before quitting, so sleeping during that time period may cause fprintd to break.
  if [[ ! -f "/etc/systemd/system/kill-fprintd.service" ]]; then
    x sudo tee /etc/systemd/system/kill-fprintd.service > /dev/null << 'EOF'
[Unit]
Description=Kill fprintd before sleep
Before=sleep.target

[Service]
ExecStart=killall fprintd

[Install]
WantedBy=sleep.target
EOF
  fi
}

function setup_pwfeedback(){
  # Show '*' for each typed character at sudo password prompts. By default
  # sudo gives no visual feedback, which catches new users out — they can't
  # tell whether the keyboard is being read. Drop-in lives under sudoers.d
  # so package upgrades to /etc/sudoers can never clobber it. visudo -cf
  # validates before install so a syntax error never leaves the system in
  # an unsudoable state.
  local tmp; tmp=$(mktemp)
  printf 'Defaults pwfeedback\n' > "$tmp"
  if sudo visudo -cf "$tmp" >/dev/null 2>&1; then
    x sudo install -m 0440 -o root -g root "$tmp" /etc/sudoers.d/pwfeedback
  else
    echo -e "${STY_RED}[$0]: pwfeedback drop-in failed visudo validation; not installing.${STY_RST}"
  fi
  rm -f "$tmp"
}
function detect_gpu_vendors(){
  # Returns space-separated list of: nvidia amd intel vm
  local vendors=()

  # Check for VM/virtual GPU first
  if [[ -d /sys/class/dmi/id ]]; then
    local sys_vendor
    sys_vendor=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo "")
    case "$sys_vendor" in
      *QEMU*|*VirtualBox*|*VMware*|*Microsoft*|*Parallels*|*Xen*)
        vendors+=(vm)
        ;;
    esac
  fi

  # Check PCI devices for GPU vendors
  if command -v lspci >/dev/null 2>&1; then
    local gpu_lines
    gpu_lines=$(lspci -nn 2>/dev/null | grep -iE 'vga|3d|display' || true)
    if echo "$gpu_lines" | grep -qiE '\[10de:'; then
      vendors+=(nvidia)
    fi
    if echo "$gpu_lines" | grep -qiE '\[1002:'; then
      vendors+=(amd)
    fi
    if echo "$gpu_lines" | grep -qiE '\[8086:'; then
      vendors+=(intel)
    fi
  else
    # Fallback: check sysfs vendor IDs
    for d in /sys/class/drm/card*/device; do
      [[ -r "$d/vendor" ]] || continue
      local vid
      vid=$(<"$d/vendor")
      case "$vid" in
        0x10de) [[ ! " ${vendors[*]} " =~ " nvidia " ]] && vendors+=(nvidia);;
        0x1002) [[ ! " ${vendors[*]} " =~ " amd " ]] && vendors+=(amd);;
        0x8086) [[ ! " ${vendors[*]} " =~ " intel " ]] && vendors+=(intel);;
      esac
    done
  fi

  echo "${vendors[*]}"
}

function install_optional_gpu_packages(){
  local pkg
  local available=()
  for pkg in "$@"; do
    if [[ $pkg == lib32-* ]] && ! pacman -Si "$pkg" >/dev/null 2>&1 &&
        ! pacman-conf --repo-list | grep -Fxq multilib; then
      continue
    fi
    available+=("$pkg")
  done
  (( ${#available[@]} > 0 )) || return 0
  if ! sudo pacman -S --needed --noconfirm "${available[@]}"; then
    for pkg in "${available[@]}"; do
      if ! pacman -T "$pkg" >/dev/null 2>&1; then
        MS_INSTALL_MISSING_PACKAGES+=("$pkg")
        note_failure "GPU package $pkg could not be installed; check repository versions and retry setup."
      fi
    done
  fi
  return 0
}

function setup_gpu_drivers(){
  local vendors
  x sudo install -Dm644 "${REPO_ROOT}/sdata/lib/gpu-config.sh" /usr/local/lib/gpu-config.sh
  x sudo install -Dm644 "${REPO_ROOT}/sdata/lib/gpu-driver-install.sh" /usr/local/lib/gpu-driver-install.sh
  x sudo install -m 755 "${REPO_ROOT}/scripts/gpu-drivers/gpu-drivers" /usr/local/bin/gpu-drivers
  if sudo visudo -cf "${REPO_ROOT}/scripts/gpu-drivers/zz-gpu-drivers" >/dev/null 2>&1; then
    x sudo install -m 0440 -o root -g root "${REPO_ROOT}/scripts/gpu-drivers/zz-gpu-drivers" /etc/sudoers.d/zz-gpu-drivers
  fi
  vendors=$(detect_gpu_vendors)

  if [[ -z "$vendors" ]]; then
    echo -e "${STY_YELLOW}[$0]: No GPU detected. Skipping driver installation.${STY_RST}"
    return 0
  fi

  echo -e "${STY_CYAN}[$0]: Detected GPU vendor(s): ${vendors}${STY_RST}"

  # Populates NVIDIA_GEN / INTEL_GEN for the per-vendor arms below.
  gpu_detect || true

  for vendor in $vendors; do
    case "$vendor" in
      nvidia)
        echo -e "${STY_CYAN}[$0]: Installing NVIDIA drivers...${STY_RST}"
        case "$OS_GROUP_ID" in
          arch)
            # Pick the driver branch by GPU generation: Turing+ -> nvidia-open,
            # Maxwell/Kepler/Fermi -> frozen legacy branch, pre-Fermi -> nouveau.
            # modprobe options + cmdline + mkinitcpio modules are handled by setup_gpu_autoconfig later.
            # Pre-Turing cards drag ~100 MB of unused GSP firmware into the UKI,
            # overflowing a small reused dual-boot ESP. Drop it now, before the
            # first UKI is built in setup_limine_snapper (setup_gpu_autoconfig
            # only runs later).
            nvidia_strip_gsp_firmware
            gpu_classify_nvidia_driver
            echo -e "${STY_CYAN}[$0]: NVIDIA generation ${NVIDIA_GEN} -> driver family ${NVIDIA_DRIVER_FAMILY}${STY_RST}"
            if [[ ${#NVIDIA_REPO_PKGS[@]} -gt 0 ]]; then
              # Straight from official repos / [mainstream]: nvidia-open (Turing+) or nouveau (pre-Fermi).
              local _repo=() _lib32=()
              for _p in "${NVIDIA_REPO_PKGS[@]}"; do
                case "$_p" in lib32-*) _lib32+=("$_p");; *) _repo+=("$_p");; esac
              done
              [[ "$NVIDIA_DRIVER_FAMILY" != nouveau ]] && _repo+=(egl-wayland)
              x sudo pacman -S --needed --noconfirm "${_repo[@]}"
              # 32-bit GL needs the multilib repo; best-effort so a non-multilib host doesn't abort the install.
              [[ ${#_lib32[@]} -gt 0 ]] && install_optional_gpu_packages "${_lib32[@]}"
              if [[ "$NVIDIA_DRIVER_FAMILY" == nvidia-open ]]; then
                gpu_nvidia_ensure_modules || flush_failures
              fi
            else
              # The frozen nvidia-580xx branch from [mainstream], or a 470xx/390xx one
              # already installed, built by DKMS for every installed kernel. One that
              # cannot be downloaded leaves the card on nouveau until the system
              # update installs it.
              if gpu_nvidia_setup_legacy; then
                # These branches ship no VA-API driver of their own, so every
                # video player and game stream would decode on the CPU. 390xx is
                # below the driver's floor and is left out.
                case "$NVIDIA_DRIVER_FAMILY" in
                  nvidia-580xx|nvidia-470xx)
                    try sudo pacman -S --needed --noconfirm libva-nvidia-driver libva-utils ;;
                esac
              else
                flush_failures
              fi
            fi
            mapfile -t _nv_extra < <(nvidia_extra_pkgs)
            if [[ ${#_nv_extra[@]} -gt 0 ]]; then
              try sudo pacman -S --needed --noconfirm "${_nv_extra[@]}"
            fi
            ;;
          fedora)
            # Use RPM Fusion for NVIDIA on Fedora
            if ! rpm -q rpmfusion-nonfree-release >/dev/null 2>&1; then
              echo -e "${STY_YELLOW}[$0]: RPM Fusion (nonfree) is needed for NVIDIA drivers.${STY_RST}"
              x sudo dnf install -y "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$(rpm -E %fedora).noarch.rpm"
            fi
            x sudo dnf install -y akmod-nvidia xorg-x11-drv-nvidia-cuda nvidia-vaapi-driver
            ;;
          gentoo)
            echo -e "${STY_YELLOW}[$0]: For NVIDIA on Gentoo, please ensure your kernel config and USE flags are set.${STY_RST}"
            echo -e "${STY_YELLOW}[$0]: See: https://wiki.gentoo.org/wiki/NVIDIA/nvidia-drivers${STY_RST}"
            x sudo emerge --noreplace x11-drivers/nvidia-drivers
            ;;
          *)
            echo -e "${STY_YELLOW}[$0]: NVIDIA detected but no automatic driver install for OS_GROUP_ID=${OS_GROUP_ID}.${STY_RST}"
            echo -e "${STY_YELLOW}[$0]: Please install NVIDIA drivers manually.${STY_RST}"
            ;;
        esac
        ;;
      amd)
        echo -e "${STY_CYAN}[$0]: Installing AMD GPU drivers...${STY_RST}"
        case "$OS_GROUP_ID" in
          arch)
            # Pre-GCN runs the radeon module and mesa's r300/r600 gallium drivers;
            # RADV is GCN1+ only. Omitting vulkan-radeon is deliberate — it provides
            # 'vulkan-driver', which would satisfy the catch-all further down and
            # suppress the lavapipe fallback, leaving an ICD that enumerates zero
            # devices. VA-API/VDPAU are part of mesa itself now.
            if [[ "${IS_OLD_AMD:-false}" == true ]]; then
              x sudo pacman -S --needed --noconfirm mesa libva-utils
              install_optional_gpu_packages lib32-mesa
            else
              x sudo pacman -S --needed --noconfirm mesa vulkan-radeon libva-utils
              # 32-bit Vulkan so Steam/multilib apps don't pull lib32-nvidia-utils
              # as the provider on AMD (best-effort: needs multilib, which Steam needs too).
              install_optional_gpu_packages lib32-mesa lib32-vulkan-radeon
            fi
            ;;
          fedora)
            x sudo dnf install -y mesa-dri-drivers mesa-vulkan-drivers mesa-va-drivers
            ;;
          gentoo)
            echo -e "${STY_YELLOW}[$0]: For AMD on Gentoo, ensure VIDEO_CARDS=\"amdgpu radeonsi\" in make.conf.${STY_RST}"
            x sudo emerge --noreplace media-libs/mesa
            ;;
          *)
            echo -e "${STY_YELLOW}[$0]: AMD GPU detected but no automatic driver install for OS_GROUP_ID=${OS_GROUP_ID}.${STY_RST}"
            ;;
        esac
        ;;
      intel)
        echo -e "${STY_CYAN}[$0]: Installing Intel GPU drivers...${STY_RST}"
        case "$OS_GROUP_ID" in
          arch)
            case "${INTEL_GEN:-modern}" in
              legacy)
                x sudo pacman -S --needed --noconfirm mesa vulkan-intel libva-intel-driver libva-utils
                ;;
              xe)
                x sudo pacman -S --needed --noconfirm mesa vulkan-intel intel-media-driver libva-utils
                try sudo pacman -S --needed --noconfirm intel-compute-runtime ocl-icd
                try sudo pacman -S --needed --noconfirm vpl-gpu-rt
                ;;
              *)
                x sudo pacman -S --needed --noconfirm mesa vulkan-intel intel-media-driver libva-utils
                ;;
            esac
            install_optional_gpu_packages lib32-mesa lib32-vulkan-intel
            ;;
          fedora)
            x sudo dnf install -y mesa-dri-drivers mesa-vulkan-drivers intel-media-driver
            ;;
          gentoo)
            echo -e "${STY_YELLOW}[$0]: For Intel on Gentoo, ensure VIDEO_CARDS=\"intel\" in make.conf.${STY_RST}"
            x sudo emerge --noreplace media-libs/mesa
            ;;
          *)
            echo -e "${STY_YELLOW}[$0]: Intel GPU detected but no automatic driver install for OS_GROUP_ID=${OS_GROUP_ID}.${STY_RST}"
            ;;
        esac
        ;;
      vm)
        echo -e "${STY_CYAN}[$0]: Virtual machine detected. Installing VM display drivers...${STY_RST}"
        case "$OS_GROUP_ID" in
          arch)
            x sudo pacman -S --needed --noconfirm mesa
            ;;
          fedora)
            x sudo dnf install -y mesa-dri-drivers xorg-x11-drv-vmware
            ;;
          gentoo)
            x sudo emerge --noreplace media-libs/mesa
            ;;
          *)
            echo -e "${STY_YELLOW}[$0]: VM detected but no automatic driver install for OS_GROUP_ID=${OS_GROUP_ID}.${STY_RST}"
            ;;
        esac
        ;;
    esac
  done

  # Vulkan-provider catch-all: guarantee a (lib32-)vulkan-driver provider exists
  # before Steam / other multilib apps install, so pacman's --noconfirm provider
  # resolution can't fall back to the alphabetically-first one (lib32-nvidia-utils)
  # on AMD/Intel/VM systems. Mirrors archiso install-gpu-drivers.
  if [[ "$OS_GROUP_ID" == "arch" ]]; then
    if ! pacman -T vulkan-driver >/dev/null 2>&1; then
      install_optional_gpu_packages vulkan-swrast
    fi
    if ! pacman -T lib32-vulkan-driver >/dev/null 2>&1; then
      install_optional_gpu_packages lib32-vulkan-swrast
    fi
  fi
}


function setup_gamescope(){
  # Runtime dependencies for the gamescope Gaming Mode session. gamescope is also
  # pulled in by the mainstream-gaming package; python-evdev, jq and seatd are
  # listed explicitly as a safety net. --needed makes this a no-op if already
  # installed.
  #
  # The old in-session toggle (a broad /etc/sudoers.d/gamescope, the uinput input
  # proxy, loginctl enable-linger and toggle_gamescope.sh) is gone: Gaming Mode
  # now uses the SteamOS-style SDDM session switch shipped by mainstream-gaming,
  # which carries its own tightly-scoped /etc/sudoers.d/gaming-mode.
  case "$OS_GROUP_ID" in
    arch)
      x sudo pacman -S --needed --noconfirm gamescope python-evdev jq seatd
      ;;
    fedora)
      x sudo dnf install -y gamescope python3-evdev jq seatd
      ;;
    *)
      echo -e "${STY_YELLOW}[$0]: Unsupported OS for gamescope setup. Install gamescope, python-evdev, jq, and seatd manually.${STY_RST}"
      ;;
  esac
}


if [[ "${SKIP_GPUDRIVERS}" != true ]]; then
  showfun setup_gpu_drivers
  v setup_gpu_drivers
fi

# Mainstream's kernel is the default of a new install where a repository offers
# it, as on the ISO. A system set up from Arch keeps Arch's linux beside it as
# the fallback, and a system on any other kernel is left as it is. A Custom
# install can choose several kernels; the first of performance, mainstream that
# is added becomes the boot default (MAINSTREAM_KERNEL), set by
# setup_mainstream_kernel_default once the boot loader is known.
MAINSTREAM_KERNEL_CHOICES=${MS_INSTALL_KERNELS-mainstream}
MAINSTREAM_KERNEL=""
MAINSTREAM_KERNEL_ADDED=false
# Room for its boot image beside the stock one's, and for the snapshot copies of both.
MAINSTREAM_KERNEL_MIN_FREE_MIB=512
LIMINE_LAST_ENTRY_VAR=/sys/firmware/efi/efivars/LimineLastBootedEntry-03884334-1756-4978-9c8c-86fb8998b4ea
MAINSTREAM_KERNELS_HELPER=/usr/lib/mainstream/mainstream-kernels
function setup_mainstream_kernel(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  local kernel
  local -a chosen=() kernels=()
  read -ra chosen <<< "$MAINSTREAM_KERNEL_CHOICES"
  for kernel in mainstream-performance mainstream; do
    [[ " ${chosen[*]} " == *" $kernel "* ]] || continue
    if [[ "$kernel" == mainstream-performance ]] && ! cpu_runs_x86_64_v3; then
      echo -e "${STY_YELLOW}[$0]: This CPU does not support x86-64-v3, which the performance kernel needs; adding mainstream instead.${STY_RST}"
      kernel=mainstream
    fi
    [[ " ${kernels[*]} " == *" $kernel "* ]] || kernels+=("$kernel")
  done
  if (( ${#kernels[@]} == 0 )); then
    echo -e "${STY_BLUE}[$0]: Arch's linux kernel was chosen, so no Mainstream kernel is added.${STY_RST}"
    return 0
  fi
  # Existing installs are not switched.
  if [[ "$MS_FIRST_INSTALL" != true ]]; then
    echo -e "${STY_BLUE}[$0]: Kernels are left as they are on an existing install; Mainstream's kernel can be added in Settings > Gaming > Kernel.${STY_RST}"
    return 0
  fi
  # By name: linux-t2 provides linux, and pacman -Q answers with a provider.
  local own=false pkg
  for kernel in linux mainstream mainstream-performance "${INSTALL_KERNEL_OLD_NAMES[@]}"; do
    [[ "$(pacman -Qq "$kernel" 2>/dev/null)" == "$kernel" ]] && own=true
  done
  if [[ $own != true ]]; then
    echo -e "${STY_BLUE}[$0]: Neither Arch's kernel nor a Mainstream kernel is installed, so ${kernels[*]} is not added.${STY_RST}"
    return 0
  fi
  for kernel in "${kernels[@]}"; do
    # One already in from an earlier run still counts for the boot default.
    if pkg=$(_installed_kernel_package "$kernel"); then
      gpu_kernel_nvidia_ready "$pkg" || continue
    else
      _add_mainstream_kernel "$kernel" || continue
      pkg=$(_installed_kernel_package "$kernel") || pkg=$kernel
    fi
    MAINSTREAM_KERNEL_ADDED=true
    # The boot menu names the entry after the package as installed.
    [[ -n "$MAINSTREAM_KERNEL" ]] || MAINSTREAM_KERNEL=$pkg
  done
}
# The package kernel $1 is installed as, under today's name or its old one.
function _installed_kernel_package(){
  local name
  for name in "$1" ${INSTALL_KERNEL_OLD_NAMES[$1]:-}; do
    [[ "$(pacman -Qq "$name" 2>/dev/null)" == "$name" ]] && { echo "$name"; return 0; }
  done
  return 1
}
# Adds one Mainstream kernel beside the installed ones; returns 1 when it is not added.
# Until the repositories carry today's name, the package under the old one is added.
function _add_mainstream_kernel(){
  local kernel="" name esp free failures
  for name in "$1" ${INSTALL_KERNEL_OLD_NAMES[$1]:-}; do
    if pacman -Si "$name" >/dev/null 2>&1 && pacman -Si "$name-headers" >/dev/null 2>&1; then
      kernel=$name
      break
    fi
  done
  if [[ -z "$kernel" ]]; then
    echo -e "${STY_BLUE}[$0]: No repository offers $1 yet, so it is not added.${STY_RST}"
    return 1
  fi
  esp="$(bootctl --print-esp-path 2>/dev/null || true)"
  [[ -n "$esp" ]] || esp="$([[ -d /boot/efi ]] && echo /boot/efi || echo /boot)"
  free="$(df -Pm "$esp" 2>/dev/null | awk 'NR==2 {print $4}')" || free=""
  if [[ ! "$free" =~ ^[0-9]+$ ]] || (( free < MAINSTREAM_KERNEL_MIN_FREE_MIB )); then
    echo -e "${STY_YELLOW}[$0]: $esp has ${free:-unknown} MiB free and another kernel needs $MAINSTREAM_KERNEL_MIN_FREE_MIB MiB, so $kernel is not added.${STY_RST}"
    return 1
  fi
  echo -e "${STY_CYAN}[$0]: Installing $kernel...${STY_RST}"
  if ! sudo pacman -S --needed --noconfirm "$kernel" "$kernel-headers"; then
    echo -e "${STY_YELLOW}[$0]: $kernel could not be installed.${STY_RST}"
    return 1
  fi
  # The prebuilt NVIDIA driver serves Arch's kernel alone, so this one needs the
  # DKMS driver. One that ends up without a module comes back out.
  failures=${#GPU_FAILURES[@]}
  if gpu_detect && [[ "${HAS_NVIDIA:-false}" == true && "${SKIP_GPUDRIVERS:-false}" != true ]]; then
    gpu_classify_nvidia_driver
    gpu_nvidia_modules_for_added_kernel "$kernel" || true
  fi
  if ! gpu_kernel_nvidia_ready "$kernel"; then
    echo -e "${STY_YELLOW}[$0]: No NVIDIA driver could be built for $kernel, so it is removed again.${STY_RST}"
    sudo pacman -Rns --noconfirm "$kernel" "$kernel-headers" \
      || echo -e "${STY_YELLOW}[$0]: $kernel could not be removed; choose another kernel in the boot menu.${STY_RST}"
    return 1
  fi
  (( ${#GPU_FAILURES[@]} > failures )) && flush_failures
  return 0
}
showfun setup_mainstream_kernel
v setup_mainstream_kernel

showfun install-python-packages
v install-python-packages

showfun setup_user_group
v setup_user_group

showfun setup_sddm_bg_polkit
v setup_sddm_bg_polkit

showfun setup_keyboard_layout_polkit
v setup_keyboard_layout_polkit

showfun setup_disk_mounter
v setup_disk_mounter

showfun setup_wifi_country
v setup_wifi_country

showfun setup_app_remover
v setup_app_remover
showfun setup_user_manager
v setup_user_manager

showfun setup_ollama_setup
v setup_ollama_setup

showfun setup_efi_resize
v setup_efi_resize

# The zone and the default zone are the person's to change in the firewall app, so
# a later run replaces only a copy Mainstream shipped: before 2.0.0, or since.
function setup_firewall_zone(){
  local zone=/etc/firewalld/zones/MainstreamWorkstation.xml sum=""
  if sudo test -e "$zone"; then
    sum="$(sudo md5sum "$zone")"
    sum="${sum%% *}"
  fi
  case "$sum" in
    ""|9b0f529fa04f9dca6d3008f009326e77|1182d4c7860c60315505fad942c83923)
      x sudo install -Dm644 "${REPO_ROOT}/sdata/firewalld/MainstreamWorkstation.xml" "$zone" ;;
    *)
      echo -e "${STY_BLUE}[$0]: The firewall zone has custom changes, so it's staying as is.${STY_RST}" ;;
  esac
  [[ -z "$sum" || "$MS_FIRST_INSTALL" == true ]] || return 0
  if [[ "$(sudo firewall-offline-cmd --get-default-zone 2>/dev/null)" != MainstreamWorkstation ]]; then
    x sudo firewall-offline-cmd --set-default-zone=MainstreamWorkstation
  fi
}
# Beside firewalld, ufw keeps dropping what the zone lets in. It stays on until the
# restart that starts firewalld, so the PC is never without a firewall.
function setup_ufw(){
  ufw_is_on || return 0
  if [[ "${MS_UFW_OFF:-}" == true ]]; then
    x sudo systemctl disable ufw.service
    MS_END_NOTES+=("ufw will be off starting at the next restart, when firewalld takes over.")
  else
    MS_END_NOTES+=(
      "ufw is still on, so it'll keep blocking your phone, LocalSend, and shared folders."
      "To let firewalld take over, run this and restart:"
      "  sudo systemctl disable ufw"
      "After that, any rules added to ufw will stop working, including Docker rules"
      "set up with ufw-docker."
    )
  fi
}

if command -v systemctl >/dev/null 2>&1; then
  # For Fedora, uinput is required for the virtual keyboard to function, and udev rules enable input group users to utilize it.
  if [[ "$OS_GROUP_ID" == "fedora" ]]; then
    v bash -c "echo uinput | sudo tee /etc/modules-load.d/uinput.conf"
    v bash -c 'echo SUBSYSTEM==\"misc\", KERNEL==\"uinput\", MODE=\"0660\", GROUP=\"input\" | sudo tee /etc/udev/rules.d/99-uinput.rules'
  else
    v bash -c "echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf"
  fi
  # TODO: find a proper way for enable Nix installed ydotool. When running `systemctl --user enable ydotool, it errors "Failed to enable unit: Unit ydotool.service does not exist".
  if [[ ! "${INSTALL_VIA_NIX}" == true ]]; then
    if [[ "$OS_GROUP_ID" == "fedora" ]]; then
      v prepare_systemd_user_service
    fi
    # When $DBUS_SESSION_BUS_ADDRESS and $XDG_RUNTIME_DIR are empty, it commonly means that the current user has been logged in with `su - user` or `ssh user@hostname`. In such case `systemctl --user enable <service>` is not usable. It should be `sudo systemctl --machine=$(whoami)@.host --user enable <service>` instead.
    if [[ ${MS_INSTALL_OFFLINE:-0} == 1 ]]; then
      x sudo systemctl --global enable ydotool.service
    elif [[ ! -z "${DBUS_SESSION_BUS_ADDRESS}" ]]; then
      v systemctl --user enable ydotool --now
    else
      v sudo systemctl --machine=$(whoami)@.host --user enable ydotool --now
    fi
  fi
  v sudo systemctl enable bluetooth --now
  if systemctl list-unit-files firewalld.service >/dev/null 2>&1; then
    v sudo systemctl enable firewalld.service || true
    # The ISO offers the firewall GUI as a pick in the installer's app
    # selection; the script install has no selection step, so it ships by
    # default here instead of riding a package dependency, which would drag
    # it onto ISO installs too.
    if [[ "$OS_GROUP_ID" == "arch" ]]; then
      try sudo pacman -S --needed --noconfirm firewall-config
    fi
    showfun setup_firewall_zone
    v setup_firewall_zone
    showfun setup_ufw
    v setup_ufw
  fi
  # Enable Bluetooth autoconnect for paired devices
  if [ -f /etc/bluetooth/main.conf ]; then
    v sudo sed -i 's/^#\?AutoEnable\s*=.*/AutoEnable=true/' /etc/bluetooth/main.conf
    grep -q '^AutoEnable' /etc/bluetooth/main.conf || v sudo sed -i '/^\[Policy\]/a AutoEnable=true' /etc/bluetooth/main.conf
  fi
  # Install power button helper and polkit policy
  showfun setup_power_key_polkit
  v setup_power_key_polkit
  # Fix fingerprint bug when sleeping by killing fprintd before sleep
  showfun setup_kill_fprintd_service
  v setup_kill_fprintd_service
  v sudo systemctl enable kill-fprintd.service
  # Visual feedback ('*' per keystroke) at sudo prompts.
  showfun setup_pwfeedback
  v setup_pwfeedback
elif command -v openrc >/dev/null 2>&1; then
  v bash -c "echo 'modules=i2c-dev' | sudo tee -a /etc/conf.d/modules"
  v sudo rc-update add modules boot
  v sudo rc-update add ydotool default
  v sudo rc-update add bluetooth default

  x sudo rc-service ydotool start
  x sudo rc-service bluetooth start
else
  printf "${STY_RED}"
  printf "====================INIT SYSTEM NOT FOUND====================\n"
  printf "${STY_RST}"
  pause
fi

if [[ "$OS_GROUP_ID" == "gentoo" ]]; then
  v sudo chown -R $(whoami):$(whoami) ~/.local/
fi

# Font setup — single source of truth for everything font-related that
# doesn't flow through the shell's own config.json (appearance.fonts.*).
# Covers: GTK defaults (gsettings + settings.ini), system-wide font install
# for non-user-session consumers (SDDM, polkit dialogs, …), and a fontconfig
# cache refresh so the rules deployed by 3.files.sh
# (dots/.config/fontconfig/fonts.conf) take effect immediately.
function setup_fonts(){
  local main_family="Google Sans Flex"
  local mono_family="JetBrains Mono NF"
  local reading_family="Readex Pro"
  # --- GNOME/GTK interface fonts (gsettings + settings.ini) ---
  # Seed them through the same helper the shell uses at runtime (Fonts picker /
  # theme apply) so all three paths produce identical output. Families are
  # passed explicitly because the shell config.json it would otherwise read
  # is not deployed yet at this point in the install.
  if [[ "$MS_FIRST_INSTALL" == true ]]; then
    v bash "${REPO_ROOT}/dots/.config/quickshell/ii/scripts/themes/apply-gtk-font.sh" \
        "${main_family}" "${mono_family}" "${reading_family}"
  fi

  # --- System-wide install of the main font ---
  # End-4's illogical-impulse-fonts drop Google Sans Flex into the user font
  # dir, which `sddm` and other non-session processes cannot read. The sync is
  # safe to re-run after 3.files.sh installs or updates the user copy.
  sync_google_sans_flex_systemwide

  # --- User fontconfig cache refresh ---
  # During `./setup install`, 3.files.sh runs fc-cache once after deploying
  # dots/.config/fontconfig/fonts.conf and Google Sans Flex; only run here on
  # standalone setup_fonts / install-setups runs.
  if [[ "${SUBCMD_NAME:-}" != "install" ]]; then
    v fc-cache -f >/dev/null 2>&1 || true
  fi
}
showfun setup_fonts
v setup_fonts

# The same look the ISO install gets from /etc/dconf/db/local.d/00-dark-mode.
# Settings reads these back to fill the System look pickers, and a value that
# names no installed theme selects nothing, so leaving gtk-theme at the GNOME
# default left App style blank on a script install.
if [[ "$MS_FIRST_INSTALL" == true ]]; then
  v gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
  v gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
  v gsettings set org.gnome.desktop.interface icon-theme 'Papirus-Dark'
  v gsettings set org.gnome.desktop.interface cursor-theme 'Bibata-Modern-Classic'
  v gsettings set org.gnome.desktop.interface cursor-size 24
  v gsettings set org.gnome.desktop.wm.preferences button-layout ":"
fi

# Set mpv as default video player for all video MIME types
function setup_default_video_player(){
  local video_types=(
    video/3gp video/3gpp video/3gpp2 video/avi video/divx video/dv
    video/fli video/flv video/mkv video/mp2t video/mp4 video/mp4v-es
    video/mpeg video/msvideo video/ogg video/quicktime video/vnd.avi
    video/vnd.divx video/vnd.mpegurl video/vnd.rn-realvideo video/webm
    video/x-avi video/x-flc video/x-flic video/x-flv video/x-m4v
    video/x-matroska video/x-mpeg2 video/x-mpeg3 video/x-ms-afs
    video/x-ms-asf video/x-msvideo video/x-ms-wmv video/x-ms-wmx
    video/x-ms-wvxvideo video/x-ogm video/x-ogm+ogg video/x-theora
    video/x-theora+ogg
    application/x-matroska application/x-ogm application/x-ogm-video
    application/vnd.rn-realmedia application/vnd.rn-realmedia-vbr
  )
  v xdg-mime default mpv.desktop "${video_types[@]}"
}
first_install_step setup_default_video_player

# Set mpv as default for audio too. Without this the type falls to whatever
# desktop entry claims it, which on a machine with Spotify installed is a
# streaming client being handed a local file it cannot really play.
function setup_default_audio_player(){
  local audio_types=(
    audio/aac audio/ac3 audio/flac audio/mp4 audio/mpeg audio/ogg
    audio/opus audio/vorbis audio/wav audio/webm audio/x-aac audio/x-aiff
    audio/x-ape audio/x-flac audio/x-m4a audio/x-matroska audio/x-mp3
    audio/x-mpeg audio/x-ms-wma audio/x-musepack audio/x-opus+ogg
    audio/x-scpls audio/x-vorbis+ogg audio/x-wav audio/x-wavpack
  )
  v xdg-mime default mpv.desktop "${audio_types[@]}"
}
first_install_step setup_default_audio_player

# Set Nautilus as default file manager. The ISO install already does this; the
# setup run did not, so opening a folder from an app depended on whatever else
# had claimed inode/directory.
function setup_default_file_manager(){
  local desktop=org.gnome.Nautilus.desktop
  if ! test -f /usr/share/applications/$desktop && ! test -f "$XDG_DATA_HOME/applications/$desktop"; then
    echo -e "${STY_YELLOW}[$0]: $desktop not found; skipping file manager default.${STY_RST}"
    return 0
  fi
  v xdg-mime default "$desktop" inode/directory
}
first_install_step setup_default_file_manager

# AppImages open in Mainstream's installer, even where another tool had claimed them.
function setup_default_appimage_installer(){
  v xdg-mime default appimage-installer.desktop application/vnd.appimage application/x-iso9660-appimage
}
first_install_step setup_default_appimage_installer

# Set Chromium as the default browser. Nothing set one before, on either
# install path, so https and mailto went to whichever entry registered them
# first: on a machine with any browser installed that browser also became the
# mail client, which is a surprising thing to find under a "default apps" list.
function setup_default_browser(){
  local desktop=chromium.desktop
  # The shipped chromium.desktop override is dropped later when only the Flatpak is installed.
  if ! test -f /usr/share/applications/$desktop \
    && test -f /var/lib/flatpak/exports/share/applications/org.chromium.Chromium.desktop; then
    desktop=org.chromium.Chromium.desktop
  fi
  if ! test -f /usr/share/applications/$desktop && ! test -f "$XDG_DATA_HOME/applications/$desktop" \
    && ! test -f /var/lib/flatpak/exports/share/applications/$desktop; then
    echo -e "${STY_YELLOW}[$0]: $desktop not found; skipping browser default.${STY_RST}"
    return 0
  fi
  if command -v xdg-settings >/dev/null 2>&1; then
    # xdg-settings refuses browser changes when an inherited BROWSER is set.
    # Clear it only for this command while writing the desktop's saved default.
    # The Flatpak's folder is missing from a login older than Flatpak itself, and
    # an entry whose program is gone is refused, neither of which should end setup.
    try env -u BROWSER XDG_DATA_DIRS="/var/lib/flatpak/exports/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" \
      xdg-settings set default-web-browser "$desktop"
  fi
  local web_types=(
    x-scheme-handler/http x-scheme-handler/https
    text/html application/xhtml+xml
  )
  v xdg-mime default "$desktop" "${web_types[@]}"
}
first_install_step setup_default_browser

# Set GNOME Text Editor as default for plain-text and common text-ish MIME types.
# Skipped if the desktop entry isn't present (e.g. gnome-text-editor not installed).
function setup_default_text_editor(){
  local desktop=org.gnome.TextEditor.desktop
  if ! test -f /usr/share/applications/$desktop && ! test -f "$XDG_DATA_HOME/applications/$desktop"; then
    echo -e "${STY_YELLOW}[$0]: $desktop not found; skipping text editor defaults.${STY_RST}"
    return 0
  fi
  local text_types=(
    text/plain
    text/markdown
    text/csv
    text/x-log
    text/x-readme
    text/x-changelog
    text/x-copying
    text/x-makefile
    text/x-patch
    text/x-diff
    text/x-qml
    text/xml
    application/xml
    application/json
  )
  v xdg-mime default "$desktop" "${text_types[@]}"
}
first_install_step setup_default_text_editor

# Set GNOME Loupe as default for the image MIME types it supports.
# Skipped if the desktop entry isn't installed.
function setup_default_image_viewer(){
  local desktop=org.gnome.Loupe.desktop
  if ! test -f /usr/share/applications/$desktop && ! test -f "$XDG_DATA_HOME/applications/$desktop"; then
    echo -e "${STY_YELLOW}[$0]: $desktop not found; skipping image viewer defaults.${STY_RST}"
    return 0
  fi
  local image_types=(
    image/apng
    image/bmp
    image/gif
    image/jp2
    image/jpeg
    image/png
    image/qoi
    image/tiff
    image/vnd.microsoft.icon
    image/webp
    image/x-dds
    image/x-exr
    image/x-portable-anymap
    image/x-portable-bitmap
    image/x-portable-graymap
    image/x-portable-pixmap
    image/x-qoi
    image/x-tga
    image/x-win-bitmap
    image/x-xbitmap
    image/x-xpixmap
    image/svg+xml
    image/svg+xml-compressed
    image/avif
    image/heic
    image/jxl
  )
  v xdg-mime default "$desktop" "${image_types[@]}"
}
first_install_step setup_default_image_viewer

# Set GNOME Fonts as default for font files. Without this a font opens in
# whichever installed app lists the type first, such as FontForge.
# Skipped if the desktop entry isn't installed.
function setup_default_font_viewer(){
  local desktop=org.gnome.font-viewer.desktop
  if ! test -f /usr/share/applications/$desktop && ! test -f "$XDG_DATA_HOME/applications/$desktop"; then
    echo -e "${STY_YELLOW}[$0]: $desktop not found; skipping font viewer defaults.${STY_RST}"
    return 0
  fi
  local font_types=(
    font/ttf
    font/otf
    font/woff
    font/collection
    application/x-font-ttf
    application/x-font-otf
    application/x-font-pcf
    application/x-font-type1
  )
  v xdg-mime default "$desktop" "${font_types[@]}"
}
first_install_step setup_default_font_viewer

# Set GNOME Papers as default for the document types it opens. Without this a
# PDF opens in the browser, which is what claims the type when nothing else does.
# Skipped if the desktop entry isn't installed.
function setup_default_pdf_viewer(){
  local desktop=org.gnome.Papers.desktop
  if ! test -f /usr/share/applications/$desktop && ! test -f "$XDG_DATA_HOME/applications/$desktop"; then
    echo -e "${STY_YELLOW}[$0]: $desktop not found; skipping document viewer defaults.${STY_RST}"
    return 0
  fi
  local document_types=(
    application/pdf
    application/x-bzpdf
    application/x-gzpdf
    application/x-xzpdf
    application/postscript
    application/x-bzpostscript
    application/x-gzpostscript
    image/x-eps
    application/x-dvi
    application/x-bzdvi
    application/x-gzdvi
    image/vnd.djvu+multipage
    application/oxps
    application/vnd.ms-xpsdocument
    application/vnd.comicbook+zip
    application/vnd.comicbook-rar
    application/x-cbz
    application/x-cbr
    application/x-cb7
    application/x-cbt
  )
  v xdg-mime default "$desktop" "${document_types[@]}"
}
first_install_step setup_default_pdf_viewer

# zsh is the login shell on the ISO too (Calamares users.conf). Kept before the Limine step, which
# marks the system as installed.
function setup_default_shell(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  command -v zsh >/dev/null 2>&1 || { echo -e "${STY_YELLOW}[$0]: zsh not installed — skipping default-shell change.${STY_RST}"; return 0; }
  local _zsh _cur
  _zsh="$(command -v zsh)"
  _cur="$(getent passwd "$(whoami)" | cut -d: -f7)"
  if [[ "$_cur" != "$_zsh" ]]; then
    echo -e "${STY_CYAN}[$0]: Setting login shell to ${_zsh}...${STY_RST}"
    x sudo usermod -s "$_zsh" "$(whoami)"
  fi
}
first_install_step setup_default_shell

# Optional: Limine + Snapper automatic backup setup (Arch, btrfs, UEFI only)
function setup_limine_snapper(){
  [[ "${SKIP_LIMINE:-false}" == true ]] && return 0
  local ROOT_FSTYPE
  ROOT_FSTYPE=$(findmnt -n -o FSTYPE / 2>/dev/null || echo "")
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: Limine + Snapper setup is only supported on Arch Linux. Skipping.${STY_RST}"
    return 0
  fi
  if [[ ! -d /sys/firmware/efi ]]; then
    echo -e "${STY_YELLOW}[$0]: System is not booted in UEFI mode. Skipping limine + snapper setup.${STY_RST}"
    return 0
  fi
  if [[ "$ROOT_FSTYPE" != "btrfs" ]]; then
    echo -e "${STY_YELLOW}[$0]: Root filesystem is not btrfs (found: ${ROOT_FSTYPE:-unknown}). Skipping limine + snapper setup.${STY_RST}"
    return 0
  fi
  echo -e "${STY_CYAN}[$0]: Your system qualifies for limine + snapper automatic backup setup.${STY_RST}"
  echo "  This will:"
  echo "    - Replace your current bootloader with limine"
  echo "    - Configure snapper for automatic btrfs snapshots (the last 5 updates and a week of history)"
  echo "    - Add snapshot entries to the limine boot menu"
  echo ""
  local p
  if $ask; then
    read -rp "Set up limine + snapper? [y/N] " p
  else
    p=y
  fi
  if [[ "$p" =~ ^[Yy]$ ]]; then
    # Before the menu is built: its default entry is the first kernel it lists.
    if $MAINSTREAM_KERNEL_ADDED; then _mainstream_kernel_boot_order; fi
    x sudo env MAINSTREAM_DEFER_INITRAMFS="${MAINSTREAM_DEFER_INITRAMFS:-0}" \
        bash "${REPO_ROOT}/scripts/limine-snapper/setup-limine-snapper.sh" --yes
    [[ "${MAINSTREAM_DEFER_INITRAMFS:-0}" == 1 ]] && _INITRAMFS_REBUILD_NEEDED=1
  else
    echo -e "${STY_BLUE}[$0]: Skipping limine + snapper setup.${STY_RST}"
  fi
}
function _mainstream_kernel_boot_order(){
  _limine_default_upsert "BOOT_ORDER" "\"$MAINSTREAM_KERNEL, *, *fallback, Snapshots\""
}

# Where the system boots through Mainstream's Limine setup, the kernel added by
# setup_mainstream_kernel is listed first and started by default. Another boot
# loader, or a run told to keep the current one, keeps its own default.
function setup_mainstream_kernel_default(){
  $MAINSTREAM_KERNEL_ADDED || return 0
  if [[ "${SKIP_LIMINE:-false}" == true ]] || ! command -v limine-mkinitcpio >/dev/null 2>&1 \
     || ! grep -qE '^[[:space:]]*TARGET_OS_NAME=.*Mainstream OS' "${LIMINE_DEFAULT_FILE:-/etc/default/limine}" 2>/dev/null; then
    echo -e "${STY_BLUE}[$0]: $MAINSTREAM_KERNEL was added beside Arch's kernel. This system does not boot through Mainstream's Limine setup, so its boot default is unchanged. To start it, add a boot menu entry for it in that boot loader (with GRUB, run grub-mkconfig).${STY_RST}"
    return 0
  fi
  _mainstream_kernel_boot_order
  # A menu that already recorded the entry it started preselects that one.
  if [[ -f "$LIMINE_LAST_ENTRY_VAR" && -x "$MAINSTREAM_KERNELS_HELPER" ]]; then
    sudo "$MAINSTREAM_KERNELS_HELPER" next "$MAINSTREAM_KERNEL" \
      || echo -e "${STY_YELLOW}[$0]: The boot menu still preselects the entry it started last; choose $MAINSTREAM_KERNEL there once.${STY_RST}"
  fi
  echo -e "${STY_CYAN}[$0]: $MAINSTREAM_KERNEL is the boot menu's default; Arch's kernel stays as the fallback entry.${STY_RST}"
}
function setup_update_helper(){
  # Install /usr/local/bin/mainstream-update-helper — the privileged
  # script invoked by the Quickshell Update settings panel
  # (UpdateConfig.qml). The helper writes a *temporary* narrow NOPASSWD
  # rule scoped to the calling user, runs topgrade for system updates,
  # drops to the user for yay/paru AUR builds, and removes the temp
  # rule on every exit path. No persistent NOPASSWD on disk.
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: update helper setup is currently Arch-only. Skipping.${STY_RST}"
    return 0
  fi
  x sudo install -Dm755 "${REPO_ROOT}/sdata/update/mainstream-update-helper" \
      /usr/local/bin/mainstream-update-helper
  x sudo install -Dm644 "${REPO_ROOT}/sdata/lib/tr.sh" /usr/local/lib/mainstream-tr.sh
}

function setup_updatems(){
  # Install /usr/local/bin/updatems — the user-facing dotfiles refresh
  # command. Lightweight wrapper around `./setup exp-update` that gates
  # on a tag-bump check against the upstream MainstreamOS/dots-hyprland
  # remote, auto-clones the dotfiles repo if absent, and auto-stashes
  # local edits before applying. Invoked standalone OR from the
  # mainstream-update-helper as the "Dotfiles" step (section 5).
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: updatems setup is currently Arch-only. Skipping.${STY_RST}"
    return 0
  fi
  x sudo install -Dm755 "${REPO_ROOT}/sdata/update/updatems" \
      /usr/local/bin/updatems
}

function setup_updatems_system(){
  # Install /usr/local/bin/updatems-system — the root-context companion
  # to updatems that refreshes system-level files (Plymouth theme, SDDM
  # polkit + bg helper, and the update tooling itself) after a tag bump.
  # Invoked from mainstream-update-helper section 5b right after the
  # user-level updatems step. File copies only — initramfs rebuild and
  # kernel-cmdline rewrite are NOT done here (see ./setup install-setups
  # for those install-time concerns).
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: updatems-system setup is currently Arch-only. Skipping.${STY_RST}"
    return 0
  fi
  x sudo install -Dm755 "${REPO_ROOT}/sdata/update/updatems-system" \
      /usr/local/bin/updatems-system
}

function setup_pacman_keyring(){
  # The keyring check and Settings > Recovery's key repair, placed as the ISO
  # and updatems-system place them, so a script install has them before its first update.
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: pacman keyring setup is currently Arch-only. Skipping.${STY_RST}"
    return 0
  fi
  x sudo install -Dm755 "${REPO_ROOT}/sdata/keyring/mainstream-keyring-init" \
      /usr/local/bin/mainstream-keyring-init
  x sudo install -Dm755 "${REPO_ROOT}/sdata/keyring/mainstream-keyring-repair" \
      /usr/local/bin/mainstream-keyring-repair
  x sudo install -Dm644 "${REPO_ROOT}/sdata/keyring/pacman-keyring-init.service" \
      /etc/systemd/system/pacman-keyring-init.service
  x sudo install -Dm644 "${REPO_ROOT}/sdata/keyring/pacman-keyring-init.timer" \
      /etc/systemd/system/pacman-keyring-init.timer
  if [[ ${MS_INSTALL_OFFLINE:-0} == 1 ]]; then
    x sudo systemctl enable pacman-keyring-init.timer
  else
    try sudo systemctl daemon-reload
    x sudo systemctl enable --now pacman-keyring-init.timer
  fi
}

function setup_pacman_nopasswd(){
  # Grant NOPASSWD for pacman so makepkg and the package installs can run
  # (e.g. limine-snapper-sync) without prompting mid-install.
  # Removed again by teardown_pacman_nopasswd after the relevant installs.
  # A failed or cancelled setup takes the rule with it, while sudo still answers. A closed
  # window or a power cut can't, so the rule also ends by itself.
  local _user _rule _until
  _user="$(whoami)"
  _until=$(date -u -d '+6 hours' +%Y%m%d%H%M%SZ)
  _rule="${_user} ALL=(ALL) NOTAFTER=${_until} NOPASSWD: /usr/bin/pacman"
  # A sudo that doesn't know end times gets the rule without one.
  visudo -cqf - <<<"$_rule" 2>/dev/null || _rule="${_rule/ NOTAFTER=$_until/}"
  trap 'sudo -n rm -f /etc/sudoers.d/install-pacman-nopasswd 2>/dev/null || true; sudo_stop_keepalive; ms_visual_end' EXIT
  x sudo bash -c "cat > /etc/sudoers.d/install-pacman-nopasswd << EOF
${_rule}
EOF"
  x sudo chmod 440 /etc/sudoers.d/install-pacman-nopasswd
}

function teardown_pacman_nopasswd(){
  x sudo rm -f /etc/sudoers.d/install-pacman-nopasswd
  trap 'sudo_stop_keepalive; ms_visual_end' EXIT
}

function _limine_default_upsert(){
  local key="$1"
  local value="$2"
  local config_file="${LIMINE_DEFAULT_FILE:-/etc/default/limine}"
  local _tmp
  local _line
  local _found=false

  _tmp=$(mktemp)
  if [[ -f "$config_file" ]]; then
    while IFS= read -r _line || [[ -n "$_line" ]]; do
      if [[ "$_line" =~ ^[[:space:]]*#?[[:space:]]*${key}[[:space:]]*= ]]; then
        printf '%s=%s\n' "$key" "$value" >> "$_tmp"
        _found=true
      else
        printf '%s\n' "$_line" >> "$_tmp"
      fi
    done < "$config_file"
  fi
  if ! $_found; then
    [[ -s "$_tmp" ]] && printf '\n' >> "$_tmp"
    printf '%s=%s\n' "$key" "$value" >> "$_tmp"
  fi
  sudo install -m 644 -D "$_tmp" "$config_file"
  rm -f "$_tmp"
}

function _limine_configure_generator_defaults(){
  # Keep Limine entry naming explicit instead of implicitly following
  # /etc/os-release PRETTY_NAME. This makes the boot menu stable even if
  # branding overlays change later.
  if command -v limine-update >/dev/null 2>&1 || command -v limine-mkinitcpio >/dev/null 2>&1 || [[ -f /etc/default/limine ]]; then
    # Before the rename, so the generator keeps updating the entry already there.
    sudo bash "${REPO_ROOT}/scripts/limine-snapper/mark-os-entry.sh"
    _limine_default_upsert "TARGET_OS_NAME" '"Mainstream OS\\"'
    # Off, because every entry this probe produced here was a dead one. It
    # reads this ESP only, so on a machine that just had its bootloader
    # replaced it re-advertises the systemd-boot we superseded, and it offers
    # $ESP/EFI/BOOT/BOOTX64.EFI as an "EFI fallback" that is Limine itself and
    # chainloads back into this menu. Another OS worth booting is registered by
    # hand with limine-entry-tool --add-efi, which is already how Windows
    # gets in.
    _limine_default_upsert "FIND_BOOTLOADERS" "no"
  fi
}

MKINITCPIO_SYSTEMD_HOOKS=(base systemd autodetect microcode kms modconf block keyboard sd-vconsole plymouth filesystems)

function _mkinitcpio_ensure_systemd_stack(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  sudo pacman -S --needed --noconfirm systemd plymouth
}

: "${MKINITCPIO_CONF:=/etc/mkinitcpio.conf}"

function _mkinitcpio_has(){
  local want="$1" h; shift
  for h in "$@"; do [[ "$h" == "$want" ]] && return 0; done
  return 1
}

function _mkinitcpio_convertible(){
  local h
  for h in "$@"; do
    case "$h" in
      base|udev|autodetect|microcode|modconf|kms|keyboard|keymap|consolefont|block|filesystems|fsck|plymouth|lvm2|mdadm_udev|btrfs|resume|usr) ;;
      *) return 1 ;;
    esac
  done
}

# Extra hooks such as sd-encrypt or lvm2 stay after the hook they followed. A busybox line
# with a hook that has no systemd form, such as encrypt, is kept as it is, plus plymouth.
function _mkinitcpio_target_hooks(){
  local -a cur=("$@") out=("${MKINITCPIO_SYSTEMD_HOOKS[@]}") conv=()
  local h prev="" i
  if (( ${#cur[@]} == 0 )); then printf '%s\n' "${out[@]}"; return; fi
  if ! _mkinitcpio_has systemd "${cur[@]}" && ! _mkinitcpio_convertible "${cur[@]}"; then
    for h in "${cur[@]}"; do
      printf '%s\n' "$h"
      [[ "$h" == udev ]] && ! _mkinitcpio_has plymouth "${cur[@]}" && echo plymouth
    done
    return 0
  fi
  for h in "${cur[@]}"; do
    case "$h" in
      udev) h=systemd ;;
      keymap|consolefont) h=sd-vconsole ;;
      usr|resume) continue ;;
    esac
    _mkinitcpio_has "$h" "${conv[@]}" || conv+=("$h")
  done
  for h in "${conv[@]}"; do
    if ! _mkinitcpio_has "$h" "${out[@]}"; then
      for i in "${!out[@]}"; do
        [[ "${out[$i]}" == "${prev:-base}" ]] && { out=("${out[@]:0:$((i + 1))}" "$h" "${out[@]:$((i + 1))}"); break; }
      done
    fi
    prev="$h"
  done
  printf '%s\n' "${out[@]}"
}

function _mkinitcpio_enforce_systemd_hooks(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  local conf="$MKINITCPIO_CONF" hook_line
  local -a cur target

  if [[ ! -f "$conf" ]]; then
    echo -e "${STY_YELLOW}[$0]: ${conf} not found, so the systemd initramfs hooks cannot be set.${STY_RST}"
    return 1
  fi

  mapfile -t cur < <(env -i bash --noprofile --norc -c 'source "$1" >/dev/null 2>&1; printf "%s\n" "${HOOKS[@]}"' _ "$conf" | grep .)
  mapfile -t target < <(_mkinitcpio_target_hooks "${cur[@]}")
  hook_line="HOOKS=(${target[*]})"

  if grep -qxF "$hook_line" "$conf"; then
    echo -e "${STY_BLUE}[$0]: mkinitcpio hooks already configured.${STY_RST}"
    return 0
  fi

  if grep -qE '^HOOKS=\([^)]*\)' "$conf"; then
    sudo sed -i -E "s|^HOOKS=\([^)]*\).*|${hook_line}|" "$conf"
  elif grep -qE '^HOOKS=\(' "$conf"; then
    echo -e "${STY_YELLOW}[$0]: HOOKS in ${conf} spans several lines, so it was left alone.${STY_RST}"
    return 0
  else
    printf '%s\n' "$hook_line" | sudo tee -a "$conf" > /dev/null
  fi
  echo -e "${STY_CYAN}[$0]: Set mkinitcpio hooks to: ${target[*]}${STY_RST}"
}

# Rebuild initramfs. On systems with limine-mkinitcpio-hook installed, prefers
# `limine-mkinitcpio` which regenerates both the initramfs AND /boot/limine.conf
# boot entries in one pass (and silences the "use limine-mkinitcpio instead"
# warning that plain `mkinitcpio -P` would emit). Falls back to `mkinitcpio -P`
# when the hook isn't installed.
function _initramfs_rebuild(){
  if [[ "${MAINSTREAM_DEFER_INITRAMFS:-0}" == 1 ]]; then
    _INITRAMFS_REBUILD_NEEDED=1
    return 0
  fi
  _mkinitcpio_ensure_systemd_stack || return 1
  _mkinitcpio_enforce_systemd_hooks || return 1
  if command -v limine-mkinitcpio >/dev/null 2>&1; then
    _limine_configure_generator_defaults || true
    echo -e "${STY_CYAN}[$0]: Running limine-mkinitcpio (rebuilds initramfs + limine boot entries)...${STY_RST}"
    sudo limine-mkinitcpio
  else
    echo -e "${STY_CYAN}[$0]: Running mkinitcpio -P...${STY_RST}"
    sudo mkinitcpio -P
  fi
}

function _mkinitcpio_clear_stock_splash(){
  # A UKI's static bitmap appears before Plymouth, independently of its theme.
  # Keep custom bitmap options and every other preset setting unchanged.
  sudo python3 - "${MKINITCPIO_PRESET_DIR:-/etc/mkinitcpio.d}" <<'PY'
from pathlib import Path
import re
import stat
import sys

for preset in Path(sys.argv[1]).glob('*.preset'):
    if preset.is_symlink() or not stat.S_ISREG(preset.stat().st_mode):
        continue
    original = preset.read_text()
    lines = []
    for line in original.splitlines(keepends=True):
        if re.match(r'^\s*\w+_options\s*=', line):
            line = re.sub(r'''--splash(?:=|\s+)/usr/share/systemd/bootctl/splash-arch\.bmp(?=[\s"']|$)''', '', line)
        lines.append(line)
    updated = ''.join(lines)
    if updated != original:
        preset.write_text(updated)
PY
}

function setup_plymouth(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: Plymouth setup is only supported on Arch Linux. Skipping.${STY_RST}"
    return 0
  fi
  echo -e "${STY_CYAN}[$0]: Installing Plymouth boot splash with Mainstream theme...${STY_RST}"
  # sudo pacman is NOPASSWD within this install window; --noconfirm suppresses
  # pacman's "Proceed with installation? [Y/n]" prompt
  if ! _mkinitcpio_ensure_systemd_stack; then
    echo -e "${STY_YELLOW}[$0]: systemd/Plymouth failed to install — boot splash and systemd initramfs hooks will be skipped.${STY_RST}"
    return 0
  fi
  # Deploy the Mainstream theme bundled in the repo. Overwrites any previously
  # installed copy so updates to assets/script flow through on reinstall.
  local theme_src="${REPO_ROOT}/sdata/plymouth/mainstream"
  local theme_dst="/usr/share/plymouth/themes/mainstream"
  if [[ -d "$theme_src" ]]; then
    sudo rm -rf "$theme_dst"
    sudo cp -r "$theme_src" "$theme_dst"
    sudo chown -R root:root "$theme_dst"
    sudo find "$theme_dst" -type d -exec chmod 755 {} +
    sudo find "$theme_dst" -type f -exec chmod 644 {} +
    echo -e "${STY_CYAN}[$0]: Installed Mainstream theme to ${theme_dst}${STY_RST}"
  else
    echo -e "${STY_YELLOW}[$0]: ${theme_src} not found — falling back to bgrt theme.${STY_RST}"
  fi
  # Non-interactive — writes to /etc/plymouth/plymouthd.conf
  if [[ -d "$theme_dst" ]]; then
    sudo plymouth-set-default-theme mainstream || return 1
  else
    sudo plymouth-set-default-theme bgrt || return 1
  fi
  _mkinitcpio_clear_stock_splash || return 1
  # Persist the desired boot flags in /etc/kernel/cmdline so future
  # limine-mkinitcpio regenerations keep the splash/silencing settings.
  echo -e "${STY_CYAN}[$0]: Ensuring the plymouth splash flags are in the managed kernel cmdline...${STY_RST}"
  cmdline_upsert quiet splash rd.udev.log_level=3 vt.global_cursor_default=0 consoleblank=0 nowatchdog nmi_watchdog=0
  # Quiet the journal's audit spam without disabling the audit subsystem (the old
  # audit=0 boot flag did the latter).
  x sudo systemctl mask systemd-journald-audit.socket || true

  # Rebuild initramfs so plymouth is active on next boot. On systems with
# limine-mkinitcpio-hook installed, this also regenerates /boot/limine.conf
# boot entries from /etc/kernel/cmdline, keeping everything in sync. When
# setup_gpu_autoconfig also runs, it rebuilds again after adding MODULES —
# that's a small cost for keeping plymouth working standalone.
  _initramfs_rebuild || return 1
  echo -e "${STY_GREEN}[$0]: Plymouth boot splash configured.${STY_RST}"
}

function setup_gpu_autoconfig(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: GPU autoconfig is only implemented for Arch Linux. Skipping.${STY_RST}"
    return 0
  fi
  if ! gpu_detect; then
    echo -e "${STY_YELLOW}[$0]: No GPU detected — skipping autoconfig.${STY_RST}"
    return 0
  fi
  echo -e "${STY_CYAN}[$0]: GPU autoconfig — Intel=$HAS_INTEL AMD=$HAS_AMD NVIDIA=$HAS_NVIDIA Hybrid=$IS_HYBRID${STY_RST}"
  gpu_apply_autoconfig
  if [ "$(mac_class)" != none ]; then
    mac_report
    if mac_needs_wl_driver; then
      # shellcheck disable=SC2046
      x sudo pacman -S --needed --noconfirm $(mac_wl_packages)
    fi
    local t2_packages
    t2_packages="$(mac_t2_packages)"
    # shellcheck disable=SC2086
    [[ -n "$t2_packages" ]] && x sudo pacman -S --needed --noconfirm $t2_packages
    if mac_needs_apple_firmware; then
      x sudo pacman -S --needed --noconfirm 7zip
      x sudo install -Dm755 "${REPO_ROOT}/sdata/mac/mainstream-mac-firmware" /usr/local/bin/mainstream-mac-firmware
      x sudo install -Dm644 "${REPO_ROOT}/sdata/mac/macrecovery.py" /usr/local/lib/mainstream-mac/macrecovery.py
      x sudo install -Dm644 "${REPO_ROOT}/sdata/mac/NOTICE" /usr/local/lib/mainstream-mac/NOTICE
      for f in "${REPO_ROOT}"/sdata/mac/LICENSE-*.txt; do
        x sudo install -Dm644 "$f" "/usr/local/lib/mainstream-mac/$(basename "$f")"
      done
      for f in "${REPO_ROOT}"/sdata/mac/asahi_firmware/*.py; do
        x sudo install -Dm644 "$f" "/usr/local/lib/mainstream-mac/asahi_firmware/$(basename "$f")"
      done
    fi
    mac_apply_autoconfig
    mac_fetch_firmware_now
  fi
  # Laptop quirks and the packages they name. The rebuild below covers their initramfs changes.
  local quirks="${REPO_ROOT}/sdata/dist-arch/mainstream-system/mainstream-hardware-quirks"
  local quirk_packages
  quirk_packages="$(bash "$quirks" --packages 2>/dev/null || true)"
  # shellcheck disable=SC2086
  [[ -n "$quirk_packages" ]] && x sudo pacman -S --needed --noconfirm $quirk_packages
  x sudo env MAINSTREAM_QUIRKS_DEFER_REBUILD=1 bash "$quirks"
  # A reason nobody can read is the same as no reason.
  flush_failures
  _initramfs_rebuild
}

# Apply dotfile-level GPU tweaks (NVIDIA Wayland env vars in hypr custom
# env.lua, dpms delays in hypridle.conf, AQ_DRM_DEVICES for hybrid NVIDIA).
# Separated from setup_gpu_autoconfig because these files only exist after
# 3.files.sh deploys dotfiles. Safe to call more than once — each insertion is
# idempotent and skips silently when the target file is missing.
function setup_gpu_hypr_tweaks(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then return 0; fi
  # Re-detect in case flags aren't set (when called from 3.files.sh directly).
  if [[ -z "${HAS_NVIDIA:-}" ]]; then
    gpu_detect >/dev/null 2>&1 || return 0
  fi
  local _env_lua="$HOME/.config/hypr/custom/env.lua"
  if [[ ! -f "$_env_lua" ]]; then
    echo -e "${STY_YELLOW}[$0]: $_env_lua not found — deferring hypr GPU tweaks until after dotfiles are deployed.${STY_RST}"
    return 0
  fi
  gpu_apply_hypr_tweaks "$HOME"
}

showfun setup_pacman_nopasswd
v setup_pacman_nopasswd

# Install the privileged helper the Quickshell Update panel invokes.
showfun setup_update_helper
v setup_update_helper

# Install the updatems dotfiles-refresh command (section 5 of the helper).
showfun setup_updatems
v setup_updatems

# Install the updatems-system root-context companion (section 5b).
showfun setup_updatems_system
v setup_updatems_system

showfun setup_pacman_keyring
v setup_pacman_keyring

# Defer redundant initramfs/UKI rebuilds across Limine, Plymouth, and GPU
# autoconfig into one consolidated rebuild once all three finish. Each helper
# still rebuilds immediately when called standalone (MAINSTREAM_DEFER_INITRAMFS unset).
MAINSTREAM_DEFER_INITRAMFS=1
_INITRAMFS_REBUILD_NEEDED=0

showfun setup_limine_snapper
v setup_limine_snapper

showfun setup_mainstream_kernel_default
v setup_mainstream_kernel_default

# setup_plymouth runs after setup_limine_snapper so /boot/limine.conf exists
# when we patch kernel_cmdline with splash/silencing args.
showfun setup_plymouth
v setup_plymouth

# setup_gpu_autoconfig runs after setup_plymouth so its cmdline additions
# accumulate on top of the plymouth/silencing args already in limine.conf, and
# the single consolidated initramfs rebuild below picks up Limine, Plymouth,
# GPU modules, and hardware quirks in one pass.
showfun setup_gpu_autoconfig
v setup_gpu_autoconfig

MAINSTREAM_DEFER_INITRAMFS=0
if [[ "${_INITRAMFS_REBUILD_NEEDED:-0}" == 1 ]]; then
  _INITRAMFS_REBUILD_NEEDED=0
  showfun _initramfs_rebuild
  v _initramfs_rebuild
fi

# SDDM + pixie-sddm theme
function setup_sddm_pixie(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: SDDM + pixie theme setup is only supported on Arch Linux. Skipping.${STY_RST}"
    return 0
  fi
  local p
  if $ask; then
    read -rp "Install SDDM with pixie theme? [y/N] " p
  else
    p=y
  fi
  if [[ "$p" =~ ^[Yy]$ ]]; then
    x sudo bash "${REPO_ROOT}/scripts/setup-sddm-pixie.sh"
  else
    echo -e "${STY_BLUE}[$0]: Skipping SDDM + pixie theme setup.${STY_RST}"
  fi
}
showfun setup_sddm_pixie
v setup_sddm_pixie

# Audio defaults — enable the units that the mainstream-audio package ships.
#
# The mainstream-audio package installs three files that fix the two most
# common audio failure modes on a fresh install:
#   * /etc/wireplumber/wireplumber.conf.d/51-disable-hdmi-default.conf
#     — lowers HDMI/DP sink priority below analog so WirePlumber's
#       default-picker doesn't silently route to a discrete GPU's HDA.
#   * /usr/lib/systemd/system/mainstream-audio-firstboot.service
#   * /usr/lib/mainstream/audio-firstboot
#     — first-boot oneshot: alsactl init for UCM-driven codec defaults,
#       unmute Master/Speaker/Headphone/PCM/Front, disable flaky Auto-Mute,
#       persist mixer state via alsactl store.
#
# See sdata/dist-arch/mainstream-audio/ for the sources. The package is
# pulled in earlier in the install loop (install-deps.sh) so all three
# files exist on disk by the time this runs.
#
# What this function does that the package can't: turn the units on. Arch
# packages don't auto-enable services on install, and we don't ship a
# /usr/lib/systemd/system-preset/ file because explicit enables are easier
# to reason about in two places (this script + the archiso install-dotfiles).
function setup_audio_defaults(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: audio defaults setup is currently Arch-only. Skipping.${STY_RST}"
    return 0
  fi

  if [[ ! -f /usr/lib/systemd/system/mainstream-audio-firstboot.service ]]; then
    echo -e "${STY_YELLOW}[$0]: mainstream-audio-firstboot.service not installed — is mainstream-audio package present? Skipping.${STY_RST}"
    return 0
  fi

  # alsa-restore / alsa-state are usually auto-enabled by alsa-utils'
  # upstream systemd preset; the explicit enable is a cheap safety net
  # against preset changes and is harmless if already on (|| true).
  x sudo systemctl enable mainstream-audio-firstboot.service \
    || echo -e "${STY_YELLOW}[$0]: Failed to enable mainstream-audio-firstboot.service${STY_RST}"
  x sudo systemctl enable alsa-restore.service 2>/dev/null || true
  x sudo systemctl enable alsa-state.service   2>/dev/null || true
}
showfun setup_audio_defaults
v setup_audio_defaults

# Brand /etc/os-release as Mainstream OS so the dots ./setup path matches the ISO
# (which ships a real /etc/os-release). Stock Arch symlinks /etc/os-release to the
# filesystem-owned /usr/lib/os-release; replace the symlink with a real override so
# /usr/lib/os-release stays untouched (no pacman conflicts on filesystem upgrades).
function setup_os_release_branding(){
  [[ "$OS_GROUP_ID" == "arch" ]] || { echo -e "${STY_YELLOW}[$0]: os-release branding is Arch-only. Skipping.${STY_RST}"; return 0; }
  echo -e "${STY_CYAN}[$0]: Branding /etc/os-release as Mainstream OS...${STY_RST}"
  sudo rm -f /etc/os-release
  x sudo tee /etc/os-release >/dev/null <<'EOF'
NAME="Mainstream OS"
PRETTY_NAME="Mainstream OS"
ID=arch
ID_LIKE=arch
BUILD_ID=rolling
ANSI_COLOR="38;2;0;141;195"
HOME_URL="https://mainstreamos.org/"
DOCUMENTATION_URL="https://mainstreamos.org/docs"
SUPPORT_URL="https://github.com/MainstreamOS/dots-hyprland/discussions"
BUG_REPORT_URL="https://github.com/MainstreamOS/dots-hyprland/issues"
PRIVACY_POLICY_URL="https://mainstreamos.org/privacy"
DONATE_URL="https://mainstreamos.org/docs#donate"
LOGO=mainstream-logo
EOF
}
showfun setup_os_release_branding
v setup_os_release_branding

# Printing: cups is socket-activated on the ISO (cups.service starts on the
# first print job), so enable cups.socket rather than the service. Guarded so it
# no-ops until mainstream-basic carries cups.
function setup_printing(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  pacman -Qq cups >/dev/null 2>&1 || { echo -e "${STY_YELLOW}[$0]: cups not installed — skipping printing setup.${STY_RST}"; return 0; }
  echo -e "${STY_CYAN}[$0]: Enabling cups.socket (print spooler on demand)...${STY_RST}"
  x sudo systemctl enable cups.socket
  # Most home printers are found over mDNS and answer to a .local name, which
  # nothing resolves until nss-mdns is named in nsswitch. The package installs
  # the resolver and stops there, so a printer the system can see advertised is
  # still one it cannot reach. Inserted before `dns` so ordinary lookups are
  # unchanged, and only when the entry is absent.
  if pacman -Qq nss-mdns >/dev/null 2>&1 && [[ -f /etc/nsswitch.conf ]] \
     && ! grep -q 'mdns_minimal' /etc/nsswitch.conf; then
    echo -e "${STY_CYAN}[$0]: Teaching nsswitch to resolve .local printer names...${STY_RST}"
    x sudo sed -i -E 's/^(hosts:.*[[:space:]])(dns)([[:space:]]|$)/\1mdns_minimal [NOTFOUND=return] \2\3/' /etc/nsswitch.conf
  fi
  # CUPS answers the first backend error by stopping the queue, and then goes on
  # accepting jobs into it without running them, so a single transient failure is
  # indistinguishable from a machine that cannot print and leaves nothing on
  # screen to say otherwise. retry-job keeps the queue enabled and the job
  # visible while it retries. This sets the default for queues created later;
  # queues that already exist keep whatever policy they were made with.
  if [[ -f /etc/cups/cupsd.conf ]] && ! sudo grep -q '^ErrorPolicy' /etc/cups/cupsd.conf; then
    echo -e "${STY_CYAN}[$0]: Setting CUPS queues to retry rather than stop on a backend error...${STY_RST}"
    x sudo tee -a /etc/cups/cupsd.conf >/dev/null <<'CUPSPOLICYEOF'

ErrorPolicy retry-job
JobRetryInterval 60
JobRetryLimit 5
CUPSPOLICYEOF
  fi
  # The queue maker, the printer-app unlock and the test-page hook are files
  # mainstream-system ships, so they arrive with the package rather than from
  # here: that is what puts them on a machine at the same moment ipp-usb
  # lands, whichever way the machine got there.
  #
  # Earlier revisions leaned on cups-browsed for the queue; its config gives
  # way to that queue maker. Only the config those revisions wrote is
  # removed: one a user authored themselves stays theirs.
  if [[ -f /etc/cups/cups-browsed.conf ]] \
     && [[ "$(md5sum /etc/cups/cups-browsed.conf | cut -d' ' -f1)" == "aacb6fd7ddcab1c2e8a3f726abf1d9bf" ]]; then
    x sudo rm -f /etc/cups/cups-browsed.conf
  fi
  # The test page the hook keeps pointed at the PDF sample is only swapped in
  # here for the install that is happening now; the hook itself covers every
  # cups upgrade after it.
  if [[ -f /usr/share/cups/data/default-testpage.pdf ]]; then
    x sudo cp /usr/share/cups/data/default-testpage.pdf /usr/share/cups/data/testprint
  fi
  # ipp-usb is installed but intentionally left disabled. Its udev rule starts it
  # only for a device advertising the IPP-over-USB interface (7/1/4), and udev
  # replays those add events at boot, so it covers both hotplug and an already
  # attached printer. Enabling the unit would take devices that belong on the
  # classic driver path along with it.
}
showfun setup_printing
v setup_printing

# Settings and the network panel need NetworkManager. Another manager may be what keeps this PC
# online while setup runs, so it isn't replaced here, and the end of setup says how to switch.
function setup_network_manager(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  systemctl cat NetworkManager.service >/dev/null 2>&1 || return 0
  ! systemctl is-enabled --quiet NetworkManager.service 2>/dev/null || return 0
  local units=(systemd-networkd.service iwd.service dhcpcd.service 'dhcpcd@*.service' connman.service
    'netctl@*.service' 'netctl-auto@*.service' 'netctl-ifplugd@*.service' 'wpa_supplicant@*.service')
  local others
  # Read both ways: the installer's chroot has no running units to list.
  others="$({ systemctl list-units --plain --no-legend --state=active "${units[@]}"
              systemctl list-unit-files --no-legend --state=enabled "${units[@]}"; } 2>/dev/null \
            | awk '{ sub(/\.service$/, "", $1); print $1 }' | sort -u | paste -sd ' ' -)" || others=""
  if [[ -z "$others" ]]; then
    echo -e "${STY_CYAN}[$0]: Turning on NetworkManager...${STY_RST}"
    # The dispatcher tells Sharing when the network changes.
    try sudo systemctl enable NetworkManager.service NetworkManager-dispatcher.service
    return 0
  fi
  MS_END_NOTES+=(
    "Wi-Fi in Settings needs NetworkManager, but your PC is using ${others// / and }."
    "To switch, run these commands, restart, and reconnect to Wi-Fi:"
  )
  for others in $others; do MS_END_NOTES+=("  sudo systemctl disable $others"); done
  MS_END_NOTES+=("  sudo systemctl enable NetworkManager NetworkManager-dispatcher")
}
showfun setup_network_manager
v setup_network_manager

# NetworkManager-wait-online delays boot until the network is up — a desktop
# doesn't need it (NM brings the network up asynchronously after login). Disable
# it to shave boot time. Best-effort: harmless if it isn't enabled.
function setup_network_wait(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  echo -e "${STY_CYAN}[$0]: Disabling NetworkManager-wait-online (boot speed)...${STY_RST}"
  try sudo systemctl disable NetworkManager-wait-online.service
}
showfun setup_network_wait
v setup_network_wait

# Raise the inotify watch limit so Quickshell's file watchers (config + style
# hot-reload, generated colors, wallpaper) don't hit the kernel default ceiling.
function setup_inotify_limits(){
  x sudo bash -c "printf 'fs.inotify.max_user_watches = 524288\nfs.inotify.max_user_instances = 512\n' > /etc/sysctl.d/99-mainstream-inotify.conf"
  [[ ${MS_INSTALL_OFFLINE:-0} == 1 ]] || try sudo sysctl --system >/dev/null 2>&1
}
showfun setup_inotify_limits
v setup_inotify_limits

# Compressed-RAM swap (zram) sized to RAM up to 32 GiB, plus the high swappiness
# it wants (zram pages are cheap to reclaim); mainstream-system ships the rest of
# the memory tuning. An existing zram-generator config is left alone.
function setup_zram_swap(){
  [[ "$OS_GROUP_ID" == "arch" ]] || return 0
  x sudo pacman -S --needed --noconfirm zram-generator
  if [[ ! -e /etc/systemd/zram-generator.conf && ! -d /etc/systemd/zram-generator.conf.d ]]; then
    x sudo bash -c "printf '[zram0]\nzram-size = min(ram, 32768)\ncompression-algorithm = zstd\n' > /etc/systemd/zram-generator.conf"
  fi
  x sudo bash -c "printf 'vm.swappiness = 180\n' > /etc/sysctl.d/99-mainstream-zram.conf"
  if [[ ${MS_INSTALL_OFFLINE:-0} != 1 ]]; then
    try sudo systemctl daemon-reload
    try sudo systemctl start systemd-zram-setup@zram0.service
    try sudo sysctl --system >/dev/null 2>&1
  fi
}
showfun setup_zram_swap
v setup_zram_swap

# Silence the hardware-watchdog banner systemd-shutdown prints at the end of
# every poweroff/reboot. The cmdline nowatchdog only disables the lockup
# detector, not the /dev/watchdog device systemd arms via RebootWatchdogSec;
# pin it off so nothing is armed and no banner is printed on the way down.
function setup_quiet_shutdown(){
  x sudo bash -c "mkdir -p /etc/systemd/system.conf.d && printf '[Manager]\nRebootWatchdogSec=0\n' > /etc/systemd/system.conf.d/50-mainstream-no-shutdown-watchdog.conf"
}
showfun setup_quiet_shutdown
v setup_quiet_shutdown

# mpris-hyprland: per-tab MPRIS bridge for Firefox- and Chromium-based browsers, without
# plasma-browser-integration's KDE chain. Flatpak browsers cannot see the package, so setup-browsers covers them.
function setup_mpris_hyprland(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then
    echo -e "${STY_YELLOW}[$0]: mpris-hyprland setup is currently Arch-only. Skipping.${STY_RST}"
    return 0
  fi
  # The [mainstream] prebuilt, as the ISO installs it; the source build needs the Rust toolchain.
  if pacman -Qq mpris-hyprland &>/dev/null; then
    echo -e "${STY_GREEN}[$0]: mpris-hyprland already installed — skipping.${STY_RST}"
  elif pacman -Si mpris-hyprland &>/dev/null && sudo pacman -S --needed --noconfirm mpris-hyprland; then
    echo -e "${STY_GREEN}[$0]: Installed prebuilt mpris-hyprland from [mainstream].${STY_RST}"
  else
    x bash "${REPO_ROOT}/scripts/setup-mpris-hyprland.sh" \
      || echo -e "${STY_YELLOW}[$0]: mpris-hyprland install hit an error — see above. Continuing with the rest of setup.${STY_RST}"
  fi
  if [[ -x /usr/lib/mpris-hyprland/setup-browsers ]]; then
    /usr/lib/mpris-hyprland/setup-browsers --user \
      || echo -e "${STY_YELLOW}[$0]: Media controls could not be set up for every Flatpak browser. Continuing with the rest of setup.${STY_RST}"
  fi
}
showfun setup_mpris_hyprland
v setup_mpris_hyprland

function setup_mainstream_system(){
  if [[ "$OS_GROUP_ID" != "arch" ]]; then return 0; fi
  if pacman -Qq mainstream-system &>/dev/null; then
    echo -e "${STY_GREEN}[$0]: mainstream-system already installed — skipping.${STY_RST}"
    return 0
  fi
  x sudo pacman -S --needed --noconfirm --overwrite '/usr/*' mainstream-system \
    || echo -e "${STY_YELLOW}[$0]: mainstream-system not available yet (repo may not carry it) — continuing.${STY_RST}"
}
showfun setup_mainstream_system
v setup_mainstream_system

showfun teardown_pacman_nopasswd
v teardown_pacman_nopasswd

showfun setup_gamescope
v setup_gamescope

# ./setup install shows these once the files step is done.
if [[ "${SUBCMD_NAME:-}" != install || "${SKIP_ALLFILES:-}" == true ]]; then ms_end_notes; fi
