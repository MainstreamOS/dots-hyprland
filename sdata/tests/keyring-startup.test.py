#!/usr/bin/env python3
"""Apps that need the login keyring wait for it at login (scripts/keyring/startup.py,
its two user services, and session restore).

Each scenario gets a private user session: its own systemd, D-Bus and gnome-keyring under
a temporary home, and stand-ins for the password prompt and Hyprland, so nothing reaches
the desktop. They mostly wait, so they all run at once.
"""
import ctypes
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
CONFIG = ROOT / "dots/.config"
SCRIPTS = CONFIG / "quickshell/ii/scripts"
SESSION = SCRIPTS / "session/session.py"
sys.path.insert(0, str(SCRIPTS / "keyring"))
import startup
UNIT = "app-{}@autostart.service"
PATIENCE = 2  # how long the needy app waits for the keyring, as Discord does for 15 s
SLOW = 4.5    # a password typed after that
SLOW_WINDOW = 1.5

# Named after how they leave the unit that opened them: Chromium and Electron move to a
# scope of their own and blank their environment, Flatpak only moves, and a launcher that
# detaches the app isn't there to lead back to it. "vanishing" leaves nothing in the unit
# at all, and "other" keeps its secret elsewhere.
NEEDY = f"""import os, subprocess, sys, time
from pathlib import Path
import gi
gi.require_version("Secret", "1")
from gi.repository import Gio, GLib, Secret
log, name = Path(sys.argv[1]), Path(sys.argv[0]).stem
def note(what):
    with log.open("a") as f: f.write(f"{{time.time()}} {{name}} {{what}}\\n")
if ("detached" in name or name == "vanishing") and "--app" not in sys.argv:
    subprocess.Popen([sys.executable, *sys.argv, "--app"], start_new_session=True)
    if "flatpak" in name: subprocess.Popen(["sleep", "60"])
    sys.exit()
note("start")
if "chromium" in name or "flatpak" in name or name == "vanishing":
    if name == "detached-chromium": subprocess.Popen(["sleep", "60"])
    subprocess.run(["busctl", "--user", "--quiet", "call", "org.freedesktop.systemd1", "/org/freedesktop/systemd1",
        "org.freedesktop.systemd1.Manager", "StartTransientUnit", "ssa(sv)a(sa(sv))", f"app-{{name}}-{{os.getpid()}}.scope", "fail",
        "1", "PIDs", "au", "1", str(os.getpid()), "0"], check=True)
    while "autostart" in Path("/proc/self/cgroup").read_text(): time.sleep(0.02)
    if "chromium" in name:
        begin, end = (int(v) for v in Path("/proc/self/stat").read_text().rpartition(")")[2].split()[47:49])
        with open("/proc/self/mem", "r+b", 0) as mem:
            mem.seek(begin)
            mem.write(bytes(end - begin))
        os.environ.update(dict(os.environ))
    note("moved" if ("chromium" not in name) == (b"INVOCATION_ID" in Path("/proc/self/environ").read_bytes()) else "not blanked")
    if name == "chromium" and os.fork(): os.wait()
stop = Gio.Cancellable()
GLib.timeout_add(int({PATIENCE} * 1000), stop.cancel)
loop, schema = GLib.MainLoop(), Secret.Schema.new("t", Secret.SchemaFlags.DONT_MATCH_NAME, {{"k": Secret.SchemaAttributeType.STRING}})
def done(_, result):
    try: note("signed-in" if Secret.password_lookup_finish(result) == "s" else "empty")
    except GLib.Error: note("signed-out")
    loop.quit()
Secret.password_lookup(schema, {{"k": "other" if name == "other" else "v"}}, stop, done)
loop.run()
time.sleep(60)
"""


