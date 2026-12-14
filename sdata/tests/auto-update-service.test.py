#!/usr/bin/env python3
"""Automatic updates: the shell's scheduling service (services/AutoUpdate.qml), the slot
arithmetic beside it, and the script that reads its facts.

The cases in auto-update-service/cases.js run against the real service in Quickshell. Each
Quickshell is started offscreen with an empty environment, a home of its own, no session or
system bus, and a PATH that holds nothing but stand-ins and a few plain tools, so it cannot
reach the desktop it is run from; the scripts an update would start are stand-ins that record
what they were asked. Skipped when qs is not installed.

One case:  python3 sdata/tests/auto-update-service.test.py -k service   with AU_CASES='a regex'
On a desktop in use, give it a memory cap:
    systemd-run --user --wait --pipe --same-dir -p MemoryMax=4G -- python3 sdata/tests/auto-update-service.test.py
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SHELL = ROOT / 'dots/.config/quickshell/ii'
KIT = Path(__file__).resolve().parent / 'auto-update-service'
FACTS = SHELL / 'scripts/update/auto-update-facts.sh'
QS = shutil.which('qs', path='/usr/bin:/usr/local/bin')

# Plain tools the service's scripts and the cases' own commands use.
REAL = ['bash', 'sh', 'cat', 'sed', 'awk', 'tail', 'head', 'stat', 'date', 'grep', 'rm', 'touch',
        'mkdir', 'dirname', 'readlink', 'sleep', 'env', 'tr', 'mv', 'cp', 'ls', 'basename',
        'find', 'whoami', 'printf', 'true', 'chmod']
# Never for real from a test: each is the stand-in that records the attempt and fails.
REFUSED = ['sudo', 'pkexec', 'run0', 'pacman', 'makepkg', 'systemd-inhibit', 'systemctl',
           'quickshell', 'checkupdates', 'loginctl', 'flock', 'setsid', 'pkill', 'pgrep']
# Started by other parts of the shell as it loads; they get nothing.
QUIET = ['hyprctl', 'nmcli', 'curl', 'xdg-open', 'pacman-conf', 'which', 'python3', 'fc-list',
         'jq', 'upower', 'busctl', 'gsettings', 'git', 'pidof']
# Stand-ins with a part to play: they record what they were asked.
PLAYED = ['id', 'qs', 'notify-send']
STAND_INS = ['update-live.sh', 'update-blocked.sh', 'auto-update-precheck.sh',
             'auto-update-launch.sh', 'auto-update-notify.sh']
# Warnings from these files fail a case even when its own checks pass.
WATCHED = re.compile(r'AutoUpdate|autest|HyprlandConfig\.qml|GameModeToggle\.qml|Battery\.qml|'
                     r'Network\.qml|ReleaseUpdates\.qml|SessionWarnings\.qml|Directories\.qml')
TROUBLE = re.compile(r'WARN|ERROR|ReferenceError|TypeError|is not a type|not defined|Cannot ')
# A state file that is not there yet is how a first start looks.
EXPECTED = re.compile(r'Read of .* failed: File does not exist')
ZONE = 'America/Chicago'


def stub_singleton(path):
    # These two open a panel, which needs a compositor. Nothing here uses them.
    path.write_text('pragma Singleton\nimport Quickshell\n\nSingleton {}\n')


def build_tree(base):
    """A copy of the shell with the stand-in scripts and the test driver in it."""
    tree = base / 'quickshell/ii'
    shutil.copytree(SHELL, tree, symlinks=True)
    for name in ('Idle.qml', 'NotificationImageCache.qml'):
        stub_singleton(tree / 'services' / name)
    shutil.copy(KIT / 'driver.qml', tree / 'autest.qml')
    shutil.copy(KIT / 'cases.js', tree / 'autest-cases.js')
    shutil.copy(KIT / 'schedule-cases.js', tree / 'autest-schedule.js')
    for name in STAND_INS:
        shutil.copy(KIT / 'stubs' / name, tree / 'scripts/update' / name)
    return tree


def build_bin(base):
    """The only folder on PATH. Refuses to go on when anything would resolve elsewhere."""
    bin_dir = base / 'bin'
    bin_dir.mkdir()
    for name in REAL:
        os.symlink(f'/usr/bin/{name}', bin_dir / name)
    for name in PLAYED:
        shutil.copy(KIT / 'stubs' / name, bin_dir / name)
    for name in REFUSED:
        shutil.copy(KIT / 'stubs/refuse', bin_dir / name)
    for name in QUIET:
        shutil.copy(KIT / 'stubs/quiet', bin_dir / name)
    for name in PLAYED + REFUSED + QUIET:
        found = subprocess.run(['/usr/bin/bash', '-c', f'command -v {name}'], env={'PATH': str(bin_dir)},
                               capture_output=True, text=True).stdout.strip()
        if found != str(bin_dir / name) or (bin_dir / name).is_symlink():
            raise RuntimeError(f'{name} would run {found!r}, not its stand-in; nothing was started')
    return bin_dir


class Bench:
    """One tree and one PATH for every case; a home and a set of fixtures for each."""

    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='auto-update-service-')
        self.base = Path(self.tmp.name)
        self.tree = build_tree(self.base)
        self.bin = build_bin(self.base)
        self.count = 0

    def close(self):
        self.tmp.cleanup()

    def place(self):
        self.count += 1
        place = self.base / f'case{self.count}'
        for name in ('home', 'config', 'state', 'cache', 'data', 'run', 'ctl', 'sys/markers', 'sys/clone'):
            (place / name).mkdir(parents=True)
        (place / 'run').chmod(0o700)
        sys_dir = place / 'sys'
        # As an install with automatic updates turned on long ago: the entry script is there,
        # the marker holds the account's name, and the dotfiles are on a release.
        entry = sys_dir / 'entry'
        entry.write_text('#!/bin/sh\nexit 0\n')
        entry.chmod(0o755)
        marker = sys_dir / 'markers/1000'
        marker.write_text('tester\n')
        os.utime(marker, (1767268800, 1767268800))
        (sys_dir / 'boot_id').write_text('boot-1\n')
        (sys_dir / 'clone/.updatems-applied-tag').write_text('5.0.0\n')
        # The cases were written against a noon schedule; the shipped default is 3 AM.
        (place / 'config/illogical-impulse').mkdir(parents=True)
        (place / 'config/illogical-impulse/config.json').write_text('{"updates": {"automatic": {"time": "12:00"}}}\n')
        return place

    def env(self, place, zone=ZONE):
        return {
            'PATH': str(self.bin),
            'HOME': str(place / 'home'),
            'XDG_CONFIG_HOME': str(place / 'config'),
            'XDG_STATE_HOME': str(place / 'state'),
            'XDG_CACHE_HOME': str(place / 'cache'),
            'XDG_DATA_HOME': str(place / 'data'),
            'XDG_RUNTIME_DIR': str(place / 'run'),
            'XDG_DATA_DIRS': '/usr/share',
            'QT_QPA_PLATFORM': 'offscreen',
            'DBUS_SYSTEM_BUS_ADDRESS': 'unix:path=/nonexistent',
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent',
            'LANG': 'C.UTF-8',
            'TZ': zone,
            'MAINSTREAM_DOTFILES_DIR': str(place / 'sys/clone'),
            'AU_CTL': str(place / 'ctl'),
            'AU_SYS': str(place / 'sys'),
        }

    def qs(self, place, case, phase=0, zone=ZONE):
        env = self.env(place, zone)
        env['AU_CASE'] = case
        env['AU_PHASE'] = str(phase)
        try:
            done = subprocess.run([QS, '-p', str(self.tree / 'autest.qml')], env=env, text=True,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
            return done.stdout
        except subprocess.TimeoutExpired as late:
            return (late.stdout or b'').decode(errors='replace') + '\nTEST FAIL: Quickshell did not exit\n'

    def run_case(self, case, phases=1, zone=ZONE):
        """Problems found, as text; empty when the case passed."""
        place = self.place()
        problems = []
        for phase in range(phases):
            out = self.qs(place, case, phase, zone)
            lines = [re.sub(r'\x1b\[[0-9;]*m', '', line) for line in out.splitlines()]
            problems += [line.split('TEST ', 1)[1] for line in lines if 'TEST FAIL' in line]
            problems += [line.strip() for line in lines
                         if WATCHED.search(line) and TROUBLE.search(line) and 'TEST ' not in line
                         and not EXPECTED.search(line)]
            done = [line for line in lines if f'TEST DONE {case} phase={phase} ' in line]
            if not done:
                problems.append(f'phase {phase} did not finish:\n' + '\n'.join(lines[-25:]))
                break
            if ' checks=0 ' in done[0]:
                problems.append(f'phase {phase} checked nothing')
        for log in ('refused.log', 'misuse.log'):
            if (place / 'ctl' / log).exists():
                problems.append(f'{log}: ' + (place / 'ctl' / log).read_text().strip())
        return problems

    def listing(self):
        out = self.qs(self.place(), '')
        cases = [(m.group(2), int(m.group(1))) for m in re.finditer(r'TEST CASE (\d+) (.+)', out)]
        zones = re.findall(r'TEST ZONE (\S+)', out)
        return cases, zones, out


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class AutoUpdateServiceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bench = Bench()
        cls.cases, cls.zones, cls.listed = cls.bench.listing()

    @classmethod
    def tearDownClass(cls):
        cls.bench.close()

    def test_schedule_in_the_shell_engine(self):
        self.assertTrue(self.zones, self.listed[-2000:])
        with ThreadPoolExecutor(max_workers=3) as pool:
            results = list(pool.map(lambda zone: self.bench.run_case('schedule', 1, zone), self.zones))
        for zone, problems in zip(self.zones, results):
            with self.subTest(zone=zone):
                self.assertEqual(problems, [], '\n'.join(problems))

    def test_service(self):
        self.assertTrue(self.cases, self.listed[-2000:])
        wanted = re.compile(os.environ.get('AU_CASES', ''))
        cases = [case for case in self.cases if wanted.search(case[0])]
        self.assertTrue(cases, 'AU_CASES matches no case')
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = list(pool.map(lambda case: self.bench.run_case(*case), cases))
        for (name, _), problems in zip(cases, results):
            with self.subTest(case=name):
                self.assertEqual(problems, [], '\n'.join(problems))


class AutoUpdateFactsTests(unittest.TestCase):
    """auto-update-facts.sh against files a test lays out; needs no Quickshell."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='auto-update-facts-')
        self.base = Path(self.tmp.name)
        self.bin = build_bin(self.base)
        self.scripts = self.base / 'scripts'
        self.scripts.mkdir()
        shutil.copy(FACTS, self.scripts / FACTS.name)
        for name in ('update-live.sh', 'update-blocked.sh'):
            shutil.copy(KIT / 'stubs' / name, self.scripts / name)
        for name in ('state', 'ctl', 'markers', 'clone'):
            (self.base / name).mkdir()
        self.state = self.base / 'state'
        self.ctl = self.base / 'ctl'
        self.entry = self.base / 'entry'
        self.entry.write_text('#!/bin/sh\n')
        self.entry.chmod(0o755)
        self.marker = self.base / 'markers/1000'
        self.marker.write_text('tester\n')
        self.tag = self.base / 'clone/.updatems-applied-tag'
        self.tag.write_text('5.0.0\n')
        self.boot = self.base / 'boot_id'
        self.boot.write_text('boot-1\n')

    def tearDown(self):
        self.tmp.cleanup()

    def facts(self, blocked='1', text=False):
        done = subprocess.run(
            ['/usr/bin/bash', str(self.scripts / FACTS.name), str(self.state), str(self.base / 'clone/.update-lock'),
             str(self.entry), str(self.base / 'markers'), str(self.tag), str(self.boot), blocked],
            env={'PATH': str(self.bin), 'AU_CTL': str(self.ctl), 'HOME': str(self.base)},
            capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stderr, '')
        self.assertFalse((self.ctl / 'refused.log').exists())
        if text:
            return done.stdout
        # As the service reads it: the last line with a name is the one that counts.
        found = {}
        for line in done.stdout.splitlines():
            key, _, value = line.partition('=')
            found[key] = value
        return found

    def test_a_quiet_system(self):
        out = self.facts(text=True)
        self.assertEqual(out.splitlines()[-1], 'done=1')
        facts = self.facts()
        self.assertEqual({key: facts[key] for key in ('live', 'blocked', 'success', 'reboot', 'relogin', 'boot',
                                                       'tag', 'uid', 'admin', 'available', 'marker')},
                         {'live': '0', 'blocked': '0', 'success': '', 'reboot': '0', 'relogin': '0',
                          'boot': 'boot-1', 'tag': '5.0.0', 'uid': '1000', 'admin': '1', 'available': '1',
                          'marker': '1'})
        self.assertEqual(facts['markerAt'], str(int(self.marker.stat().st_mtime)))
        self.assertNotIn('step', facts)
        self.assertFalse([key for key in facts if key.startswith('result.')])

    def test_the_schedule_the_system_keeps(self):
        facts = self.facts()
        self.assertEqual(facts['schedules'], '0', 'an installed setup that takes no schedule')
        self.assertFalse([key for key in facts if key.startswith('schedule.')])
        setup = Path(__file__).resolve().parents[2] / 'sdata/dist-arch/mainstream-system/auto-update-setup'
        self.assertIn('schedule FREQUENCY DAY TIME', setup.read_text(), 'what the facts look for in the real one')
        (self.base / 'auto-update-setup').write_text('usage: auto-update-setup schedule FREQUENCY DAY TIME\n')
        (self.base / 'markers/1000.schedule').write_text('frequency=once\nday=4\ntime=18:45\nother=x\n')
        facts = self.facts()
        self.assertEqual(facts['schedules'], '1')
        self.assertEqual({key: value for key, value in facts.items() if key.startswith('schedule.')},
                         {'schedule.frequency': 'once', 'schedule.day': '4', 'schedule.time': '18:45'})
        self.marker.write_text('someone-else\n')
        self.assertFalse([key for key in self.facts() if key.startswith('schedule.')], "only with this account's marker")

    def test_blocked_is_only_answered_when_asked(self):
        (self.ctl / 'blocked').touch()
        self.assertEqual(self.facts()['blocked'], '1')
        self.assertNotIn('blocked', self.facts(blocked='0'))

    def test_a_running_update_and_its_step(self):
        (self.ctl / 'live').touch()
        rule = '═' * 59
        (self.state / 'update.log').write_text(
            f'@@MAINSTREAM-UPDATE-HELPER-START\n{rule}\n  Updating system packages (pacman)\n{rule}\n'
            f':: Synchronizing package databases...\n{rule}\n  Updating Flatpak apps\n{rule}\n installing = things\n')
        facts = self.facts()
        self.assertEqual(facts['live'], '1')
        self.assertEqual(facts['step'], 'Updating Flatpak apps')
        # A log with no banner yet has no step, and a finished run reports none.
        (self.state / 'update.log').write_text('@@MAINSTREAM-AUTO-UPDATE-START\n')
        self.assertEqual(self.facts()['step'], '')
        (self.ctl / 'live').unlink()
        self.assertNotIn('step', self.facts())

    def test_the_last_success(self):
        (self.state / 'update.success').write_text('1796666400\n')
        self.assertEqual(self.facts()['success'], '1796666400')
        (self.state / 'update.success').write_text('soon\n')
        self.assertEqual(self.facts()['success'], '')

    def test_the_restart_reminder_goes_stale_with_a_boot(self):
        mark = self.state / 'update.reboot'
        mark.touch()
        self.assertEqual(self.facts()['reboot'], '1')
        uptime = float(Path('/proc/uptime').read_text().split()[0])
        before_boot = mark.stat().st_mtime - uptime - 120
        os.utime(mark, (before_boot, before_boot))
        self.assertEqual(self.facts()['reboot'], '0')
        self.assertTrue(mark.exists(), 'reading never removes the marker')

    def test_relogin_note(self):
        (self.state / 'relogin-needed').touch()
        self.assertEqual(self.facts()['relogin'], '1')

    def test_a_standard_account(self):
        (self.ctl / 'id.groups').write_text('tester audio\n')
        self.assertEqual(self.facts()['admin'], '0')
        (self.ctl / 'id.groups').write_text('wheelbarrow tester\n')
        self.assertEqual(self.facts()['admin'], '0')
        # No answer leaves it open.
        (self.ctl / 'id.groups').write_text('')
        self.assertNotIn('admin', self.facts())

    def test_an_account_that_cannot_be_named_is_no_answer(self):
        # Read as it stands, this would say automatic updates are off.
        (self.ctl / 'id.noname').touch()
        lines = self.facts(text=True).splitlines()
        self.assertIn('marker=0', lines)
        self.assertNotIn('done=1', lines)
        (self.ctl / 'id.noname').unlink()
        self.assertEqual(self.facts(text=True).splitlines()[-1], 'done=1')

    def test_the_entry_script(self):
        self.entry.chmod(0o644)
        self.assertEqual(self.facts()['available'], '0')
        self.entry.unlink()
        self.assertEqual(self.facts()['available'], '0')

    def test_the_marker_must_hold_this_account(self):
        self.marker.write_text('someone-else\n')
        facts = self.facts()
        self.assertEqual(facts['marker'], '0')
        self.assertNotIn('markerAt', facts)
        self.marker.write_text('')
        self.assertEqual(self.facts()['marker'], '0')
        self.marker.unlink()
        self.assertEqual(self.facts()['marker'], '0')
        shutil.rmtree(self.base / 'markers')
        self.assertEqual(self.facts()['marker'], '0')

    def test_the_tag_and_boot_id_can_be_missing(self):
        self.tag.unlink()
        self.boot.unlink()
        facts = self.facts()
        self.assertEqual(facts['boot'], '')
        if not Path('/etc/mainstream-dotfiles-tag').exists():
            self.assertEqual(facts['tag'], '')

    def test_a_waiting_result_is_passed_on_under_its_own_names(self):
        (self.state / 'auto-update.result').write_text(
            'tag=1796666400000\nrc=0\nstarted=1796666400\nended=1796667000\nboot=boot-1\nentry=1\nhelper=1\n'
            'reboot=1 linux nvidia-utils\nbootbroken=\npackages=12\nrelogin=0\ndone=0\nlive=1\n')
        out = self.facts(text=True)
        facts = self.facts()
        self.assertEqual(facts['result.tag'], '1796666400000')
        self.assertEqual(facts['result.reboot'], '1 linux nvidia-utils')
        self.assertEqual(facts['result.bootbroken'], '')
        self.assertEqual(facts['result.packages'], '12')
        # Nothing in a result can pass for one of the script's own answers.
        self.assertEqual(facts['live'], '0')
        self.assertEqual(facts['done'], '1')
        self.assertEqual(out.splitlines()[-1], 'done=1')

    def test_nothing_is_changed(self):
        (self.state / 'update.reboot').touch()
        (self.state / 'auto-update.result').write_text('tag=1\n')
        before = sorted((path.name, path.stat().st_mtime_ns) for path in self.state.iterdir())
        self.facts()
        self.assertEqual(sorted((path.name, path.stat().st_mtime_ns) for path in self.state.iterdir()), before)

    def test_syntax(self):
        self.assertEqual(subprocess.run(['/usr/bin/bash', '-n', str(FACTS)]).returncode, 0)
        for stub in sorted((KIT / 'stubs').iterdir()):
            self.assertEqual(subprocess.run(['/usr/bin/bash', '-n', str(stub)]).returncode, 0, stub.name)


if __name__ == '__main__':
    unittest.main()
