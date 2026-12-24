#!/usr/bin/env python3
"""Makes apps that open at login wait for the login keyring, if they need it.

startup.py watch    Note which starting apps ask for the keyring. Runs at a login
                    that leaves it locked, as automatic login does.
startup.py unlock   Ask for the password, and return once the keyring is open or
                    the prompt is closed. keyring-unlock.service runs this, and
                    the apps noted by `watch` start after that service.
"""

import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

from gi.repository import Gio, GLib

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "session"))
import session

SERVICE = "org.freedesktop.secrets"
ROOT = "/org/freedesktop/secrets"
SECRET = "org.freedesktop.Secret"
UNITS_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "systemd/user"
DROP_IN_NAME = "50-keyring.conf"
DROP_IN = """\
# This app asked for the login keyring at login, so it opens once that is unlocked.
[Unit]
Wants=keyring-unlock.service
After=keyring-unlock.service
"""
WATCH_S = float(os.environ.get("KEYRING_WATCH_S", "180"))
# An app open for this long without asking didn't need the keyring that time.
SETTLED_S = WATCH_S / 3
# Logins in a row like that before it stops waiting.
QUIET_LOGINS = 2
# What an app calls to read a secret. None of these carry one themselves.
REQUESTS = (
    (f"{SECRET}.Service", "Unlock"),
    (f"{SECRET}.Service", "GetSecrets"),
    (f"{SECRET}.Item", "GetSecret"),
    ("org.freedesktop.portal.Secret", "RetrieveSecret"),
)
UNIT_RE = re.compile(r"app-[^/]+@autostart\.service")


def call(bus, dest, path, method, args):
    interface, member = method.rsplit(".", 1)
    return bus.call_sync(dest, path, interface, member, args, None,
                         Gio.DBusCallFlags.NONE, 10000, None).unpack()


def locked_keyring(bus):
    """The default keyring's path if it is locked, or None if it is open or missing."""
    try:
        path = call(bus, SERVICE, ROOT, f"{SECRET}.Service.ReadAlias",
                    GLib.Variant("(s)", ("default",)))[0]
        if path == "/":
            path = f"{ROOT}/collection/login"
        locked = call(bus, SERVICE, path, "org.freedesktop.DBus.Properties.Get",
                      GLib.Variant("(ss)", (f"{SECRET}.Collection", "Locked")))[0]
    except GLib.Error:
        return None
    return path if locked else None


def screen_locked():
    return (session.hypr_json("locked", quiet=True) or {}).get("locked", False)


def unlock():
    begun = time.time()
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    keyring = locked_keyring(bus)
    # The lock screen passes its password on, which may be all that is needed.
    while keyring and screen_locked():
        time.sleep(1)
        keyring = locked_keyring(bus)
    if not keyring:
        return

    loop = GLib.MainLoop()
    prompt = call(bus, SERVICE, ROOT, f"{SECRET}.Service.Unlock",
                  GLib.Variant("(ao)", ([keyring],)))[1]
    if prompt == "/":
        return
    bus.signal_subscribe(SERVICE, f"{SECRET}.Prompt", "Completed", prompt, None,
                         Gio.DBusSignalFlags.NONE, lambda *_: loop.quit())
    Gio.bus_watch_name_on_connection(bus, SERVICE, Gio.BusNameWatcherFlags.NONE,
                                     None, lambda *_: loop.quit())

    # An unlock from the lock screen answers no prompt and sends no signal.
    def check():
        if not locked_keyring(bus):
            loop.quit()
        return True

    GLib.timeout_add_seconds(1, check)
    call(bus, SERVICE, prompt, f"{SECRET}.Prompt.Prompt", GLib.Variant("(s)", ("",)))
    loop.run()

    # Logging out closes the prompt with every other window, and no app should
    # open into that. It may still be called off, by an app that stays open.
    while session.session_ending(begun):
        time.sleep(0.5)


def asks_for(message, keyring):
    """Whether a request is for something in this keyring. The portal doesn't say."""
    if message["member"] == "RetrieveSecret":
        return True
    paths = [message["path"]] if message["member"] == "GetSecret" else message["payload"]["data"][0]
    return any(f"{p}/".startswith((f"{keyring}/", f"{ROOT}/aliases/default/")) for p in paths)


def login_entries():
    """What systemd says about each app it opened at login."""
    return session.show_units("app-*@autostart.service", "Id", "InvocationID", "MainPID",
                              "ActiveState", "ActiveEnterTimestampMonotonic")


def stat_fields(pid):
    """/proc/PID/stat from the state on, as the name before that can hold spaces."""
    return Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()


def ancestry(pid):
    """A process and its parents."""
    while pid > 1:
        yield pid
        try:
            pid = int(stat_fields(pid)[1])
        except OSError:
            return


def unit_around(pid):
    try:
        match = UNIT_RE.search(Path(f"/proc/{pid}/cgroup").read_text())
    except OSError:
        return None
    return match and match.group(0)


