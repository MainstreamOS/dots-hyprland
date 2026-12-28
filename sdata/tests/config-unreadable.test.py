#!/usr/bin/env python3
"""A config.json that can't be read is kept aside, untouched, before anything can write over it.

Runs the real Config in Quickshell, offscreen, with a home of its own, no session bus and stand-ins
for gdbus and notify-send. Skipped when qs is not installed.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import re
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL

DRIVER = '''import QtQuick
import Quickshell
import qs.modules.common

ShellRoot {
    Timer {
        property int step: 0
        interval: 3200
        running: Config.ready
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (step === 0 && Quickshell.env("BREAK_LATER")) {
                Quickshell.execDetached(["cp", Quickshell.env("HOME") + "/broken.json", Config.filePath]);
            } else if (step === 1) {
                Quickshell.execDetached(["cp", Config.filePath, Quickshell.env("HOME") + "/before-a-change.json"]);
                change.start();
            } else if (step === 2) {
                console.log("TEST DONE timeout=" + Config.options.osd.timeout);
                Qt.quit();
            }
            step += 1;
        }
    }
    Timer {
        id: change
        interval: 500
        onTriggered: Config.options.osk.layout = "changed"
    }
}
'''
GOOD = b'{"osd": {"timeout": 250}}'
COMMA = b'{"osd": {"timeout": 250}, "ai": {"systemPrompt": "caf\xe9 \xc3\xa9",},}\n'
# What the file holds, and whether it is kept aside.
CASES = {'a stray comma': (COMMA, True), 'cut off': (GOOD[:-4], True), 'a list': (b'[]', True), 'null': (b'null', True),
         'good': (GOOD, False), 'empty': (b'', False), 'only blank lines': (b'\n\n', False), 'missing': (None, False),
         'good, then broken while running': (GOOD, False)}


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class ConfigUnreadableTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='config-unreadable-')
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.tree = qs_harness.copy_shell(self.base)
        (self.tree / 'configtest.qml').write_text(DRIVER)
        self.bin = qs_harness.build_bin(self.base, REAL, {
            'gdbus': '#!/bin/bash\necho "$*" >> "$HOME/waited"\n',
            'notify-send': '#!/bin/bash\n[[ -s $HOME/waited ]] && printf "%s\\n" "$*" >> "$HOME/notices"\n',
            **dict.fromkeys(['sudo', 'pkexec', 'run0', 'systemctl', 'hyprctl', 'gsettings', 'busctl', 'loginctl',
                             'secret-tool'], '#!/bin/bash\nexit 1\n')}, guarded=('gdbus', 'notify-send'))

    def start(self, home, **env):
        """Quickshell with that home until a setting has changed, then the problems, the settings
        folder, the file as it was before the change, and the notices so far."""
        out = qs_harness.run_qs(self.tree / 'configtest.qml',
                                qs_harness.sealed_env(self.bin, home, home / 'run', **env), 40)
        problems = qs_harness.read_run(out, 'TEST DONE', re.compile(r'Config\.qml|configtest'),
                                       expected=re.compile('Failed to deserialize json|File does not exist'))[1]
        folder = {entry.name: entry.read_bytes() for entry in (home / '.config/illogical-impulse').glob('config.json*')}
        notices = (home / 'notices').read_text().splitlines() if (home / 'notices').exists() else []
        return problems, folder, (home / 'before-a-change.json').read_bytes(), notices, out

    def run_case(self, name):
        text = CASES[name][0]
        home = self.base / re.sub(r'\W+', '-', name)
        (home / '.config/illogical-impulse').mkdir(parents=True)
        (home / 'run').mkdir(mode=0o700)
        (home / 'broken.json').write_bytes(COMMA)
        if text is not None:
            (home / '.config/illogical-impulse/config.json').write_bytes(text)
        later = {'BREAK_LATER': '1'} if 'while running' in name else {}
        return home, self.start(home, **later)

    def test_cases(self):
        with ThreadPoolExecutor(max_workers=9) as pool:
            results = dict(zip(CASES, pool.map(self.run_case, CASES)))
        for name, (home, (problems, folder, before, notices, out)) in results.items():
            text, kept = CASES[name]
            with self.subTest(name):
                self.assertEqual(problems, [])
                if text is not None:
                    self.assertEqual(before, COMMA if 'while running' in name else text)
                self.assertEqual(json.loads(folder.pop('config.json'))['osk']['layout'], 'changed')
                self.assertEqual(list(folder.values()), [text] if kept else [])
                self.assertEqual(len(notices), kept)
                if kept:
                    self.assertIn(str(home / '.config/illogical-impulse' / next(iter(folder))), notices[0])
                if name.startswith('good'):
                    self.assertIn('TEST DONE timeout=250', out)

    def test_the_same_mistake_twice_keeps_one_copy(self):
        home, first = self.run_case('a stray comma')
        (home / '.config/illogical-impulse/config.json').write_bytes(COMMA)
        second = self.start(home)
        self.assertEqual(second[0], [])
        self.assertEqual(len(second[1]), 2)
        self.assertEqual(first[1].keys(), second[1].keys())


if __name__ == '__main__':
    unittest.main()
