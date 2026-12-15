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
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, executable

KIT = Path(__file__).resolve().parent / 'auto-update-bar'
# The service's own tests hold the stand-ins for its facts.
STUBS = Path(__file__).resolve().parent / 'auto-update-service/stubs'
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
CASES = ['states', 'clicks', 'release', 'bar']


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
    tree = qs_harness.copy_shell(base)
    without_panel(tree / 'modules/ii/bar/StyledPopup.qml', POPUP_WINDOW)
    # The volume slider under the bar's volume button; never opened here.
    without_panel(tree / 'modules/ii/bar/VolumeBarPopup.qml', 'component: FloatingWindow {}')
    shutil.copy(KIT / 'driver.qml', tree / 'bartest.qml')
    for name in STAND_INS:
        shutil.copy(STUBS / name, tree / 'scripts/update' / name)
    executable(tree / 'scripts/settings/open-settings.sh', OPEN_SETTINGS)
    return tree


def build_bin(base):
    return qs_harness.build_bin(base, REAL, {**{name: STUBS / name for name in PLAYED},
                                             **dict.fromkeys(REFUSED, STUBS / 'refuse'),
                                             **dict.fromkeys(QUIET, STUBS / 'quiet')})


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
        self.env = qs_harness.sealed_env(self.bin, self.home, self.place / 'run', AU_CTL=str(self.ctl),
                                         AU_SYS=str(self.sys), AU_SHOTS=self.shots)

    def run_case(self, case):
        out = qs_harness.run_qs(self.tree / 'bartest.qml', {**self.env, 'AU_CASE': case}, 150,
                                out_file=self.place / 'qs.out')
        lines, problems, _ = qs_harness.read_run(out, f'TEST DONE {case} ', WATCHED)
        problems += qs_harness.logged(self.ctl)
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
