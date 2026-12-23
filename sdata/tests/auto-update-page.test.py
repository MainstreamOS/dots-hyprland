#!/usr/bin/env python3
"""Settings > Update, its process side: what the page does when an update is started
somewhere else (an automatic update, another window), when the launcher refuses a second
one, what it asks the shared scripts before a restart and about leftovers, and when it
tells the shell that an automatic update's failure has been seen.

The cases in auto-update-page/driver.qml run against the real page and the real scripts in
scripts/update. Each Quickshell is started offscreen with an empty environment, a home of
its own, no session or system bus, and a PATH that holds nothing but stand-ins and a few
plain tools, so it cannot reach the desktop it is run from. sudo is a stand-in that takes
the password line and runs a fake update; restarting is a stand-in that writes down that
it was asked. Skipped when qs is not installed.

One case:  python3 sdata/tests/auto-update-page.test.py -k refused
"""
import fcntl
import json
from pathlib import Path
import os
import re
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

import qs_harness
from qs_harness import QS, executable

KIT = Path(__file__).resolve().parent / 'auto-update-page'

# Plain tools the page's commands and the update scripts use.
REAL = ['bash', 'sh', 'cat', 'sed', 'awk', 'tail', 'head', 'stat', 'date', 'grep', 'rm', 'touch',
        'mkdir', 'dirname', 'readlink', 'sleep', 'env', 'tr', 'mv', 'cp', 'ls', 'basename',
        'find', 'true', 'chmod', 'flock', 'setsid', 'cmp', 'sort', 'wc', 'id', 'test']
# Never for real from a test: each records the attempt and fails.
REFUSED = ['pkexec', 'run0', 'makepkg', 'notify-send', 'systemd-inhibit', 'systemctl', 'nmcli',
           'quickshell', 'loginctl', 'reboot', 'shutdown', 'poweroff']
# Asked by the page or by other parts of the shell as they load; they get nothing.
QUIET = ['pacman', 'pidof', 'pkill', 'pgrep', 'yay', 'paru', 'hyprctl', 'curl', 'xdg-open',
         'pacman-conf', 'which', 'python3', 'fc-list', 'jq', 'upower', 'busctl', 'gsettings', 'git',
         'timeout']
STUBS = {
    # Takes the password line as sudo -S does, then runs the fake update whatever it was asked for.
    'sudo': '#!/usr/bin/bash\n'
            'printf \'%s\\n\' "$*" >> "$PAGE_CTL/sudo.log"\n'
            '[[ "${1:-}" == -S ]] && { IFS= read -r line; printf \'%s\\n\' "$line" > "$PAGE_CTL/sudo.password"; }\n'
            'exec /usr/bin/bash "$PAGE_CTL/fake-run.sh"\n',
    # What the page asks of the main shell.
    'qs': '#!/usr/bin/bash\nprintf \'%s\\n\' "$*" >> "$PAGE_CTL/qs.log"\nexit 0\n',
    # Nothing is waiting.
    'checkupdates': '#!/usr/bin/bash\nexit 2\n',
}
REFUSE = '#!/usr/bin/bash\necho "$(basename "$0") $*" >> "${PAGE_CTL:-/dev/null}/refused.log" 2>/dev/null\nexit 97\n'
# The update the tests watch: runs until told to end, at most 20 seconds.
FAKE_RUN = '''#!/usr/bin/bash
[[ ${1:-} == auto ]] && echo "@@MAINSTREAM-AUTO-UPDATE-START"
echo "@@MAINSTREAM-UPDATE-HELPER-START"
echo "fake update is running"
for ((i = 0; i < 400; i++)); do
    [[ -e "$PAGE_CTL/release" ]] && break
    sleep 0.05
done
echo "fake update is over"
exit 0
'''
# Warnings from these files fail a case even when its own checks pass.
WATCHED = re.compile(r'UpdateConfig\.qml|pagetest\.qml|TerminalOutput\.qml|PasswordField\.qml')
REFUSAL = 'Another update was already running, so this one did not start.'


def build_tree(base):
    """A copy of the shell with the test driver in it and the two scripts no test may run replaced."""
    tree = qs_harness.copy_shell(base)
    shutil.copy(KIT / 'driver.qml', tree / 'pagetest.qml')
    executable(tree / 'scripts/update/finished-sound.sh', '#!/usr/bin/bash\nexit 0\n')
    executable(tree / 'scripts/session/end-session.sh', '#!/usr/bin/bash\necho "$1" >> "$PAGE_CTL/end-session.log"\n')
    return tree


