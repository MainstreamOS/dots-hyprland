#!/usr/bin/env python3
"""The notices of end-session.sh and record.sh are in the shell's language, and in English on a PC
without the translation library. Each script runs in a sandbox with stand-ins for everything that
would end a session, close a window or record. Skipped when bubblewrap can't make a sandbox."""
from pathlib import Path
import json
import shutil
import subprocess
import tempfile
import unittest

from qs_harness import REAL, ROOT, SHELL, build_bin, sandbox_works

HOME = '/home/t'
QUIET = '#!/usr/bin/bash\nexit 0\n'
STAND_INS = {
    'notify-send': '#!/usr/bin/bash\nprintf "%s|" "$@" >> /box/notices; echo >> /box/notices; echo 7\n',
    'hyprctl': '''#!/usr/bin/bash
case "$*" in
    "clients -j") cat /box/windows ;;
    "monitors -j") echo '[{"focused": true, "name": "DP-1", "colorManagementPreset": "srgb"}]' ;;
esac
''',
    'busctl': '#!/usr/bin/bash\n[[ -f /box/holder ]] || exit 1\nprintf \'{"data": [[["shutdown", "%s", "", "block", 0, 1]]]}\' "$(</box/holder)"\n',
    'slurp': '#!/usr/bin/bash\n[[ -f /box/region ]]\n',
    'pgrep': '#!/usr/bin/bash\nexit 1\n',
    **dict.fromkeys(('systemctl', 'loginctl', 'sudo', 'pkexec', 'run0', 'pkill', 'wf-recorder', 'pactl', 'ffmpeg', 'xdg-open'), QUIET),
}
GERMAN = {
    'Shut down canceled': 'Herunterfahren abgebrochen',
    'Shutting down': 'Wird heruntergefahren',
    "%s isn't done yet, so your PC needs to stay on for now. Try again in a few minutes.": '%s ist noch nicht fertig.',
    "Waiting for %s to close. If it's asking to save your work, answer it there.": 'Warten auf %s.',
    "%s didn't close. Save your work there, then try again.": '%s wurde nicht geschlossen.',
    'Recorder': 'Rekorder',
    'Recording canceled': 'Aufnahme abgebrochen',
    'No area was picked': 'Kein Bereich ausgewählt',
}


@unittest.skipUnless(sandbox_works(), 'bubblewrap can\'t make a sandbox here')
class ScriptTexts(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='script-texts-')
        self.addCleanup(tmp.cleanup)
        self.box = box = Path(tmp.name)
        home = box / 'home'
        for folder in (home / '.config/illogical-impulse', home / '.config/quickshell/ii/translations', box / 'session'):
            folder.mkdir(parents=True)
        (home / '.config/illogical-impulse/config.json').write_text(json.dumps(
            {'language': {'ui': 'de_DE'}, 'screenRecord': {'savePath': f'{HOME}/Videos'}}))
        (home / '.config/quickshell/ii/translations/de_DE.json').write_text(json.dumps(GERMAN))
        build_bin(box, [*REAL, 'jq', 'flock', 'id', 'cut', 'getent', 'timeout', 'paste', 'sort', 'seq'], STAND_INS,
                  guarded=('systemctl', 'loginctl', 'sudo', 'pkill', 'hyprctl', 'notify-send'))
        script = (SHELL / 'scripts/session/end-session.sh').read_text()
        self.assertEqual(script.count('TIMEOUT=30\n'), 1)
        (box / 'session/end-session.sh').write_text(script.replace('TIMEOUT=30\n', 'TIMEOUT=5\n'))
        shutil.copy(SHELL / 'scripts/session/blocked-by.sh', box / 'session')
        (box / 'session/snapshot.sh').write_text('exit 0\n')
        shutil.copy(SHELL / 'scripts/videos/record.sh', box)
        (box / 'windows').write_text('[]')

    def notices(self, *command, library=True):
        (self.box / 'notices').write_text('')
        library = ['--ro-bind', str(ROOT / 'sdata/lib/tr.sh'), '/usr/local/lib/mainstream-tr.sh'] if library else []
        subprocess.run(['bwrap', '--unshare-all', '--die-with-parent', '--ro-bind', '/usr', '/usr', '--tmpfs', '/usr/local', *library,
                        '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/lib64', '/lib64',
                        '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp', '--bind', str(self.box / 'home'), HOME,
                        '--bind', str(self.box), '/box', '--clearenv', '--setenv', 'PATH', '/box/bin', '--setenv', 'HOME', HOME,
                        '--setenv', 'LANG', 'C.UTF-8', '--setenv', 'XDG_DATA_DIRS', '/nowhere',
                        '/usr/bin/bash', '-c', '"$@"; sleep 0.3', '-', *command],
                       stdin=subprocess.DEVNULL, capture_output=True, timeout=40)
        return (self.box / 'notices').read_text()

    def test_a_shut_down_held_by_something(self):
        (self.box / 'holder').write_text('Backup')
        poweroff = ('bash', '/box/session/end-session.sh', 'poweroff')
        self.assertEqual(self.notices(*poweroff), '-a|Mainstream|--|Herunterfahren abgebrochen|Backup ist noch nicht fertig.|\n')
        self.assertEqual(self.notices(*poweroff, library=False), "-a|Mainstream|--|Shut down canceled|Backup isn't done yet, "
                         'so your PC needs to stay on for now. Try again in a few minutes.|\n')
        # Not translated yet.
        (self.box / 'holder').write_text('Mainstream OS')
        self.assertIn('|Mainstream is installing updates, so your PC needs to stay on for now.', self.notices(*poweroff))

    def test_an_app_that_stays_open(self):
        (self.box / 'windows').write_text('[{"address": "0x1", "pid": 0, "class": "org.gnome.TextEditor"}]')
        self.assertEqual(self.notices('bash', '/box/session/end-session.sh', 'poweroff'),
                         '-p|-a|Mainstream|Wird heruntergefahren|Warten auf TextEditor.|\n'
                         '-r|7|-a|Mainstream|Herunterfahren abgebrochen|TextEditor wurde nicht geschlossen.|\n')

    def test_the_recorder(self):
        self.assertEqual(self.notices('bash', '/box/record.sh'), 'Aufnahme abgebrochen|Kein Bereich ausgewählt|-a|Rekorder|\n')
        self.assertEqual(self.notices('bash', '/box/record.sh', library=False), 'Recording canceled|No area was picked|-a|Recorder|\n')
        self.assertRegex(self.notices('bash', '/box/record.sh', '--fullscreen'), r'^Starting recording\|recording_[-_.0-9]+\.mp4\|-a\|Rekorder\|\n$')


if __name__ == '__main__':
    unittest.main()
