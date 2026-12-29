#!/usr/bin/env python3
"""mount.mainstream-ntfs opens a drive with the kernel's ntfs driver, and with ntfs-3g where that
driver is missing, refuses or would wipe the mark Windows left, passing on the options it was given.

Everything it runs is a stand-in but grep and sort, and nothing starts unless it is.
"""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

import qs_harness
from qs_harness import ROOT

TOOL = '#!/usr/bin/bash\necho "${0##*/} $(printf "[%s]" "$@")" >> "$CALLS"\n[[ " $FAILS " != *" ${0##*/} "* ]]\n'
GIVEN = ['/dev/sdz1', '/run/media/sam/My Drive', '-n', '-o', 'rw,nosuid,uid=1000,windows_names', '-t', 'mainstream-ntfs']
KERNEL = 'mount [-i][-t][ntfs][-n][-o][rw,nosuid,uid=1000,windows_names][/dev/sdz1][/run/media/sam/My Drive]'
# What ntfsinfo prints for a clean drive, for one Windows left marked, and for one it can't read.
CLEAN, DIRTY, UNREAD = 'none set (0x0000)', 'DIRTY (0x0001)', ''
OURS, OTHER = '7.3.11-arch1-6-mainstream-performance', '7.3.11-arch1-2'
FUSE = 'mount.ntfs-3g [/dev/sdz1][/run/media/sam/My Drive][-n][-o][rw,nosuid,uid=1000,windows_names]'


class MountTests(unittest.TestCase):
    def run_with(self, fails='', given=GIVEN, kernel=OURS, mark=CLEAN, opened=False):
        with tempfile.TemporaryDirectory(prefix='mount-ntfs-') as tmp:
            tmp = Path(tmp)
            for tool in ('mount', 'modprobe', 'mount.ntfs-3g'):
                qs_harness.executable(tmp / tool, TOOL)
            qs_harness.executable(tmp / 'uname', f'#!/usr/bin/bash\necho {kernel}\n')
            qs_harness.executable(tmp / 'ntfsinfo', '#!/usr/bin/bash\n[[ "$*" == "-f -i 3 /dev/sdz1" && "$MARK" ]] || exit 1\n'
                                  'printf "\\tAttribute flags:\\t 0x0000\\n\\tVolume Flags:\\t\\t %s\\n" "$MARK"\n')
            qs_harness.executable(tmp / 'findmnt', '#!/usr/bin/bash\n[[ "$*" == "-n -t ntfs -S /dev/sdz1" && "$OPENED" ]]\n')
            for tool in ('grep', 'sort'):
                (tmp / tool).symlink_to(shutil.which(tool, path='/usr/bin'))
            script = (ROOT / 'sdata/dist-arch/mainstream-system/mount.mainstream-ntfs').read_text()
            self.assertIn('export PATH=/usr/bin\n', script)
            script = script.replace('export PATH=/usr/bin\n', f'export PATH={tmp}\n').replace('/sys/module/ntfs', '/nowhere')
            qs_harness.executable(tmp / 'helper', script)
            (tmp / 'calls').touch()
            out = subprocess.run(['/usr/bin/bash', tmp / 'helper', *given], capture_output=True, text=True, timeout=20,
                                 env=os.environ | {'CALLS': str(tmp / 'calls'), 'FAILS': fails, 'MARK': mark,
                                                       'OPENED': 'yes' if opened else ''})
            return out.returncode, [c for c in (tmp / 'calls').read_text().splitlines() if not c.startswith('modprobe')]

    def test_which_driver(self):
        for fails, code, calls in (('', 0, [KERNEL]), ('modprobe', 0, [FUSE]), ('mount', 0, [KERNEL, FUSE]),
                                   ('mount mount.ntfs-3g', 1, [KERNEL, FUSE])):
            with self.subTest(fails):
                self.assertEqual(self.run_with(fails), (code, calls))

    def test_a_marked_drive_keeps_its_mark(self):
        keeps = [OURS, '7.3.11-arch1-10-mainstream-performance-eac', '7.3.12-arch1-1-mainstream', '7.4.0-arch1-1-mainstream']
        wipes = [OTHER, '7.4.0-zen1-1-zen', '7.3.11-arch1-5-mainstream', '7.3.9-arch1-7-mainstream-performance']
        for kernel in keeps + wipes:
            for mark in (CLEAN, DIRTY, UNREAD):
                with self.subTest(kernel=kernel, mark=mark):
                    driver = KERNEL if kernel in keeps or mark == CLEAN else FUSE
                    self.assertEqual(self.run_with(kernel=kernel, mark=mark), (0, [driver]))

    def test_a_drive_already_open_stays_with_its_driver(self):
        self.assertEqual(self.run_with(kernel=OTHER, mark=DIRTY, opened=True), (0, [KERNEL]))

    def test_no_options(self):
        self.assertEqual(self.run_with(given=GIVEN[:2]), (0, ['mount [-i][-t][ntfs][/dev/sdz1][/run/media/sam/My Drive]']))

    def test_wrong_use_mounts_nothing(self):
        for given in (['/dev/sdz1'], [*GIVEN[:2], '-Z']):
            with self.subTest(given):
                self.assertEqual(self.run_with(given=given), (1, []))


if __name__ == '__main__':
    unittest.main()
