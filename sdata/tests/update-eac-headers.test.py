#!/usr/bin/env python3
"""Fixtures for the updater's step that removes the anti-cheat kernel's leftover headers;
does not run the privileged updater."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
system_source = (ROOT / 'sdata/update/updatems-system').read_text()


def function(name):
    start = system_source.index(f'{name}() {{')
    return system_source[start:system_source.index('\n}\n', start) + 3]


drop_start = system_source.index('_eac_drop_headers() {')
DROP = function('_drop_header_pkgs') + function('_eac_drop_headers')

KERNEL = 'mainstream-performance-eac'


# update-stock-kernel-leftovers.test.py runs the standard kernel's step through this too.
def drop_headers(installed, needed=(), locked=False, step='_eac_drop_headers'):
    """Runs a header step of updatems-system on a set of installed names; returns the pacman
    removals it ran, what is installed after, and what it said."""
    with tempfile.TemporaryDirectory() as tmp:
        state = Path(tmp)
        (state / 'installed').write_text(''.join(f'{n}\n' for n in installed))
        (state / 'needed').write_text(''.join(f'{n}\n' for n in needed))
        if locked:
            (state / 'db.lck').write_text('')
        stub = '''pacman() {
    local op=$1 n
    shift
    [[ ${1:-} == -- ]] && shift
    case $op in
        -Qq) grep -qxF -- "$1" "$S/installed" && printf '%s\\n' "$1" && return 0
             [[ $1 == linux-headers ]] && grep -qxF mainstream-headers "$S/installed" && printf 'mainstream-headers\\n' ;;
        -R)
            echo "pacman -R $*" >>"$S/calls"
            for n in "$@"; do [[ $n == -* ]] || ! grep -qxF -- "$n" "$S/needed" || { echo "error: $n is needed" >&2; return 1; }; done
            for n in "$@"; do [[ $n == -* ]] || { grep -vxF -- "$n" "$S/installed" >"$S/i.new"; mv "$S/i.new" "$S/installed"; }; done ;;
        *) echo "unexpected pacman $op" >&2; return 99 ;;
    esac
}
'''
        script = ('t() { printf "%s" "$1"; }; say() { echo "SAY $*"; }; ok() { echo "OK $*"; }; warn() { echo "WARN $*"; }\n'
                  + stub + function('_drop_header_pkgs') + function(step)
                  + f'\n{step}; echo "RC=$?"; {step} >/dev/null')
        out = subprocess.run(['bash', '-uc', script], capture_output=True, text=True,
                             env={'S': tmp, 'PACMAN_DB_LOCK': str(state / 'db.lck'), 'PATH': '/usr/bin:/bin'})
        calls = (state / 'calls').read_text().splitlines() if (state / 'calls').exists() else []
        after = (state / 'installed').read_text().split()
    said = [line for line in out.stdout.splitlines() if line.split(' ', 1)[0] in ('SAY', 'OK', 'WARN')]
    return calls, after, said, out.stdout, out.stderr


class EacHeadersStepTests(unittest.TestCase):
    def test_headers_beside_the_kernel_are_removed_once(self):
        calls, after, said, out, _ = drop_headers([KERNEL, f'{KERNEL}-headers', 'linux', 'linux-headers'])
        # Run twice: the second run finds nothing left to do.
        self.assertEqual(calls, [f'pacman -R --noconfirm {KERNEL}-headers'])
        self.assertEqual(after, [KERNEL, 'linux', 'linux-headers'])
        self.assertEqual(said[-1], "OK Removed Anti-Cheat kernel headers.")
        self.assertIn('RC=0', out)

    def test_old_names_are_removed_together(self):
        calls, after, _, _, _ = drop_headers([f'linux-{KERNEL}', f'linux-{KERNEL}-headers', f'{KERNEL}-headers'])
        self.assertEqual(calls, [f'pacman -R --noconfirm {KERNEL}-headers linux-{KERNEL}-headers'])
        self.assertEqual(after, [f'linux-{KERNEL}'])

    def test_needed_headers_stay_with_one_line(self):
        calls, after, said, out, _ = drop_headers([KERNEL, f'{KERNEL}-headers'], needed=[f'{KERNEL}-headers'])
        self.assertEqual(len(calls), 2)
        self.assertTrue(all(c == f'pacman -R --noconfirm {KERNEL}-headers' for c in calls))
        self.assertIn(f'{KERNEL}-headers', after)
        self.assertEqual([line for line in said if line.startswith('WARN')],
                         ["WARN Keeping Anti-Cheat kernel headers because another package depends on them."])
        self.assertIn('RC=0', out)

    def test_nothing_without_the_kernel_or_the_headers(self):
        self.assertEqual(drop_headers([f'{KERNEL}-headers', 'linux'])[0], [])
        self.assertEqual(drop_headers([KERNEL, 'linux', 'linux-headers'])[:3:2], ([], []))

    def test_waits_while_pacman_is_locked(self):
        calls, after, said, _, _ = drop_headers([KERNEL, f'{KERNEL}-headers'], locked=True)
        self.assertEqual(calls, [])
        self.assertIn(f'{KERNEL}-headers', after)
        self.assertTrue(said[0].startswith('WARN Another package operation is in progress'))

    def test_never_forces_the_removal(self):
        self.assertNotRegex(DROP, r'-R[a-z]*d')
        self.assertNotIn('-Rdd', DROP)

    def test_the_update_runs_the_step(self):
        after = system_source[system_source.index('\n}\n', drop_start):]
        self.assertRegex(after, r'(?m)^_eac_drop_headers$')


if __name__ == '__main__': unittest.main()
