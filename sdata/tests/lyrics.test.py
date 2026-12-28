#!/usr/bin/env python3
"""Synced lyrics and captions: which service lyrics.py asks for which song and what it reports,
then the same through LyricsService and the Lyrics view, offscreen. curl is a stand-in, so
nothing here reaches LRCLIB or YouTube. The shell part is skipped when qs is not installed.

On a desktop in use, give it a memory cap:
    systemd-run --user --scope -q -p MemoryMax=4G python3 sdata/tests/lyrics.test.py
"""
from pathlib import Path
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

import qs_harness
from qs_harness import QS, REAL, ROOT

KIT = Path(__file__).resolve().parent / 'lyrics'
SCRIPT = ROOT / 'dots/.config/quickshell/ii/scripts/lyrics/lyrics.py'
QUIET = ['sudo', 'pkexec', 'run0', 'pacman', 'systemctl', 'quickshell', 'qs', 'nmcli', 'hyprctl', 'df',
         'notify-send', 'xdg-open', 'pacman-conf', 'which', 'fc-list', 'jq', 'upower', 'busctl', 'gsettings',
         'git', 'pidof', 'cava', 'lscpu', 'ddcutil', 'brightnessctl', 'nvidia-smi', 'lspci',
         'intel_gpu_top', 'pw-play', 'paplay', 'ffplay', 'wpctl', 'pactl', 'setxkbmap', 'id',
         'pkill', 'pgrep', 'loginctl', 'flock', 'setsid', 'systemd-inhibit', 'checkupdates']
# Runs lyrics.py and nothing else.
PYTHON = '''#!/bin/bash
[[ "$1" == */scripts/lyrics/lyrics.py ]] || exit 1
exec /usr/bin/python3 "$@"
'''


def song(name, artist):
    return {'trackName': name, 'artistName': artist}


class ScriptTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='lyrics-')
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.bin = qs_harness.build_bin(self.base, [], {'curl': KIT / 'curl'}, guarded=('curl',))

    def ask(self, *args, youtube=None, lrclib=None):
        """What lyrics.py prints for args, and the services it asked, in order."""
        (self.base / 'answers.json').write_text(json.dumps({'youtube': youtube or {}, 'lrclib': lrclib or {}}))
        (self.base / 'calls.log').write_text('')
        done = subprocess.run([sys.executable, str(SCRIPT), *args], text=True, capture_output=True, timeout=30,
                              env={'PATH': str(self.bin), 'HOME': str(self.base), 'LYR_CTL': str(self.base)})
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertFalse((self.base / 'refused.log').exists(), 'an address the stand-in does not know')
        asked = []
        for line in (self.base / 'calls.log').read_text().splitlines():
            if line.split()[0] not in asked[-1:]:
                asked.append(line.split()[0])
        return done.stdout.splitlines(), asked

    LYRICS = '0.0§line one§2.0§line two§ok§lrclib'
    CAPTIONS = '0.0§caption one§2.0§caption two§ok§youtube'

    def test_a_song_outside_youtube_asks_lrclib_only(self):
        self.assertEqual(self.ask('Time', 'Pink Floyd', '413', '', '', '0', lrclib={'Time': song('Time', 'Pink Floyd')}),
                         ([self.LYRICS], ['lrclib']))
        self.assertEqual(self.ask('Time', 'Pink Floyd', '413'), (['not_found'], ['lrclib']))
        self.assertEqual(self.ask('Time', '', '413'), (['no_info'], []))

    def test_a_video_with_captions_shows_them(self):
        self.assertEqual(self.ask('Time', 'Pink Floyd', '413', 'abcdefghijk', youtube={'abcdefghijk': 'captions'},
                                  lrclib={'Time': song('Time', 'Pink Floyd')}), ([self.CAPTIONS], ['youtube']))
        self.assertEqual(self.ask('', '', '0', 'abcdefghijk', youtube={'abcdefghijk': 'captions'}),
                         ([self.CAPTIONS], ['youtube']))

    def test_a_video_without_captions_falls_back_to_lrclib(self):
        for youtube in ('none', 'fail'):
            with self.subTest(youtube=youtube):
                self.assertEqual(self.ask('Time', 'Pink Floyd', '413', 'abcdefghijk', youtube={'abcdefghijk': youtube},
                                          lrclib={'Time': song('Time', 'Pink Floyd')}),
                                 ([self.LYRICS], ['youtube', 'lrclib']))

    def test_youtube_music_asks_lrclib_first(self):
        captions = {'abcdefghijk': 'captions'}
        self.assertEqual(self.ask('Time', 'Pink Floyd', '413', 'abcdefghijk', 'music', youtube=captions,
                                  lrclib={'Time': song('Time', 'Pink Floyd')}), ([self.LYRICS], ['lrclib']))
        for lrclib in ('none', 'fail'):
            with self.subTest(lrclib=lrclib):
                self.assertEqual(self.ask('Time', 'Pink Floyd', '413', 'abcdefghijk', 'music', youtube=captions,
                                          lrclib={'Time': lrclib}), ([self.CAPTIONS], ['lrclib', 'youtube']))

    def test_a_video_needs_the_same_song(self):
        def shown(title, channel, record):
            return self.ask(title, channel, '200', 'abcdefghijk', lrclib={title: record})[0] == [self.LYRICS]
        for title, channel, record in (
                ('Never Gonna Give You Up', 'RickAstleyVEVO', song('Never Gonna Give You Up', 'Rick Astley')),
                ('Rick Astley - Never Gonna Give You Up', 'Label', song('Never Gonna Give You Up', 'Rick Astley')),
                ('Time', 'Pink Floyd - Topic', song('Time', 'Pink Floyd')),
                ('Under Pressure', 'Queen', song('Under Pressure', 'Queen & David Bowie')),
                ('夜に駆ける', 'YOASOBI', song('夜に駆ける', 'YOASOBI'))):
            with self.subTest(title=title, channel=channel):
                self.assertTrue(shown(title, channel, record))
        for title, channel, record in (
                ('Cooking with Water', 'Kitchen Stories', song('Water', 'Kitchen')),
                ('How Time works', 'Pink Floyd', song('Time', 'Pink Floyd')),
                ('Time', 'Some Channel', song('Time', 'Pink Floyd')),
                ('???', '!!!', song('...', '!!!'))):
            with self.subTest(title=title, channel=channel):
                self.assertFalse(shown(title, channel, record))

    def test_failures_name_the_service(self):
        self.assertEqual(self.ask('A', 'B', '9', 'abcdefghijk', youtube={'abcdefghijk': 'fail'})[0], ['offline§youtube'])
        self.assertEqual(self.ask('A', 'B', '9', 'abcdefghijk', lrclib={'A': 'fail'})[0], ['offline§lrclib'])
        self.assertEqual(self.ask('A', 'B', '9', lrclib={'A': 'fail'})[0], ['offline§lrclib'])
        self.assertEqual(self.ask('A', 'B', '9', 'abcdefghijk', lrclib={'A': 'limit'})[0], ['rate_limited§30'])

    def test_a_pause_lrclib_asked_for_is_kept(self):
        self.assertEqual(self.ask('A', 'B', '9', 'abcdefghijk', 'music', youtube={'abcdefghijk': 'captions'},
                                  lrclib={'A': 'limit'}), (['rate_limited§30', self.CAPTIONS], ['lrclib', 'youtube']))
        until = str(int(time.time() * 1000) + 20000)
        said, asked = self.ask('A', 'B', '9', 'abcdefghijk', '', until, lrclib={'A': song('A', 'B')})
        self.assertRegex(said[0], r'^rate_limited§(19|20)$')
        self.assertEqual(asked, ['youtube'])


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class ShellTests(unittest.TestCase):
    def test_service_and_view(self):
        with tempfile.TemporaryDirectory(prefix='lyrics-shell-') as tmp:
            base = Path(tmp)
            tree = qs_harness.copy_shell(base)
            shutil.copy(KIT / 'driver.qml', tree / 'lyricstest.qml')
            # A real player needs a session bus, so the driver hands the service one of its own.
            service = tree / 'services/LyricsService.qml'
            text = service.read_text()
            real = 'readonly property MprisPlayer activePlayer: MprisController.activePlayer'
            self.assertEqual(text.count(real), 1)
            service.write_text(text.replace(real, 'property var activePlayer: null'))
            bin_dir = qs_harness.build_bin(base, REAL, {'curl': KIT / 'curl', 'python3': PYTHON,
                                                        **dict.fromkeys(QUIET, '#!/bin/sh\nexit 1\n')},
                                           guarded=('curl', 'python3'))
            for name in ('home', 'config/illogical-impulse', 'state', 'cache', 'data', 'run', 'ctl'):
                (base / name).mkdir(parents=True)
            (base / 'run').chmod(0o700)
            (base / 'config/illogical-impulse/config.json').write_text('{}\n')
            ctl = base / 'ctl'
            (ctl / 'calls.log').touch()
            found = song('Any', 'Some Band')
            (ctl / 'answers.json').write_text(json.dumps({
                'youtube': {**dict.fromkeys(('captions001', 'captions002', 'captions003', 'captions004'), 'captions'),
                            'unreachable': 'fail'},
                'lrclib': {**{name: {**found, 'trackName': name}
                              for name in ('Plain Song', 'Video Song', 'Music Song', 'Paused Song', 'Paused Plain')},
                           'Lyrics Down': 'fail', 'Busy Song': 'limit'}}))
            env = qs_harness.sealed_env(bin_dir, base / 'home', base / 'run', xdg=base, LYR_CTL=str(ctl))
            out = qs_harness.run_qs(tree / 'lyricstest.qml', env, 90)
            problems = qs_harness.read_run(out, 'TEST DONE lyrics ', re.compile(r'lyricstest|LyricsService|Lyrics\.qml'))[1]
            problems += qs_harness.logged(ctl)
            self.assertEqual(problems, [], '\n'.join(problems))
            calls = (ctl / 'calls.log').read_text()
            self.assertNotIn('lrclib Paused', calls, 'LRCLIB is left alone while it asked for a pause')
            self.assertEqual(calls.count('youtube nocaption01'), 1, 'a song that comes back is not asked about again')


if __name__ == '__main__':
    unittest.main()
