#!/usr/bin/env python3
"""Measures disk use and frees space for the Settings Storage page.

scan             One JSON object per line as each result is ready, the last scan's first.
cleanups         The disks and what each cleanup would free, one JSON object per line.
list PATH        The entries of a folder inside Home with their sizes, as JSON.
large            The largest files in Home outside hidden folders and games, as JSON.
games            The games Steam, Heroic and Lutris installed, with their sizes, as JSON.
clean ID         Runs one of the cleanups scan offers.
trash PATH       Moves something inside Home to the Trash.
"""

import json
import os
import re
import shlex
import shutil
import sqlite3
import subprocess
import sys
import threading
import functools
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing, suppress
from pathlib import Path

HOME = Path.home()
CACHE = Path(os.environ.get("XDG_CACHE_HOME", HOME / ".cache"))
DATA = Path(os.environ.get("XDG_DATA_HOME", HOME / ".local/share"))
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config"))
LAST_SCAN = CACHE / "quickshell/user/generated/storage-scan.jsonl"
TRASH = DATA / "Trash"
COREDUMPS = Path("/var/lib/systemd/coredump")
KEPT_JOURNAL = 200 * 1024 * 1024
THUMBNAILS = [CACHE / "thumbnails"]
# Steam keeps its own per-game caches under steamapps/shadercache and manages them itself.
SHADER_CACHES = [CACHE / "mesa_shader_cache", CACHE / "mesa_shader_cache_db", CACHE / "nvidia/GLCache"]
TOOL_CACHES = [CACHE / name for name in ("yay", "paru", "uv", "pip", "pnpm", "go-build")] + [HOME / ".npm/_cacache"]
RESOLVE_CACHE = CACHE / "mainstream-resolve"
SHELL_CRASHES = CACHE / "quickshell/crashes"
APPLICATIONS = DATA / "applications"
# Where AppImages are kept by default. Mainstream OS places them in ~/AppImages by default.
APPIMAGE_DIRS = [
    HOME / "AppImages",
    HOME / "Applications",
    HOME / "Downloads",
    HOME / "Desktop",
    HOME / ".local/bin",
    HOME / "bin",
    HOME / ".local/share/AppImages",
    HOME / ".local/share/appimagekit",
    HOME / ".local/share/gearlever",
]
# Where launchers put games and Wine prefixes unless told otherwise: Lutris, Heroic and umu
# use ~/Games, Minigalaxy ~/GOG Games and Faugus ~/Faugus.
GAME_FOLDERS = [HOME / "Games", HOME / "Games/Heroic", HOME / "GOG Games", HOME / "Faugus"]
STEAM_ROOTS = [DATA / "Steam", HOME / ".steam/steam", HOME / ".steam/root",
               HOME / ".var/app/com.valvesoftware.Steam/.local/share/Steam",
               HOME / ".var/app/com.valvesoftware.Steam/data/Steam"]
HEROIC_ROOTS = [CONFIG / "heroic", HOME / ".var/app/com.heroicgameslauncher.hgl/config/heroic"]
LUTRIS_ROOTS = [(DATA / "lutris", CONFIG / "lutris"),
                (HOME / ".var/app/net.lutris.Lutris/data/lutris", HOME / ".var/app/net.lutris.Lutris/config/lutris")]
# The desktop entries each launcher installs as, so the page can tell whether it is still there.
LAUNCHER_APPS = {"Steam": ["steam", "com.valvesoftware.Steam"],
                 "Heroic": ["com.heroicgameslauncher.hgl", "heroic"],
                 "Lutris": ["net.lutris.Lutris"]}
# Steam installs Proton and its runtimes the way it installs games.
STEAM_TOOL = re.compile(r"^(Proton\b|Steam Linux Runtime|Steamworks Common Redistributables)", re.I)
VDF_TOKEN = re.compile(r'"((?:[^"\\]|\\.)*)"|([{}])')
# Lutris saves with PyYAML, which escapes anything beyond ASCII inside double quotes.
YAML_ESCAPE = re.compile(r"\\(x[0-9A-Fa-f]{2}|u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{8}|.)")
YAML_ESCAPES = {"0": "\0", "a": "\a", "b": "\b", "t": "\t", "n": "\n", "v": "\v", "f": "\f", "r": "\r",
                "e": "\x1b", "N": "\x85", "_": "\xa0", "L": "\u2028", "P": "\u2029"}
# mountinfo writes a space, tab, newline or backslash in a path as a three-digit octal escape.
MOUNT_ESCAPE = re.compile(rb"\\([0-3][0-7]{2})")
DESKTOP_KEYS = {"X-Mainstream-AppImage", "X-Gearlever-Location", "X-AppImage-Old-Exec", "Exec", "TryExec"}
# Folders a game's program often sits in, below the game's own folder.
PROGRAM_FOLDERS = {"bin", "bin32", "bin64", "binaries", "x64", "x86", "x86_64", "win32", "win64"}
LARGEST_FILES = 15
LARGEST_FILE_MIN = 100 * 1024 * 1024
ENV = {**os.environ, "LC_ALL": "C"}
# Filesystems that hold no files of the user's own.
PSEUDO = {"tmpfs", "devtmpfs", "squashfs", "overlay", "efivarfs", "autofs", "ramfs", "iso9660"}
# Where looking at a path can hang: an automount waiting to mount, a share whose server stopped answering,
# or a FUSE daemon (fuse.* types) that stalled. fuseblk, which ntfs-3g uses, reads a local drive.
HANGING = {"autofs", "nfs", "nfs4", "cifs", "smb3", "smbfs", "9p", "ceph", "glusterfs", "afs", "davfs", "fuse",
           "lustre", "ncpfs", "coda", "orangefs", "beegfs", "gpfs",
           # FUSE filesystems that reach over the network; local ones such as mergerfs or gocryptfs are fine.
           "fuse.sshfs", "fuse.rclone", "fuse.s3fs", "fuse.gcsfuse", "fuse.curlftpfs", "fuse.davfs2",
           "fuse.gvfsd-fuse", "fuse.kio-fuse", "fuse.onedriver", "fuse.goofys", "fuse.smbnetfs"}
