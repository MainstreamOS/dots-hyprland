<div align="center">

![](https://img.shields.io/github/last-commit/MainstreamOS/dots-hyprland/mainstream?style=for-the-badge&color=8ad7eb&logo=git&logoColor=D9E0EE&labelColor=1E202B)
![](https://img.shields.io/github/repo-size/MainstreamOS/dots-hyprland?color=86dbce&label=SIZE&logo=protondrive&style=for-the-badge&logoColor=D9E0EE&labelColor=1E202B)
![](https://img.shields.io/badge/license-GPLv3-86dbd7?style=for-the-badge&labelColor=1E202B)
<a href="https://mainstreamos.org/docs"><img src="https://img.shields.io/badge/docs-mainstreamos.org-86dbc0?style=for-the-badge&labelColor=1E202B" alt="Documentation"></a>

</div>

<div align="center">
    <img src="assets/desktop.webp" alt="The Mainstream OS desktop">
</div>

Mainstream OS is a Linux operating system designed so you don't need to live in a terminal or tweak text configs just to get a fast, good-looking PC. Right from your first login, a guided Welcome app helps you pick your layout, style, and everyday tools with live previews—and you can switch between your desktop, your phone, and a controller-friendly gaming mode without fighting setup guides.

Underneath, it runs on Arch Linux and Hyprland, with the safety nets and visual Settings app most DIY setups leave out.

<p align="center">
  <a href="https://mainstreamos.org/download"><strong>Download the ISO</strong></a> ·
  <a href="https://mainstreamos.org/docs">Documentation</a> ·
  <a href="https://discord.gg/WJ3AUK5Aqd">Discord</a> ·
  <a href="#support-mainstream">Support Mainstream</a>
</p>

## Why use Mainstream OS?

### Easy to use for anyone

- **A guided installer and a self-check.** Boot from a USB stick and choose one of four setups: Default Apps, Customize Your Apps, Console Mode or OS Only. After an ISO install, Mainstream runs about a dozen checks on the finished system, saves a health report, and says so at first login if any check failed.
- **Settings for everything.** The Welcome app sets up your look, layout and apps in 20 languages, and one Settings app covers all customization, displays, Wi-Fi, updates, drives, keybinds and the rest. No terminal needed.
- **Safe to update.** ISO installs take a snapshot before every system update, and automatic updates can run on a schedule you set. See [Updates and recovery](#updates-and-recovery).

### Yours down to the pixel

Pick a wallpaper and its colors carry across the desktop, apps, terminal, folder icons, and both the login and lock screens. Pair that with Light or Dark mode and eight Material You color styles. Every other part of the desktop has its own page in Settings, so nothing ever needs a config file.

- **A Bar or a Dynamic Island.** Place the Bar on any edge in four shapes or split it into three floating islands, then drag widgets into groups. Prefer the Dynamic Island? It expands for media, weather, timers, notifications, calls, and texts. Drop files right onto either one to send them to nearby devices.
- **A Dock that fits right in.** Set it on any edge in four shapes, then tune the icon size and window indicators. Choose Bounce, Pulse, Pop, or Wobble for the launch animation, and Magnify, Bubble, or Glow for the hover effect. Right-click any app playing sound for its own volume and mute controls.
- **Solid, Frost, Glass, and more.** Switch the Bar, Dock, widgets, and windows between three surface styles, or save custom blur presets. Windows go even further with eleven blur styles, including refractive Acrylic glass, along with border gradients, shadows, and optional title bars.
- **Animations, icons, cursors, and fonts.** Pick one of five window animation profiles, from Expressive to Minimal, or add custom ones. Swap GTK app styles alongside icon and cursor themes. Set separate fonts for the interface, titles, numbers, code, and more, plus separate text sizes for the desktop and apps.
- **A desktop with depth.** Choose image wallpapers, video wallpapers, or slideshows with ten wallpaper transitions. Video pauses whenever a window goes fullscreen. Tuck a Digital, Cookie, or Pixel clock behind the wallpaper's foreground, then drag in widgets for weather, music with lyrics, a calendar, notes, timers, and more.
- **Corners, sidebars, and popups.** Pick what each hot corner opens, what each sidebar holds, and where notifications show up on the screen.
- **Themes that travel.** Bundle every tweak into one theme, from wallpaper and colors to the Bar or Island layout, Dock, widgets, window styles, fonts, and animations. Pair two themes for Day and Night, or share one as a single `.mtheme` file that leaves out pinned apps and local paths.

### A serious workflow, without babysitting windows

- **Four tiling layouts plus floating.** Skip dragging and resizing overlapping windows - arrange them automatically with Dwindle, Master, Scrolling or Monocle, or float freely. Keep tasks on separate virtual desktops (workspaces), each with its own layout you can switch anytime.
- **An overview that knows your layout.** Zoom out, drag windows between workspaces, and see scrolling columns past the screen edge. Minimized windows wait in a Scratchpad, and `Alt+Tab` shows live previews.
- **Shortcuts you record.** Press the keys you want in the keybind editor, choose what each touchpad swipe and pinch does, and set where an app opens in a graphical window rule editor.
- **A launcher that finds everything.** Apps, files, clipboard history and quick math (`=` followed by an expression), plus per-monitor wallpapers and scaling, and session restore.

### Built to game

Jump from your desktop straight into a full-screen, controller-ready Steam gaming session, then drop back out when you're finished. Pick **Desktop + Big Picture** (or **Desktop Gaming**) in Welcome, or choose **Console Mode** during installation. Once Big Picture mode is enabled, press `Ctrl+Super+G` anytime to open **Gaming Mode Setup** and switch whether your PC boots to your desktop or straight into Gaming Mode. Steam + Proton (for Windows games) and common controllers work out of the box, alongside optional Sunshine/Moonlight game streaming and extra VR headset support.

### Your phone, your files, your apps

- **Your phone, built in.** Connect Android or iPhone with guided setup. Bluetooth handles calls from either phone and notifications from iPhone. Android adds photo and file browsing, plus text replies with pictures, GIFs, reactions, and voice clips. Use privacy controls to hide notification previews and pause phone pop-ups while Discord or OBS is open.
- **Files to your phone, no cloud.** Drop files onto the Bar or Island, and LocalSend sends them to phones, tablets, and other computers on the same network, much like AirDrop.
- **Creator apps, one click away.** The Welcome app installs and sets up OBS Studio, DaVinci Resolve, and Blender.

### Built-in tools people usually hunt down five extra apps for

Skip installing extra screenshot utilities or color droppers:

- **Screen capture, recording & OCR:** Grab a region, mark up screenshots, record your screen, sample any color on screen, look up images, paste emoji right into apps, or copy text straight out of images and paused videos with built-in OCR.
- **Share only what you want on calls:** Share a single workspace in calls or OBS while keeping private windows on other workspaces out of sight.
- **Music & video sidebar:** Playback controls (including Flatpak browsers), synced lyrics, and album art in a side panel you can pop out into a window or pin to your Dock.
- **Devices & network sharing without guesswork:** Automatic IPP setup when you plug in a USB printer, Wi-Fi QR code sharing, a Disk Mounter that handles encrypted drives and network shares at login, and simple folder sharing that automatically locks back down when you leave trusted Wi-Fi.
- **Optional AI assistant:** Guided setup in Settings for models that run locally on your own PC or cloud accounts (including Claude, Codex, and Gemini).

[Explore the full feature guide](https://github.com/MainstreamOS/MainstreamOS.github.io/blob/main/FEATURES.md).

## Screenshots

<div align="center">
    <b>Windows that work your way</b>
    <br><br>
    <img src="assets/scrolling-overview.webp" width="100%" alt="Scrolling overview panning across workspaces">
</div>

<div align="center">
    <b>Make the whole desktop yours</b>
    <br><br>
    <img src="assets/theme-switching.webp" width="100%" alt="Switching between saved Material You themes">
</div>

<div align="center">
    <b>A desktop and a games console, in one</b>
    <br><br>
    <img src="assets/gaming-big-picture.webp" width="100%" alt="Big Picture gaming session">
</div>

| Workspace overview and launcher | Quick settings |
|:---:|:---:|
| <img src="assets/overview.webp" alt="Scrolling overview with launcher"> | <img src="assets/quick-settings.webp" alt="Quick settings page"> |
| **Display settings** | **Per-workspace layouts** |
| <img src="assets/display-settings.webp" alt="Display arrangement and modes"> | <img src="assets/layouts.webp" alt="Per-workspace layout switching"> |
| **Updates** | **Snapshot recovery** |
| <img src="assets/update.webp" alt="System update with automatic snapshot"> | <img src="assets/recovery.webp" alt="Snapshot rollback from Settings"> |
| **OBS Studio setup** | **DaVinci Resolve setup** |
| <img src="assets/obs.webp" alt="OBS with the default scene collection"> | <img src="assets/davinci-resolve.webp" alt="DaVinci Resolve on Mainstream OS"> |

## Install

- **Install as your OS (recommended)** - [Download the ISO](https://mainstreamos.org/download) for standard 64-bit Intel or AMD PCs, flash it to a USB drive, and boot from it to start the graphical installer (turn **Secure Boot** off in your PC's startup BIOS/UEFI menu first). From there you can install alongside Windows, turn on full-disk encryption, or pick your own drive layout.
- **Your first login** - You won't be left staring at an empty desktop: the Welcome app previews looks and apps as you choose them (including one-click DaVinci Resolve, OBS Studio, and Blender setup), supports English plus 19 translations, and finishes with a short animated tour. Whenever you want a shortcut list, press `Super` (the Windows or Command key) + `Tab`; `Super` + `T` opens a terminal if you ever want one.

See the [step-by-step install guides](https://mainstreamos.org/docs#install-iso) if you're flashing a USB drive for the first time.

### Already running Arch Linux, or installing from an Arch Linux USB?

Run as your normal user on an existing Arch install:

```bash
bash <(curl -fsSL https://mainstreamos.org/install.sh)
```

That opens the interactive profile selector (`Default`, `Custom`, `Gaming`, or `OS only`) and tracks the numbered releases used by the ISO and **Settings → Update**. Setup flags go after `--`; `--edge` and `--fresh` go before it:

```bash
bash <(curl -fsSL https://mainstreamos.org/install.sh) -- --profile os-only    # desktop only, without default apps
bash <(curl -fsSL https://mainstreamos.org/install.sh) -- --console            # gaming / console install
bash <(curl -fsSL https://mainstreamos.org/install.sh) -- --list-apps          # list optional apps for --apps
bash <(curl -fsSL https://mainstreamos.org/install.sh) -- --verbose            # confirm each command before it runs
bash <(curl -fsSL https://mainstreamos.org/install.sh) --edge                  # track the mainstream branch ahead of releases
bash <(curl -fsSL https://mainstreamos.org/install.sh) --fresh                 # full wizard from a stock Arch Linux USB (32 GiB+ disk)
```

See [all install script options](https://mainstreamos.org/docs#install-script).

## System requirements

Most 64-bit Intel or AMD laptops and desktops from the last 10–12 years will run Mainstream smoothly:

| Component | Minimum | Recommended |
| :--- | :--- | :--- |
| **Processor (CPU)** | 64-bit x86-64 dual-core (Intel Core 2 Duo / Core i3+, AMD Athlon 64 X2 / Ryzen 3+) | 64-bit quad-core or faster (Intel 8th Gen Core i5+, AMD Ryzen 5+) |
| **Memory (RAM)** | **4 GB RAM** (live installer & everyday use)<br>Actual use depends on apps and visual effects | **8 GB RAM** or more for smooth multi-tab browsing & multitasking |
| **Storage** | **25 GB** free space (32 GiB+ when using the Arch `--fresh` wizard) | **64 GB+** NVMe or SATA SSD |
| **Graphics (GPU)** | Most modern GPUs (Wayland / OpenGL 3.3 / GLES 3.0):<br>• **Intel**: HD Graphics 4000 or newer (2012+)<br>• **AMD**: Radeon HD 7000 / RX series (GCN 1.0+ with `amdgpu`)<br>• **NVIDIA**: GeForce GTX 16 series / RTX 20 series or newer | • **AMD / Intel**: Radeon RX 500+ / RX 5000+ or Intel Iris Xe / Arc<br>• **NVIDIA**: GeForce GTX 1660 / RTX 2060 or newer |
| **Display** | 1280×720 (720p) | 1920×1080 (1080p) or higher (fractional scaling supported) |
| **Boot & Firmware** | UEFI (64-bit) or Legacy BIOS (**Secure Boot turned off**) | UEFI (64-bit) |
| **Network** | Internet connection during setup & updates | Broadband internet connection |

> [!TIP]
> On an older laptop or want better battery life? Choose the **Solid** look in Welcome or Settings—it turns off live background blur so animations stay smooth and power use stays low.

## Updates and recovery

A new Mainstream version never means reinstalling. Everything rolls forward through **Settings → Update**:

- **One button for everything.** System packages from Arch and the signed [`[mainstream]`](https://github.com/MainstreamOS/packages) repository, Flatpaks and Snaps, and Mainstream's desktop update together.
- **A snapshot first.** Before updating, Mainstream checks the boot partition has room (with an option in **Settings → Storage** to grow a cramped EFI partition on supported layouts) and, on ISO installs, takes a snapshot. If an update goes wrong, boot the previous snapshot from the Limine boot menu, then restore it in **Settings → Recovery**. Snapshots don't include your personal files. **Repair Install** and **Repair Package Keys** fix the rest without a terminal.
- **Automatic updates, if you want them.** Turn them on in **Settings → Update** (it asks for your password once). They run twice a week at 3 AM by default, with an option for once a week. An hour before, a notice offers **Update now**, **Update in 3 hours** or **Skip this one**; the Bar and Dynamic Island show the update while it runs, and a notification says when it's done or if it failed.
- **Numbered releases.** The desktop, Settings and system helpers ship as `MAJOR.MINOR.PATCH` releases: a major release can migrate your config (automatically, during the update), a minor one adds features, and a patch fixes bugs. Each is listed in the [changelog](https://mainstreamos.org/docs#changelog).
- **Edge updates.** To test the `mainstream` branch ahead of releases, turn on **Settings → Update → Show advanced options → Edge updates** (or install with `--edge`). The same snapshots protect it.

ISO images, built from [MainstreamOS/archiso](https://github.com/MainstreamOS/archiso), carry current kernels, drivers, the installer and the latest release, so a fresh install starts up to date.

## Under the hood

This repository holds Mainstream's desktop: the Quickshell shell (Bar, Dynamic Island, Dock, overview, lock screen and Settings), the Hyprland configuration, and the `./setup` installer that `install.sh` runs. The rest of the system lives in sister repositories:

| Repository | What it holds |
| :--- | :--- |
| [dots-hyprland](https://github.com/MainstreamOS/dots-hyprland) | The desktop, Settings, Hyprland configuration and `./setup` (this repository) |
| [archiso](https://github.com/MainstreamOS/archiso) | The ISO builder and live session |
| [calamares](https://github.com/MainstreamOS/calamares) | The graphical installer |
| [packages](https://github.com/MainstreamOS/packages) | The signed, prebuilt `[mainstream]` package repository |
| [linux](https://github.com/MainstreamOS/linux) | The Mainstream kernels |
| [proton-mainstream](https://github.com/MainstreamOS/proton-mainstream) | Proton Mainstream |

Core pieces: [Hyprland](https://hypr.land) draws the windows, [Quickshell](https://quickshell.outfoxxed.me/) runs the desktop and Settings, and [Limine](https://github.com/Limine-Bootloader/Limine) with [Snapper](https://github.com/openSUSE/snapper) provides the boot menu and snapshot rollback.

## Get help

- [Discord](https://discord.gg/WJ3AUK5Aqd): live help and the community
- [Documentation](https://mainstreamos.org/docs): install guides, every Settings page, creative setup, and security details
- [Issues](https://github.com/MainstreamOS/dots-hyprland/issues) for bugs, and [Discussions](https://github.com/MainstreamOS/dots-hyprland/discussions) for questions and ideas
- [Security policy](SECURITY.md): supported versions, and how to report a security issue privately

## Contributing

Pull requests are welcome, and even a one-line fix counts. Deeper collaboration is just as welcome, whether on Mainstream itself or the upstream projects it builds on.

- **Translations.** Mainstream should feel native in languages well beyond English. [Open an issue](https://github.com/MainstreamOS/dots-hyprland/issues) saying which language you can help with; no git required.
- **Honest feedback.** Nobody working on Mainstream expects a free pass. If a decision feels off or something's broken, say so in Issues, Discussions or on [Discord](https://discord.gg/WJ3AUK5Aqd).

## Support Mainstream

Mainstream is free and stays that way. If it earned a place on your machine, any of these help:

- [GitHub Sponsors](https://github.com/sponsors/MainstreamOS): monthly or one-time, no platform cut
- [Ko-fi](https://ko-fi.com/mainstreamos): a one-off tip
- [Patreon](https://www.patreon.com/cw/MainstreamOS): a monthly membership

## Credits

Mainstream builds on and incorporates work from these open-source projects and people.

**Desktop and shell**

- [end-4](https://github.com/end-4) ([sponsor](https://github.com/sponsors/end-4)) for [illogical-impulse](https://github.com/end-4/dots-hyprland), where Mainstream's shell started. Fixes found here are offered back upstream.
- [@pctrade](https://github.com/pctrade) for [end4-pC](https://github.com/pctrade/end4-pC): most of the desktop widgets and the pixel clock, wallpaper transitions, sharp window previews, and the left sidebar's Media tab
- [@georgeglarson](https://github.com/georgeglarson) for [Rust Connect](https://github.com/georgeglarson/rust-connect), the starting point for Mainstream's phone integration
- [@outfoxxed](https://github.com/outfoxxed/) for [Quickshell](https://quickshell.outfoxxed.me/)
- [Hyprland](https://hypr.land) by [vaxry](https://github.com/vaxerski) ([Ko-fi](https://ko-fi.com/vaxry)), the compositor
- [@clsty](https://github.com/clsty) for the original install tooling, and [@midn8hustlr](https://github.com/midn8hustlr) for the color generation system
- [@InioX](https://github.com/InioX) for [Matugen](https://github.com/InioX/matugen) wallpaper colors
- [@yayuuu](https://github.com/yayuuu) for [Scroll Overview](https://github.com/yayuuu/hyprland-scroll-overview), the plugin behind the scrolling overview
- [@sanaruca](https://github.com/sanaruca) for the dock launch animations ([end-4/dots-hyprland#3553](https://github.com/end-4/dots-hyprland/issues/3553))
- [@BlueManCZ](https://github.com/BlueManCZ) for [hyprmod](https://github.com/BlueManCZ/hyprmod), the base of the Keybinds settings
- [KDE Connect](https://kdeconnect.kde.org) ([donate](https://kde.org/donate/)), the phone app and protocol, and [LocalSend](https://localsend.org), whose protocol powers device-to-device transfers

**Kernels and gaming**

- [BORE](https://github.com/firelzrd/bore-scheduler) by Masahito Suzuki ([Ko-fi](https://ko-fi.com/firelzrd)), the performance kernel's CPU scheduler
- [CachyOS](https://cachyos.org) ([Patreon](https://www.patreon.com/CachyOS)): performance patches and hardware fixes for the kernels, plus Proton-CachyOS features in Proton Mainstream
- [t2linux](https://github.com/t2linux/linux-t2-patches): kernel patches for Intel Macs with the Apple T2 chip
- [Omarchy](https://github.com/omacom/omarchy-pkgs): additional hardware fixes in the kernels
- [Asahi Linux](https://github.com/AsahiLinux/linux) ([sponsor](https://github.com/sponsors/AsahiLinux)): Apple hardware drivers in the kernels
- [Arch Linux](https://gitlab.archlinux.org/archlinux/packaging/packages/linux): the kernel, its configuration and packaging that the Mainstream kernels build on
- [GE-Proton](https://github.com/GloriousEggroll/proton-ge-custom) by GloriousEggroll ([Patreon](https://www.patreon.com/gloriouseggroll)), the base of Proton Mainstream, and Valve's [Proton](https://github.com/ValveSoftware/Proton) and [gamescope](https://github.com/ValveSoftware/gamescope), which Gaming Mode runs on

**Base system, installer, boot and look**

- [Arch Linux](https://archlinux.org) ([sponsor](https://github.com/sponsors/archlinux)): the base distribution and archiso
- The [Calamares](https://calamares.io) team for the installer framework
- [Limine](https://github.com/Limine-Bootloader/Limine), [Limine tools](https://gitlab.com/Zesko/limine-entry-tool) and [Snapper](https://github.com/openSUSE/snapper): the boot menu and snapshot rollback
- [@ful1e5](https://github.com/ful1e5) ([sponsor](https://github.com/sponsors/ful1e5)) for the [Bibata](https://github.com/ful1e5/Bibata_Cursor) cursor theme, [@xCaptaiN09](https://github.com/xCaptaiN09) for the [Pixie](https://github.com/xCaptaiN09/pixie-sddm) login theme, and the [Papirus Development Team](https://github.com/PapirusDevelopmentTeam/papirus-icon-theme) for the icon theme
- [Diolinux](https://github.com/Diolinux) for [PhotoGIMP](https://github.com/Diolinux/PhotoGIMP), which gives GIMP a Photoshop-style layout and shortcuts out of the box

The full project list, with sponsor links, also lives in **Settings → About**.

## License

Licensed under [GPL-3.0](../LICENSE). Forking, modifying and sharing are welcome under the terms of the license.
