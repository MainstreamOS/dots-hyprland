#!/usr/bin/env python3
"""Automatic updates on the bar: the chip on the release indicator, its hover text and click
popup, and the icon among the status icons where the layout has no release indicator.

The cases in auto-update-bar/driver.qml run against the real indicator, the real service and
the real bar contents. Each Quickshell is started offscreen with an empty environment, a home
of its own, no session or system bus, and a PATH that holds nothing but stand-ins and a few
plain tools, so it cannot reach the desktop it is run from. The service runs as Settings runs
it: it only reads, and what it would ask of the main shell is written down. Skipped when qs
is not installed.

Images of the chip in each state:  AU_SHOTS=/some/folder python3 sdata/tests/auto-update-bar.test.py
One case:  python3 sdata/tests/auto-update-bar.test.py -k clicks
On a desktop in use, give it a memory cap:
    systemd-run --user --wait --pipe --same-dir -p MemoryMax=4G -- python3 sdata/tests/auto-update-bar.test.py
"""
from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SHELL = ROOT / 'dots/.config/quickshell/ii'
KIT = Path(__file__).resolve().parent / 'auto-update-bar'
# The service's own tests hold the stand-ins for its facts.
STUBS = Path(__file__).resolve().parent / 'auto-update-service/stubs'
QS = shutil.which('qs', path='/usr/bin:/usr/local/bin')

# Plain tools the facts script and the cases' own commands use.
REAL = ['bash', 'sh', 'cat', 'sed', 'awk', 'tail', 'head', 'stat', 'date', 'grep', 'rm', 'touch',
        'mkdir', 'dirname', 'readlink', 'sleep', 'env', 'tr', 'mv', 'cp', 'ls', 'basename',
        'find', 'whoami', 'printf', 'true', 'chmod']
# Never for real from a test: each is the stand-in that records the attempt and fails.
REFUSED = ['sudo', 'pkexec', 'run0', 'pacman', 'makepkg', 'notify-send', 'systemd-inhibit', 'systemctl',
           'quickshell', 'checkupdates', 'loginctl', 'flock', 'setsid', 'pkill', 'pgrep', 'reboot',
           'shutdown', 'poweroff']
# Started by other parts of the shell as they load; they get nothing.
QUIET = ['hyprctl', 'nmcli', 'curl', 'xdg-open', 'pacman-conf', 'which', 'python3', 'fc-list', 'jq',
         'upower', 'busctl', 'gsettings', 'git', 'pidof', 'timeout', 'brightnessctl', 'ddcutil',
         'playerctl', 'pactl', 'wpctl', 'bluetoothctl', 'ip', 'iw', 'nvidia-smi', 'sensors', 'lspci']
PLAYED = ['id', 'qs']
STAND_INS = ['update-live.sh', 'update-blocked.sh']
# Asked for by the chip and the release mark; written down instead of opening Settings.
OPEN_SETTINGS = '#!/usr/bin/bash\nprintf \'%s\\n\' "${1-}" >> "${AU_CTL:?}/open-settings.log"\n'
# Warnings from these files fail a case even when its own checks pass.
WATCHED = re.compile(r'ReleaseUpdatesIndicator|AutoUpdatePopup|AutoUpdateHoverPopup|ReleaseUpdates(Hover)?Popup|'
                     r'StyledPopup|bartest|AutoUpdate\.qml|BarContent\.qml|VerticalBarContent\.qml')
TROUBLE = re.compile(r'WARN|ERROR|ReferenceError|TypeError|is not a type|not defined|Cannot ')
CASES = ['states', 'clicks', 'release', 'bar']


def executable(path, text):
    path.write_text(text)
    path.chmod(0o755)


# A bar popup is a layer-shell panel, which needs a compositor. In the copy it opens as a plain
# window holding the same content, so everything that decides whether it shows is the real code.
POPUP_WINDOW = '''component: FloatingWindow {
        id: popupWindow
        property real uiScale: root.uiScale
        color: "transparent"
        implicitWidth: popupBackground.implicitWidth
        implicitHeight: popupBackground.implicitHeight

        Rectangle {
            id: popupBackground
            anchors.fill: parent
            implicitWidth: root.contentItem.implicitWidth + 20 * root.uiScale
            implicitHeight: root.contentItem.implicitHeight + 20 * root.uiScale
            color: Appearance.m3colors.m3surfaceContainer
            radius: Appearance.rounding.small
            border.width: 1
            border.color: Appearance.colors.colLayer0Border
            children: [root.contentItem]
        }
    }'''


def without_panel(path, window):
    text = path.read_text()
    start = text.index('component: PanelWindow {')
    depth = 0
    for at in range(text.index('{', start), len(text)):
        depth += {'{': 1, '}': -1}.get(text[at], 0)
        if depth == 0:
            path.write_text(text[:start] + window + text[at + 1:])
            return
    raise RuntimeError(f'{path.name}: the panel does not end')