# The folders xdg-user-dirs makes, by their name in user-dirs.dirs.
XDG_DEFAULTS = {"DESKTOP": "Desktop", "DOCUMENTS": "Documents", "DOWNLOAD": "Downloads", "MUSIC": "Music",
                "PICTURES": "Pictures", "PUBLICSHARE": "Public", "TEMPLATES": "Templates", "VIDEOS": "Videos"}


def run(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, errors="surrogateescape", env=ENV).stdout
    except OSError:
        return ""


def du(*paths, depth=None, every_file=False):
    """{path: bytes} for what du can read; a folder it can't read counts for what it could."""
    command = ["du", "-x", "-B1"]
    if depth is not None:
        command.append(f"--max-depth={depth}")
    if every_file:
        command.append("-a")
    found = [str(path) for path in paths if os.path.lexists(path)]
    if not found:
        return {}
    # A single du invocation remembers inodes across operands. NUL delimiters also
    # let a file name contain whitespace without changing the accounting.
    try:
        output = subprocess.run(
            [*command, "--null", "--files0-from=-"],
            input=b"".join(os.fsencode(path) + b"\0" for path in found),
            capture_output=True, env=ENV,
        ).stdout
    except OSError:
        return {}
    result = {}
    for line in output.split(b"\0"):
        size, _, path = line.partition(b"\t")
        if size.isdigit():
            result[os.fsdecode(path)] = int(size)
    return result


def size_of(paths):
    sizes = du(*paths)
    return sum(sizes.get(str(path), 0) for path in paths)


def parse_size(text):
    match = re.search(r"([\d.]+)\s*([KMGT]?)i?B?", text)
    if not match:
        return 0
    return round(float(match[1]) * 1024 ** " KMGT".index(match[2] or " "))


def mountinfo():
    """(mount, device, filesystem) of every mount, in the order the kernel lists them."""
    def unescape(field):
        return os.fsdecode(MOUNT_ESCAPE.sub(lambda match: bytes([int(match[1], 8)]), field))

    for line in Path("/proc/self/mountinfo").read_bytes().splitlines():
        left, _, right = line.partition(b" - ")
        fstype, device = right.split()[:2]
        yield unescape(left.split()[4]), unescape(device), os.fsdecode(fstype)


# Each command is a short run, so the mount table is read once.
@functools.cache
def mount_table():
    return tuple(mountinfo())


@functools.cache
def mounts():
    """(mount, device, filesystem) of every real filesystem, longest path first."""
    found = [(mount, device, fstype) for mount, device, fstype in mount_table()
             if fstype not in PSEUDO and device.startswith("/dev/") and not device.startswith("/dev/loop")]
    return tuple(sorted(found, key=lambda entry: len(entry[0]), reverse=True))


def mounts_in(folder):
    """Every mount point inside a folder, network ones included, read without touching any of them."""
    points = {Path(mount) for mount, _, _ in mount_table()}
    return {point for point in points if point != folder and point.is_relative_to(folder)}


def touchable(path):
    """Whether a path can be looked at without risking a hang, told from its text and mountinfo alone."""
    path = os.path.normpath(path)
    if not os.path.isabs(path):
        return False
    point, fstype = "", ""
    for mount, _, kind in mount_table():
        # A mount stacked on another at the same point, such as an automount once mounted, is listed after it.
        if len(mount) >= len(point) and (path == mount or path.startswith(mount.rstrip("/") + "/")):
            point, fstype = mount, kind
    return fstype not in HANGING


def device_of(path):
    for mount, device, _ in mounts():
        if str(path) == mount or str(path).startswith(mount.rstrip("/") + "/"):
            return device
    return ""


def disks():
    seen = {}
    for mount, device, fstype in mounts():
        # One filesystem mounted in several places shows once, at its shortest path.
        seen[device] = (mount, fstype)
    result = []
    for device, (mount, fstype) in seen.items():
        if mount == "/boot" or mount.startswith(("/boot/", "/efi")):
            continue
        try:
            stat = os.statvfs(mount)
        except OSError:
            continue
        total = stat.f_blocks * stat.f_frsize
        if total > 0:
            result.append({"kind": "disk", "mount": mount, "device": device, "fstype": fstype, "total": total,
                           "free": stat.f_bavail * stat.f_frsize, "used": total - stat.f_bfree * stat.f_frsize})
    return sorted(result, key=lambda disk: (disk["mount"] != "/", disk["mount"]))


