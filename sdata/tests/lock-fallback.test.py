#!/usr/bin/env python3
"""hypridle's lock command asks the shell, and starts hyprlock when no shell takes the lock.

Runs the command from hypridle.conf, as hypridle reads it, against a small offscreen Quickshell
config that holds LockScreen.qml's own lock code, with a home and runtime folder of its own and
stand-ins for hyprlock, pidof and hyprctl. Nothing is locked. Skipped when qs is not installed.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import signal
import subprocess
import tempfile
import time
import unittest

import qs_harness
from qs_harness import QS, ROOT

CONF = ROOT / 'dots/.config/hypr/hypridle.conf'
LOCK = ROOT / 'dots/.config/quickshell/ii/modules/common/panels/lock/LockScreen.qml'


def lock_code():
    text = LOCK.read_text()
    code = text[text.index('    function lock() {'):text.index('    GlobalShortcut {\n        name: "lock"\n')]
    for real, stand_in in (('Config.options.lock.useHyprlock', 'false'), ('GlobalStates.', 'root.'),
                           ('lockContext.shouldReFocus();', '')):
        assert real in code, real
        code = code.replace(real, stand_in)
    return code


SHELL = '''import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    id: root
    property bool screenLocked: Quickshell.env("LOCKED") === "1"
    function touch(name) { Quickshell.execDetached(["touch", Quickshell.env("HOME") + "/" + name]); }
    onScreenLockedChanged: if (screenLocked) touch("shell-locked")
    Component.onCompleted: touch("up")
''' + lock_code() + '}\n'


def lock_cmd():
    return re.search(r'(?m)^\$lock_cmd\s*=\s*(.*)$', CONF.read_text())[1]


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class LockFallbackTests(unittest.TestCase):
    # What the shell is doing, then whether it locked and whether hyprlock was started.
    CASES = {'running': (True, False), 'named differently': (True, False), 'not running': (False, True),
             'killed': (False, True), 'frozen': (False, True), 'broken files': (False, True),
             'hyprlock already up': (False, False), 'no such locale': (True, False),
             'back after hyprlock started': (False, True), 'back after hyprlock was unlocked': (True, True),
             'frozen with its lock up': (True, False), 'no pidof': (True, False)}

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='lock-fallback-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        cls.bin = qs_harness.build_bin(cls.base, ['sh', 'bash', 'timeout', 'touch', 'env', 'qs', 'sleep'], {
            'hyprlock': '#!/usr/bin/bash\n: > "$HOME/hyprlock-started"; : > "$HOME/hyprlock-up"; : > "$HOME/locked"\n',
            'pidof': '#!/usr/bin/bash\n[[ ! -e "$HOME/no-pidof" ]] || exec sleep 5\n[[ -e "$HOME/hyprlock-up" ]]\n',
            'hyprctl': '#!/usr/bin/bash\n[[ "$*" == locked ]] || exit 1\n[[ -e "$HOME/locked" ]] && echo true || echo false\n',
            **dict.fromkeys(['loginctl', 'systemctl'], '#!/usr/bin/bash\nexit 1\n')},
            guarded=('hyprlock', 'loginctl'))
        with ThreadPoolExecutor() as pool:
            cls.runs = dict(zip(cls.CASES, pool.map(cls.run_case, cls.CASES)))

    @classmethod
    def run_case(cls, case):
        home = cls.base / case.replace(' ', '-')
        name = 'other' if case == 'named differently' else 'ii'
        config = home / '.config/quickshell' / name
        config.mkdir(parents=True)
        (home / 'run').mkdir(mode=0o700)
        (config / 'shell.qml').write_text('import Nothing\n' + SHELL if case == 'broken files' else SHELL)
        env = qs_harness.sealed_env(cls.bin, home, home / 'run')
        if case == 'named differently':
            env['qsConfig'] = name
        if case == 'hyprlock already up':
            (home / 'hyprlock-up').touch()
        elif case == 'no such locale':
            env['LANG'] = 'zz_ZZ.UTF-8'
            env.pop('LC_ALL', None)
        elif case == 'frozen with its lock up':
            env['LOCKED'] = '1'
            (home / 'locked').touch()
        elif case == 'no pidof':
            (home / 'no-pidof').touch()
        shell = None
        if case not in ('not running', 'hyprlock already up'):
            with open(home / 'log', 'w') as log:
                shell = subprocess.Popen([QS, '-c', name], env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=log)
            ready = (lambda: 'Failed to load' in (home / 'log').read_text()) if case == 'broken files' else (home / 'up').exists
            for _ in range(200):
                if ready():
                    break
                time.sleep(0.05)
            assert ready(), (home / 'log').read_text()
            time.sleep(0.3)
        if case == 'killed':
            shell.kill()
            shell.wait()
        elif case.startswith(('frozen', 'back')):
            shell.send_signal(signal.SIGSTOP)
        begun = time.time()
        subprocess.run(['/usr/bin/sh', '-c', lock_cmd()], env=env, stdin=subprocess.DEVNULL, timeout=30)
        took = time.time() - begun
        if case.startswith('back'):
            if case.endswith('unlocked'):
                (home / 'hyprlock-up').unlink()
                (home / 'locked').unlink()
            shell.send_signal(signal.SIGCONT)
        time.sleep(1)
        still_up = shell is not None and shell.poll() is None
        if still_up:
            shell.kill()
            shell.wait()
        return (home / 'shell-locked').exists(), (home / 'hyprlock-started').exists(), took, still_up

    def test_someone_takes_the_lock(self):
        for case, wanted in self.CASES.items():
            with self.subTest(case):
                locked, fell_back, took, _ = self.runs[case]
                self.assertEqual((locked, fell_back), wanted)
                # Sleep goes ahead after 5 seconds, locked or not.
                self.assertLess(took, 4.5 if case.startswith(('frozen', 'back')) else 3)


if __name__ == '__main__':
    unittest.main()
