#!/usr/bin/env python3
"""Fixtures for the updater's steps that remove the standard kernel's leftover boot
entries and headers; does not run the privileged updater."""
from pathlib import Path
import importlib.util
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('eac_headers', ROOT / 'sdata/tests/update-eac-headers.test.py')
eac_headers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(eac_headers)
system_source = eac_headers.system_source
entries_start = system_source.index('# ── The standard kernel\'s leftovers')
ENTRIES = system_source[entries_start:system_source.index('\n# DKMS fails', entries_start)]
SAY = 't() { printf "%s" "$1"; }; say() { echo "SAY $*"; }; ok() { echo "OK $*"; }; warn() { echo "WARN $*"; }\n'


def drop_headers(installed, needed=(), locked=False):
    return eac_headers.drop_headers(installed, needed, locked, step='_stock_drop_headers')[:4]


def entries_step(helper_body, rc=0):
    with tempfile.TemporaryDirectory() as tmp:
        helper = Path(tmp) / 'mainstream-kernels'
        helper.write_text(f'drop_stock_kernel_leftovers() {{\n{helper_body}\nreturn {rc}\n}}\n')
        script = SAY + f'RC=0\n_kr_helper={helper}\n' + ENTRIES + '\necho "RC=$RC"\necho "END"'
        out = subprocess.run(['bash', '-uc', script], capture_output=True, text=True,
                             env={'PATH': '/usr/bin:/bin'})
    return out.stdout.splitlines()


class StockHeadersStepTests(unittest.TestCase):
    def test_orphan_headers_are_removed_once(self):
        calls, after, said, out = drop_headers(['mainstream', 'mainstream-headers', 'linux-headers'])
        self.assertEqual(calls, ['pacman -R --noconfirm linux-headers'])
        self.assertEqual(after, ['mainstream', 'mainstream-headers'])
        self.assertEqual(said[-1], "OK Removed the Standard kernel's headers.")
        self.assertIn('RC=0', out)

    def test_headers_beside_the_standard_kernel_stay(self):
        self.assertEqual(drop_headers(['linux', 'linux-headers', 'mainstream'])[0], [])

    def test_a_provider_alone_is_not_taken_for_linux_headers(self):
        self.assertEqual(drop_headers(['mainstream', 'mainstream-headers'])[0], [])

    def test_needed_headers_stay_with_one_line(self):
        calls, after, said, out = drop_headers(['mainstream', 'linux-headers'], needed=['linux-headers'])
        self.assertEqual(len(calls), 2)
        self.assertIn('linux-headers', after)
        self.assertEqual([l for l in said if l.startswith('WARN')],
                         ["WARN Keeping the Standard kernel's headers because another package needs them."])
        self.assertIn('RC=0', out)

    def test_waits_while_pacman_is_locked(self):
        calls, after, said, _ = drop_headers(['mainstream', 'linux-headers'], locked=True)
        self.assertEqual(calls, [])
        self.assertIn('linux-headers', after)
        self.assertTrue(said[0].startswith('WARN Another package change'))


class StockEntriesStepTests(unittest.TestCase):
    def test_changes_are_listed_under_one_heading(self):
        lines = entries_step('echo "Removed the boot menu entries of linux"')
        self.assertEqual(lines, ["SAY Removing the boot menu entry for the Standard kernel, which isn't installed anymore...",
                                 '    Removed the boot menu entries of linux', 'RC=0', 'END'])

    def test_quiet_when_nothing_is_left(self):
        self.assertEqual(entries_step(':'), ['RC=0', 'END'])

    def test_a_failure_warns_without_failing_the_update(self):
        lines = entries_step(':', rc=1)
        self.assertTrue(lines[0].startswith("WARN Couldn't remove the boot menu entry"))
        self.assertEqual(lines[-2:], ['RC=0', 'END'])


if __name__ == '__main__':
    unittest.main()