# ── Inside the private session ───────────────────────────────────────────────
class Desktop:
    """Enough of Hyprland for session restore: runs what it is told to, and shows a
    window for every running app. The ones opened at login take their time."""

    def __init__(self, programs, name="test"):
        self.programs, self.launched, self.watchers, self.locked = programs, [], [], False
        self.tick = os.sysconf("SC_CLK_TCK")
        folder = Path(os.environ["XDG_RUNTIME_DIR"]) / "hypr" / name
        folder.mkdir(parents=True)
        os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = name
        self.servers = []
        for path, serve in ((".socket.sock", self.requests), (".socket2.sock", self.events)):
            server = socket.socket(socket.AF_UNIX)
            server.bind(str(folder / path))
            server.listen(20)
            self.servers.append(server)
            threading.Thread(target=serve, args=(server,), daemon=True).start()
        threading.Thread(target=self.announce, daemon=True).start()

    def crash(self):
        for server in self.servers:
            server.shutdown(socket.SHUT_RDWR)

    def windows(self):
        found = []
        for proc in Path("/proc").glob("[0-9]*"):
            try:
                argv = (proc / "cmdline").read_bytes().decode(errors="replace").split("\0")
                cls = next((c for program, c in self.programs.items() if program in argv[:2]), None)
                began = int((proc / "stat").read_text().rpartition(")")[2].split()[19]) / self.tick
            except OSError:
                continue
            if cls and (cls not in ("Needy", "Vanishing") or time.clock_gettime(time.CLOCK_BOOTTIME) - began > SLOW_WINDOW):
                found.append({"class": cls, "address": f"0x{proc.name}", "pid": int(proc.name), "title": cls,
                              "workspace": {"id": 1, "name": "1"}, "monitor": 0, "at": [0, 0], "size": [9, 9]})
        return found

    def requests(self, server):
        while True:
            try:
                client = server.accept()[0]
            except OSError:
                return
            asked = client.recv(65536).decode()
            command = re.search(r'exec_cmd\("(.*?)", \{', asked)
            if command:
                self.launched.append((time.time(), Path(command.group(1).split()[0]).name))
                subprocess.Popen(command.group(1), shell=True)
            client.sendall({"j/clients": json.dumps(self.windows()), "j/monitors": "[]",
                            "j/locked": json.dumps({"locked": self.locked})}.get(asked, "ok").encode())
            client.close()

    def events(self, server):
        while True:
            try:
                self.watchers.append(server.accept()[0])
            except OSError:
                return

    def announce(self):
        before = 0
        while True:
            now = len(self.windows())
            if now != before:
                for watcher in self.watchers:
                    watcher.sendall(b"openwindow>>x\n")
            before = now
            time.sleep(0.1)