def efi_info():
    """Use the system planner when available, with read-only usage as a fallback."""
    try:
        plan = json.loads(subprocess.check_output(
            ["/usr/local/bin/mainstream-efi-resize", "plan"],
            text=True, stderr=subprocess.DEVNULL, timeout=12,
        ))
        if isinstance(plan, dict) and plan.get("kind") == "efi":
            return plan
    except (OSError, subprocess.SubprocessError, ValueError):
        pass

    if not Path("/sys/firmware/efi").is_dir():
        return None
    mounted = {mount: device for mount, device, fstype in mounts() if fstype == "vfat"}
    for mount in ("/boot/efi", "/efi", "/boot"):
        device = mounted.get(mount)
        if not device:
            continue
        fields = run("lsblk", "-bdn", "-o", "PARTTYPE,SIZE", "--", device).split()
        if len(fields) != 2 or fields[0].lower() != "c12a7328-f81f-11d2-ba4b-00a0c93ec93b" or not fields[1].isdigit():
            continue
        try:
            stat = os.statvfs(mount)
        except OSError:
            continue
        return {"kind": "efi", "mount": mount, "device": device, "fstype": "vfat",
                "used": (stat.f_blocks - stat.f_bfree) * stat.f_frsize,
                "free": stat.f_bavail * stat.f_frsize, "total": stat.f_blocks * stat.f_frsize,
                "part_bytes": int(fields[1]), "resize_plans": [], "planner_available": False}
    return None


@functools.cache
def home_folders():
    """Home's own folders by their XDG name: each one user-dirs.dirs names, and the usual one for any it leaves out."""
    folders = {name: HOME / folder for name, folder in XDG_DEFAULTS.items()}
    try:
        for line in (CONFIG / "user-dirs.dirs").read_text(errors="surrogateescape").splitlines():
            match = re.match(r'XDG_(\w+)_DIR="(.*)"', line)
            if match:
                folders[match[1]] = Path(match[2].replace("$HOME", str(HOME)))
    except OSError:
        pass
    return folders


def user_folders():
    folders = home_folders()
    return {key: folders[name] for key, name in (("documents", "DOCUMENTS"), ("downloads", "DOWNLOAD"),
                                                 ("pictures", "PICTURES"), ("videos", "VIDEOS"), ("music", "MUSIC"))}


def is_appimage(path):
    """Whether a path is an AppImage file, by its name or by its header: ELF, then "AI" and type 1 or 2."""
    try:
        if not path.is_file() or path.is_symlink():
            return False
        if path.name.lower().endswith(".appimage"):
            return True
        with open(path, "rb") as file:
            head = file.read(11)
    except OSError:
        return False
    return head[:4] == b"\x7fELF" and head[8:11] in (b"AI\x01", b"AI\x02")


def appimages():
    """The AppImage files in Home: those the launcher starts, standard folders (~/AppImages, ~/Applications, etc.), and any in Home."""
    found = set()
    # du -x leaves drives mounted inside Home out of its sizes, so their AppImages stay out too,
    # and a network mount that stopped answering is never walked.
    elsewhere = mounts_in(HOME)

    def on_home_drive(path):
        return not any(path.is_relative_to(point) for point in elsewhere)

    def add(candidate):
        if candidate.is_relative_to(HOME) and on_home_drive(candidate) and is_appimage(candidate):
            found.add(candidate)

    # 1. Launcher desktop entries across user, system, and flatpak locations
    desktop_dirs = [
        APPLICATIONS,
        Path("/usr/share/applications"),
        Path("/usr/local/share/applications"),
        *HOME.glob(".var/app/*/data/applications"),
    ]
    for folder in desktop_dirs:
        for entry in folder.glob("*.desktop"):
            try:
                lines = entry.read_text(errors="ignore").splitlines()
            except OSError:
                continue
            for line in lines:
                key, _, value = line.strip().partition("=")
                if key not in DESKTOP_KEYS:
                    continue
                try:
                    words = shlex.split(value)
                except ValueError:
                    words = value.split()
                for word in words:
                    word = word.strip("\"'")
                    if word.startswith(("/", "~")):
                        add(Path(os.path.expanduser(word)))

    # 2. Designated and common AppImage folders (including ~/AppImages)
    for folder in APPIMAGE_DIRS:
        if not on_home_drive(folder):
            continue
        for where, dirs, names in os.walk(folder):
            if len(Path(where).relative_to(folder).parts) > 3:
                dirs.clear()
                continue
            dirs[:] = [name for name in dirs if on_home_drive(Path(where, name))]
            for name in names:
                add(Path(where, name))

    # 3. Fast depth-limited search across Home for any *.appimage outside cache/trash/git
    home_str = str(HOME)
    output = run("find", home_str, "-xdev", "-maxdepth", "4",
                 "(", "-path", f"{home_str}/.cache", "-o",
                      "-path", f"{home_str}/.local/share/Trash", "-o",
                      "-path", f"{home_str}/.git", ")", "-prune",
                 "-o", "-type", "f", "-iname", "*.appimage", "-print")
    for line in output.splitlines():
        line = line.strip()
        if line:
            add(Path(line))

    return sorted(found)


def usage():
    """What fills the disk: Home and the system's folders, measured side by side."""
    with ThreadPoolExecutor(max_workers=1) as pool:
        system = pool.submit(du, "/usr", "/opt", "/var/lib/flatpak")
        yield from home_usage(include_browse=True)
        system = system.result()
    yield {"kind": "usage", "id": "apps", "size": system.get("/usr", 0) + system.get("/opt", 0), "path": "",
           "device": device_of("/usr")}
    # Flatpak's system apps usually sit beside the user's, and a split /home splits them too.
    yield {"kind": "usage", "id": "flatpakSystem", "size": system.get("/var/lib/flatpak", 0), "path": "",
           "device": device_of("/var/lib/flatpak")}


