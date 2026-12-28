# This script is meant to be sourced.
# It's not for directly running.

# A dependency only Mainstream's packages have leaves with them. These stay where the PC
# would be left unable to start, sign in, get online or open the person's apps.
keep_installed(){
  pacman -Qqd "$1" >/dev/null 2>&1 || return 0
  printf "${STY_CYAN}%s\n${STY_RST}" "$2"
  x sudo pacman -D --asexplicit "$1"
}
if sudo test -d /var/lib/sbctl/keys || sudo test -d /usr/share/secureboot/keys; then
  keep_installed sbctl "Keeping sbctl. It signs new kernels so your PC can start with Secure Boot enabled."
fi
# The login screen and the console refuse an account whose shell is gone.
for shell in zsh fish; do
  if getent passwd | grep -qE ":(/usr)?/bin/$shell\$"; then
    keep_installed "$shell" "Keeping $shell. It's the login shell for an account on your PC."
  fi
done
if systemctl is-enabled --quiet sddm.service 2>/dev/null && grep -qs '^CompositorCommand=.*start-hyprland' /etc/sddm.conf /etc/sddm.conf.d/*.conf; then
  keep_installed hyprland "Keeping Hyprland. Your PC's login screen won't start without it."
fi
if systemctl is-enabled --quiet NetworkManager.service 2>/dev/null; then
  keep_installed networkmanager "Keeping NetworkManager. It's how your PC connects to the network."
fi
if flatpak list --app --columns=application 2>/dev/null | grep -q .; then
  keep_installed flatpak "Keeping Flatpak. Apps installed with it can't open without it."
fi

for i in mainstream-{quickshell-git,audio,backlight,basic,bibata-modern-classic-bin,extras,system,gaming,welcome-installer,fonts-themes,gnome,hyprland,microtex-git,portal,python,screencapture,toolkit,widgets,assistance} plasma-browser-integration; do
  # Removing a package takes the dependencies only it needed, so a later name may already be gone.
  pacman -Qq "$i" >/dev/null 2>&1 || continue
  v sudo pacman -Rns $i
done