class Session:
    def __init__(self):
        self.gcr = ctypes.CDLL("libgcr-4.so.4")
        self.gcr.gcr_mock_prompter_start.restype = ctypes.c_char_p
        self.home = Path(os.environ["HOME"])
        self.log = self.home / "log"
        self.state = self.home / ".local/state/quickshell/sessions"
        self.units = self.home / ".config/systemd/user"
        self.units.mkdir(parents=True)
        for unit in (CONFIG / "systemd/user").glob("*.*"):
            if unit.is_file():
                shutil.copy(unit, self.units)
        (self.home / ".config/quickshell/ii").mkdir(parents=True)
        (self.home / ".config/quickshell/ii/scripts").symlink_to(SCRIPTS)
        (self.home / ".config/autostart").mkdir()
        self.login_entry("needy")
        self.manager = subprocess.Popen(["/usr/lib/systemd/systemd", "--user", "--unit=basic.target"],
                                        stdout=subprocess.DEVNULL, stderr=(self.home / "manager.log").open("w"))
        runtime = Path(os.environ["XDG_RUNTIME_DIR"])
        self.until(lambda: (runtime / "systemd/private").exists() and (runtime / "bus").exists(), 10)
        self.ctl("set-environment", "GNOME_KEYRING_TEST_PROMPTER=" + self.gcr.gcr_mock_prompter_start().decode())

    def close(self):
        self.manager.terminate()
        self.manager.wait(20)

    def login_entry(self, name):
        if name == "plain":
            program, command = self.home / "plain.sh", "/usr/bin/sh"
            program.write_text(f"echo $(date +%s.%N) plain start >> {self.log}; sleep 60; true\n")
        else:
            program, command = self.home / f"{name}.py", "/usr/bin/python3"
            program.write_text(NEEDY)
        (self.home / f".config/autostart/{name}.desktop").write_text(
            f"[Desktop Entry]\nType=Application\nName={name}\nExec={command} {program} {self.log}\n")
        self.ctl("daemon-reload")

    def ctl(self, *args):
        return subprocess.run(["systemctl", "--user", *args], capture_output=True, text=True)

    def state_of(self, unit):
        return self.ctl("is-active", unit).stdout.strip()

    def until(self, condition, seconds):
        deadline = time.time() + seconds
        while time.time() < deadline:
            if condition():
                return True
            time.sleep(0.05)
        return False

    def make_keyring(self):
        self.ctl("start", "gnome-keyring-daemon.service")
        time.sleep(0.4)
        assert self.enter_password() == 0
        subprocess.run(["secret-tool", "store", "--label=t", "k", "v"], input=b"s", check=True)
        self.lock()

    def lock(self):
        self.ctl("restart", "gnome-keyring-daemon.service")
        time.sleep(0.4)
        assert subprocess.run([SCRIPTS / "keyring/is_unlocked.sh"], stderr=subprocess.DEVNULL).returncode == 1

    def keep_elsewhere(self):
        """A secret in a keyring that is never locked, for the app named "other"."""
        subprocess.run(["secret-tool", "store", "--collection=/org/freedesktop/secrets/collection/session", "--label=o",
                        "k", "other"], input=b"s", check=True)

    def enter_password(self):
        """What the lock screen does with the password it was given."""
        return subprocess.run(["python3", "-I", SCRIPTS / "keyring/control_unlock.py"], input=b"pw").returncode

    def answer(self, after, password=b"pw"):
        self.gcr.gcr_mock_prompter_set_delay_msec(int(after * 1000))
        if password:
            self.gcr.gcr_mock_prompter_expect_password_ok(password, None)
        else:
            self.gcr.gcr_mock_prompter_expect_password_cancel()

    def noted(self, *programs, entries=("needy.py",)):
        """As if the watch had seen these programs ask at an earlier login."""
        apps = {program: {"units": {}, "quiet": 0} for program in programs}
        for name in entries:
            apps[f"{self.home}/{name}"] = {"units": {UNIT.format(Path(name).stem): 0}, "quiet": 0}
        startup.save(apps)

    def notes(self):
        return {Path(p).name: app for p, app in json.loads((self.state / "keyring.json").read_text()).items()}

    def waiting(self):
        return sorted(p.parent.name for p in self.units.glob("*.d/50-keyring.conf"))

    def login(self):
        """What execs.lua does, with the time the shell's tray takes."""
        self.ctl("start", "--no-block", "hyprland-session.target")
        time.sleep(1)
        self.start = time.time()
        self.ctl("start", "--no-block", "hyprland-autostart.target")

    def logout(self):
        self.ctl("stop", "hyprland-session.target", "graphical-session.target")

    def saved(self, twice={}, **apps):
        """A saved session with one window of each app: name=class."""
        self.programs, windows = {f"{self.home}/needy.py": "Needy", f"{self.home}/vanishing.py": "Vanishing"}, []
        for i, (name, cls) in enumerate([*apps.items(), *twice.items()]):
            command = ["/usr/bin/python3", f"{self.home}/{name}.py", str(self.log)]
            if not Path(command[1]).exists():
                program = self.home / name
                if not program.exists():
                    program.symlink_to("/usr/bin/tail")
                self.programs[str(program)] = cls
                command = [str(program), "-f", "/dev/null"]
            windows.append({"class": cls, "cmdline": command, "pid": i + 1, "title": "", "workspace": "1",
                            "monitor": "", "at": [], "size": []})
        self.state.mkdir(parents=True, exist_ok=True)
        (self.state / "last.json").write_text(json.dumps({"windows": windows}))
        self.desktop = Desktop(self.programs)

    def session_py(self, command, *args):
        env = dict(os.environ, QS_RESTORE_WAIT_TIMEOUT="0", QS_RESTORE_PORTAL_TIMEOUT="0", QS_RESTORE_TUNNEL_TIMEOUT="0",
                   QS_WATCH_DEBOUNCE="0.3")
        return subprocess.Popen([sys.executable, SESSION, command, *args], env=env)

    def open_by_hand(self, name):
        subprocess.Popen([str(self.home / name), "-f", "/dev/null"])

    def in_snapshot(self):
        return sorted(w["class"] for w in json.loads((self.state / "last.json").read_text())["windows"])

    def restored(self):
        return {name: at - self.start for at, name in self.desktop.launched}

    def events(self):
        """{what: seconds after the login entries were started}"""
        lines = self.log.read_text().splitlines() if self.log.exists() else []
        return {what: float(at) - self.start for at, what in (l.split(" ", 1) for l in lines) if float(at) >= self.start}

    def saw(self, what, seconds):
        return self.until(lambda: what in self.events(), seconds)

    def report(self, **more):
        return dict(self.events(), **more)


