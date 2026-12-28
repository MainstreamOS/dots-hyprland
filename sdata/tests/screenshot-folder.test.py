#!/usr/bin/env python3
"""Settings > Services > Screenshot Path, for the Print keys' script and for region screenshots,
and Video Recording Path for recordings.

Runs the shipped script, and the command the shell builds for a region, with stand-ins for
every tool that takes a picture or touches the clipboard. The second part needs qs.
"""
from pathlib import Path
import json
import re
import subprocess
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, SHELL

TOOLS = {
    'grim': '#!/bin/bash\n[[ $1 == - ]] && echo picture || echo picture > "$1"\n',
    'magick': '#!/bin/bash\necho picture\n',
    'wl-copy': '#!/bin/bash\ncat > "$HOME/clipboard"\n',
    'satty': '#!/bin/bash\necho "$*" > "$HOME/satty"\n',
    'hyprctl': '#!/bin/bash\necho \'[{"focused": true, "width": 3840, "height": 2160, "scale": 1.5}]\'\n',
    'xdg-user-dir': '#!/bin/bash\necho "$HOME/${TEST_PICTURES:-Pictures}"\n',
    'notify-send': '#!/bin/bash\nexit 1\n',
}
# What is in the field, and the folder it means under the home folder.
PATHS = {'': 'Pictures/Screenshots', '~/Shots': 'Shots', '~': '', '  ~/Spaced out ': 'Spaced out', '{home}/a "b" $(touch oops)\'s': 'a "b" $(touch oops)\'s'}

DRIVER = '''import QtQuick
import Quickshell
import qs.modules.common.functions
import qs.modules.common.utils

ShellRoot {
    Timer {
        interval: 300
        running: true
        onTriggered: {
            for (const typed of JSON.parse(Quickshell.env("TEST_PATHS"))) {
                const folder = FileUtils.typedPath(typed, "file://" + Quickshell.env("HOME") + "/Pictures/Screenshots");
                console.log("TEST GOT " + JSON.stringify([typed, folder, ScreenshotAction.getCommand(
                    0, 0, 10, 10, Quickshell.env("HOME") + "/full.png", ScreenshotAction.Action.Copy, folder)]));
            }
            console.log("TEST DONE");
            Qt.quit();
        }
    }
}
'''


class ScreenshotFolderTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix='screenshot-folder-')
        self.addCleanup(folder.cleanup)
        self.base = Path(folder.name)
        self.bin = qs_harness.build_bin(self.base, [*REAL, 'jq', 'tee'], TOOLS, guarded=('grim', 'magick', 'wl-copy', 'satty'))

    def home(self, name, config=None):
        home = self.base / name
        (home / '.config/illogical-impulse').mkdir(parents=True)
        if config is not None:
            (home / '.config/illogical-impulse/config.json').write_text(json.dumps(config))
        return home

    def shoot(self, home, *args, **env):
        done = subprocess.run([SHELL / 'scripts/images/screenshot.sh', *args], cwd=home, text=True, capture_output=True,
                              env={'PATH': str(self.bin), 'HOME': str(home), **env}, stdin=subprocess.DEVNULL)
        self.assertEqual((done.returncode, done.stderr), (0, ''))

    def pictures(self, home, folder):
        found = list(home.rglob('*.png'))
        self.assertEqual({p.parent for p in found}, {home / folder})
        self.assertEqual([p.read_text() for p in found], ['picture\n'])
        self.assertFalse((home / 'oops').exists())
        return found[0]

    def test_the_folder_in_settings(self):
        for i, (typed, folder) in enumerate(PATHS.items()):
            with self.subTest(typed=typed):
                home = self.home(f'home{i}')
                config = {'screenSnip': {'savePath': typed.replace('{home}', str(home))}}
                (home / '.config/illogical-impulse/config.json').write_text(json.dumps(config))
                self.shoot(home)
                self.pictures(home, folder)
                self.assertEqual((home / 'clipboard').read_text(), 'picture\n')

    def test_what_each_key_does(self):
        home = self.home('file', {'screenSnip': {'savePath': '~/Shots'}})
        self.shoot(home, '--file-only')
        self.pictures(home, 'Shots')
        self.assertFalse((home / 'clipboard').exists() or (home / 'satty').exists())
        home = self.home('satty', {'screenSnip': {'savePath': '~/Shots'}})
        self.shoot(home, '--satty')
        self.assertEqual((home / 'satty').read_text(), f'--filename {self.pictures(home, "Shots")} --resize 1280x720\n')
        self.assertTrue((home / 'clipboard').exists())

    def test_without_a_usable_folder(self):
        self.shoot(home := self.home('no-config'))
        self.pictures(home, 'Pictures/Screenshots')
        self.shoot(home := self.home('translated', {}), TEST_PICTURES='Bilder')
        self.pictures(home, 'Bilder/Screenshots')
        # A drive that isn't there: its folder can't be made.
        home = self.home('unplugged')
        (home / 'media').mkdir(mode=0o500)
        (home / '.config/illogical-impulse/config.json').write_text(
            json.dumps({'screenSnip': {'savePath': str(home / 'media/USB/Shots')}}))
        self.shoot(home)
        self.pictures(home, 'Pictures/Screenshots')

    def test_recordings(self):
        stand_in = {**dict.fromkeys(('pgrep', 'pactl', 'notify-send', 'slurp', 'pkill'), '#!/bin/bash\nexit 1\n'), 'hyprctl': TOOLS['hyprctl'],
                    'wf-recorder': '#!/bin/bash\npwd > "$HOME/recorded-in"\n'}
        (self.base / 'recorder').mkdir()
        tools = qs_harness.build_bin(self.base / 'recorder', [*REAL, 'jq'], stand_in, guarded=('wf-recorder', 'pkill', 'pgrep'))
        for i, (typed, folder) in enumerate({**PATHS, '': 'Videos', '{home}/media/USB/Shots': 'Videos'}.items()):
            with self.subTest(typed=typed):
                home = self.home(f'recorder{i}', {})
                (home / 'media').mkdir(mode=0o500)
                (home / '.config/illogical-impulse/config.json').write_text(
                    json.dumps({'screenRecord': {'savePath': typed.replace('{home}', str(home))}}))
                subprocess.run([SHELL / 'scripts/videos/record.sh', '--region', '0,0 10x10'], cwd=home, capture_output=True, timeout=20,
                               env={'PATH': str(tools), 'HOME': str(home), 'XDG_RUNTIME_DIR': str(home)}, stdin=subprocess.DEVNULL)
                self.assertEqual((home / 'recorded-in').read_text().strip(), str(home / folder).rstrip('/'))

    @unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
    def test_region_screenshots(self):
        tree = qs_harness.copy_shell(self.base)
        (tree / 'foldertest.qml').write_text(DRIVER)
        home = self.home('region')
        (home / 'run').mkdir(mode=0o700)
        (home / 'media').mkdir(mode=0o500)
        cases = {**PATHS, '{home}/media/USB/Shots': 'Pictures/Screenshots'}
        paths = [typed.replace('{home}', str(home)) for typed in cases]
        env = qs_harness.sealed_env(self.bin, home, home / 'run', TEST_PATHS=json.dumps(paths))
        out = qs_harness.run_qs(tree / 'foldertest.qml', env, 30)
        lines, problems, _ = qs_harness.read_run(out, 'TEST DONE', re.compile(r'FileUtils|ScreenshotAction|foldertest'))
        self.assertEqual(problems, [])
        got = [json.loads(line.split('TEST GOT ', 1)[1]) for line in lines if 'TEST GOT ' in line]
        self.assertEqual([g[0] for g in got], paths)
        for (typed, folder, command), wanted in zip(got, cases.values()):
            with self.subTest(folder=folder):
                self.assertEqual(Path(folder), Path(typed) if 'media' in typed else home / wanted)
                (home / 'full.png').write_text('whole screen')
                (home / 'clipboard').unlink(missing_ok=True)
                subprocess.run(command, cwd=home, env={'PATH': str(self.bin), 'HOME': str(home)}, check=True, stdin=subprocess.DEVNULL)
                self.pictures(home, wanted).unlink()
                self.assertEqual((home / 'clipboard').read_text(), 'picture\n')


if __name__ == '__main__':
    unittest.main()