def build_tree(base):
    """A copy of the shell with the test driver and the stand-in scripts in it."""
    tree = base / 'quickshell/ii'
    shutil.copytree(SHELL, tree, symlinks=True)
    # These two open a panel, which needs a compositor. Nothing here uses them.
    for name in ('Idle.qml', 'NotificationImageCache.qml'):
        (tree / 'services' / name).write_text('pragma Singleton\nimport Quickshell\n\nSingleton {}\n')
    without_panel(tree / 'modules/ii/bar/StyledPopup.qml', POPUP_WINDOW)
    # The volume slider under the bar's volume button; never opened here.
    without_panel(tree / 'modules/ii/bar/VolumeBarPopup.qml', 'component: FloatingWindow {}')
    shutil.copy(KIT / 'driver.qml', tree / 'bartest.qml')
    for name in STAND_INS:
        shutil.copy(STUBS / name, tree / 'scripts/update' / name)
    executable(tree / 'scripts/settings/open-settings.sh', OPEN_SETTINGS)
    return tree


def build_bin(base):
    """The only folder on PATH. Refuses to go on when anything would resolve elsewhere."""
    bin_dir = base / 'bin'
    bin_dir.mkdir()
    for name in REAL:
        os.symlink(f'/usr/bin/{name}', bin_dir / name)
    for name in PLAYED:
        shutil.copy(STUBS / name, bin_dir / name)
    for name in REFUSED:
        shutil.copy(STUBS / 'refuse', bin_dir / name)
    for name in QUIET:
        shutil.copy(STUBS / 'quiet', bin_dir / name)
    for name in PLAYED + REFUSED + QUIET:
        found = subprocess.run(['/usr/bin/bash', '-c', f'command -v {name}'], env={'PATH': str(bin_dir)},
                               capture_output=True, text=True).stdout.strip()
        if found != str(bin_dir / name) or (bin_dir / name).is_symlink():
            raise RuntimeError(f'{name} would run {found!r}, not its stand-in; nothing was started')
    return bin_dir


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class AutoUpdateBarTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='auto-update-bar-')
        cls.base = Path(cls.tmp.name)
        cls.tree = build_tree(cls.base)
        cls.bin = build_bin(cls.base)
        cls.shots = os.environ.get('AU_SHOTS', '')
        if cls.shots:
            Path(cls.shots).mkdir(parents=True, exist_ok=True)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.place = Path(tempfile.mkdtemp(prefix='case-', dir=self.base))
        self.home = self.place / 'home'
        self.ctl = self.place / 'ctl'
        self.sys = self.place / 'sys'
        for folder in (self.home / '.local/state/mainstream', self.ctl, self.sys / 'markers', self.place / 'run'):
            folder.mkdir(parents=True)
        (self.place / 'run').chmod(0o700)
        # Automatic updates are on: the entry script is there and the marker holds the account's name.
        executable(self.sys / 'entry', '#!/bin/sh\nexit 0\n')
        (self.sys / 'markers/1000').write_text('tester\n')
        (self.sys / 'boot_id').write_text('boot-1\n')
        self.env = {
            'PATH': str(self.bin),
            'HOME': str(self.home),
            'XDG_CONFIG_HOME': str(self.home / '.config'),
            'XDG_STATE_HOME': str(self.home / '.local/state'),
            'XDG_CACHE_HOME': str(self.home / '.cache'),
            'XDG_DATA_HOME': str(self.home / '.local/share'),
            'XDG_RUNTIME_DIR': str(self.place / 'run'),
            'XDG_DATA_DIRS': '/usr/share',
            'QT_QPA_PLATFORM': 'offscreen',
            'DBUS_SYSTEM_BUS_ADDRESS': 'unix:path=/nonexistent',
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent',
            'LANG': 'C.UTF-8',
            'AU_CTL': str(self.ctl),
            'AU_SYS': str(self.sys),
            'AU_SHOTS': self.shots,
        }

    def run_case(self, case):
        # Into a file: a pipe would be held open by whatever the case leaves running.
        with open(self.place / 'qs.out', 'w+') as said:
            try:
                subprocess.run([QS, '-p', str(self.tree / 'bartest.qml')], env={**self.env, 'AU_CASE': case},
                               stdin=subprocess.DEVNULL, stdout=said, stderr=subprocess.STDOUT, timeout=150)
                late = ''
            except subprocess.TimeoutExpired:
                late = '\nTEST FAIL: Quickshell did not exit\n'
            said.seek(0)
            out = said.read() + late
        lines = [re.sub(r'\x1b\[[0-9;]*m', '', line) for line in out.splitlines()]
        problems = [line.split('TEST ', 1)[1] for line in lines if 'TEST FAIL' in line]
        problems += [line.strip() for line in lines if WATCHED.search(line) and TROUBLE.search(line) and 'TEST ' not in line]
        finished = [line for line in lines if f'TEST DONE {case} ' in line]
        if not finished:
            problems.append('the case did not finish:\n' + '\n'.join(lines[-25:]))
        elif ' checks=0 ' in finished[0]:
            problems.append('the case checked nothing')
        if (self.ctl / 'refused.log').exists():
            problems.append('refused.log: ' + (self.ctl / 'refused.log').read_text().strip())
        self.assertEqual(problems, [], '\n'.join(problems))
        return lines

    def test_states(self):
        self.run_case('states')

    def test_clicks(self):
        self.run_case('clicks')
        # Everything went through the service; nothing was asked of a main shell directly.
        self.assertFalse((self.ctl / 'qs.log').exists())

    def test_release_mark(self):
        self.run_case('release')

    def test_bars(self):
        self.run_case('bar')


if __name__ == '__main__':
    unittest.main()