def home_usage(include_browse=False):
    """What fills Home. It is measured once, a few levels deep, and read from for its parts."""
    # Attribute AppImage inodes before walking Home so du also excludes any hard links
    # to them from the directory totals, regardless of which folder is visited first.
    images = appimages()
    home = du(*images, HOME, depth=3)
    folders = user_folders()
    parts = {key: [path] for key, path in folders.items()}
    # Steam libraries elsewhere in Home, such as ~/SteamLibrary, hold games too.
    parts["games"] = [DATA / "Steam", HOME / ".steam/steam", HOME / ".var/app/com.valvesoftware.Steam", *GAME_FOLDERS,
                      *steam_libraries(HOME)]
    parts["cache"] = [CACHE]
    parts["trash"] = [TRASH]
    parts["flatpak"] = [DATA / "flatpak"]
    # Each folder is counted once. A symlink such as ~/.steam/steam would count what its target
    # already did, a folder set to Home itself is how a user folder is turned off, and a folder
    # named twice or inside another's counts only where it is named first or most closely.
    counted = []
    for key, paths in parts.items():
        for path in paths:
            if (not path.is_symlink() and str(path) in home and path.is_relative_to(HOME) and path != HOME
                    and all(path != other for other, _ in counted)):
                counted.append((path, key))
    sizes = {key: 0 for key in parts}
    for path, key in counted:
        inside = [other for other, _ in counted if other != path and other.is_relative_to(path)]
        nearest = [other for other in inside if not any(other != mid and other.is_relative_to(mid) for mid in inside)]
        sizes[key] += max(0, home[str(path)] - sum(home[str(other)] for other in nearest))
    other_home = max(0, home.get(str(HOME), 0) - sum(sizes.values()))
    kept = [image for image in images if str(image) in home]
    sizes["appimages"] = sum(home[str(image)] for image in kept)
    # The page leaves an empty part out, so the folder only matters once there are AppImages.
    folder = HOME / "AppImages"
    if kept and not any(image.is_relative_to(folder) for image in kept):
        folder = Counter(image.parent for image in kept).most_common(1)[0][0]
    parts["appimages"] = [folder]
    sizes["otherHome"] = other_home
    home_device = device_of(HOME)
    for key, size in sizes.items():
        paths = parts.get(key, [HOME])
        path = next((path for path in paths if path.exists()), paths[0])
        yield {"kind": "usage", "id": key, "size": size, "path": str(path), "device": home_device}
    if include_browse:
        browse_home = _home_browse_from_du(home)
        if browse_home is not None:
            yield browse_home


def _home_browse_from_du(home_du):
    """Derive top-level ~ browse entries from home_usage()'s du walk without a second Home traversal."""
    entries = []
    home_str = str(HOME)
    try:
        with os.scandir(HOME) as it:
            for entry in it:
                path_str = entry.path
                if not is_text(path_str):
                    continue
                is_dir = entry.is_dir(follow_symlinks=False)
                if path_str in home_du:
                    size = home_du[path_str]
                elif is_dir:
                    continue
                else:
                    try:
                        size = entry.stat(follow_symlinks=False).st_blocks * 512
                    except OSError:
                        continue
                entries.append({
                    "name": entry.name,
                    "path": path_str,
                    "size": size,
                    "folder": is_dir,
                    "protected": is_protected(Path(path_str)),
                })
    except OSError:
        return None
    entries.sort(key=lambda entry: entry["size"], reverse=True)
    return {"kind": "browseHome", "path": home_str, "size": home_du.get(home_str, 0), "entries": entries}


def orphans():
    return run("pacman", "-Qdttq").split()


def unused_flatpaks():
    if not shutil.which("flatpak"):
        return []
    try:
        output = subprocess.run(["flatpak", "uninstall", "--unused"], input="n\n", capture_output=True, text=True, env=ENV).stdout
    except OSError:
        return []
    return re.findall(r"^\s*\d+\.\s+(\S+)", output, re.M)


def resolve_installing():
    for cmdline in Path("/proc").glob("[0-9]*/cmdline"):
        try:
            args = cmdline.read_bytes().split(b"\0")
        except OSError:
            continue
        # The installer runs through its shebang: the shell first, then the script.
        if len(args) > 1 and os.path.basename(args[0]) in (b"bash", b"sh") \
                and os.path.basename(args[1]) == b"install-davinci-resolve":
            return True
    return False


def resolve_leftovers():
    """What the DaVinci Resolve installer leaves behind: kept packages, a download, failed builds."""
    return [*RESOLVE_CACHE.glob("packages/*.pkg.tar.zst"), *RESOLVE_CACHE.glob("DaVinci_Resolve*_Linux.zip"),
            *RESOLVE_CACHE.glob("build.??????")]


def resolve_files():
    # A running install is still using its download and build folder.
    return [] if resolve_installing() else resolve_leftovers()


def crash_reports():
    """The shell's and Hyprland's own crash reports; they hold logs, including notification text."""
    return [*SHELL_CRASHES.glob("*"), *(CACHE / "hyprland").glob("hyprlandCrashReport*.txt")]


def _clean_trash():
    return {"kind": "clean", "id": "trash", "size": size_of([TRASH]), "items": []}


def _clean_packages():
    match = re.search(r"disk space saved: ([\d.]+ \w+)", run("paccache", "-dk1"))
    return {"kind": "clean", "id": "packages", "size": parse_size(match[1]) if match else 0, "items": []}


def _clean_tool_caches():
    return {"kind": "clean", "id": "toolCaches", "size": size_of(TOOL_CACHES), "items": []}


def _clean_resolve():
    files = resolve_files()
    kept = [path for path in files if path.parent == RESOLVE_CACHE / "packages"]
    sizes = du(*files)
    return {"kind": "clean", "id": "resolve", "size": sum(sizes.get(str(path), 0) for path in files),
            "kept": sum(sizes.get(str(path), 0) for path in kept), "items": []}


def _clean_shaders():
    shaders = size_of(SHADER_CACHES)
    return {"kind": "clean", "id": "shaderCaches", "size": shaders, "kept": shaders, "items": []}