def scenario_learns(s):
    """The first login fails as before, and is the last that does."""
    for name in (*MOVERS, "other", "plain"):
        s.login_entry(name)
    s.make_keyring()
    s.keep_elsewhere()
    s.answer(SLOW)
    s.login()
    for name in ("needy", *MOVERS):
        s.saw(f"{name} signed-out", 8)
    first = s.events()
    told = s.until(lambda: s.state_of("keyring-watch.service") == "inactive", 12) and \
        "keyring-unlock.service" in s.ctl("show", "-p", "After", "--value", UNIT.format("plain"), UNIT.format("needy")).stdout
    notes, waiting = s.notes(), s.waiting()
    s.logout()
    s.lock()
    s.keep_elsewhere()
    s.answer(SLOW)
    s.login()
    for name in ("needy", *MOVERS):
        s.saw(f"{name} signed-in", 9)
    return dict(first=first, second=s.events(), notes=notes, waiting=waiting, told=told)


def scenario_forgets(s):
    """An app that opens without asking, login after login, stops waiting."""
    s.login_entry("plain")
    s.make_keyring()
    s.ctl("set-environment", "KEYRING_WATCH_S=5")
    s.noted(entries=("needy.py", "plain.sh"))
    waiting = [s.waiting()]
    for _ in range(2):
        s.answer(0.3)
        s.login()
        s.saw("plain start", 5)
        s.until(lambda: s.state_of("keyring-watch.service") == "inactive", 9)
        waiting.append(s.waiting())
        s.logout()
        s.lock()
    return dict(waiting=waiting, notes=s.notes(), left=(s.units / (UNIT.format("plain") + ".d")).exists())


def scenario_cancel(s):
    """Closing the prompt lets the app open. It asks for itself then, as it always did,
    but nothing else brings the prompt back. An old log out has no say in it."""
    s.make_keyring(); s.noted("mail")
    s.saved(mail="Mail")
    (s.state / "ending").touch()
    for _ in range(3):
        s.answer(1.5, None)
    s.login()
    s.saw("needy start", 6)
    late = time.time() - s.start
    s.session_py("restore", "--force").wait(15)
    return s.report(late=late, restored=s.restored())


def scenario_lock_screen(s):
    """An unlock from the lock screen counts, and takes the prompt away."""
    s.make_keyring(); s.noted()
    s.answer(30)
    s.login()
    time.sleep(1.5)
    code, at = s.enter_password(), time.time() - s.start
    s.saw("needy signed-in", 6)
    return s.report(code=code, at=at)


def scenario_screen_locked(s):
    """No prompt behind the lock screen, only after it if the keyring is still locked."""
    s.desktop = Desktop({})
    s.desktop.locked = True
    s.ctl("set-environment", "HYPRLAND_INSTANCE_SIGNATURE=test")
    s.make_keyring(); s.noted()
    s.answer(0.2)
    s.login()
    time.sleep(2)
    at = time.time() - s.start
    s.desktop.locked = False
    s.saw("needy signed-in", 6)
    return s.report(at=at)


def scenario_open(s):
    """A password login has nothing to wait for and nothing to note. Restore still gives
    the login entry time to show its window, and doesn't open it twice."""
    s.login_entry("vanishing")
    s.make_keyring(); s.noted(entries=("needy.py", "vanishing.py"))
    s.saved(needy="Needy", vanishing="Vanishing")
    s.enter_password()
    s.login()
    s.saw("needy start", 6)
    s.saw("vanishing moved", 6)
    s.until(lambda: s.state_of(UNIT.format("vanishing")) == "inactive", 3)
    s.session_py("restore", "--force").wait(15)
    s.saw("needy signed-in", 6)
    return s.report(restored=s.restored(), vanished=s.state_of(UNIT.format("vanishing")), watch=s.ctl("show", "-p", "ExecMainStartTimestamp", "--value", "keyring-watch.service").stdout.strip())


