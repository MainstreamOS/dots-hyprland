#!/usr/bin/env python3
"""Shell services that poll or start processes (HyprlandData, TimerService, DateTime,
ResourceUsage, PhoneCalls, GpuUsage) run only as often as what they show needs, and PluginNotices
says once that a plugin is missing and once that it's back. Wallpapers opens a folder whatever its name.

The cases in shell-services/driver.qml run against the real services in Quickshell, started
offscreen with an empty environment, a home of its own, no session or system bus, and a PATH that
holds nothing but stand-ins and a few plain tools. hyprctl, df, python3 and notify-send are
stand-ins that log their calls. Skipped when qs is not installed.

On a desktop in use, give it a memory cap:
    systemd-run --user --scope -q -p MemoryMax=4G python3 sdata/tests/shell-services.test.py
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
import re
import shutil
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL

KIT = Path(__file__).resolve().parent / 'shell-services'
PLAYED = ['hyprctl', 'df', 'python3', 'notify-send']
QUIET = ['sudo', 'pkexec', 'run0', 'pacman', 'systemctl', 'quickshell', 'qs', 'nmcli',
         'curl', 'xdg-open', 'pacman-conf', 'which', 'fc-list', 'jq', 'upower', 'busctl', 'gsettings',
         'git', 'pidof', 'cava', 'lscpu', 'ddcutil', 'brightnessctl', 'nvidia-smi', 'lspci',
         'intel_gpu_top', 'pw-play', 'paplay', 'ffplay', 'wpctl', 'pactl', 'setxkbmap', 'id',
         'pkill', 'pgrep', 'loginctl', 'flock', 'setsid', 'systemd-inhibit', 'checkupdates']
CASES = ['hyprland', 'stopwatch', 'uptime', 'disk', 'phone', 'gpu', 'notices', 'folders']
WATCHED = re.compile(r'svctest|HyprlandData|TimerService|DateTime|ResourceUsage|PhoneCalls|GpuUsage|Cava|PluginNotices|Wallpapers')


class Bench:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='shell-services-')
        self.base = Path(self.tmp.name)
        self.tree = qs_harness.copy_shell(self.base)
        shutil.copy(KIT / 'driver.qml', self.tree / 'svctest.qml')
        for name in ('get_dgpuinfo.sh', 'get_igpuinfo.sh'):
            shutil.copy(KIT / 'stubs' / name, self.tree / 'scripts/gpu' / name)
        self.bin = qs_harness.build_bin(self.base, REAL, {**{name: KIT / 'stubs' / name for name in PLAYED},
                                                          **dict.fromkeys(QUIET, KIT / 'stubs/quiet')})

    def close(self):
        self.tmp.cleanup()

    def run_case(self, case):
        place = self.base / case
        for name in ('home', 'config/illogical-impulse', 'config/hypr/custom', 'state', 'cache', 'data', 'run',
                     'ctl/hyprbars', 'ctl/scrolloverview'):
            (place / name).mkdir(parents=True)
        (place / 'run').chmod(0o700)
        (place / 'ctl/calls.log').touch()
        (place / 'ctl/unsafe').touch()
        (place / 'config/illogical-impulse/config.json').write_text(
            json.dumps({'resources': {'updateInterval': 200}}) + '\n')
        env = qs_harness.sealed_env(self.bin, place / 'home', place / 'run', xdg=place, QML_XHR_ALLOW_FILE_READ='1',
                                    SVC_CASE=case, SVC_CTL=str(place / 'ctl'))
        out = qs_harness.run_qs(self.tree / 'svctest.qml', env, 90, stdin=None)
        return qs_harness.read_run(out, f'TEST DONE {case} ', WATCHED, label='')[1]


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
