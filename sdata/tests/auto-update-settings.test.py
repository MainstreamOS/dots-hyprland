#!/usr/bin/env python3
"""Settings > Update, the Automatic updates section: its switch, the schedule rows under it
and the status line, against the real page and the real automatic updates service.

The cases in auto-update-settings/driver.qml load UpdateConfig.qml as Settings does, in a
process that is not the main shell. Each Quickshell is started offscreen with an empty
environment, a home of its own, no session or system bus, and a PATH that holds nothing but
stand-ins and a few plain tools, so it cannot reach the desktop it is run from. pkexec and
sudo are stand-ins that write down what they were asked and play the system's part (the
marker the switch reads); qs writes down what Settings asks of the main shell. Skipped when
qs is not installed.

One case:  python3 sdata/tests/auto-update-settings.test.py -k pending
On a desktop in use, give it a memory cap:
    systemd-run --user --wait --pipe --same-dir -p MemoryMax=4G -- python3 sdata/tests/auto-update-settings.test.py
AU_SETTINGS_SHOTS=<folder> keeps a picture of the section from the cases that take one.
"""
import json
from pathlib import Path
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
SHELL = ROOT / 'dots/.config/quickshell/ii'
KIT = Path(__file__).resolve().parent / 'auto-update-settings'
QS = shutil.which('qs', path='/usr/bin:/usr/local/bin')

SETUP_ON = '/usr/lib/mainstream/auto-update-setup on'
SETUP_OFF = '/usr/lib/mainstream/auto-update-setup off'
SETUP_SCHEDULE = '/usr/lib/mainstream/auto-update-setup schedule'
QUICK_OFF = '-n /usr/lib/mainstream/auto-update --off'

# Plain tools the page, the service's facts script and the stand-ins use.
REAL = ['bash', 'sh', 'cat', 'sed', 'awk', 'tail', 'head', 'stat', 'date', 'grep', 'rm', 'touch',
        'mkdir', 'dirname', 'readlink', 'sleep', 'env', 'tr', 'mv', 'cp', 'ls', 'basename',
        'find', 'true', 'chmod', 'flock', 'setsid', 'cmp', 'sort', 'wc', 'test']
# Never for real from a test: each records the attempt and fails.
REFUSED = ['run0', 'makepkg', 'notify-send', 'systemd-inhibit', 'systemctl', 'nmcli',
           'quickshell', 'loginctl', 'reboot', 'shutdown', 'poweroff']
# Asked by the page or by other parts of the shell as they load; they get nothing.
QUIET = ['pacman', 'pidof', 'pkill', 'pgrep', 'yay', 'paru', 'hyprctl', 'curl', 'xdg-open',
         'pacman-conf', 'which', 'python3', 'fc-list', 'jq', 'upower', 'busctl', 'gsettings', 'git',
         'timeout', 'whoami']
# The next exit code a stand-in gives, one per line in <name>.codes; 0 once the list is used up.
NEXT_CODE = ('code=0\n'
             'if [[ -s "$PAGE_CTL/$1.codes" ]]; then\n'
             '    code=$(head -n 1 "$PAGE_CTL/$1.codes")\n'
             '    sed -i 1d "$PAGE_CTL/$1.codes"\n'
             'fi\n')
