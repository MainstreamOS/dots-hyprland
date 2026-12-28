#!/usr/bin/env python3
"""Themes carry a look, never the person's own settings or name.

The settings listed in user-settings.json stay out of a saved, exported or imported theme, and keep
their live values when one is applied. The page runs in Quickshell, offscreen, with a home of its
own, no session bus and stand-ins for the screenshot and the file picker. That part is skipped when
qs is not installed.
"""
from pathlib import Path
import base64
import io
import json
import re
import subprocess
import tarfile
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, SHELL

THEMES = SHELL / 'scripts/themes'
PATHS = [tuple(p) for p in json.loads((THEMES / 'user-settings.json').read_text())]
# One of each kind a merge can lose: false, zero, empty and lists.
MINE = {
    'lock': {'launchOnStartup': True, 'useHyprlock': False, 'centerClock': False},
    'display': {'clamshellMode': False, 'sleepOnLidClose': False},
    'session': {'restoreEnabled': False, 'menuSize': 60},
    'brightness': {'device': 'intel_backlight'},
    'storage': {'reminder': False},
    'sounds': {'battery': False, 'pomodoro': False, 'timer': False, 'update': True, 'theme': 'mine'},
    'notifications': {'timeout': 0, 'forceMonitor': {'enable': True, 'name': 'DP-1'}, 'position': 'top_left'},
    'osd': {'timeout': 250},
    'osk': {'layout': 'german'},
    'audio': {'protection': {'enable': True, 'maxAllowed': 80}},
    'musicRecognition': {'timeout': 30, 'interval': 2},
    'conflictKiller': {'autoKillTrays': True},
    'resources': {'gpu': {'dgpuCard': 'card1', 'igpuCard': '', 'dgpuName': 'Mine', 'igpuName': ''}},
    'bar': {'screenList': [], 'resources': {'gpu': {'dgpuCard': 'card1', 'igpuCard': '', 'dgpuName': 'Mine',
                                                    'igpuName': ''}}},
    'background': {'widgets': {'worldClock': {'enable': True, 'timezones': ['Europe/Oslo']}}},
    'sidebar': {'phone': {'enable': False}, 'translator': {'enable': True}, 'booru': {'zerochan': {'username': 'me'}}},
}
THEIRS = {
    'lock': {'launchOnStartup': False, 'useHyprlock': True, 'centerClock': True},
    'display': {'clamshellMode': True, 'sleepOnLidClose': True},
    'session': {'restoreEnabled': True, 'menuSize': 90},
    'brightness': {'device': ''},
    'storage': {'reminder': True},
    'sounds': {'battery': True, 'pomodoro': True, 'timer': True, 'update': False, 'theme': 'theirs'},
    'notifications': {'timeout': 7000, 'forceMonitor': {'enable': False, 'name': ''}, 'position': 'top_right'},
    'osd': {'timeout': 1000},
    'osk': {'layout': 'qwerty_full'},
    'audio': {'protection': {'enable': False, 'maxAllowed': 99}},
    'musicRecognition': {'timeout': 16, 'interval': 4},
    'conflictKiller': {'autoKillTrays': False},
    'resources': {'gpu': {'dgpuCard': 'card7', 'igpuCard': 'card8', 'dgpuName': 'Theirs', 'igpuName': 'Theirs'}},
    'bar': {'screenList': ['HDMI-A-9'], 'resources': {'gpu': {'dgpuCard': 'card7', 'igpuCard': 'card8',
                                                              'dgpuName': 'Theirs', 'igpuName': 'Theirs'}}},
    'background': {'widgets': {'worldClock': {'enable': False, 'timezones': ['Asia/Tokyo']}}},
    'sidebar': {'phone': {'enable': True}, 'translator': {'enable': False},
                'booru': {'zerochan': {'username': 'them'}}},
}
MISSING = object()
PIXEL = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')


def at(config, keys):
    for key in keys:
        if not isinstance(config, dict) or key not in config:
            return MISSING
        config = config[key]
    return config