def _clean_thumbnails():
    return {"kind": "clean", "id": "thumbnails", "size": size_of(THUMBNAILS), "items": []}


def _clean_logs():
    match = re.search(r"take up ([\d.]+\s*\w+)", run("journalctl", "--disk-usage"))
    journal = parse_size(match[1]) if match else 0
    return {"kind": "clean", "id": "logs", "size": max(0, journal - KEPT_JOURNAL), "items": []}


def _clean_coredumps():
    return {"kind": "clean", "id": "coredumps", "size": size_of([COREDUMPS, *crash_reports()]), "items": []}


def _clean_orphans():
    names = orphans()
    size = 0
    if names:
        for line in run("pacman", "-Qi", *names).splitlines():
            if line.startswith("Installed Size"):
                size += parse_size(line.split(":", 1)[1])
    return {"kind": "clean", "id": "orphans", "size": size, "items": names}


def _clean_flatpaks():
    return {"kind": "clean", "id": "flatpaks", "size": 0, "items": unused_flatpaks()}


def cleanups():
    probes = (
        _clean_trash,
        _clean_packages,
        _clean_tool_caches,
        _clean_resolve,
        _clean_shaders,
        _clean_thumbnails,
        _clean_logs,
        _clean_coredumps,
        _clean_orphans,
        _clean_flatpaks,
    )
    with ThreadPoolExecutor(max_workers=6) as pool:
        futures = [pool.submit(probe) for probe in probes]
        for future in futures:
            yield future.result()


def scan():
    # The EFI result is written from the pool's thread, so a lock keeps lines whole.
    lock = threading.Lock()

    def write(line):
        with lock:
            print(line, flush=True)

    def emit(entry):
        write(json.dumps(entry))

    def show_efi(future):
        if efi := future.result():
            emit(efi)

    # The EFI planner can take up to 12 seconds, so it runs alongside the rest and shows the moment it's done.
    with ThreadPoolExecutor(max_workers=1) as pool:
        pool.submit(efi_info).add_done_callback(show_efi)
        for disk in disks():
            emit(disk)
        try:
            for line in LAST_SCAN.read_text().splitlines():
                write(line)
        except OSError:
            pass
        emit({"kind": "cached"})
        fresh = []
        # Cleanups come first: they are quick, while measuring Home takes the longest.
        for source in (cleanups, usage):
            for entry in source():
                fresh.append(entry)
                emit(entry)
    LAST_SCAN.parent.mkdir(parents=True, exist_ok=True)
    tmp = LAST_SCAN.with_suffix(".tmp")
    tmp.write_text("".join(json.dumps(entry) + "\n" for entry in fresh))
    tmp.replace(LAST_SCAN)


def scan_cleanups():
    """Disks and what each cleanup would free, without measuring Home or replacing the saved scan."""
    for entry in (*disks(), *cleanups()):
        print(json.dumps(entry), flush=True)


def inside_home(path):
    resolved = Path(path).absolute()
    return resolved if resolved.is_relative_to(HOME) and ".." not in resolved.parts else None


def list_folder(path):
    folder = inside_home(path)
    if folder is None or not folder.is_dir():
        sys.exit("That folder is not inside Home.")
    sizes = du(folder, depth=1, every_file=True)
    entries = []
    for entry, size in sizes.items():
        item = Path(entry)
        if item == folder or not is_text(entry):
            continue
        entries.append({"name": item.name, "path": entry, "size": size,
                        "folder": item.is_dir() and not item.is_symlink(), "protected": is_protected(item)})
    entries.sort(key=lambda entry: entry["size"], reverse=True)
    print(json.dumps({"path": str(folder), "size": sizes.get(str(folder), 0), "entries": entries}))


def is_text(path):
    """Whether a path is valid UTF-8. The page gets paths as text, so it can't name any other path back."""
    try:
        path.encode("utf-8")
    except UnicodeEncodeError:
        return False
    return True


def is_protected(path):
    """Home's hidden folders hold what apps need to run, and Home's own folders are expected to be there."""
    return path == HOME or (path.parent == HOME and (path.name.startswith(".") or path in home_folders().values()))


def large():
    output = run("find", str(HOME), "-xdev", "(", "-name", ".*", "-prune", ")", "-o", "-type", "f",
                 "-size", f"+{LARGEST_FILE_MIN}c", "-printf", "%b\t%p\n")
    # A game's files are the game's: deleting one breaks it, so they stay out of this list.
    # find stays on Home's drive, so nothing outside Home needs looking at.
    places = [*(Path(os.path.realpath(library / "steamapps")) for library in steam_libraries(HOME)),
              *game_paths(installed_games(HOME))]
    prefixes = {}

    def in_game(path):
        real = Path(os.path.realpath(path))
        if any(real.is_relative_to(place) for place in places):
            return True
        # A folder inside a games folder is listed as a game, while a file left loose there is not.
        if any(real.is_relative_to(root) and real.parent != root for root in GAME_FOLDERS):
            return True
        for folder in Path(path).parents:
            if folder == HOME or not folder.is_relative_to(HOME):
                break
            if folder not in prefixes:
                prefixes[folder] = is_wine_prefix(folder)
            if prefixes[folder]:
                return True
        return False

    files = []
    for line in output.splitlines():
        blocks, _, path = line.partition("\t")
        if blocks.isdigit() and is_text(path) and not in_game(path):
            files.append({"name": os.path.basename(path), "path": path, "size": int(blocks) * 512,
                          "folder": False, "protected": False})
    files.sort(key=lambda entry: entry["size"], reverse=True)
    print(json.dumps({"entries": files[:LARGEST_FILES]}))