def autostart_unit(pid):
    """The login entry a process came from, wherever it has moved since. Flatpak
    leaves the entry's unit but keeps its invocation ID. Chromium and Electron
    leave it with their environment blanked, but are still its main process."""
    entries = login_entries()
    for process in ancestry(pid):
        unit = unit_around(process)
        if unit:
            return unit
        try:
            env = Path(f"/proc/{process}/environ").read_bytes().split(b"\0")
        except OSError:
            env = []
        for entry in entries:
            if entry["MainPID"] == str(process) or f"INVOCATION_ID={entry['InvocationID']}".encode() in env:
                return entry["Id"]
    # A launcher that has exited, as VS Code's does, leaves none of those. The
    # helpers the app started before it moved are still in the unit, though.
    for proc in Path("/proc").glob("[0-9]*"):
        unit = unit_around(proc.name)
        if unit and pid in ancestry(int(proc.name)):
            return unit
    return None


def settled():
    """The login entries and programs that have been open for a while."""
    since = time.monotonic() - SETTLED_S
    names = {e["Id"] for e in login_entries()
             if e["ActiveState"] == "active" and int(e["ActiveEnterTimestampMonotonic"]) / 1e6 < since}
    since, tick = time.clock_gettime(time.CLOCK_BOOTTIME) - SETTLED_S, os.sysconf("SC_CLK_TCK")
    for proc in Path("/proc").glob("[0-9]*"):
        try:
            started = int(stat_fields(proc.name)[19]) / tick
            if proc.stat().st_uid == os.getuid() and started < since:
                names.add(session.process_program(int(proc.name)))
        except OSError:
            continue
    return names


def forget_quiet(apps, asked, opened):
    """Drops what has now been open for QUIET_LOGINS in a row without asking. Each
    login entry counts for itself: it may only have opened an app that asks."""
    def count(quiet, name):
        return 0 if name in asked else quiet + (name in opened)

    for program, app in list(apps.items()):
        units = {unit: count(quiet, unit) for unit, quiet in app["units"].items()}
        app["units"] = {unit: quiet for unit, quiet in units.items() if quiet < QUIET_LOGINS}
        app["quiet"] = count(app["quiet"], program)
        if app["quiet"] >= QUIET_LOGINS:
            del apps[program]


def save(apps):
    """Writes the notes, and orders the login entries in them after the keyring from
    the next login on."""
    session.STATE_DIR.mkdir(parents=True, exist_ok=True)
    session.replace_file(session.KEYRING_PATH, json.dumps(apps, indent=2, sort_keys=True))

    wanted = {unit for app in apps.values() for unit in app["units"]}
    waiting = {p.parent.name.removesuffix(".d") for p in UNITS_DIR.glob(f"app-*@autostart.service.d/{DROP_IN_NAME}")}
    for unit in wanted - waiting:
        path = UNITS_DIR / f"{unit}.d" / DROP_IN_NAME
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(DROP_IN)
        print(f"{unit} needs the keyring and will wait for it from the next login", flush=True)
    for unit in waiting - wanted:
        path = UNITS_DIR / f"{unit}.d" / DROP_IN_NAME
        path.unlink()
        if not any(path.parent.iterdir()):
            path.parent.rmdir()
        print(f"{unit} no longer needs the keyring and won't wait for it", flush=True)
    # At once, as the user manager can outlive a session that ends any moment.
    if wanted != waiting:
        subprocess.run(["systemctl", "--user", "daemon-reload"])


def watch():
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    keyring = locked_keyring(bus)
    if not keyring:
        return
    monitor = subprocess.Popen(
        ["timeout", str(WATCH_S), "busctl", "--user", "--json=short", "monitor",
         *(f"--match=type='method_call',interface='{i}',member='{m}'" for i, m in REQUESTS)],
        stdout=subprocess.PIPE, text=True)
    apps = session.keyring_apps()
    seen, asked = set(), set()
    for line in monitor.stdout:
        try:
            message = json.loads(line)
            sender = message["sender"]
            if sender in seen or not asks_for(message, keyring):
                continue
            seen.add(sender)
            pid = call(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
                       "org.freedesktop.DBus.GetConnectionUnixProcessID",
                       GLib.Variant("(s)", (sender,)))[0]
        except (ValueError, LookupError, TypeError, GLib.Error):
            continue
        unit = autostart_unit(pid)
        program = session.process_program(pid) or unit
        if not program or program == sys.argv[0]:
            continue
        asked |= {program, unit}
        app = apps.setdefault(program, {"units": {}, "quiet": 0})
        if unit:
            app["units"].setdefault(unit, 0)
        save(apps)

    # Only a watch that ran its full time can tell that an app never asked.
    if monitor.wait() == 124:
        forget_quiet(apps, asked, settled())
        save(apps)


if __name__ == "__main__":
    commands = {"watch": watch, "unlock": unlock}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit(f"usage: {os.path.basename(sys.argv[0])} watch|unlock")
    commands[sys.argv[1]]()
