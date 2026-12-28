#!/usr/bin/env python3
"""KeyringStorage never writes over stored keys it hasn't read, and says when a key wasn't saved.

Runs the real service and scripts/keyring/try_lookup.sh in Quickshell, offscreen, with no session
bus and with stand-ins for secret-tool and busctl, so the real keyring is never asked. Skipped when
qs is not installed.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import re
import shutil
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL

KIT = Path(__file__).resolve().parent / 'keyring-storage'
QUIET = ['sudo', 'pkexec', 'run0', 'systemctl', 'hyprctl', 'python3', 'gsettings', 'loginctl']
STORED = {'apiKeys': {'old': 'key-old'}, 'googleCloud': {'serviceAccountKey': {'project_id': 'p'}}}


def with_keys(*names):
    return {**STORED, 'apiKeys': {**STORED['apiKeys'], **{name: f'key-{name}' for name in names}}}


# entry, locked, an answer for each unlock prompt, the steps, then what's stored in the end,
# whether the keys count as read, the prompts shown and the notices sent. Each key set hears once
# whether it was saved.
CASES = {
    'read, unlocked': (STORED, False, [], ['read'], STORED, True, 0, 0),
    'read, locked, prompt closed': (STORED, True, ['close'], ['read'], STORED, False, 1, 0),
    'prompt closed, then a key is set': (STORED, True, ['close', 'password'], ['read', ['new']], with_keys('new'), True, 2, 0),
    'a key is set, both prompts closed': (STORED, True, ['close', 'close'], ['read', ['new']], STORED, False, 2, 1),
    'two keys while the prompt is up': (STORED, True, ['password'], [['a', 'b']], with_keys('a', 'b'), True, 1, 0),
    'unlocked elsewhere, then the prompt is closed': (STORED, True, ['meanwhile'], ['read'], STORED, True, 1, 0),
    'first key, locked': (None, True, ['password'], ['read', ['new']], {'apiKeys': {'new': 'key-new'}}, True, 1, 0),
    'first key, locked, prompt closed': (None, True, ['close'], ['read', ['new']], None, True, 1, 1),
    'first two keys, one prompt': (None, True, ['password'], ['read', ['a', 'b']], {'apiKeys': {'a': 'key-a', 'b': 'key-b'}}, True, 1, 0),
    'nothing stored, unlocked': (None, False, [], ['read'], None, True, 0, 0),
    'the keyring answers nothing': ('broken', True, [], [['new']], None, False, 0, 1),
    'an entry that is not JSON': ('{"apiKeys":', False, [], ['read'], '{"apiKeys":', True, 0, 0),
}


class Bench:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='keyring-storage-')
        self.base = Path(self.tmp.name)
        self.tree = qs_harness.copy_shell(self.base)
        shutil.copy(KIT / 'driver.qml', self.tree / 'keystest.qml')
        self.bin = qs_harness.build_bin(self.base, REAL, {
            'secret-tool': KIT / 'stubs/secret-tool', 'busctl': KIT / 'stubs/busctl',
            'notify-send': '#!/bin/bash\necho notice >> "$KEYS_CTL/calls.log"\n',
            **dict.fromkeys(QUIET, '#!/bin/bash\nexit 1\n')}, guarded=('secret-tool', 'busctl'))

    def close(self):
        self.tmp.cleanup()

    def run_case(self, name):
        entry, locked, answers, steps = CASES[name][:4]
        place = self.base / re.sub(r'\W+', '-', name)
        ctl = place / 'ctl'
        for folder in ('home', 'config/illogical-impulse', 'state', 'cache', 'data', 'run', 'ctl'):
            (place / folder).mkdir(parents=True)
        (place / 'run').chmod(0o700)
        (ctl / 'calls.log').touch()
        (ctl / 'answers').write_text(''.join(f'{answer}\n' for answer in answers))
        if entry == 'broken':
            (ctl / 'broken').touch()
        elif entry is not None:
            (ctl / 'entry').write_text(entry if isinstance(entry, str) else json.dumps(entry))
        if locked:
            (ctl / 'locked').touch()
        env = qs_harness.sealed_env(self.bin, place / 'home', place / 'run', xdg=place,
                                    KEYS_CTL=str(ctl), KEYS_STEPS=json.dumps(steps))
        out = qs_harness.run_qs(self.tree / 'keystest.qml', env, 60)
        problems = qs_harness.read_run(out, 'TEST DONE', re.compile('KeyringStorage|keystest'),
                                       expected=re.compile('Failed to get keyring data'))[1]
        calls = (ctl / 'calls.log').read_text().split('\n')
        stored = (ctl / 'entry').read_text() if (ctl / 'entry').exists() else None
        done = re.search(r'TEST DONE (\{.*\})', out)
        return problems, calls, stored, json.loads(done.group(1)) if done else {}


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class KeyringStorageTests(unittest.TestCase):
    def test_cases(self):
        bench = Bench()
        self.addCleanup(bench.close)
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = list(pool.map(bench.run_case, CASES))
        for name, (problems, calls, stored, done) in zip(CASES, results):
            steps, wanted, loaded, prompts, notices = CASES[name][3:]
            with self.subTest(name):
                self.assertEqual(problems, [])
                if stored is not None and not isinstance(wanted, str):
                    stored = json.loads(stored)
                self.assertEqual(stored, wanted)
                self.assertEqual(done['loaded'], loaded)
                self.assertEqual(calls.count('prompt'), prompts)
                self.assertEqual(calls.count('notice'), notices)
                self.assertEqual(done['answers'], [f"{key} {'false' if notices else 'true'}"
                                                   for step in steps if step != 'read' for key in step])
                if steps == ['read']:
                    self.assertNotIn('secret-tool store', calls)


if __name__ == '__main__':
    unittest.main()