def scenario_no_keyring(s):
    """Nobody is asked for the password of a keyring that doesn't exist."""
    s.noted()
    s.login()
    s.saw("needy empty", 6)
    return s.report()


def scenario_other_desktop(s):
    """The same login entries in another desktop are left alone."""
    s.make_keyring(); s.noted()
    s.ctl("set-environment", "XDG_CURRENT_DESKTOP=GNOME")
    s.answer(30)
    s.login()
    s.saw("needy start", 4)
    return s.report(gate=s.state_of("keyring-unlock.service"))


def scenario_no_script(s):
    """The app still opens when the script can't run."""
    s.make_keyring(); s.noted()
    unit = s.units / "keyring-unlock.service"
    unit.write_text(unit.read_text().replace("startup.py", "missing.py"))
    s.ctl("daemon-reload")
    s.answer(0.2)
    s.login()
    s.saw("needy signed-in", 6)
    return s.report()


def scenario_keyring_dies(s):
    """A keyring that goes away while the prompt is up doesn't hold the app for good."""
    s.make_keyring(); s.noted()
    s.answer(30)
    s.login()
    time.sleep(1.5)
    s.ctl("kill", "--signal=KILL", "gnome-keyring-daemon.service")
    s.saw("needy start", 8)
    return s.report()


def scenario_restore(s):
    """Session restore opens the other windows at once, then the apps their login entries
    didn't already open, and the saved session keeps them all in the meantime."""
    s.make_keyring(); s.noted("mail", "twin-b")
    s.saved(needy="Needy", editor="Editor", mail="Mail", **{"twin-a": "Twin", "twin-b": "Twin"})
    s.open_by_hand("twin-a")
    s.answer(SLOW)
    s.login()
    watch, restore = s.session_py("watch", "--force"), s.session_py("restore", "--force")
    time.sleep(3)
    during = s.in_snapshot()
    restore.wait(30)
    time.sleep(1.5)
    after = s.in_snapshot()
    os.kill(next(w["pid"] for w in s.desktop.windows() if w["class"] == "Mail"), 15)
    time.sleep(1.5)
    closed = s.in_snapshot()
    watch.kill()
    return s.report(restored=s.restored(), during=during, after=after, closed=closed)


def scenario_logout(s):
    """Logging out while the prompt is up opens nothing, and forgets nothing."""
    s.make_keyring(); s.noted("mail")
    s.saved(needy="Needy", editor="Editor", mail="Mail", twice={"mail": "Mail"})
    s.programs[f"{s.home}/gcr-prompter"] = "gcr-prompter"
    (s.home / "gcr-prompter").symlink_to("/usr/bin/tail")
    s.answer(30)
    s.login()
    restore = s.session_py("restore", "--force")
    s.open_by_hand("gcr-prompter")
    s.open_by_hand("mail")
    time.sleep(2.5)
    s.session_py("snapshot").wait()
    s.logout()
    code = restore.wait(15)
    time.sleep(1.5)
    return s.report(restored=s.restored(), code=code, saved=s.in_snapshot(), gate=s.state_of("keyring-unlock.service"))


def scenario_log_out_canceled(s):
    """Logging out closes the prompt too, which must not open anything until it turns
    out that the session goes on."""
    s.make_keyring(); s.noted("mail")
    s.saved(mail="Mail")
    s.answer(2, None)
    s.answer(2, None)
    s.login()
    restore = s.session_py("restore", "--force")
    time.sleep(1)
    (s.state / "ending").touch()
    time.sleep(3)
    during = dict(s.events(), **s.restored())
    (s.state / "ending").unlink()
    restore.wait(15)
    s.saw("needy start", 5)
    return s.report(during=during, restored=s.restored())


def scenario_manager_restarts(s):
    """An update to systemd while the prompt is up changes nothing."""
    s.make_keyring(); s.noted("mail")
    s.saved(mail="Mail")
    s.answer(SLOW)
    s.login()
    restore = s.session_py("restore", "--force")
    time.sleep(2)
    s.ctl("daemon-reexec")
    restore.wait(20)
    s.saw("needy signed-in", 5)
    return s.report(restored=s.restored())