STUBS = {
    # The polkit helper: on writes the marker anew, off removes it. Each takes a moment, long
    # enough for a test to see the switch held; a slow one takes a second after writing the
    # marker, as the real one does checking that the new rule works.
    'pkexec': '#!/usr/bin/bash\n'
              'printf \'%s\\n\' "$*" >> "$PAGE_CTL/pkexec.log"\n'
              'next() {\n' + NEXT_CODE + '}\n'
              'next pkexec\n'
              'case "$*" in\n'
              f'    "{SETUP_ON}") [[ $code == 0 ]] && printf \'tester\\n\' > "$PAGE_SYS/markers/1000" ;;\n'
              # With a schedule, as auto-update-setup from 5.0 on takes it, it is kept beside the marker.
              f'    "{SETUP_ON} "*) [[ $code == 0 ]] && printf \'tester\\n\' > "$PAGE_SYS/markers/1000" \\\n'
              '        && printf \'frequency=%s\\nday=%s\\ntime=%s\\n\' "$3" "$4" "$5" > "$PAGE_SYS/markers/1000.schedule" ;;\n'
              f'    "{SETUP_SCHEDULE} "*) [[ $code == 0 ]] \\\n'
              '        && printf \'frequency=%s\\nday=%s\\ntime=%s\\n\' "$3" "$4" "$5" > "$PAGE_SYS/markers/1000.schedule" ;;\n'
              f'    "{SETUP_OFF}") [[ $code == 0 ]] && rm -f "$PAGE_SYS/markers/1000" ;;\n'
              '    *) echo "pkexec $*" >> "$PAGE_CTL/refused.log"; exit 97 ;;\n'
              'esac\n'
              'if [[ -e "$PAGE_CTL/pkexec.slow" ]]; then sleep 1; else sleep 0.3; fi\n'
              'exit "$code"\n',
    # The grant's own way off, which needs no password.
    'sudo': '#!/usr/bin/bash\n'
            'printf \'%s\\n\' "$*" >> "$PAGE_CTL/sudo.log"\n'
            'next() {\n' + NEXT_CODE + '}\n'
            'next sudo\n'
            f'[[ "$*" == "{QUICK_OFF}" ]] || {{ echo "sudo $*" >> "$PAGE_CTL/refused.log"; exit 97; }}\n'
            '[[ $code == 0 ]] && rm -f "$PAGE_SYS/markers/1000"\n'
            'sleep 0.3\n'
            'exit "$code"\n',
    # What Settings asks of the main shell.
    'qs': '#!/usr/bin/bash\nprintf \'%s\\n\' "$*" >> "$PAGE_CTL/qs.log"\nexit 0\n',
    # A fixed account, an administrator unless the case says otherwise.
    'id': '#!/usr/bin/bash\n'
          'case "${1:-}" in\n'
          '    -u) echo 1000 ;;\n'
          '    -un) echo tester ;;\n'
          '    -nG) if [[ -e "$PAGE_CTL/id.groups" ]]; then cat "$PAGE_CTL/id.groups"; else echo "tester wheel"; fi ;;\n'
          '    *) exit 1 ;;\n'
          'esac\n',
    # Nothing is waiting.
    'checkupdates': '#!/usr/bin/bash\nexit 2\n',
}
REFUSE = '#!/usr/bin/bash\necho "$(basename "$0") $*" >> "${PAGE_CTL:-/dev/null}/refused.log" 2>/dev/null\nexit 97\n'
# The tools that must never be reached for real.
GUARDED = ['pkexec', 'sudo', 'run0', 'systemctl', 'notify-send']
# Warnings from these files fail a case even when its own checks pass.
WATCHED = re.compile(r'UpdateConfig\.qml|settingstest\.qml|ConfigComboBox\.qml|ConfigSelectionArray\.qml|'
                     r'TimeField\.qml|AutoUpdate\.qml|SubtleNoticeBox\.qml')
TROUBLE = re.compile(r'WARN|ERROR|ReferenceError|TypeError|is not a type|not defined|Cannot ')
EXPECTED = re.compile(r'Read of .* failed: File does not exist')


def executable(path, text):
    path.write_text(text)
    path.chmod(0o755)


def build_tree(base):
    """A copy of the shell with the test driver in it."""
    tree = base / 'quickshell/ii'
    shutil.copytree(SHELL, tree, symlinks=True)
    # These two open a panel, which needs a compositor. Nothing here uses them.
    for name in ('Idle.qml', 'NotificationImageCache.qml'):
        (tree / 'services' / name).write_text('pragma Singleton\nimport Quickshell\n\nSingleton {}\n')
    shutil.copy(KIT / 'driver.qml', tree / 'settingstest.qml')
    executable(tree / 'scripts/update/finished-sound.sh', '#!/usr/bin/bash\nexit 0\n')
    return tree


