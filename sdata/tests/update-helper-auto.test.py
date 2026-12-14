#!/usr/bin/env python3
"""The update helper's automatic run: it never hands --edge to the system half, since an app in
the account picks the flags of a run, and topgrade's root steps are noted and left for a manual
update instead of going to sudo, which has no rule then, or to a password prompt nobody
answers. Blocks of the helper are lifted out and run with every privileged tool on PATH
replaced by a stub that only records being reached."""
import getpass
import pathlib
import subprocess
import tempfile
import unittest


def function(source, name):
    start = source.index(f'{name}() {{')
    return source[start:source.index('\n}\n', start) + 3]

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE = (ROOT / 'sdata/update/mainstream-update-helper').read_text()
STUBS = ('sudo', 'pkexec', 'run0', 'systemctl', 'pacman')


def block(first, last):
    start = SOURCE.index(first)
    return SOURCE[start:SOURCE.index(last, start) + len(last)]


class AutoRunTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        for name in STUBS:
            stub = self.bin / name
            stub.write_text(f'#!/bin/sh\necho "{name} $*" >> {self.tmp}/reached\nexit 97\n')
            stub.chmod(0o755)

    def tearDown(self):
        self._tmp.cleanup()

    def bash(self, script):
        out = subprocess.run(['bash', '-c', script], capture_output=True, text=True, timeout=60,
                             env={'PATH': f'{self.bin}:/usr/bin:/bin', 'HOME': str(self.tmp)})
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout

    def reached(self):
        path = self.tmp / 'reached'
        return path.read_text() if path.exists() else ''

    def system_half(self, auto, edge):
        script = ('set -u\nt() { printf "%s" "$1"; }\nensure_build_account() { return 1; }\n'
                  f'AUTO_RUN={auto}\nEDGE={edge}\nBUILD_SUDOERS={self.tmp}/sudoers\n'
                  + block('if (( AUTO_RUN )); then\n    # It installs numbered releases only.', '(( EDGE )) && SYSTEM_HALF_ARGS=(--edge)\n')
                  + 'printf "%s|%s\\n" "$EDGE" "${SYSTEM_HALF_ARGS[*]-}"\n')
        return self.bash(script).strip().splitlines()[-1]

    def test_an_automatic_run_never_hands_edge_to_the_system_half(self):
        self.assertEqual(self.system_half(1, 1), '0|')
        self.assertEqual(self.system_half(1, 0), '0|')
        self.assertEqual(self.system_half(0, 1), '1|--edge')
        self.assertEqual(self.system_half(0, 0), '0|')

    def shim(self, auto, calls):
        body = function(SOURCE, 'topgrade_pkexec_shim').replace(
            '/run/mainstream-update-shim.XXXXXX', f'{self.tmp}/shim.XXXXXX')
        script = (f'set -u\nAUTO_RUN={auto}\nORIG_USER={getpass.getuser()}\nTOPGRADE_USER_ENV=()\n'
                  f'TOPGRADE_SHIM=""\nexport MAINSTREAM_SKIP_LOG={self.tmp}/skipped\n' + body + 'topgrade_pkexec_shim\n')
        for call in calls:
            script += f'"$TOPGRADE_SHIM/pkexec" {call}; echo "rc=$?"\n'
        script += 'cat "$MAINSTREAM_SKIP_LOG" 2>/dev/null; exit 0\n'
        return self.bash(script)

    def test_an_automatic_run_notes_root_steps_instead_of_asking_sudo(self):
        out = self.shim(1, ['pkgfile --update', '--user nobody true', 'pacman -Sy'])
        self.assertEqual(out.count('rc=0'), 3, out)
        for call in ('pkgfile --update', '--user nobody true', 'pacman -Sy'):
            self.assertIn(call, out)
        self.assertEqual(self.reached(), '', 'nothing privileged was reached, not even a password prompt')

    def test_an_automatic_run_runs_a_step_for_its_own_account_directly(self):
        out = self.shim(1, [f'--user {getpass.getuser()} echo own-account'])
        self.assertIn('own-account', out)
        self.assertNotIn('echo own-account\n', out.split('rc=0', 1)[1])

    def test_a_manual_run_still_sends_root_steps_to_sudo(self):
        out = self.shim(0, ['pkgfile --update'])
        self.assertIn('rc=97', out)
        self.assertEqual(self.reached(), 'sudo -n -- pkgfile --update\n')


if __name__ == '__main__':
    unittest.main()