def scenario_crash(s):
    """A crash with the prompt up leaves the old restore behind, which must not get in
    the way of the next login's."""
    s.make_keyring(); s.noted("mail")
    s.saved(editor="Editor", mail="Mail")
    s.answer(30)
    s.login()
    old = s.session_py("restore", "--force")
    time.sleep(1.5)
    first, saved = s.restored(), (s.state / "last.json").read_text()
    # It gets to look only once the next login is under way.
    old.send_signal(signal.SIGSTOP)
    s.desktop.crash()
    for window in s.desktop.windows():
        os.kill(window["pid"], 15)
    s.desktop = Desktop(s.programs, "next")
    # What stop_stale_session.sh does, right before the new session's targets.
    s.ctl("stop", "hyprland-autostart.target", "xdg-desktop-autostart.target", "hyprland-session.target", "graphical-session.target")
    s.lock()
    s.answer(SLOW)
    s.login()
    old.send_signal(signal.SIGCONT)
    s.session_py("restore", "--force").wait(20)
    s.saw("needy signed-in", 5)
    return s.report(first=first, old=old.poll(), restored=s.restored(), all=[name for _, name in s.desktop.launched])


def scenario_quick_log_out(s):
    """An app noted moments before a log out waits at the next login, even when its unit
    failed and so stays loaded."""
    s.make_keyring()
    s.answer(30)
    s.login()
    s.saw("needy signed-out", 6)
    s.until(s.waiting, 3)
    time.sleep(0.5)
    s.ctl("kill", "--signal=KILL", UNIT.format("needy"))
    s.logout()
    failed = s.state_of(UNIT.format("needy"))
    s.lock()
    s.answer(SLOW)
    s.login()
    s.saw("needy signed-in", 9)
    return s.report(failed=failed)


def scenario_prompt_killed(s):
    """The saved windows still open when the script is killed."""
    s.make_keyring(); s.noted("mail")
    s.saved(mail="Mail")
    s.answer(30)
    s.login()
    restore = s.session_py("restore", "--force")
    time.sleep(2)
    s.ctl("kill", "--signal=KILL", "keyring-unlock.service")
    restore.wait(20)
    return s.report(restored=s.restored())


# ── Outside it ───────────────────────────────────────────────────────────────
def run(name, results):
    base = Path(tempfile.mkdtemp(prefix=f"keyring-{name}-"))
    try:
        for d in ("home", "run", "etc"):
            (base / d).mkdir(mode=0o700)
        env = {"HOME": base / "home", "XDG_RUNTIME_DIR": base / "run", "XDG_CONFIG_DIRS": base / "etc", "PATH": "/usr/bin",
               "DBUS_SESSION_BUS_ADDRESS": f"unix:path={base}/run/bus", "XDG_CURRENT_DESKTOP": "Hyprland", "KEYRING_WATCH_S": "8",
               "PYTHONDONTWRITEBYTECODE": "1"}
        out = subprocess.run(["systemd-run", "--user", "--collect", "--pipe", "--wait", "--quiet", "-p", "Delegate=yes",
                              "-p", "MemoryMax=1G", "-p", "RuntimeMaxSec=70", "env", "-i", *(f"{k}={v}" for k, v in env.items()),
                              sys.executable, __file__, "--inner", name], capture_output=True, text=True, timeout=90)
        try:
            results[name] = json.loads(out.stdout.splitlines()[-1])
        except (IndexError, ValueError):
            results[name] = {"error": out.stdout[-1500:] + out.stderr[-3000:]}
    finally:
        # systemd leaves a folder here that not even its owner can open.
        for d in ("run/systemd/inaccessible", "run/systemd/inaccessible/dir"):
            if (base / d).exists():
                (base / d).chmod(0o700)
        shutil.rmtree(base, ignore_errors=True)


MOVERS = ("chromium", "detached-chromium", "detached-flatpak")
NAMES = [n.removeprefix("scenario_") for n in list(globals()) if n.startswith("scenario_")]


