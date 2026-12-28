#!/usr/bin/env python3
"""Repair Install gives the account a sudo rule with no password while it runs. However it ends, the
rule has to go. The real script runs here in a sealed namespace with its own /home, /etc and /run and
stub tools. Needs bwrap and a subuid range; REPAIR runs another copy of the script."""
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
REPAIR = pathlib.Path(os.environ.get('REPAIR', ROOT / 'sdata/dist-arch/mainstream-system/mainstream-repair'))
NAMESPACE = ['unshare', '--user', '--map-root-user', '--map-auto', '--mount']

STUBS = {
    'runuser': 'while [[ $1 != -- ]]; do shift; done; shift; exec "$@"',
    'git': '[[ "$*" != *" tag" ]] || echo 5.0.0',
    'systemd-run': '''ls /etc/sudoers.d > /state/rules-before
while [[ $1 == --* ]]; do shift; done; setsid "$@" </dev/null >/dev/null 2>&1 &''',
    'pacman': 'echo "pacman $*"', 'systemctl': 'exit 0', 'fuser': 'exit 1',
}

SETUP = r'''
mkdir -p /etc/sudoers.d /run/lock /home/alice/.cache/dots-hyprland/.git
REPAIR_RULE=/etc/sudoers.d/99-mainstream-repair-active; SETUP_RULE=/etc/sudoers.d/install-pacman-nopasswd
printf '#!/usr/bin/bash\ntouch %s /state/in-setup\nwhile [[ ! -e /state/go-on ]]; do sleep 0.1; done\n' "$SETUP_RULE" > /home/alice/.cache/dots-hyprland/setup
chmod 755 /home/alice/.cache/dots-hyprland/setup
# A shell can't trap a signal it was started with ignored, as a test run in the background is.
start() { SUDO_USER=alice env --default-signal=INT bash /opt/mainstream-repair > /state/out 2>&1 & pid=$!; for _ in {1..100}; do [[ ! -e /state/in-setup ]] || return 0; sleep 0.1; done; echo stuck; }
rules() { ls /etc/sudoers.d | tr '\n' ' '; }
swept() { for _ in {1..60}; do [[ -n "$(rules)" ]] || break; sleep 0.1; done; echo "left: $(rules)"; }
'''


def available():
    try:
        return subprocess.run([*NAMESPACE, 'bwrap', '--ro-bind', '/', '/', 'true'], capture_output=True).returncode == 0
    except FileNotFoundError:
        return False


@unittest.skipUnless(available(), 'needs bwrap, user namespaces and a subuid range')
class RepairRuleTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        for name, body in STUBS.items():
            (self.tmp / name).write_text(f'#!/usr/bin/bash\n{body}\n')
            (self.tmp / name).chmod(0o755)
        self.tmp.chmod(0o755)
        (self.tmp / 'passwd').write_text('root:x:0:0::/root:/bin/bash\nalice:x:1000:1000::/home/alice:/bin/bash\n')

    def run_in(self, body):
        cmd = [*NAMESPACE, 'bwrap', '--unshare-net', '--unshare-pid', '--unshare-ipc', '--die-with-parent',
               '--ro-bind', '/usr', '/usr', '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib',
               '--symlink', 'usr/lib', '/lib64', '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp', '--tmpfs', '/run',
               '--tmpfs', '/home', '--tmpfs', '/var', '--dir', '/state', '--dir', '/etc', '--ro-bind', str(self.tmp), '/stubs',
               '--ro-bind', str(self.tmp / 'passwd'), '/etc/passwd', '--ro-bind', str(REPAIR), '/opt/mainstream-repair',
               '--clearenv', '--setenv', 'PATH', '/stubs:/usr/bin', '--chdir', '/', 'bash', '-uc', f'{SETUP}\n{body}']
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=50)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        return out.stdout

    def test_a_repair_that_runs_to_its_end(self):
        out = self.run_in('''touch /etc/sudoers.d/99-mainstream-repair-active; start; echo "during: $(rules)"; grep NOPASSWD $REPAIR_RULE
stat -c %a $REPAIR_RULE; touch /state/go-on; wait $pid; echo "after: $(rules)"; cat /state/rules-before; grep -c '^.[1-4]/4' /state/out''')
        self.assertEqual(out, 'during: 99-mainstream-repair-active install-pacman-nopasswd \nalice ALL=(ALL) NOPASSWD: ALL\n440\nafter: \n4\n')

    def test_a_stopped_repair_does_not_go_on(self):
        # Ctrl+C reaches everything Repair is running, the others only Repair.
        for signal, code in (('TERM', 143), ('INT', 130), ('HUP', 129)):
            with self.subTest(signal):
                out = self.run_in(f'''set -m; start; kill -{signal} {'-- -' if signal == 'INT' else ''}$pid; touch /state/go-on; rc=0; wait $pid || rc=$?
echo "rc=$rc after: $(rules)"; grep -c '^.[34]/4' /state/out''' + ' || true')
                self.assertEqual(out, f'rc={code} after: \n0\n')

    def test_a_killed_repair_leaves_no_rule(self):
        out = self.run_in('start; kill -KILL $pid; wait $pid 2>/dev/null; echo "at once: $(rules)"; swept')
        self.assertEqual(out, 'at once: 99-mainstream-repair-active install-pacman-nopasswd \nleft: \n')

    def test_the_rule_of_the_next_repair_stays(self):
        out = self.run_in('''start; kill -KILL $pid; wait $pid 2>/dev/null
# What the killed one was running holds the lock until it ends.
touch /state/go-on; flock /run/lock/mainstream-update.lock rm /state/{go-on,in-setup}; start; sleep 3
echo "during: $(rules)"; touch /state/go-on; wait $pid; echo "after: $(rules)"''')
        self.assertEqual(out, 'during: 99-mainstream-repair-active install-pacman-nopasswd \nafter: \n')

    def test_the_rule_of_setup_goes_when_an_update_cleared_the_other(self):
        out = self.run_in('start; kill -KILL $pid; wait $pid 2>/dev/null; rm $REPAIR_RULE; swept')
        self.assertEqual(out, 'left: \n')

    def test_the_next_update_clears_a_rule_left_behind(self):
        helper = (ROOT / 'sdata/update/mainstream-update-helper').read_text()
        start = helper[helper.index('TEMP_SUDOERS='):helper.index('# auto-update may start')]
        out = self.run_in(f"""touch $REPAIR_RULE $SETUP_RULE /etc/sudoers.d/g_wheel
{start}
rules""")
        self.assertEqual(out, 'g_wheel install-pacman-nopasswd ')


if __name__ == '__main__':
    unittest.main()
