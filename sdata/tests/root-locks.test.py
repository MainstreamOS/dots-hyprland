#!/usr/bin/env python3
"""An account that can open a lock file can hold the lock, which would keep root from updating,
installing or writing the boot menu. Every lock only root takes is made for root alone, at startup
and by the tool that takes it, and one that is there already is tightened. The update's own lock
stays readable, since the desktop looks at it. The tools' own lines run here on plain files."""
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest

from bash_lift import function

ROOT = pathlib.Path(__file__).resolve().parents[2]
SYSTEM = ROOT / 'sdata/dist-arch/mainstream-system'
TMPFILES = SYSTEM / 'locks.tmpfiles'
READABLE = {'mainstream-update.lock'}


def text(path):
    return (ROOT / path).read_text()


def between(source, first, last):
    start = source.index(first)
    return source[start:source.index(last, start) + len(last)]


HELPERS = ('sdata/update/updatems-system', 'sdata/update/mainstream-update-helper', 'sdata/polkit/mainstream-efi-resize',
           'sdata/dist-arch/mainstream-system/mainstream-kernels', 'sdata/dist-arch/mainstream-system/system-security')


def takers():
    """Each tool's own way to a lock, as (name, script); LOCK is the file and "taken" means it got it."""
    for path in HELPERS:
        source = text(path)
        if 'root_lock_file() {' not in source:
            source = text('sdata/dist-arch/mainstream-system/helper-common.sh')
        yield path, function(source, 'root_lock_file') + 'root_lock_file "$LOCK" && exec 9>>"$LOCK" && flock -n 9 && echo taken\n'
    keyring = function(text('sdata/keyring/mainstream-keyring-init'), 'keyring_lock').replace('flock -w 60', 'flock -n')
    yield 'keyring', 'KEYRING_LOCK=$LOCK\n' + keyring + 'keyring_lock && echo taken\n'
    welcome = function(text('sdata/dist-arch/mainstream-welcome-installer/mainstream-welcome-install'), 'own_resolve_lock')
    yield 'welcome', 'RESOLVE_LOCK=$LOCK\n' + welcome + 'own_resolve_lock && exec 7>>"$LOCK" && flock -n 7 && echo taken\n'
    tuning = between(text('sdata/polkit/gaming-tuning'), '    local lock\n', '    done\n')
    tuning = re.sub(r'in /run/lock/\S+ /run/lock/[^;\s]+;', 'in "$LOCK";', tuning)
    assert '/run/lock' not in tuning
    yield 'gaming', 'die() { exit 1; }\ntake() {\n' + tuning + '}\ntake; exec 9>>"$LOCK"; flock -n 9 && echo taken\n'
    verify = between(text('sdata/dist-arch/mainstream-system/mainstream-boot-verify'), 'if ((!HOOK)); then\n', '\n    fi\nfi\n')
    yield 'boot check', ('HOOK=0 QUICK=1 FRED_REPAIR=/nonexistent\nlog() { :; }\n'
                         + verify.replace('? 60 : 600', '? 0 : 0') + 'echo taken\n')


class ToolTests(unittest.TestCase):
    def take(self, script, lock):
        out = subprocess.run(['bash', '-c', 'set -uo pipefail\numask 022\n' + script], capture_output=True, text=True,
                             timeout=20, env={'PATH': '/usr/bin:/bin', 'LOCK': str(lock)})
        return out.stdout.strip() == 'taken'

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)

    def test_a_new_lock_and_one_that_was_there_are_roots_alone(self):
        for n, (name, script) in enumerate(takers()):
            with self.subTest(name):
                lock = self.tmp / f'{n}.lock'
                self.assertTrue(self.take(script, lock))
                self.assertEqual(oct(lock.stat().st_mode & 0o777), '0o600')
                lock.chmod(0o644)
                self.assertTrue(self.take(script, lock))
                self.assertEqual(oct(lock.stat().st_mode & 0o777), '0o600')

    def test_a_link_in_place_of_the_lock_is_not_followed(self):
        for n, (name, script) in enumerate(takers()):
            with self.subTest(name):
                target, lock = self.tmp / f'{n}.target', self.tmp / f'{n}.lock'
                target.write_text('kept\n')
                target.chmod(0o644)
                lock.symlink_to(target)
                self.assertFalse(self.take(script, lock))
                self.assertEqual((target.read_text(), oct(target.stat().st_mode & 0o777)), ('kept\n', '0o644'))

    def test_the_disk_key_check_is_not_stopped_by_a_lock_on_its_open_folder(self):
        lines = between(text('sdata/dist-arch/mainstream-system/luks-keyfile-fix'), '[[ -d $STATE_DIR ]]', 'exit 0; }\n')
        out = subprocess.run(['bash', '-c', 'umask 077\nlog() { :; }\nmkdir -m 755 "$STATE_DIR"\n'
                              'exec 5<"$STATE_DIR"; flock -n 5\n(\n' + lines + 'echo taken\n)\nstat -c %a "$STATE_DIR"/*\n'],
                             capture_output=True, text=True, timeout=20,
                             env={'PATH': '/usr/bin:/bin', 'STATE_DIR': str(self.tmp / 'state')})
        self.assertEqual(out.stdout, 'taken\n600\n', out.stderr)

    def test_a_folder_in_place_of_the_lock_is_refused(self):
        for n, (name, script) in enumerate(takers()):
            with self.subTest(name):
                (self.tmp / f'{n}.lock').mkdir()
                self.assertFalse(self.take(script, self.tmp / f'{n}.lock'))