class ApplyTests(unittest.TestCase):
    """The merge out of apply-theme.sh, on made-up configs."""

    def merged(self, live, theme):
        source = (THEMES / 'apply-theme.sh').read_text()
        start = source.index('TMP=$(mktemp')
        merge = source[start:source.index('CONFIG_WRITE_LOCK=', start)]
        with tempfile.TemporaryDirectory(prefix='theme-merge-') as tmp:
            base = Path(tmp)
            (base / 'theme').mkdir()
            (base / 'live.json').write_text(json.dumps(live))
            (base / 'theme/config.json').write_text(json.dumps(theme))
            run = subprocess.run(['bash', '-c', 'set -euo pipefail\nrollback() { echo "$1" >&2; exit 5; }\n'
                                  + merge + '\ncat "$TMP"'], text=True, capture_output=True,
                                 env={'PATH': '/usr/bin', 'SHELL_CONFIG': str(base / 'live.json'), 'WP_ABS': '',
                                      'THEME_DIR': str(base / 'theme'), 'SCRIPT_DIR': str(THEMES),
                                      'XDG_RUNTIME_DIR': tmp})
            self.assertEqual((run.returncode, run.stderr), (0, ''))
            return json.loads(run.stdout)

    def test_live_settings_survive_an_apply(self):
        for name, theme in {'naming them': THEIRS, 'naming none': {}}.items():
            result = self.merged(MINE, theme)
            for path in PATHS:
                with self.subTest(theme=name, path='.'.join(path)):
                    self.assertEqual(at(result, path), at(MINE, path))

    def test_the_look_comes_from_the_theme(self):
        result = self.merged(MINE, THEIRS)
        for path in (('lock', 'centerClock'), ('session', 'menuSize'), ('sounds', 'theme'),
                     ('notifications', 'position'), ('background', 'widgets', 'worldClock', 'enable')):
            with self.subTest(path='.'.join(path)):
                self.assertEqual(at(result, path), at(THEIRS, path))

    def test_an_older_theme_reads_as_stock_where_it_says_nothing(self):
        plain = {'enable': False, 'blur': 24, 'haze': 0, 'magnification': 1, 'offsetX': 0, 'offsetY': 0}
        frost = {'enable': True, 'blur': 40, 'haze': 0.3, 'magnification': 2, 'offsetX': 5, 'offsetY': 5}
        live = {'bar': {'mode': 'island', 'scale': 1.2, 'backdrop': frost, 'island': {'shape': 'rect', 'expandedScale': 1.3, 'scale': 1.4,
                                                                                     'alertSeconds': 25}},
                'dock': {'backdrop': frost, 'edgePadding': 9, 'launcherScale': 1.5, 'launcherDotGap': 0.2, 'showIconSeparators': False}}
        # From 3.x, with none of it.
        result = self.merged(live, {'bar': {'cornerStyle': 1}, 'dock': {'iconSize': 40}})
        self.assertEqual((result['bar']['mode'], result['bar']['scale'], result['bar']['backdrop'], result['bar']['cornerStyle']),
                         ('bar', 1, plain, 1))
        self.assertEqual({key: result['bar']['island'][key] for key in ('shape', 'expandedScale', 'scale', 'alertSeconds')},
                         {'shape': 'notch', 'expandedScale': 1, 'scale': 1, 'alertSeconds': 25})
        self.assertEqual({key: result['dock'][key] for key in live['dock']},
                         {'backdrop': plain, 'edgePadding': -1, 'launcherScale': -1, 'launcherDotGap': -1, 'showIconSeparators': True})
        # From 4.0, with the Island's shape but not its size.
        result = self.merged(live, {'bar': {'mode': 'island', 'island': {'shape': 'float'}, 'backdrop': {'enable': True}}})
        self.assertEqual((result['bar']['mode'], result['bar']['island']['shape'], result['bar']['island']['scale']), ('island', 'float', 1))
        self.assertEqual(result['bar']['backdrop'], {**plain, 'enable': True})
        # The clock and the weather from before they had a size and colors of their own.
        clock = {'depthEffect': True, 'cookie': {'size': 1.4}, 'digital': {'color': '#ff0000'}, 'pixel': {'accent': '#00ff00', 'size': 2}}
        live_widgets = {'background': {'widgets': {'clock': {'enable': True, **clock}, 'weather': {'enable': True, 'size': 2, 'accent': '#0000ff'}}}}
        old = {'background': {'widgets': {'clock': {'enable': True, 'cookie': {'sides': 9}, 'digital': {'vertical': True}}, 'weather': {'enable': True}}}}
        widgets = self.merged(live_widgets, old)['background']['widgets']
        self.assertEqual(widgets['clock'], {'enable': True, 'depthEffect': False, 'cookie': {'size': 1, 'sides': 9},
                                            'digital': {'color': '', 'vertical': True}, 'pixel': {'accent': '', 'size': 1}})
        self.assertEqual(widgets['weather'], {'enable': True, 'size': 1, 'accent': ''})
        self.assertEqual(self.merged({}, live_widgets)['background']['widgets'], live_widgets['background']['widgets'])
        self.assertNotIn('widgets', self.merged({}, {'bar': {}})['background'])
        # What the theme names is its own, and launcher sizes in pixels are left for the shell to convert.
        kept = self.merged({}, live)
        self.assertEqual({key: kept['dock'][key] for key in live['dock']}, live['dock'])
        self.assertNotIn('launcherScale', self.merged(live, {'dock': {'launcherIconSize': 30}})['dock'])


