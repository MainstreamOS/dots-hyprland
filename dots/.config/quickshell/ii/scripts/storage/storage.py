#!/usr/bin/env python3
"""Measures disk use and frees space for the Settings Storage page.

scan             One JSON object per line as each result is ready, the last scan's first.
cleanups         The disks and what each cleanup would free, one JSON object per line.
list PATH        The entries of a folder inside Home with their sizes, as JSON.
large            The largest files in Home outside hidden folders, as JSON.
clean ID         Runs one of the cleanups scan offers.
trash PATH       Moves something inside Home to the Trash.
"""

import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from contextlib import suppress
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
# mountinfo writes a space, tab, newline or backslash in a path as a three-digit octal escape.
MOUNT_ESCAPE = re.compile(rb"\\([0-3][0-7]{2})")
DESKTOP_KEYS = {"X-Mainstream-AppImage", "X-Gearlever-Location", "X-AppImage-Old-Exec", "Exec", "TryExec"}
LARGEST_FILES = 15
LARGEST_FILE_MIN = 100 * 1024 * 1024
ENV = {**os.environ, "LC_ALL": "C"}
# Filesystems that hold no files of the user's own.
PSEUDO = {"tmpfs", "devtmpfs", "squashfs", "overlay", "efivarfs", "autofs", "ramfs", "iso9660"}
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


def mounts():
    """(mount, device, filesystem) of every real filesystem, longest path first."""
    found = [(mount, device, fstype) for mount, device, fstype in mountinfo()
             if fstype not in PSEUDO and device.startswith("/dev/") and not device.startswith("/dev/loop")]
    return sorted(found, key=lambda entry: len(entry[0]), reverse=True)


def mounts_in(folder):
    """Every mount point inside a folder, network ones included, read without touching any of them."""
    points = {Path(mount) for mount, _, _ in mountinfo()}
    return {point for point in points if point != folder and point.is_relative_to(folder)}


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
        yield from home_usage()
        system = system.result()
    yield {"kind": "usage", "id": "apps", "size": system.get("/usr", 0) + system.get("/opt", 0), "path": "",
           "device": device_of("/usr")}
    # Flatpak's system apps usually sit beside the user's, and a split /home splits them too.
    yield {"kind": "usage", "id": "flatpakSystem", "size": system.get("/var/lib/flatpak", 0), "path": "",
           "device": device_of("/var/lib/flatpak")}


def home_usage():
    """What fills Home. It is measured once, a few levels deep, and read from for its parts."""
    # Attribute AppImage inodes before walking Home so du also excludes any hard links
    # to them from the directory totals, regardless of which folder is visited first.
    images = appimages()
    home = du(*images, HOME, depth=3)
    folders = user_folders()
    parts = {key: [path] for key, path in folders.items()}
    parts["games"] = [DATA / "Steam", HOME / ".steam/steam", HOME / "Games"]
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


def cleanups():
    yield {"kind": "clean", "id": "trash", "size": size_of([TRASH]), "items": []}
    match = re.search(r"disk space saved: ([\d.]+ \w+)", run("paccache", "-dk1"))
    yield {"kind": "clean", "id": "packages", "size": parse_size(match[1]) if match else 0, "items": []}
    yield {"kind": "clean", "id": "toolCaches", "size": size_of(TOOL_CACHES), "items": []}
    files = resolve_files()
    kept = [path for path in files if path.parent == RESOLVE_CACHE / "packages"]
    yield {"kind": "clean", "id": "resolve", "size": size_of(files), "kept": size_of(kept), "items": []}
    shaders = size_of(SHADER_CACHES)
    yield {"kind": "clean", "id": "shaderCaches", "size": shaders, "kept": shaders, "items": []}
    yield {"kind": "clean", "id": "thumbnails", "size": size_of(THUMBNAILS), "items": []}
    match = re.search(r"take up ([\d.]+\s*\w+)", run("journalctl", "--disk-usage"))
    journal = parse_size(match[1]) if match else 0
    yield {"kind": "clean", "id": "logs", "size": max(0, journal - KEPT_JOURNAL), "items": []}
    yield {"kind": "clean", "id": "coredumps", "size": size_of([COREDUMPS, *crash_reports()]), "items": []}
    names = orphans()
    size = 0
    if names:
        for line in run("pacman", "-Qi", *names).splitlines():
            if line.startswith("Installed Size"):
                size += parse_size(line.split(":", 1)[1])
    yield {"kind": "clean", "id": "orphans", "size": size, "items": names}
    yield {"kind": "clean", "id": "flatpaks", "size": 0, "items": unused_flatpaks()}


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
    files = []
    for line in output.splitlines():
        blocks, _, path = line.partition("\t")
        if blocks.isdigit() and is_text(path):
            files.append({"name": os.path.basename(path), "path": path, "size": int(blocks) * 512,
                          "folder": False, "protected": False})
    files.sort(key=lambda entry: entry["size"], reverse=True)
    print(json.dumps({"entries": files[:LARGEST_FILES]}))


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
