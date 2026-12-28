#!/usr/bin/env python3
"""What the updater does when pacman refuses a signature: Arch's keyring for an Arch package, the
repair for [mainstream]'s own key, and [mainstream] off only when it is the one refused. Lifts the
step out and gives it pacman's messages; does not run the privileged updater."""
from pathlib import Path
import subprocess
import tempfile
import unittest

from bash_lift import lift

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / 'sdata/update/mainstream-update-helper').read_text()
REFUSED = lift(SOURCE, 'MAINSTREAM_KEY=', 'mainstream_refused() {')
STEP = SOURCE[SOURCE.index("        # After months without updates, Arch's keyring"):SOURCE.index('    # The desktop is pinned to one Qt minor release.')]
STEP = STEP[:STEP.rindex('    fi\n')]  # the closing line of the block around it
STEP = STEP.replace('/usr/local/bin/mainstream-keyring-', '$BIN/mainstream-keyring-')
OURS = 'D644BEB9C1B7668E3A6C16DA8D567345B265848E'
OTHER = 'B8E7F59EB8E012C65068CD4AFAA290A30A35068E'

# As pacman 7 prints them.
ARCH_KEY = f''':: Import PGP key {OTHER[-16:]}, "Someone <s@example.org>"? [Y/n] error: key "{OTHER[-16:]}" could not be looked up remotely
error: required key missing from keyring
error: failed to commit transaction (unexpected error)
'''
ARCH_TRUST = '''error: foo: signature from "Someone <s@example.org>" is marginal trust
error: failed to commit transaction (invalid or corrupted package (PGP signature))
'''
DATABASE = 'error: failed to synchronize all databases (invalid or corrupted database (PGP signature))\n'
OUR_KEY = f'''error: mainstream: key "{OURS}" is unknown
:: Import PGP key {OURS}? [Y/n] error: key "{OURS}" could not be looked up remotely
''' + DATABASE
OUR_TRUST = 'error: mainstream: signature from "Mainstream <m@example.org>" is unknown trust\n' + DATABASE
OUR_PACKAGE = ARCH_KEY.replace(OTHER[-16:], OURS[-16:])
OWN_REPO = f'error: my-repo: key "{OTHER}" is unknown\n' + DATABASE
UNSIGNED = 'error: GPGME error: General error\nerror: mainstream: missing required signature\n' + DATABASE
BROKEN = 'error: GPGME error: No data\nerror: failed to commit transaction (gpgme error)\n'
DISK = 'error: failed to commit transaction (not enough free disk space)\n'


def run(*logs):
    """logs are pacman's outputs, first to last; '' is an upgrade that goes through."""
    assert '/usr/local' not in STEP.replace('/usr/local/share/mainstream.pub', '')
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        for name in ('repair', 'init'):
            tool = d / f'mainstream-keyring-{name}'
            tool.write_text(f'#!/bin/bash\necho "{name} $*" >> "$CALLS"\n')
            tool.chmod(0o755)
        for i, log in enumerate(logs):
            (d / f'log{i}').write_text(log)
        done = subprocess.run(['bash', '-uc', '''
            t() { printf "%s" "$1"; }
            n=0
            pacman_tx() { echo "pacman $*" >> "$CALLS"; }
            pacman_system_upgrade() {
                local i; i=$(<"$BIN/n"); echo $((i + 1)) > "$BIN/n"
                echo upgrade >> "$CALLS"; cat "$BIN/log$i"; [[ ! -s "$BIN/log$i" ]]
            }
            for c in pacman pacman-key sudo rm awk; do eval "$c() { echo \\"unexpected $c \\$*\\" >> \\"\\$CALLS\\"; }"; done
            MAINSTREAM_REPO_OFFLINE=0
            echo 0 > "$BIN/n"; PACMAN_LOG="$BIN/pacman.log"
            pacman_system_upgrade > "$PACMAN_LOG"; PACMAN_RC=$?
            : > "$CALLS"
            ''' + REFUSED + '\nif [[ "$PACMAN_RC" -ne 0 ]]; then\n' + STEP + '\nfi\necho "rc=$PACMAN_RC off=$MAINSTREAM_REPO_OFFLINE"'],
            capture_output=True, text=True, env={'PATH': '/usr/bin', 'BIN': tmp, 'CALLS': tmp + '/calls'})
        assert not done.stderr, done.stderr
        return ((d / 'calls').read_text().split('\n')[:-1], done.stdout.splitlines()[-1],
                'signing key is not trusted' in done.stdout)


KEYRING = 'pacman -S --needed --noconfirm archlinux-keyring'


class Signatures(unittest.TestCase):
    def test_arch_key_missing(self):
        for log in ARCH_KEY, ARCH_TRUST:
            self.assertEqual(run(log, ''), ([KEYRING, 'upgrade'], 'rc=0 off=0', False))

    def test_arch_key_still_missing_leaves_mainstream_on(self):
        self.assertEqual(run(ARCH_KEY, ARCH_KEY), ([KEYRING, 'upgrade'], 'rc=1 off=0', False))

    def test_a_repository_of_the_person(self):
        self.assertEqual(run(OWN_REPO, OWN_REPO), ([KEYRING, 'upgrade'], 'rc=1 off=0', False))

    def test_our_key(self):
        for log in OUR_KEY, OUR_TRUST, OUR_PACKAGE, UNSIGNED:
            self.assertEqual(run(log, ''), (['repair ', 'upgrade'], 'rc=0 off=0', True))
            self.assertEqual(run(log, log, ''),
                             (['repair ', 'upgrade', 'init --disable-mainstream', 'upgrade'], 'rc=0 off=1', True))

    def test_arch_key_then_ours(self):
        self.assertEqual(run(ARCH_KEY, OUR_KEY, ''), ([KEYRING, 'upgrade', 'repair ', 'upgrade'], 'rc=0 off=0', True))

    def test_ours_then_an_arch_key(self):
        self.assertEqual(run(OUR_KEY, ARCH_KEY), (['repair ', 'upgrade'], 'rc=1 off=0', True))

    def test_broken_keyring(self):
        self.assertEqual(run(BROKEN, BROKEN), (['repair ', 'upgrade'], 'rc=1 off=0', True))

    def test_something_else(self):
        self.assertEqual(run(DISK), ([], 'rc=1 off=0', False))


if __name__ == '__main__':
    unittest.main()