class KeyringStartup(unittest.TestCase):
    maxDiff = None

    @classmethod
    def setUpClass(cls):
        if subprocess.run(["systemctl", "--user", "is-active", "--quiet", "basic.target"]).returncode:
            raise unittest.SkipTest("needs a systemd user session")
        cls.results = {}
        threads = [threading.Thread(target=run, args=(n, cls.results)) for n in NAMES]
        for t in threads:
            t.start()
        for t in threads:
            t.join()

    def result(self, name):
        got = self.results[name]
        if "error" in got:
            self.fail(got["error"])
        return got

    def test_an_app_is_caught_out_once_at_most(self):
        got = self.result("learns")
        units = {app: UNIT.format(app.replace("-", r"\x2d")) for app in ("needy", *MOVERS)}
        for app in MOVERS:
            self.assertIn(f"{app} moved", got["first"], got)
        self.assertEqual(got["notes"], {f"{app}.py": {"units": {unit: 0}, "quiet": 0} for app, unit in units.items()})
        self.assertEqual(got["waiting"], sorted(f"{unit}.d" for unit in units.values()), got)
        self.assertTrue(got["told"], got)
        for app in units:
            self.assertIn(f"{app} signed-out", got["first"], got)
            self.assertIn(f"{app} signed-in", got["second"], got)
            self.assertGreater(got["second"][f"{app} start"], SLOW - 0.5, got)
        for login in ("first", "second"):
            for app in ("plain", "other"):
                self.assertLess(got[login][f"{app} start"], 1, got)
            self.assertIn("other signed-in", got[login], got)

    def test_an_app_that_stops_asking_stops_waiting(self):
        got = self.result("forgets")
        both = [UNIT.format("needy") + ".d", UNIT.format("plain") + ".d"]
        self.assertEqual(got["waiting"], [both, both, both[:1]], got)
        self.assertEqual(got["notes"], {"needy.py": {"units": {UNIT.format("needy"): 0}, "quiet": 0}})
        self.assertFalse(got["left"])

    def test_what_counts_as_quiet(self):
        for expected, asked, opened, why in (
                ({"web": {"units": {"chat": 1}, "quiet": 1}}, set(), set(), "wasn't opened"),
                ({"web": {"units": {"chat": 0}, "quiet": 0}}, {"web", "chat"}, {"web", "chat"}, "asked again"),
                ({"web": {"units": {}, "quiet": 0}}, {"web"}, {"web", "chat"}, "the entry had only opened the app that asks"),
                ({"web": {"units": {}, "quiet": 1}}, set(), {"chat"}, "only the entry was open"),
                ({}, set(), {"web", "chat"}, "neither asked twice in a row")):
            apps = {"web": {"units": {"chat": 1}, "quiet": 1}}
            startup.forget_quiet(apps, asked, opened)
            self.assertEqual(apps, expected, why)

    def test_only_the_locked_keyring_counts(self):
        root = "/org/freedesktop/secrets"
        login = f"{root}/collection/login"
        for expected, member, on, data in (
                (True, "Unlock", root, [[f"{root}/collection/work", login]]),
                (True, "Unlock", root, [[f"{root}/aliases/default"]]),
                (True, "GetSecrets", root, [[f"{login}/7"], "/session"]),
                (True, "GetSecret", f"{login}/7", ["/session"]),
                (True, "RetrieveSecret", "/org/freedesktop/portal/desktop", [0, {}]),
                (False, "GetSecret", f"{root}/collection/work/1", ["/session"]),
                (False, "GetSecrets", root, [[f"{root}/collection/login2/1"], "/session"]),
                (False, "Unlock", root, [[]])):
            message = {"member": member, "path": on, "payload": {"data": data}}
            self.assertEqual(startup.asks_for(message, login), expected, message)

    def test_closing_the_prompt_opens_the_app(self):
        got = self.result("cancel")
        self.assertTrue(1.4 < got["needy start"] < 4, got)
        self.assertLess(got["restored"]["mail"], got["late"] + 1, got)

    def test_unlocking_from_the_lock_screen(self):
        got = self.result("lock_screen")
        self.assertEqual(got["code"], 0)
        self.assertTrue(got["at"] < got["needy start"] < got["at"] + 2.5, got)
        self.assertIn("needy signed-in", got)

    def test_no_prompt_behind_the_lock_screen(self):
        got = self.result("screen_locked")
        self.assertTrue(got["at"] < got["needy start"] < got["at"] + 2.5, got)
        self.assertIn("needy signed-in", got)

    def test_an_open_keyring_holds_nothing(self):
        got = self.result("open")
        self.assertEqual((got["restored"], got["vanished"]), ({}, "inactive"), got)
        self.assertLess(got["needy start"], 1.5, got)
        self.assertEqual(got["watch"], "", got)

    def test_without_a_keyring_nobody_is_asked(self):
        self.assertLess(self.result("no_keyring")["needy start"], 1.5)

    def test_another_desktop_is_left_alone(self):
        got = self.result("other_desktop")
        self.assertLess(got["needy start"], 1.5, got)
        self.assertEqual(got["gate"], "inactive")

    def test_a_missing_script_opens_the_app(self):
        self.assertLess(self.result("no_script")["needy start"], 2)

    def test_a_dead_keyring_opens_the_app(self):
        self.assertLess(self.result("keyring_dies")["needy start"], 5)

    def test_session_restore_waits_for_the_same_apps(self):
        got = self.result("restore")
        self.assertEqual(sorted(got["restored"]), ["editor", "mail", "twin-b"], got)
        self.assertLess(got["restored"]["editor"], 2, got)
        for app in ("mail", "twin-b"):
            self.assertGreater(got["restored"][app], SLOW - 0.5, got)
        self.assertIn("needy signed-in", got)
        for when in ("during", "after"):
            self.assertEqual(got[when], ["Editor", "Mail", "Needy", "Twin", "Twin"], got)
        self.assertEqual(got["closed"], ["Editor", "Needy", "Twin", "Twin"], got)

    def test_logging_out_opens_nothing(self):
        got = self.result("logout")
        self.assertNotIn("needy start", got)
        self.assertEqual((list(got["restored"]), got["code"]), (["editor"], 0), got)
        self.assertEqual(got["saved"], ["Editor", "Mail", "Mail", "Needy"])
        self.assertNotIn(got["gate"], ("active", "activating"))

    def test_nothing_opens_into_a_log_out(self):
        got = self.result("log_out_canceled")
        self.assertEqual(got["during"], {}, got)
        self.assertIn("needy start", got)
        self.assertEqual(list(got["restored"]), ["mail"])

    def test_a_user_manager_restart_changes_nothing(self):
        got = self.result("manager_restarts")
        self.assertIn("needy signed-in", got)
        self.assertGreater(got["restored"]["mail"], SLOW - 0.5, got)

    def test_a_user_manager_that_stays_away_for_a_while(self):
        import session
        answers = [{}] * 40 + [{"ActiveState": "active", "Job": ""}, {"ActiveState": "activating", "Job": "7"}]
        starts, clock = [1, 0], [0.0]
        def sleep(seconds): clock[0] += seconds
        with (mock.patch.object(session, "unit_properties", lambda *_: answers.pop(0)), mock.patch.object(session, "log"),
              mock.patch.object(session, "hypr_json", lambda *_, **__: []), mock.patch.object(session.time, "sleep", sleep),
              mock.patch.object(session.time, "monotonic", lambda: clock[0]),
              mock.patch.object(session.subprocess, "run", lambda *_, **__: mock.Mock(returncode=starts.pop(0), stderr=""))):
            self.assertTrue(session.wait_for_keyring())
        self.assertEqual((starts, answers), ([], []))

    def test_a_crashed_session_leaves_the_next_one_alone(self):
        got = self.result("crash")
        self.assertEqual(list(got["first"]), ["editor"], got)
        self.assertEqual(got["old"], 0, got)
        self.assertEqual(sorted(got["all"]), ["editor", "mail"], got)
        self.assertLess(got["restored"]["editor"], 2, got)
        self.assertGreater(got["restored"]["mail"], SLOW - 0.5, got)

    def test_a_log_out_right_after_an_app_was_noted(self):
        got = self.result("quick_log_out")
        self.assertEqual(got["failed"], "failed", got)
        self.assertGreater(got["needy start"], SLOW - 0.5, got)
        self.assertIn("needy signed-in", got)

    def test_a_killed_script_opens_the_saved_windows(self):
        self.assertLess(self.result("prompt_killed")["restored"]["mail"], 5)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--inner"]:
        private = Session()
        try:
            print(json.dumps(globals()["scenario_" + sys.argv[2]](private)))
        finally:
            private.close()
    else:
        unittest.main()