class StartupTests(unittest.TestCase):
    def entries(self):
        return [line.split() for line in TMPFILES.read_text().splitlines() if line and not line.startswith('#')]

    def test_every_lock_only_root_takes_is_made_at_startup(self):
        named = set()
        for folder in ('sdata/update', 'sdata/polkit', 'sdata/keyring', 'sdata/boot', 'sdata/dist-arch', 'scripts'):
            for path in (ROOT / folder).rglob('*'):
                if path.is_file() and not re.search(r'\.(test\.\w+|tmpfiles|pyc|json|png)$', path.name):
                    named |= set(re.findall(r'(?:/run/lock|\$LOCK_DIR)/([\w.-]+\.lock)\b', path.read_text(errors='ignore')))
        self.assertIn('mainstream-efi-resize.lock', named)
        self.assertEqual({e[1].removeprefix('/run/lock/') for e in self.entries()}, named - READABLE)

    def test_the_entries_are_for_root_alone_and_shipped(self):
        for kind, path, mode, user, group, age in self.entries():
            self.assertEqual((kind, mode, user, group, age), ('f', '0600', 'root', 'root', '-'), path)
        recipe = (SYSTEM / 'PKGBUILD').read_text()
        self.assertIn('\n  locks.tmpfiles\n', recipe)
        self.assertIn('"$srcdir/locks.tmpfiles"', recipe)
        out = subprocess.run(['bash', '-c', 'source "$1"; echo $(( ${#source[@]} - ${#sha256sums[@]} ))', '_',
                              str(SYSTEM / 'PKGBUILD')], capture_output=True, text=True, timeout=20)
        self.assertEqual(out.stdout.strip(), '0', 'one checksum for each source')

    @unittest.skipUnless(shutil.which('systemd-tmpfiles'), 'needs systemd-tmpfiles')
    def test_a_lock_that_was_readable_is_tightened(self):
        with tempfile.TemporaryDirectory() as tmp:
            locks = pathlib.Path(tmp) / 'root/run/lock'
            locks.mkdir(parents=True)
            (locks / 'boot-partition.lock').touch(0o644)
            conf = pathlib.Path(tmp) / 'locks.conf'
            conf.write_text(TMPFILES.read_text().replace(' root root ', ' - - '))
            subprocess.run(['systemd-tmpfiles', f'--root={tmp}/root', '--create', str(conf)], check=True, timeout=20)
            self.assertEqual({p.name: oct(p.stat().st_mode & 0o777) for p in locks.iterdir()},
                             {e[1].removeprefix('/run/lock/'): '0o600' for e in self.entries()})


class CallTests(unittest.TestCase):
    def test_the_tools_tighten_a_lock_before_they_open_it(self):
        for path, name in (('sdata/update/updatems-system', '/run/lock/mainstream-efi-resize.lock'),
                           ('sdata/update/updatems-system', '"$T2M_LOCK"'),
                           ('sdata/update/mainstream-update-helper', '/run/lock/mainstream-efi-resize.lock'),
                           ('sdata/update/mainstream-update-helper', '/run/lock/mainstream-resolve-build.lock'),
                           ('sdata/polkit/mainstream-efi-resize', '"$RESIZE_LOCK"'),
                           ('sdata/polkit/mainstream-efi-resize', '"$BOOT_LOCK"'),
                           ('sdata/dist-arch/mainstream-system/system-security', '"$AC_LOCK_FILE"')):
            with self.subTest(path=path, name=name):
                source = text(path)
                opened = re.search(r'exec [^\n]*>>?' + re.escape(name), source)
                self.assertIsNotNone(opened)
                self.assertLess(source.index(f'root_lock_file {name}'), opened.end())

    def test_the_updates_own_lock_stays_readable(self):
        for path in HELPERS + ('sdata/polkit/gaming-tuning',):
            self.assertNotRegex(text(path), r'(root_lock_file|for lock in)[^\n]*(UPDATE_LOCK|mainstream-update\.lock)')


if __name__ == '__main__':
    unittest.main()