def build_bin(base):
    return qs_harness.build_bin(base, REAL, {**STUBS, **dict.fromkeys(REFUSED, REFUSE),
                                             **dict.fromkeys(QUIET, '#!/usr/bin/bash\nexit 1\n')})


def run_is_live(state):
    try:
        pid = int((state / 'update.pid').read_text().split()[0])
        os.kill(pid, 0)
        return pid
    except (OSError, ValueError, IndexError):
        return None


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class UpdatePageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='auto-update-page-')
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
        for folder in (self.state, self.ctl, self.sys, self.place / 'run'):
            folder.mkdir(parents=True)
        (self.place / 'run').chmod(0o700)
        executable(self.ctl / 'fake-run.sh', FAKE_RUN)
        self.env = qs_harness.sealed_env(self.bin, self.home, self.place / 'run',
                                         MAINSTREAM_AUTO_UPDATE_TEST_ROOT=str(self.sys), PAGE_CTL=str(self.ctl))
        self.addCleanup(self.end_fake_run)

    def end_fake_run(self):
        (self.ctl / 'release').touch()
        (self.ctl / 'unlock').touch()
        deadline = time.time() + 5
        while run_is_live(self.state) and time.time() < deadline:
            time.sleep(0.1)
        pid = run_is_live(self.state)
        if pid:
            os.kill(pid, signal.SIGKILL)

    def read(self, name):
        path = self.ctl / name
        return path.read_text() if path.exists() else ''

    def record(self, **fields):
        """The shell's record of the last automatic update."""
        (self.state / 'auto-update.json').write_text(json.dumps(fields))

    def acknowledged(self):
        return self.read('qs.log').splitlines().count('-c ii ipc call autoUpdate acknowledge')

    def run_case(self, case):
        out = qs_harness.run_qs(self.tree / 'pagetest.qml', {**self.env, 'PAGE_CASE': case}, 120,
                                out_file=self.place / 'qs.out')
        lines, problems, _ = qs_harness.read_run(out, f'TEST DONE {case} ', WATCHED)
        problems += qs_harness.logged(self.ctl)
        self.assertEqual(problems, [], '\n'.join(problems))

    def test_opening_tells_the_shell_a_failure_was_seen(self):
        for outcome in ('failed', 'held'):
            with self.subTest(outcome=outcome):
                (self.ctl / 'qs.log').unlink(missing_ok=True)
                self.record(lastOutcome=outcome, lastAcknowledged=False)
                self.run_case('opened')
                self.assertGreaterEqual(self.acknowledged(), 1, self.read('qs.log'))

    def test_opening_tells_the_shell_again_until_it_has_noted_it(self):
        self.record(lastOutcome='failed', lastAcknowledged=False)
        self.run_case('opened-again')
        self.assertGreaterEqual(self.acknowledged(), 1, self.read('qs.log'))

    def test_coming_to_the_front_tells_the_shell(self):
        self.record(lastOutcome='failed', lastAcknowledged=False)
        self.run_case('fronted')
        self.assertGreaterEqual(self.acknowledged(), 1, self.read('qs.log'))

    def test_failure_recorded_while_the_page_is_open_is_told_too(self):
        self.run_case('failed-later')
        self.assertFalse((self.ctl / 'told-early').exists(), 'told before there was a failure')
        self.assertGreaterEqual(self.acknowledged(), 1, self.read('qs.log'))

    def test_nothing_is_told_without_a_failure_to_see(self):
        for fields in ({}, {'lastOutcome': 'ok'}, {'lastOutcome': 'failed', 'lastAcknowledged': True},
                       {'lastOutcome': 'held', 'lastAcknowledged': True}):
            with self.subTest(**fields):
                self.record(**fields)
                self.run_case('opened')
                self.assertEqual(self.acknowledged(), 0, self.read('qs.log'))

    def test_own_run_is_started_and_followed(self):
        self.record(lastOutcome='failed', lastAcknowledged=False)
        self.run_case('start')
        self.assertTrue(self.read('sudo.log').startswith('-S /usr/local/bin/mainstream-update-helper'), self.read('sudo.log'))
        self.assertEqual(len(self.read('sudo.log').splitlines()), 1)
        self.assertEqual(self.read('sudo.password'), 'pw-123\n')
        self.assertEqual((self.state / 'update.exit').read_text(), '0\n')
        self.assertNotIn('pw-123', (self.state / 'update.log').read_text())
        # Told on opening, maybe once more on coming to the front, and not again by the run.
        self.assertIn(self.acknowledged(), (1, 2), self.read('qs.log'))

    def test_clear_output_leaves_a_run_the_page_has_not_reached_yet(self):
        self.run_case('clear-live')
        self.assertEqual((self.state / 'update.exit').read_text(), '0\n')
        self.assertIn('fake update is running\n', (self.state / 'update.log').read_text())

    def test_run_started_elsewhere_turns_an_idle_page_to_it(self):
        self.run_case('flip')
        self.assertEqual(self.read('sudo.log'), '')

    def test_run_is_read_from_the_top_when_the_page_turns_to_it_again(self):
        self.run_case('follow-again')

    def test_run_started_elsewhere_replaces_a_finished_record(self):
        (self.state / 'update.log').write_text('@@MAINSTREAM-UPDATE-HELPER-START\nan older run\n'
                                               '@@MAINSTREAM-UPDATE-REBOOT 1 linux\n\n@@MAINSTREAM-UPDATE-EXIT 0\n')
        (self.state / 'update.exit').write_text('0\n')
        self.run_case('flip-record')

    def test_launcher_refusal_shows_the_sentence_and_touches_nothing(self):
        with open(self.state / 'update.launch.lock', 'w') as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            self.run_case('refused')
        # The password went nowhere and no record was started.
        self.assertEqual(self.read('sudo.log'), '')
        self.assertEqual(self.acknowledged(), 0, self.read('qs.log'))
        self.assertEqual(sorted(p.name for p in self.state.iterdir()), ['update.launch.lock'])

    def test_refusal_during_a_live_run_shows_the_sentence_above_that_run(self):
        self.run_case('refused-live')
        self.assertEqual(self.read('sudo.log'), '')
        log = (self.state / 'update.log').read_text()
        # The run that was already going kept its record.
        self.assertIn('fake update is running\nfake update is over\n\n@@MAINSTREAM-UPDATE-EXIT 0\n', log)
        self.assertNotIn(REFUSAL, log)

    def test_restart_waits_for_the_update_helper(self):
        (self.state / 'update.log').write_text('@@MAINSTREAM-UPDATE-HELPER-START\nan older run\n'
                                               '@@MAINSTREAM-UPDATE-REBOOT 1 linux\n\n@@MAINSTREAM-UPDATE-EXIT 0\n')
        (self.state / 'update.exit').write_text('0\n')
        lock = self.sys / 'run/lock/mainstream-update.lock'
        lock.parent.mkdir(parents=True)
        lock.touch()
        # Another account's update: the helper's lock is held, and this account has no run of its own.
        holder = subprocess.Popen(['/usr/bin/bash', '-c', 'exec 9<"$0"; flock 9; touch "$1/locked"; '
                                   'for ((i = 0; i < 1200; i++)); do [[ -e "$1/unlock" ]] && exit 0; sleep 0.05; done',
                                   str(lock), str(self.ctl)], env={'PATH': str(self.bin)}, stdin=subprocess.DEVNULL)
        self.addCleanup(holder.wait)
        self.addCleanup(holder.kill)
        deadline = time.time() + 5
        while not (self.ctl / 'locked').exists() and time.time() < deadline:
            time.sleep(0.05)
        self.assertTrue((self.ctl / 'locked').exists())
        self.run_case('guard')
        # Asked twice: refused while the lock was held, let through once it was free.
        self.assertEqual(self.read('end-session.log'), 'reboot\n')

    def clone(self, installed):
        """The dotfiles clone after an update, and the system's copy of the update tools."""
        clone = self.home / '.cache/dots-hyprland'
        (clone / 'sdata/update').mkdir(parents=True)
        (clone / '.updatems-applied-tag').write_text('5.0.0\n')
        (clone / 'sdata/update/updatems-system').write_text('new\n')
        (clone / 'sdata/update/mainstream-update-helper').write_text('same\n')
        (self.sys / 'usr/local/bin').mkdir(parents=True)
        (self.sys / 'usr/local/bin/updatems-system').write_text(installed)
        (self.sys / 'usr/local/bin/mainstream-update-helper').write_text('same\n')

    def test_leftovers_come_from_the_shared_check(self):
        self.clone(installed='old\n')
        (self.state / 'relogin-needed').touch()
        self.run_case('leftover')

    def test_no_leftovers_by_the_shared_check(self):
        # The tools match under the test's own root, which only the shared script reads:
        # a copy of the test kept in the page would compare against this computer's.
        self.clone(installed='new\n')
        self.run_case('leftover-none')


if __name__ == '__main__':
    unittest.main()
