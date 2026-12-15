#!/usr/bin/env python3
"""Shell services that poll or start processes (HyprlandData, TimerService, DateTime,
ResourceUsage, PhoneCalls, GpuUsage) run only as often as what they show needs.

The cases in shell-services/driver.qml run against the real services in Quickshell, started
offscreen with an empty environment, a home of its own, no session or system bus, and a PATH that
holds nothing but stand-ins and a few plain tools. hyprctl, df and python3 are stand-ins that log
their calls. Skipped when qs is not installed.

On a desktop in use, give it a memory cap:
    systemd-run --user --scope -q -p MemoryMax=4G python3 sdata/tests/shell-services.test.py
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SHELL = ROOT / 'dots/.config/quickshell/ii'
KIT = Path(__file__).resolve().parent / 'shell-services'
QS = shutil.which('qs', path='/usr/bin:/usr/local/bin')

REAL = ['bash', 'sh', 'cat', 'sed', 'awk', 'tail', 'head', 'stat', 'date', 'grep', 'rm', 'touch',
        'mkdir', 'dirname', 'readlink', 'sleep', 'env', 'tr', 'mv', 'cp', 'ls', 'basename',
        'find', 'whoami', 'printf', 'true', 'chmod']
PLAYED = ['hyprctl', 'df', 'python3']
QUIET = ['sudo', 'pkexec', 'run0', 'pacman', 'systemctl', 'quickshell', 'qs', 'notify-send', 'nmcli',
         'curl', 'xdg-open', 'pacman-conf', 'which', 'fc-list', 'jq', 'upower', 'busctl', 'gsettings',
         'git', 'pidof', 'cava', 'lscpu', 'ddcutil', 'brightnessctl', 'nvidia-smi', 'lspci',
         'intel_gpu_top', 'pw-play', 'paplay', 'ffplay', 'wpctl', 'pactl', 'setxkbmap', 'id',
         'pkill', 'pgrep', 'loginctl', 'flock', 'setsid', 'systemd-inhibit', 'checkupdates']
CASES = ['hyprland', 'stopwatch', 'uptime', 'disk', 'phone', 'gpu']
WATCHED = re.compile(r'svctest|HyprlandData|TimerService|DateTime|ResourceUsage|PhoneCalls|GpuUsage|Cava')
TROUBLE = re.compile(r'WARN|ERROR|ReferenceError|TypeError|is not a type|not defined|Cannot ')


def stub_singleton(path):
    # These open a panel or need a compositor; nothing here uses them.
    path.write_text('pragma Singleton\nimport Quickshell\n\nSingleton {}\n')


class Bench:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='shell-services-')
        self.base = Path(self.tmp.name)
        self.tree = self.base / 'quickshell/ii'
        shutil.copytree(SHELL, self.tree, symlinks=True)
        for name in ('Idle.qml', 'NotificationImageCache.qml'):
            stub_singleton(self.tree / 'services' / name)
        shutil.copy(KIT / 'driver.qml', self.tree / 'svctest.qml')
        for name in ('get_dgpuinfo.sh', 'get_igpuinfo.sh'):
            shutil.copy(KIT / 'stubs' / name, self.tree / 'scripts/gpu' / name)
        self.bin = self.base / 'bin'
        self.bin.mkdir()
        for name in REAL:
            os.symlink(f'/usr/bin/{name}', self.bin / name)
        for name in PLAYED:
            shutil.copy(KIT / 'stubs' / name, self.bin / name)
        for name in QUIET:
            shutil.copy(KIT / 'stubs/quiet', self.bin / name)
        for name in PLAYED + QUIET:
            found = subprocess.run(['/usr/bin/bash', '-c', f'command -v {name}'], env={'PATH': str(self.bin)},
                                   capture_output=True, text=True).stdout.strip()
            if found != str(self.bin / name) or (self.bin / name).is_symlink():
                raise RuntimeError(f'{name} would run {found!r}, not its stand-in; nothing was started')

    def close(self):
        self.tmp.cleanup()

    def run_case(self, case):
        place = self.base / case
        for name in ('home', 'config/illogical-impulse', 'state', 'cache', 'data', 'run', 'ctl'):
            (place / name).mkdir(parents=True)
        (place / 'run').chmod(0o700)
        (place / 'ctl/calls.log').touch()
        (place / 'ctl/unsafe').touch()
        (place / 'config/illogical-impulse/config.json').write_text(
            json.dumps({'resources': {'updateInterval': 200}}) + '\n')
        env = {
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
            'QML_XHR_ALLOW_FILE_READ': '1',
            'SVC_CASE': case,
            'SVC_CTL': str(place / 'ctl'),
        }
        try:
            out = subprocess.run([QS, '-p', str(self.tree / 'svctest.qml')], env=env, text=True,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=90).stdout
        except subprocess.TimeoutExpired as late:
            out = (late.stdout or b'').decode(errors='replace') + '\nTEST FAIL: Quickshell did not exit\n'
        lines = [re.sub(r'\x1b\[[0-9;]*m', '', line) for line in out.splitlines()]
        problems = [line.split('TEST ', 1)[1] for line in lines if 'TEST FAIL' in line]
        problems += [line.strip() for line in lines
                     if WATCHED.search(line) and TROUBLE.search(line) and 'TEST ' not in line]
        done = [line for line in lines if f'TEST DONE {case} ' in line]
        if not done:
            problems.append('did not finish:\n' + '\n'.join(lines[-25:]))
        elif ' checks=0 ' in done[0]:
            problems.append('checked nothing')
        return problems


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class ShellServicesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bench = Bench()

    @classmethod
    def tearDownClass(cls):
        cls.bench.close()

    def test_services(self):
        wanted = re.compile(os.environ.get('SVC_CASES', ''))
        cases = [case for case in CASES if wanted.search(case)]
        with ThreadPoolExecutor(max_workers=3) as pool:
            results = list(pool.map(self.bench.run_case, cases))
        for case, problems in zip(cases, results):
            with self.subTest(case=case):
                self.assertEqual(problems, [], '\n'.join(problems))


if __name__ == '__main__':
    unittest.main()