def build_bin(base):
    """The only folder on PATH. Refuses to go on when anything would resolve elsewhere."""
    bin_dir = base / 'bin'
    bin_dir.mkdir()
    for name in REAL:
        os.symlink(f'/usr/bin/{name}', bin_dir / name)
    for name, text in STUBS.items():
        executable(bin_dir / name, text)
    for name in REFUSED:
        executable(bin_dir / name, REFUSE)
    for name in QUIET:
        executable(bin_dir / name, '#!/usr/bin/bash\nexit 1\n')
    for name in list(STUBS) + REFUSED + QUIET:
        found = subprocess.run(['/usr/bin/bash', '-c', f'command -v {name}'], env={'PATH': str(bin_dir)},
                               capture_output=True, text=True).stdout.strip()
        if found != str(bin_dir / name) or (bin_dir / name).is_symlink():
            raise RuntimeError(f'{name} would run {found!r}, not its stand-in; nothing was started')
    for name in GUARDED:
        if not (bin_dir / name).is_file() or (bin_dir / name).is_symlink():
            raise RuntimeError(f'{name} has no stand-in; nothing was started')
    return bin_dir


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class AutomaticUpdatesSectionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='auto-update-settings-')
        cls.base = Path(cls.tmp.name)
        cls.tree = build_tree(cls.base)
        cls.bin = build_bin(cls.base)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.place = Path(tempfile.mkdtemp(prefix='case-', dir=self.base))
        self.home = self.place / 'home'
        self.state = self.home / '.local/state/mainstream'
        self.ctl = self.place / 'ctl'
        self.sys = self.place / 'sys'
        for folder in (self.state, self.ctl, self.sys / 'markers', self.place / 'run'):
            folder.mkdir(parents=True)
        (self.place / 'run').chmod(0o700)
        # Installed by default: the entry script is there, and the marker folder with it.
        self.entry(True)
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
            'PAGE_CTL': str(self.ctl),
            'PAGE_SYS': str(self.sys),
            'PAGE_SHOTS': os.environ.get('AU_SETTINGS_SHOTS', str(self.place / 'shots')),
        }

    def entry(self, present):
        entry = self.sys / 'entry'
        if present:
            executable(entry, '#!/bin/sh\nexit 0\n')
        else:
            entry.unlink(missing_ok=True)

    def turned_on(self):
        (self.sys / 'markers/1000').write_text('tester\n')

    def schedules_kept(self, frequency=None, day=None, time_of_day=None):
        """An installed auto-update-setup that keeps the schedule, and its copy when given."""
        (self.sys / 'auto-update-setup').write_text('usage: auto-update-setup schedule FREQUENCY DAY TIME\n')
        if frequency:
            (self.sys / 'markers/1000.schedule').write_text(f'frequency={frequency}\nday={day}\ntime={time_of_day}\n')

    def record(self, **fields):
        (self.state / 'auto-update.json').write_text(json.dumps(fields))

    def codes(self, name, *codes):
        (self.ctl / f'{name}.codes').write_text(''.join(f'{code}\n' for code in codes))

    def read(self, name):
        path = self.ctl / name
        return path.read_text() if path.exists() else ''

    def run_case(self, case):
        # Into a file: a pipe would be held open by whatever the case leaves running.
        with open(self.place / 'qs.out', 'w+') as said:
            try:
                subprocess.run([QS, '-p', str(self.tree / 'settingstest.qml')], env={**self.env, 'PAGE_CASE': case},
                               stdin=subprocess.DEVNULL, stdout=said, stderr=subprocess.STDOUT, timeout=120)
                late = ''
            except subprocess.TimeoutExpired:
                late = '\nTEST FAIL: Quickshell did not exit\n'
            said.seek(0)
            out = said.read() + late
        lines = [re.sub(r'\x1b\[[0-9;]*m', '', line) for line in out.splitlines()]
        problems = [line.split('TEST ', 1)[1] for line in lines if 'TEST FAIL' in line]
        problems += [line.strip() for line in lines if WATCHED.search(line) and TROUBLE.search(line)
                     and 'TEST ' not in line and not EXPECTED.search(line)]
        finished = [line for line in lines if f'TEST DONE {case} ' in line]
        if not finished:
            problems.append('the case did not finish:\n' + '\n'.join(lines[-25:]))
        elif ' checks=0 ' in finished[0]:
            problems.append('the case checked nothing')
        if (self.ctl / 'refused.log').exists():
            problems.append('refused.log: ' + self.read('refused.log').strip())
        self.assertEqual(problems, [], '\n'.join(problems))
        return [line.split('TEST NOTE ', 1)[1] for line in lines if 'TEST NOTE ' in line]

    def assert_refreshed(self, times):
        # One call: Settings re-reads by itself and tells the main shell.
        self.assertEqual(self.read('qs.log').count('-c ii ipc call autoUpdate refresh\n'), times, self.read('qs.log'))

    def test_section_is_dimmed_until_the_update_brings_it(self):
        self.entry(False)
        self.run_case('unavailable')
        self.assertEqual(self.read('pkexec.log') + self.read('sudo.log'), '')

    def test_standard_account_cannot_turn_it_on(self):
        (self.ctl / 'id.groups').write_text('tester users\n')
        self.run_case('standard')
        self.assertEqual(self.read('pkexec.log') + self.read('sudo.log'), '')

    def test_switch_turns_it_on_through_the_polkit_helper(self):
        (self.ctl / 'pkexec.slow').touch()
        self.run_case('turn-on')
        self.assertEqual(self.read('pkexec.log'), SETUP_ON + '\n')
        self.assertEqual(self.read('sudo.log'), '')
        self.assert_refreshed(1)

    def test_refusals_and_failures_turning_it_on(self):
        self.codes('pkexec', 126, 127, 3, 4, 5, 2)
        self.run_case('turn-on-refused')
        self.assertEqual(self.read('pkexec.log'), (SETUP_ON + '\n') * 6)
        self.assertFalse((self.sys / 'markers/1000').exists())
        self.assert_refreshed(6)

    def test_switch_turns_it_off_without_a_password(self):
        self.turned_on()
        self.run_case('turn-off')
        self.assertEqual(self.read('sudo.log'), QUICK_OFF + '\n')
        self.assertEqual(self.read('pkexec.log'), '')
        self.assert_refreshed(1)

    def test_turning_off_asks_polkit_when_sudo_refuses(self):
        self.turned_on()
        self.codes('sudo', 1)
        self.run_case('turn-off-fallback')
        self.assertEqual(self.read('sudo.log'), QUICK_OFF + '\n')
        self.assertEqual(self.read('pkexec.log'), SETUP_OFF + '\n')
        self.assert_refreshed(1)

    def test_failures_turning_it_off(self):
        self.turned_on()
        self.codes('sudo', 1, 77)
        self.codes('pkexec', 5, 126)
        self.run_case('turn-off-fails')
        self.assertEqual(self.read('sudo.log'), (QUICK_OFF + '\n') * 2)
        self.assertEqual(self.read('pkexec.log'), (SETUP_OFF + '\n') * 2)
        self.assertTrue((self.sys / 'markers/1000').exists())
        self.assert_refreshed(2)

    def test_turning_on_hands_the_schedule_to_the_system(self):
        self.schedules_kept()
        self.run_case('turn-on')
        self.assertEqual(self.read('pkexec.log'), SETUP_ON + ' twice 1 03:00\n')
        self.assertEqual((self.sys / 'markers/1000.schedule').read_text(), 'frequency=twice\nday=1\ntime=03:00\n')

    def test_schedule_changes_go_through_the_system_once_it_keeps_them(self):
        self.turned_on()
        self.schedules_kept('twice', 2, '04:00')
        self.run_case('choices-root')
        self.assertEqual(self.read('pkexec.log'), f'{SETUP_SCHEDULE} once 2 04:00\n{SETUP_SCHEDULE} once 2 08:00\n')
        saved = json.loads((self.home / '.config/illogical-impulse/config.json').read_text())
        self.assertEqual(saved['updates']['automatic'], {'frequency': 'once', 'day': 2, 'time': '08:00'})

    def test_a_schedule_change_without_the_password_goes_back(self):
        self.turned_on()
        self.schedules_kept('twice', 2, '04:00')
        self.codes('pkexec', 126)
        self.run_case('choices-root-refused')
        self.assertEqual(self.read('pkexec.log'), f'{SETUP_SCHEDULE} once 2 04:00\n')
        self.assertEqual((self.sys / 'markers/1000.schedule').read_text(), 'frequency=twice\nday=2\ntime=04:00\n')

    def test_schedule_choices_write_the_config(self):
        self.turned_on()
        self.run_case('choices')
        saved = json.loads((self.home / '.config/illogical-impulse/config.json').read_text())
        self.assertEqual(saved['updates']['automatic'], {'frequency': 'twice', 'day': 5, 'time': '07:30'})

    def test_status_when_nothing_is_pending(self):
        self.turned_on()
        self.record(lastAt=1765500000000, lastOutcome='current', lastAcknowledged=True)
        self.run_case('status-idle')
        self.assertEqual(self.read('qs.log').count('autoUpdate act'), 0, self.read('qs.log'))

    def test_status_and_buttons_while_an_update_is_pending(self):
        self.turned_on()
        slot = (int(time.time()) + 3 * 3600) * 1000
        self.record(scheduleKey='twice|1|12:00', pendingSlot=slot, pendingSince=slot - 3600000,
                    firstNoticeAt=slot - 3600000, noticeAt=slot - 3600000, startAt=slot)
        self.run_case('status-pending')
        asked = self.read('qs.log')
        self.assertEqual(asked.count(f'-c ii ipc call autoUpdate act now {slot}\n'), 1, asked)
        self.assertEqual(asked.count(f'-c ii ipc call autoUpdate act skip {slot}\n'), 1, asked)
        self.assertEqual(asked.count(f'-c ii ipc call autoUpdate act later {slot}\n'), 1, asked)
        self.assertEqual(asked.count('autoUpdate act'), 3, asked)


class SearchIndexTests(unittest.TestCase):
    """The section's rows as Settings search finds them; needs no Quickshell."""

    def test_rows_are_found_under_the_section(self):
        done = subprocess.run([sys.executable, '-I', str(SHELL / 'scripts/settings/search-index.py'), 'modules/settings/UpdateConfig.qml'],
                              capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr)
        entries = {entry['label']: entry for entry in json.loads(done.stdout)['entries']}
        self.assertEqual(entries['Automatic updates']['sections'], [])
        for label in ('Update automatically', 'How often', 'Update on', 'Time'):
            self.assertIn(label, entries)
            self.assertEqual(entries[label]['sections'], ['Automatic updates'], label)
        for term in ('auto update', 'automatic', 'schedule', 'unattended'):
            self.assertIn(term, entries['Update automatically']['keywords'])
        self.assertIn('Twice a week', entries['Automatic updates']['keywords'])


if __name__ == '__main__':
    unittest.main()