def read_json(path):
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return None


@functools.cache
def read_vdf(path):
    """A text VDF or ACF file as nested dicts with lowercase keys, or {} when it can't be read."""
    try:
        text = Path(path).read_text(errors="replace")
    except OSError:
        return {}
    stack, key = [{}], None
    for quoted, brace in VDF_TOKEN.findall(re.sub(r"^\s*//.*$", "", text, flags=re.M)):
        if brace == "{":
            child = {}
            if key is not None:
                stack[-1][key] = child
            stack.append(child)
            key = None
        elif brace == "}":
            if len(stack) > 1:
                stack.pop()
            key = None
        elif key is None:
            key = re.sub(r"\\(.)", r"\1", quoted).lower()
        else:
            stack[-1][key] = re.sub(r"\\(.)", r"\1", quoted)
            key = None
    return stack[0]


def field(record, key, kind=str):
    """record[key] when it is of that kind, or an empty one: what other programs write can hold anything."""
    value = record.get(key) if isinstance(record, dict) else None
    return value if isinstance(value, kind) else kind()


def yaml_value(pieces):
    """A YAML value from its lines, as PyYAML writes one."""
    text = pieces[0]
    for piece in pieces[1:]:
        # An odd run of backslashes at the end of a double-quoted line joins the next line directly.
        trailing = len(text) - len(text.rstrip("\\"))
        text = text[:-1] + piece if text.startswith('"') and trailing % 2 else f"{text} {piece}"
    if len(text) > 1 and text[0] == text[-1] == '"':
        return YAML_ESCAPE.sub(lambda match: chr(int(match[1][1:], 16)) if len(match[1]) > 1
                               else YAML_ESCAPES.get(match[1], match[1]), text[1:-1])
    if len(text) > 1 and text[0] == text[-1] == "'":
        return text[1:-1].replace("''", "'")
    return text


def lutris_game_block(path):
    """The game section of a Lutris game's YAML, read without a YAML library."""
    found, inside, last = {}, False, None
    try:
        lines = Path(path).read_text(errors="replace").splitlines()
    except OSError:
        return {}
    for line in lines:
        if not line.strip():
            continue
        if not line.startswith(" "):
            inside, last = line.rstrip() == "game:", None
            continue
        match = re.match(r"^  (\w+):\s*(.*)$", line) if inside else None
        if match:
            last = match[1]
            found[last] = [match[2].strip()]
        elif inside and last and line.startswith("    "):
            found[last].append(line.strip())
    return {key: yaml_value(pieces) for key, pieces in found.items()}


def is_wine_prefix(folder):
    return (folder / "drive_c").is_dir() and any((folder / name).is_file() for name in ("user.reg", "system.reg"))


def is_shared_folder(path):
    """Home, its everyday folders and the folders apps and games are kept in hold more than one thing."""
    if path.is_relative_to(HOME):
        return (path == HOME or path in home_folders().values() or path in APPIMAGE_DIRS or path in GAME_FOLDERS
                or any(str(path) == mount for mount, _, _ in mounts()))
    drive = next((Path(mount) for mount, _, _ in mounts() if path.is_relative_to(mount)), None)
    return drive is None or drive == Path("/") or path == drive


def game_folder(executable):
    """The folder a game lives in, from where its program is, or None when that folder holds more than the game."""
    folder = Path(executable).parent
    # A program inside a Wine prefix, a store launcher's game for one, belongs to that prefix.
    for parent in (folder, *folder.parents):
        if parent == HOME or len(parent.parts) < 3:
            break
        if is_wine_prefix(parent):
            return parent
    roots = [root for root in GAME_FOLDERS if folder != root and folder.is_relative_to(root)]
    if roots:
        root = max(roots, key=lambda root: len(root.parts))
        folder = root / folder.relative_to(root).parts[0]
    else:
        while folder.name.lower() in PROGRAM_FOLDERS:
            folder = folder.parent
    return None if is_shared_folder(folder) else folder


def library_contentid(folder):
    return field(field(read_vdf(folder / "libraryfolder.vdf"), "libraryfolder", dict), "contentid")


@functools.cache
def steam_libraries(inside=None):
    """Every Steam library Steam lists, found again when its drive is mounted somewhere new."""
    found, known = [], set()

    def add(path):
        if inside is not None and not Path(path).is_relative_to(inside) or not touchable(path):
            return
        real = Path(os.path.realpath(path))
        if real not in found and (real / "steamapps").is_dir():
            found.append(real)

    for root in STEAM_ROOTS:
        add(root)
        for listing in (root / "steamapps/libraryfolders.vdf", root / "config/libraryfolders.vdf"):
            for entry in field(read_vdf(listing), "libraryfolders", dict).values():
                # Steam's older list gives each library's path on its own.
                path = field(entry, "path") if isinstance(entry, dict) else entry
                if contentid := field(entry, "contentid"):
                    known.add(contentid)
                if isinstance(path, str) and path:
                    add(path)
    if inside is None and known:
        # Steam's list keeps the path a drive had, so a drive mounted elsewhere is found by its library's id.
        for mount, _, _ in mounts():
            for folder in (Path(mount), Path(mount) / "SteamLibrary"):
                if touchable(folder) and library_contentid(folder) in known:
                    add(folder)
    return tuple(found)


