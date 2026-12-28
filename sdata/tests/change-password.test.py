#!/usr/bin/env python3
"""Changing a password on the Accounts page also moves the login keyring, and root when an
administrator had the same password, and says what it left alone.

The root helpers run in a sandbox with made-up accounts and a stand-in chpasswd, the keyring
script against a private gnome-keyring under a temporary home, and the page offscreen with a
stand-in pkexec. No real account, keyring or password is touched.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import ctypes
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

import qs_harness
from qs_harness import QS, REAL, ROOT, SHELL

POLKIT = ROOT / 'sdata/polkit'
KEYRING = SHELL / 'scripts/keyring'
BWRAP = shutil.which('bwrap', path='/usr/bin')
OLD, NEW, OTHER = 'old: pa$s ', ' n"ew\\ pass', 'another'
PASSWD = '''root:x:0:0::/root:/usr/bin/bash
alice:x:1000:1000:Alice:/home/alice:/usr/bin/bash
bob:x:1001:1001:Bob:/home/bob:/usr/bin/bash
'''
GROUP = 'root:x:0:\nwheel:x:998:alice\nalice:x:1000:\nbob:x:1001:\n'
# What chpasswd does to the shadow file, and the arguments it was given.
CHPASSWD = '''#!/usr/bin/python3
import ctypes, os, sys
from pathlib import Path
place = Path("/var/lib/test")
with (place / "argv").open("a") as f: f.write(repr(sys.argv[1:]) + "\\n")
lib = ctypes.CDLL("libcrypt.so.2"); lib.crypt.restype = ctypes.c_char_p
user, _, password = sys.stdin.read().removesuffix("\\n").partition(":")
if user == os.environ.get("REFUSE"): sys.exit(1)
lines = Path("/etc/shadow").read_text().splitlines()
hashed = lib.crypt(password.encode(), b"$6$test$").decode()
Path("/etc/shadow").write_text("".join(
    (f"{user}:{hashed}:20000:0:99999:7:::" if line.startswith(user + ":") else line) + "\\n" for line in lines))
'''
GUARD = '''[[ "$(command -v chpasswd)" == /opt/stand-ins/chpasswd ]] && grep -q "^# made up" /etc/shadow || exit 99
exec "$@"
'''


def crypt(password, setting):
    lib = ctypes.CDLL('libcrypt.so.2')
    lib.crypt.restype = ctypes.c_char_p
    return lib.crypt(password.encode(), setting.encode()).decode()


# Here because crypt() is not safe in the threads below.
HASHED = {word: crypt(word, '$6$salt$') for word in (OLD, NEW, OTHER)}


@unittest.skipUnless(BWRAP, 'bwrap is not installed')
class HelperTests(unittest.TestCase):
    # The caller, what it runs, stdin, the stored passwords, then who ends up with which
    # password, what is printed and the exit code.
    OWN = ['/usr/local/bin/change-own-password']
    CASES = {
        'root had the same one': (1000, OWN, f'{OLD}\n{NEW}\n', dict(root=OLD, alice=OLD),
                                  dict(root=NEW, alice=NEW), 'root=changed\n', 0),
        'root has another one': (1000, OWN, f'{OLD}\n{NEW}\n', dict(root=OTHER, alice=OLD),
                                 dict(root=OTHER, alice=NEW), 'root=kept\n', 0),
        'root has none': (1000, OWN, f'{OLD}\n{NEW}\n', dict(root='!*', alice=OLD),
                          dict(root='!*', alice=NEW), '', 0),
        'not an administrator': (1001, OWN, f'{OLD}\n{NEW}\n', dict(root=OLD, bob=OLD),
                                 dict(root=OLD, bob=NEW), '', 0),
        'root refuses it': (1000, OWN, f'{OLD}\n{NEW}\n', dict(root=OLD, alice=OLD),
                            dict(root=OLD, alice=NEW), 'root=failed\n', 0),
        'wrong current password': (1000, OWN, f'{OTHER}\n{NEW}\n', dict(root=OLD, alice=OLD),
                                   dict(root=OLD, alice=OLD), '', 22),
        "someone else's": (1000, ['/usr/local/bin/user-manager', 'set-password', 'bob'], f'{NEW}\n',
                           dict(root=OLD, bob=OLD), dict(root=OLD, bob=NEW), '', 0),
    }

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='change-password-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        with ThreadPoolExecutor() as pool:
            cls.runs = dict(zip(cls.CASES, pool.map(cls.run_case, cls.CASES)))

    @classmethod
    def run_case(cls, name):
        uid, command, typed, stored = cls.CASES[name][:4]
        place = cls.base / re.sub(r'\W+', '-', name)
        for folder in ('bin', 'stand-ins', 'state', 'log'):
            (place / folder).mkdir(parents=True)
        for script in ('user-manager', 'change-own-password'):
            shutil.copy(POLKIT / script, place / 'bin')
        qs_harness.executable(place / 'stand-ins/chpasswd', CHPASSWD)
        (place / 'passwd').write_text(PASSWD)
        (place / 'group').write_text(GROUP)
        (place / 'shadow').write_text('# made up\n' + ''.join(
            f'{user}:{HASHED.get(word, word)}:20000:0:99999:7:::\n'
            for user, word in stored.items()))
        box = [BWRAP, '--unshare-user', '--uid', '0', '--gid', '0', '--die-with-parent', '--ro-bind', '/', '/',
               '--dev', '/dev', '--proc', '/proc', '--tmpfs', '/run', '--dir', '/run/lock', '--tmpfs', '/home',
               '--tmpfs', '/var', '--dir', '/var/lib', '--bind', str(place / 'state'), '/var/lib/test',
               '--dir', '/var/log', '--bind', str(place / 'log'), '/var/log/mainstream',
               '--tmpfs', '/opt', '--ro-bind', str(place / 'stand-ins'), '/opt/stand-ins',
               '--ro-bind', str(place / 'bin'), '/usr/local/bin', '--chdir', '/']
        for name_ in ('passwd', 'group', 'shadow'):
            box += ['--bind', str(place / name_), f'/etc/{name_}']
        env = {'PATH': '/opt/stand-ins:/usr/bin', 'PKEXEC_UID': str(uid), 'LANG': 'C.UTF-8',
               'REFUSE': 'root' if name == 'root refuses it' else ''}
        out = subprocess.run([*box, '/usr/bin/bash', '-c', GUARD, 'guard', *command], input=typed, env=env,
                             capture_output=True, text=True, timeout=60)
        shadow = dict(line.split(':')[:2] for line in (place / 'shadow').read_text().splitlines()[1:])
        said = out.stderr + ''.join(f.read_text() for folder in ('log', 'state') for f in (place / folder).iterdir())
        return out, shadow, said

    def test_who_gets_the_new_password(self):
        for name, (_, _, _, _, wanted, printed, code) in self.CASES.items():
            with self.subTest(name):
                out, shadow, _ = self.runs[name]
                self.assertEqual((out.returncode, out.stdout), (code, printed), out.stderr)
                for user, word in wanted.items():
                    self.assertIn(shadow[user], (word, crypt(word, shadow[user]) if word in HASHED else word), user)

    def test_no_password_is_logged_or_passed_as_an_argument(self):
        for name, (_, _, said) in self.runs.items():
            with self.subTest(name):
                self.assertIn('user-manager]', said)
                for word in (OLD, NEW, OTHER):
                    self.assertNotIn(word.strip(), said)


# ── The keyring, inside a private session ────────────────────────────────────
def keyring_scenarios():
    home, run = Path(os.environ['HOME']), Path(os.environ['XDG_RUNTIME_DIR'])
    if not os.environ.get('CHANGE_PASSWORD_TEST') or home.parent != run.parent:
        sys.exit('not the private session')
    keyrings = home / '.local/share/keyrings'
    helper = home / 'helper'
    qs_harness.executable(helper, '#!/usr/bin/bash\ncat > "$HOME/typed"\necho root=kept\nexit "${1:-0}"\n')
    report = {}

    def start():
        daemon = subprocess.Popen(['gnome-keyring-daemon', '--foreground', '--components=secrets',
                                   f'--control-directory={run}/keyring'],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            if subprocess.run(['busctl', '--user', 'status', 'org.freedesktop.secrets'],
                              capture_output=True).returncode == 0 and (run / 'keyring/control').exists():
                break
            time.sleep(0.05)
        return daemon

    def stop(daemon):
        daemon.terminate()
        daemon.wait()

    def unlock(word):
        return subprocess.run(['python3', '-I', KEYRING / 'control_unlock.py'], input=word.encode()).returncode

    def change(current, new, *code):
        out = subprocess.run(['bash', KEYRING / 'change_password.sh', helper, *code],
                             input=f'{current}\n{new}\n', capture_output=True, text=True)
        return [out.returncode, out.stdout.split(), out.stderr, (home / 'typed').read_text() == f'{current}\n{new}\n']

    report['no daemon, no keyring'] = change(OLD, NEW)
    daemon = start()
    assert unlock(OLD) == 0
    subprocess.run(['secret-tool', 'store', '--label=t', 'k', 'v'], input=b's', check=True)
    report['the helper refused'] = change(OLD, NEW, '22')
    report['a password of its own'] = change(OTHER, NEW)
    stop(daemon)
    report['no daemon'] = change(OLD, NEW)
    daemon = start()
    report['locked'] = change(OLD, NEW)
    stop(daemon)
    daemon = start()
    report['old, new'] = [unlock(OLD), unlock(NEW)]
    report['secret'] = subprocess.run(['secret-tool', 'lookup', 'k', 'v'], capture_output=True, text=True).stdout
    report['open'] = change(NEW, OTHER)
    stop(daemon)
    daemon = start()
    report['after'] = [unlock(NEW), unlock(OTHER)]
    stop(daemon)
    assert [p.name for p in keyrings.glob('*.keyring')] == ['login.keyring']
    print(json.dumps(report))


@unittest.skipUnless(all(map(shutil.which, ('gnome-keyring-daemon', 'dbus-run-session', 'secret-tool'))),
                     'gnome-keyring, dbus or libsecret is not installed')
class KeyringTests(unittest.TestCase):
    def test_the_keyring_follows(self):
        with tempfile.TemporaryDirectory(prefix='change-password-') as tmp:
            for folder in ('home', 'run'):
                (Path(tmp) / folder).mkdir(mode=0o700)
            env = {'PATH': '/usr/bin', 'HOME': f'{tmp}/home', 'XDG_RUNTIME_DIR': f'{tmp}/run', 'LANG': 'C.UTF-8',
                   'DBUS_SYSTEM_BUS_ADDRESS': 'unix:path=/nonexistent', 'CHANGE_PASSWORD_TEST': '1'}
            out = subprocess.run(['dbus-run-session', '--', sys.executable, __file__, '--inside'], env=env,
                                 stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=90)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(json.loads(out.stdout), {
            'no daemon, no keyring': [0, ['root=kept'], '', True],
            'the helper refused': [22, ['root=kept'], '', True],
            'a password of its own': [0, ['root=kept', 'keyring=kept'], '', True],
            'no daemon': [0, ['root=kept', 'keyring=failed'], '', True],
            'locked': [0, ['root=kept', 'keyring=changed'], '', True],
            'old, new': [1, 0], 'secret': 's',
            'open': [0, ['root=kept', 'keyring=changed'], '', True],
            'after': [1, 0]})


# ── The page ─────────────────────────────────────────────────────────────────
DRIVER = '''import QtQuick
import Quickshell

ShellRoot {
    id: test
    readonly property string who: Quickshell.env("TEST_ACCOUNT")
    property int step: 0
    property var held: []
    function all(item, match, found) {
        found = found ?? [];
        if (!item) return found;
        if (match(item)) found.push(item);
        for (const child of item.children ?? []) all(child, match, found);
        return found;
    }
    function texts(item) { return all(item, i => i.visible && i.text !== undefined && i.wrapMode !== undefined).map(i => i.text); }
    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 900
        Loader { id: loader; anchors.fill: parent; source: "modules/settings/AccountsConfig.qml" }
    }
    Timer {
        interval: 400
        running: true
        repeat: true
        onTriggered: {
            const page = loader.item;
            if (!page || page.accounts.length < 2) return;
            const card = test.all(page, i => i.toggleForm !== undefined && i.account?.name === test.who)[0];
            if (test.step === 0) {
                card.expanded = true;
                card.openForm = "password";
            } else if (test.step === 2) {
                const fields = test.all(card, i => i.visible && i.echoMode === TextInput.Password && i.placeholderText !== undefined);
                const typed = fields.length === 3 ? ["old one", "new one", "new one"] : ["new one", "new one"];
                fields.forEach((field, i) => field.text = typed[i]);
                console.log("TEST FORM " + JSON.stringify([fields.length, test.texts(card).filter(t => t.includes(test.who + " for"))]));
                test.all(card, i => i.clicked && i.enabled && test.texts(i).includes("Save New Password"))[0].clicked();
                test.held = [page.holdsWindow];
                if (page.holdsWindow) page.leaveRefused = true;
                test.held.push(page.busy && page.statusMessage.startsWith("Still working."));
            } else if (test.step > 2 && !card.working) {
                console.log("TEST STATUS " + JSON.stringify([page.statusIsError, page.statusMessage]));
                console.log("TEST HELD " + JSON.stringify([...test.held, page.holdsWindow || page.busy]));
                console.log("TEST DONE");
                Qt.quit();
            }
            test.step += 1;
        }
    }
}
'''
ACCOUNTS = [{'name': 'alice', 'fullName': 'Alice', 'home': '/home/alice', 'shell': '/bin/bash', 'admin': True},
            {'name': 'bob', 'fullName': 'Bob', 'home': '/home/bob', 'shell': '/bin/bash', 'admin': False}]
PKEXEC = '#!/bin/bash\nprintf "%s\\n" "$*" > "$HOME/asked"\ncat > "$HOME/typed"\nprintf "%s" "$SAYS"\nexit "$CODE"\n'
DONE = 'Done! Changes have been saved.'


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class PageTests(unittest.TestCase):
    # The account, whether a login keyring is there, what the helper prints and exits with,
    # then the helper that ran, what it was given and the status line.
    CASES = {
        'own': ('alice', False, 'root=kept\n', 0, 'change-own-password', 'old one\nnew one\n',
                [False, f"{DONE} The root account uses a different password, so it wasn't changed."]),
        'own, root too': ('alice', True, 'root=changed\n', 0, 'change-own-password', 'old one\nnew one\n',
                          [False, f"{DONE} Mainstream couldn't update your saved passwords, so apps will still ask for "
                                  'your old password to unlock them. The root account used the same password, so '
                                  'Mainstream updated it too.']),
        'canceled': ('alice', True, '', 126, 'change-own-password', 'old one\nnew one\n',
                     [True, 'The change was not made: authentication was canceled.']),
        'someone else': ('bob', True, '', 0, 'user-manager set-password bob', 'new one\n', [False, DONE]),
    }

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='change-password-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        cls.tree = qs_harness.copy_shell(cls.base)
        page = cls.tree / 'modules/settings/AccountsConfig.qml'
        cls.helpers = cls.base / 'helpers'
        cls.helpers.mkdir()
        page.write_text(page.read_text().replace('/usr/local/bin/', f'{cls.helpers}/'))
        qs_harness.executable(cls.helpers / 'change-own-password', '#!/bin/bash\nexit 1\n')
        qs_harness.executable(cls.helpers / 'user-manager', f"#!/bin/bash\n[[ $1 != list ]] || echo '{json.dumps(ACCOUNTS)}'\n")
        (cls.tree / 'passwordtest.qml').write_text(DRIVER)
        cls.bin = qs_harness.build_bin(cls.base, [*REAL, 'python3', 'mktemp'], {
            'pkexec': PKEXEC, **dict.fromkeys(['sudo', 'run0', 'systemctl', 'notify-send', 'zenity', 'hyprctl', 'gsettings',
                                               'busctl', 'loginctl'], '#!/bin/bash\nexit 1\n')}, guarded=('pkexec', 'sudo'))
        with ThreadPoolExecutor() as pool:
            cls.runs = dict(zip(cls.CASES, pool.map(cls.run_case, cls.CASES)))

    @classmethod
    def run_case(cls, name):
        account, keyring, says, code = cls.CASES[name][:4]
        home = cls.base / re.sub(r'\W+', '-', name)
        (home / '.local/share/keyrings').mkdir(parents=True)
        (home / 'run').mkdir(mode=0o700)
        if keyring:
            (home / '.local/share/keyrings/login.keyring').touch()
        env = qs_harness.sealed_env(cls.bin, home, home / 'run', USER='alice', TEST_ACCOUNT=account, SAYS=says, CODE=str(code))
        out = qs_harness.run_qs(cls.tree / 'passwordtest.qml', env, 60)
        lines, problems = qs_harness.read_run(out, 'TEST DONE', re.compile(r'AccountsConfig\.qml|passwordtest'),
                                              expected=re.compile('AccountsService/icons'))[:2]
        said = {key: json.loads(line.split(f'TEST {key} ', 1)[1])
                for line in lines for key in ('FORM', 'STATUS', 'HELD') if f'TEST {key} ' in line}
        return problems, said, *((home / f).read_text() if (home / f).exists() else '' for f in ('asked', 'typed'))

    def test_the_page(self):
        for name, (account, _, _, _, helper, typed, status) in self.CASES.items():
            with self.subTest(name):
                problems, said, asked, given = self.runs[name]
                self.assertEqual(problems, [])
                self.assertEqual(asked, f'{self.helpers}/{helper}\n')
                self.assertEqual(given, typed)
                self.assertEqual(said['STATUS'], status)
                self.assertEqual(said['FORM'], [3, []] if account == 'alice' else [
                    2, ['Apps will still ask bob for the old password to unlock their saved passwords.']])
                # Only the change that also has the keyring to do keeps the window open.
                self.assertEqual(said['HELD'], [account == 'alice', account == 'alice', False])


if __name__ == '__main__':
    if sys.argv[1:] == ['--inside']:
        keyring_scenarios()
    else:
        unittest.main()