DRIVER = '''import QtQuick
import Quickshell
import qs.modules.common
import qs.services.core

ShellRoot {
    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 700
        Loader {
            id: loader
            anchors.fill: parent
            source: "modules/settings/ThemesConfig.qml"
        }
    }
    Timer {
        property var steps: [
            page => { page.saveThemeName = "Mine"; page.countingDown = true; page.doCapture(); },
            page => { page.exportSlug = "mine"; page.runExport(true); },
            page => page.importTheme(),
            page => {
                const unknown = PATHS.filter(keys => {
                    let value = Config.options;
                    return keys.some(key => (value = value?.[key]) === undefined);
                });
                console.log("TEST DONE unknown=" + JSON.stringify(unknown));
                Qt.quit();
            }]
        interval: 300
        running: true
        repeat: true
        onTriggered: {
            const page = loader.item;
            if (page && Config.ready && !page.ioBusy && !page.countingDown)
                steps.shift()(page);
        }
    }
}
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class PageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory(prefix='theme-page-')
        cls.addClassCleanup(tmp.cleanup)
        base = Path(tmp.name)
        tree = qs_harness.copy_shell(base)
        (tree / 'themetest.qml').write_text(DRIVER.replace('PATHS', json.dumps(PATHS)))
        fail = '#!/bin/bash\nexit 1\n'
        bin_dir = qs_harness.build_bin(base, [*REAL, 'python3', 'sort', 'jq'], {
            'hyprctl': '#!/bin/bash\necho "[]"\n',
            'grim': '#!/bin/bash\ncp "$HOME/rotation/one.png" "${@: -1}"\n',
            'zenity': '#!/bin/bash\n[[ "$*" == *--save* ]] && echo "$HOME/out.mtheme" || echo "$HOME/in.mtheme"\n',
            **dict.fromkeys(['sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'quickshell', 'qs', 'gsettings',
                             'busctl', 'loginctl', 'secret-tool', 'curl', 'magick'], fail)}, guarded=('grim', 'zenity'))
        cls.home = home = base / 'home'
        (home / '.config/quickshell').mkdir(parents=True)
        (home / '.config/quickshell/ii').symlink_to(tree)
        (home / 'run').mkdir(mode=0o700)
        pictures = home / 'rotation'
        pictures.mkdir()
        (pictures / 'one.png').write_bytes(PIXEL)
        animations = home / '.config/hypr/hyprland/animations'
        animations.mkdir(parents=True)
        (animations / 'mybounce.lua').write_text('-- mine\n')
        (animations / 'active').write_text('mybounce\n')
        (animations.parent / 'general.lua').write_text((SHELL.parents[1] / 'hypr/hyprland/general.lua').read_text())
        config = json.loads(json.dumps(MINE))
        config['background'].update(wallpaperPath=str(pictures / 'one.png'),
                                    slideshow={'enable': True, 'folder': str(pictures)})
        (home / '.config/illogical-impulse').mkdir()
        (home / '.config/illogical-impulse/config.json').write_text(json.dumps(config))
        with tarfile.open(home / 'in.mtheme', 'w:gz') as tar:
            for name, blob in {'config.json': json.dumps(THEIRS).encode(), 'preview.png': PIXEL,
                               'meta.json': b'{"name": "Theirs", "slug": "theirs"}'}.items():
                info = tarfile.TarInfo(name)
                info.size = len(blob)
                tar.addfile(info, io.BytesIO(blob))
        out = qs_harness.run_qs(tree / 'themetest.qml', qs_harness.sealed_env(bin_dir, home, home / 'run'), 50)
        cls.lines, cls.problems, _ = qs_harness.read_run(out, 'TEST DONE', re.compile(r'ThemesConfig\.qml|themetest'))
        cls.themes = home / '.config/mainstream/themes'

    def assert_only_a_look(self, config):
        for path in PATHS:
            with self.subTest(path='.'.join(path)):
                self.assertIs(at(config, path), MISSING)

    def test_the_page_ran_and_every_listed_setting_exists(self):
        self.assertEqual(self.problems, [])
        # Older themes still carry this one, though nothing writes it anymore.
        self.assertIn('unknown=[["bar","seededWidgets"]]', next(line for line in self.lines if 'TEST DONE' in line))

    def test_a_saved_theme_leaves_them_out(self):
        saved = json.loads((self.themes / 'mine/config.json').read_text())
        self.assert_only_a_look(saved)
        self.assertEqual((saved['session']['menuSize'], saved['sounds']['theme']), (60, 'mine'))

    def test_an_exported_theme_names_nobody(self):
        with tarfile.open(self.home / 'out.mtheme') as tar:
            members = {m.name: (m.uid, m.gid, m.uname, m.gname) for m in tar}
            exported = json.load(tar.extractfile('config.json'))
        self.assert_only_a_look(exported)
        self.assertLessEqual({'config.json', 'meta.json', 'preview.png', 'wallpaper.png', 'slideshow/one.png',
                              'animations/mybounce.lua'}, set(members))
        self.assertEqual({name: owner for name, owner in members.items() if owner != (0, 0, '', '')}, {})

    def test_an_imported_theme_loses_theirs(self):
        imported = json.loads((self.themes / 'theirs/config.json').read_text())
        for path in PATHS:
            with self.subTest(path='.'.join(path)):
                self.assertIn(at(imported, path), (MISSING, at(MINE, path)))
        self.assertEqual(imported['session']['menuSize'], 90)


if __name__ == '__main__':
    unittest.main()