def steam_games(inside=None):
    for library in steam_libraries(inside):
        apps = library / "steamapps"
        for manifest in sorted(apps.glob("appmanifest_*.acf")):
            state = field(read_vdf(manifest), "appstate", dict)
            appid, name, installdir = field(state, "appid"), field(state, "name"), field(state, "installdir")
            folder = apps / "common" / installdir
            if (not appid.isdigit() or not installdir or Path(installdir).name != installdir or not folder.is_dir()
                    or STEAM_TOOL.match(name) or (folder / "toolmanifest.vdf").is_file()):
                continue
            yield {"name": name or installdir, "launcher": "Steam", "path": folder,
                   "extra": [apps / "compatdata" / appid, apps / "shadercache" / appid, apps / "workshop/content" / appid],
                   "icon": f"steam_icon_{appid}", "url": f"steam://nav/games/details/{appid}"}


def heroic_games(inside=None):
    for root in HEROIC_ROOTS:
        records = []
        for name in ("installed.json", "third-party-installed.json"):
            data = read_json(root / "legendaryConfig/legendary" / name)
            if isinstance(data, dict):
                records += [(app, field(info, "title"), field(info, "install_path"))
                            for app, info in data.items() if isinstance(info, dict) and not info.get("is_dlc")]
        data = read_json(root / "gog_store/installed.json")
        records += [(field(info, "appName"), field(info, "title"), field(info, "install_path"))
                    for info in field(data, "installed", list) if isinstance(info, dict) and not info.get("is_dlc")]
        data = read_json(root / "nile_config/nile/installed.json")
        if isinstance(data, list):
            records += [(field(info, "id"), field(info, "title"), field(info, "path")) for info in data]
        for info in field(read_json(root / "sideload_apps/library.json"), "games", list):
            executable = field(field(info, "install", dict), "executable")
            folder = game_folder(executable) if os.path.isabs(executable) and touchable(executable) else None
            if folder:
                records.append((field(info, "app_name"), field(info, "title"), str(folder)))
        for app, title, path in records:
            if (not app or not os.path.isabs(path) or inside is not None and not Path(path).is_relative_to(inside)
                    or not touchable(path) or not os.path.isdir(path)):
                continue
            prefix = field(field(read_json(root / "GamesConfig" / f"{app}.json"), app, dict), "winePrefix")
            yield {"name": title or Path(path).name, "launcher": "Heroic", "path": Path(path),
                   "extra": [Path(prefix)] if os.path.isabs(prefix) and touchable(prefix) else [],
                   "icon": "", "url": ""}


def lutris_games(inside=None):
    for data, config in LUTRIS_ROOTS:
        database = data / "pga.db"
        if not database.is_file():
            continue
        try:
            with closing(sqlite3.connect(f"{database.as_uri()}?mode=ro", uri=True)) as connection:
                rows = connection.execute(
                    "SELECT name, slug, directory, configpath FROM games WHERE installed = 1").fetchall()
        except sqlite3.Error:
            continue
        for name, slug, directory, configpath in rows:
            block = next((lutris_game_block(folder / "games" / f"{configpath}.yml") for folder in (config, data)
                          if configpath and (folder / "games" / f"{configpath}.yml").is_file()), {})
            executable = block.get("exe", "")
            # An empty directory means the game lives where its program is.
            if directory:
                path = Path(directory)
            elif os.path.isabs(executable) and touchable(executable):
                path = game_folder(executable)
            else:
                continue
            if (not path or inside is not None and not path.is_relative_to(inside) or not touchable(path)
                    or not path.is_dir()):
                continue
            prefix = block.get("prefix", "")
            yield {"name": name or path.name, "launcher": "Lutris", "path": path,
                   "extra": [Path(prefix)] if os.path.isabs(prefix) and touchable(prefix) else [],
                   "icon": f"lutris_{slug}" if slug else "", "url": ""}


def installed_games(inside=None):
    """What the launchers say is installed and is still there, each game once."""
    found, seen = [], set()
    for game in (*steam_games(inside), *heroic_games(inside), *lutris_games(inside)):
        key = os.path.realpath(game["path"])
        if key not in seen:
            seen.add(key)
            found.append(game)
    return found


def game_paths(found):
    """The real folders each game's files are in: its own and those it lists beside it."""
    return [Path(os.path.realpath(path)) for game in found for path in (game["path"], *game["extra"])]


def unlisted_games(claimed):
    """Folders where games live that no launcher lists: copied in by hand, or left after an uninstall."""
    folders = []
    # None, as steam_games passes it, so both share one cached lookup.
    for library in steam_libraries(None):
        common = library / "steamapps/common"
        installed = {field(field(read_vdf(manifest), "appstate", dict), "installdir")
                     for manifest in (library / "steamapps").glob("appmanifest_*.acf")}
        try:
            folders += [folder for folder in common.iterdir() if folder.name not in installed]
        except OSError:
            pass
    for root in filter(touchable, GAME_FOLDERS):
        try:
            folders += sorted(root.iterdir())
        except OSError:
            pass
    for folder in folders:
        if (not touchable(folder) or folder.is_symlink() or not folder.is_dir() or folder in GAME_FOLDERS
                or is_wine_prefix(folder)):
            continue
        real = Path(os.path.realpath(folder))
        if any(real == place or real.is_relative_to(place) or place.is_relative_to(real) for place in claimed):
            continue
        # Only Wine prefixes inside, like umu's, is a place for prefixes rather than a game.
        try:
            children = [child for child in folder.iterdir() if child.is_dir()]
        except OSError:
            continue
        if children and all(is_wine_prefix(child) for child in children):
            continue
        yield {"name": folder.name, "launcher": "", "path": folder, "extra": [], "icon": "", "url": ""}


def games():
    found = installed_games()
    found += unlisted_games(game_paths(found))
    # A folder two games name, such as a shared prefix, counts for the first one only. du is given
    # the real folder, since it measures a symlink named on its command line as the link itself.
    owner = {}
    for index, game in enumerate(found):
        for path in (game["path"], *game["extra"]):
            owner.setdefault(os.path.realpath(path), index)
    sizes = du(*owner, depth=0)
    entries = []
    for index, game in enumerate(found):
        size = sum(sizes.get(path, 0) for path, mine in owner.items() if mine == index)
        # A small leftover, such as a game's old logs, frees no real space.
        if game["launcher"] or size >= LARGEST_FILE_MIN:
            entries.append({"name": game["name"], "launcher": game["launcher"], "path": str(game["path"]),
                            "size": size, "icon": game["icon"], "url": game["url"],
                            "apps": LAUNCHER_APPS.get(game["launcher"], [])})
    entries.sort(key=lambda entry: entry["size"], reverse=True)
    print(json.dumps({"entries": entries}))


def remove_tree(top):
    """Removes a folder, read-only folders in it included, such as Go's module cache. Gives what went wrong."""
    top, retried, errors = str(top), set(), []

    def retry(function, path, error):
        if isinstance(error, FileNotFoundError):
            return
        if path in retried:
            errors.append(error)
            return
        retried.add(path)
        # Removing an entry takes write access to its folder, and emptying a folder takes reading it.
        for folder in (os.path.dirname(path), path):
            if (folder == top or folder.startswith(top + "/")) and os.path.isdir(folder) and not os.path.islink(folder):
                with suppress(OSError):
                    os.chmod(folder, os.lstat(folder).st_mode & 0o7777 | 0o700)
        try:
            if function in (os.unlink, os.rmdir):
                function(path)
            elif function in (os.lstat, os.open, os.scandir) and os.path.isdir(path) and not os.path.islink(path):
                shutil.rmtree(path, onexc=retry)
            else:
                errors.append(error)
        except FileNotFoundError:
            pass
        except OSError as again:
            errors.append(again)

    shutil.rmtree(top, onexc=retry)
    return errors


def remove_all(paths):
    """Removes each of these folders there is; a link to one is left alone."""
    folders = [path for path in paths if path.is_dir() and not path.is_symlink()]
    still_there(folders, [error for path in folders for error in remove_tree(path)])


def remove_paths(paths):
    """Folders and files alike; a link is removed, never followed."""
    errors = []
    for path in paths:
        if path.is_dir() and not path.is_symlink():
            errors += remove_tree(path)
        else:
            try:
                path.unlink(missing_ok=True)
            except OSError as error:
                errors.append(error)
    still_there(paths, errors)


def still_there(paths, errors):
    """Exits with a short reason the page shows when part of what was removed is still there."""
    left = next((path for path in paths if os.path.lexists(path)), None)
    if left is None:
        return
    folder = left if left.is_dir() and not left.is_symlink() else left.parent
    where = f"~/{folder.relative_to(HOME)}" if folder.is_relative_to(HOME) and folder != HOME else str(folder)
    reason = next((error.strerror for error in errors if error.strerror), "")
    reason = f": {reason[0].lower()}{reason[1:]}" if reason else ""
    sys.exit(f"Some files in {where} couldn't be removed{reason}.")


def exec_or_fail(*command):
    if not shutil.which(command[1] if command[0] == "pkexec" else command[0]):
        sys.exit(f"{command[1] if command[0] == 'pkexec' else command[0]} is not installed.")
    os.execvp(command[0], command)


def empty_trash():
    (TRASH / "directorysizes").unlink(missing_ok=True)
    try:
        remove_all([TRASH / "files", TRASH / "info"])
    finally:
        for folder in ("files", "info"):
            (TRASH / folder).mkdir(parents=True, exist_ok=True)


def clean(action):
    if action == "trash":
        empty_trash()
    elif action == "packages":
        exec_or_fail("pkexec", "paccache", "-rk1")
    elif action == "toolCaches":
        remove_all(TOOL_CACHES)
    elif action == "resolve":
        if resolve_installing():
            sys.exit("DaVinci Resolve is being installed. Try again when it finishes.")
        remove_paths(resolve_leftovers())
    elif action == "thumbnails":
        remove_all(THUMBNAILS)
    elif action == "shaderCaches":
        remove_all(SHADER_CACHES)
    elif action == "logs":
        exec_or_fail("pkexec", "journalctl", f"--vacuum-size={KEPT_JOURNAL}")
    elif action == "coredumps":
        remove_paths(crash_reports())
        if size_of([COREDUMPS]) > 0:
            exec_or_fail("pkexec", "find", str(COREDUMPS), "-type", "f", "-delete")
    elif action == "orphans":
        names = orphans()
        if names:
            exec_or_fail("pkexec", "pacman", "-Rns", "--noconfirm", "--", *names)
    elif action == "flatpaks":
        exec_or_fail("flatpak", "uninstall", "--unused", "--noninteractive")
    else:
        sys.exit(f"Unknown cleanup: {action}")


def trash(path):
    item = inside_home(path)
    if item is None or not os.path.lexists(item) or is_protected(item):
        sys.exit("That can't be moved to the Trash from here.")
    exec_or_fail("gio", "trash", "--", str(item))


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "scan":
        scan()
    elif command == "cleanups":
        scan_cleanups()
    elif command == "large":
        large()
    elif command == "games":
        games()
    elif command == "list" and len(sys.argv) == 3:
        list_folder(sys.argv[2])
    elif command == "clean" and len(sys.argv) == 3:
        clean(sys.argv[2])
    elif command == "trash" and len(sys.argv) == 3:
        trash(sys.argv[2])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
