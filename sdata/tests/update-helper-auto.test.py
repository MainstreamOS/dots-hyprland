#!/usr/bin/env python3
"""The update helper's automatic run: it never hands --edge to the system half, since an app in
the account picks the flags of a run, and topgrade's root steps are noted and left for a manual
update instead of going to sudo, which has no rule then, or to a password prompt nobody
answers. It also stops when the page asks, notes that it ended, and clears its build caches.
Blocks of the helper are lifted out and run with every privileged tool on PATH replaced by a
stub that only records being reached."""
import getpass
import os
import pathlib
import shutil
import subprocess
import tempfile
import time
import unittest

from bash_lift import function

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


class BuildFolderTests(unittest.TestCase):
    """Real makepkg with a makepkg.conf that names shared folders, as people who build packages often have."""

    @unittest.skipUnless(shutil.which('makepkg') and shutil.which('fakeroot'), 'needs makepkg')
    def test_the_build_account_builds_in_the_recipes_folder(self):
        welcome = (ROOT / 'sdata/dist-arch/mainstream-welcome-installer/mainstream-welcome-install').read_text()
        runners = {
            'update helper': block('BUILD_ENV=(', ')\n') + 'as_build() { "${BUILD_ENV[@]}" "$@"; }\n',
            'Welcome installer': 'runuser() { shift 3; "$@"; }\n' + function(welcome, 'as_build'),
        }
        for name, runner in runners.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as tmp:
                tmp = pathlib.Path(tmp)
                shared, recipe = tmp / 'shared', tmp / 'home/recipe'
                shared.mkdir()
                recipe.mkdir(parents=True)
                (recipe / 'PKGBUILD').write_text(
                    'pkgname=probe\npkgver=1\npkgrel=1\narch=(any)\nsource=(file)\nsha256sums=(SKIP)\n'
                    'package() { install -Dm644 "$srcdir/file" "$pkgdir/usr/share/probe"; }\n')
                (recipe / 'file').write_text('built\n')
                conf = tmp / 'makepkg.conf'
                conf.write_text(pathlib.Path('/etc/makepkg.conf').read_text() + '\nPKGEXT=.pkg.tar\nBUILDENV+=(!sign)\n'
                                + ''.join(f'{v}={shared}/{v}\n' for v in ('BUILDDIR', 'PKGDEST', 'SRCDEST', 'SRCPKGDEST', 'LOGDEST')))
                for folder in ('BUILDDIR', 'PKGDEST', 'SRCDEST', 'SRCPKGDEST', 'LOGDEST'):
                    (shared / folder).mkdir()
                script = (f'BUILD_HOME={tmp}/home\nBUILD_USER=mainstream-build\nBUILD_CACHE={tmp}/cache\n' + runner
                          + f'as_build env MAKEPKG_CONF={conf} bash -c "cd {recipe} && makepkg -dL --noconfirm" 7>&-\n')
                out = subprocess.run(['bash', '-c', script], capture_output=True, text=True, timeout=60,
                                     stdin=subprocess.DEVNULL, env={'PATH': '/usr/bin:/bin', 'HOME': str(tmp)})
                self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
                self.assertEqual([str(p) for p in shared.glob('*/*')], [])
                self.assertTrue((recipe / 'probe-1-1-any.pkg.tar').exists())


class StopAndEndTests(unittest.TestCase):
    """From the exit trap through the watch for a stop request, with root's paths in a
    temporary folder and the test account as both root and the person."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)
        self.uid = os.getuid()
        self.request = self.tmp / f'run/{self.uid}/mainstream-update-stop'
        self.request.parent.mkdir(parents=True)
        self.stamp = self.tmp / f'auto/{self.uid}.last'
        self.stamp.parent.mkdir()
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        for name in STUBS + ('systemd-run',):
            (self.bin / name).write_text('#!/bin/sh\nexit 97\n')
        # A parent of the step, as the real one is.
        (self.bin / 'runuser').write_text('#!/bin/bash\nwhile [[ $1 != -- ]]; do shift; done; shift\nexec 2>/dev/null\n"$@"\nexit $?\n')
        for stub in self.bin.iterdir():
            stub.chmod(0o755)

    def tearDown(self):
        self._tmp.cleanup()

    def start(self, steps, auto=1):
        body = block('TEMP_SUDOERS="/etc/sudoers.d/99', 'disown "$STOP_WATCH"\n')
        for old, new in (('/etc/sudoers.d/', f'{self.tmp}/'), ('/var/lib/pacman/', f'{self.tmp}/'),
                         ('/run/user/', f'{self.tmp}/run/'), ('/var/lib/mainstream/auto-update/', f'{self.tmp}/auto/')):
            self.assertIn(old, body)
            body = body.replace(old, new)
        self.assertNotIn('/var/lib', body)
        script = f'set -u\nORIG_USER={getpass.getuser()}\nAUTO_RUN={auto}\n' + body + steps
        # Its own session, so it has no terminal and its steps run in the background.
        return subprocess.Popen(['bash', '-c', script], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True, start_new_session=True,
                                env={'PATH': f'{self.bin}:/usr/bin:/bin', 'HOME': str(self.tmp), 'SUDO_UID': str(self.uid)})

    def finish(self, run):
        out, err = run.communicate(timeout=15)
        self.assertEqual(err, '')
        return run.returncode, out

    def test_a_stop_request_ends_the_persons_step_and_the_run(self):
        self.request.touch()
        run = self.start('user_step 0 sleep 25\necho next-step\n')
        time.sleep(2.5)
        self.assertFalse(self.request.exists(), 'one left by an earlier run is cleared, not obeyed')
        self.assertIsNone(run.poll())
        self.request.touch()
        self.assertEqual(self.finish(run), (143, ''))

    def test_a_package_step_ends_before_the_run_stops(self):
        run = self.start('{ sleep 4; echo packages-in-place; } | cat\necho next-step\n')
        time.sleep(1)
        self.request.touch()
        self.assertEqual(self.finish(run), (143, 'packages-in-place\n'))

    def ended(self, steps, auto=1, request=False, term=False):
        self.stamp.write_text('boot=1\n')
        started = time.time() - 5000
        os.utime(self.stamp, (started, started))
        self.request.unlink(missing_ok=True)
        run = self.start(steps, auto)
        if request or term:
            time.sleep(1)
            self.request.touch() if request else run.terminate()
        self.finish(run)
        self.assertEqual(int(self.stamp.stat().st_mtime), int(started), 'its date stays the start')
        return self.stamp.read_text() == 'boot=1\nended\n'

    def test_only_a_run_that_came_to_an_end_says_so(self):
        self.assertTrue(self.ended('exit 0\n'))
        self.assertTrue(self.ended('exit 101\n'), 'a failed run is over too')
        self.assertTrue(self.ended('user_step 0 sleep 20\n', request=True), "the person's Stop is an end")
        self.assertFalse(self.ended('user_step 0 sleep 20\n', term=True), 'a restart is not')
        self.assertFalse(self.ended('exit 0\n', auto=0), 'a manual run has no slot')


class LeftoverLockTests(unittest.TestCase):
    """pacman's lock at the start of a run: a leftover goes, one in use stays."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)
        self.lock = self.tmp / 'db.lck'
        self.lock.touch()

    def tearDown(self):
        self._tmp.cleanup()

    def start(self, pacman_runs=False, before=''):
        body = block('if [[ -e /var/lib/pacman/db.lck ]]', '|| rm -f /var/lib/pacman/db.lck\n')
        body = body.replace('/var/lib/pacman/', f'{self.tmp}/')
        self.assertNotIn('/var/lib', body)
        script = f'set -u\nt() {{ printf %s "$1"; }}\npgrep() {{ {str(pacman_runs).lower()}; }}\n{before}{body}echo went on\n'
        return subprocess.run(['bash', '-c', script], capture_output=True, text=True, timeout=20).stdout

    def test_a_lock_a_power_cut_left_does_not_fail_the_run(self):
        self.assertEqual(self.start(), 'went on\n')
        self.assertFalse(self.lock.exists())

    def test_a_lock_something_holds_open_stays(self):
        with self.lock.open():
            self.start()
            self.assertTrue(self.lock.exists())

    def test_a_running_pacman_still_ends_the_run(self):
        self.assertIn('Another package manager is running', self.start(pacman_runs=True))
        self.assertTrue(self.lock.exists())

    def test_without_fuser_the_lock_stays(self):
        self.start(before='fuser() { return 127; }\n')
        self.assertTrue(self.lock.exists())


class BuildHomeTests(unittest.TestCase):
    KEPT = ('.cache/yay/tool/.git/HEAD', '.cache/yay/tool/PKGBUILD', '.cache/yay/vcs.json', '.cache/paru/clone/app/.git/HEAD',
            '.cache/paru/clone/app/PKGBUILD', '.cache/paru/aur.txt', '.gnupg/pubring.kbx', '.config/yay/config.json',
            '.local/state/paru/devel.toml')
    GONE = ('.cache/yay/tool/src/go/mod/x.go', '.cache/yay/tool/tool-1.pkg.tar.zst', 'go/pkg/mod/a@v1/a.go', '.cargo/registry/b',
            '.npm/_cacache/c', '.cache/go-build/d', '.cache/electron/e.zip', '.local/share/pnpm/f', '.bash_history', '-rf')

    def test_what_builds_download_goes_and_what_the_next_one_needs_stays(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = pathlib.Path(tmp) / 'home'
            home.mkdir()
            for tree in ('.cache/yay/tool', '.cache/paru/clone/app'):
                subprocess.run(['git', 'init', '-q', str(home / tree)], check=True, timeout=30)
                (home / tree / 'PKGBUILD').write_text('x\n')
                subprocess.run(['git', '-C', str(home / tree), 'add', 'PKGBUILD'], check=True, timeout=30)
            for name in self.KEPT + self.GONE:
                (home / name).parent.mkdir(parents=True, exist_ok=True)
                if not (home / name).exists():
                    (home / name).write_text('x\n')
            # As Go leaves its module cache.
            for folder in ('go/pkg/mod/a@v1', '.cache/yay/tool/src/go/mod'):
                (home / folder).chmod(0o555)
            subprocess.run(['bash', '-c', 'as_build() { ( cd -- "$BUILD_HOME" && exec "$@" ); }\n'
                            + function(SOURCE, 'clean_build_trees') + 'clean_build_trees\n'], check=True, timeout=30,
                           env={'PATH': '/usr/bin:/bin', 'HOME': str(home), 'BUILD_HOME': str(home)})
            self.assertEqual([n for n in self.KEPT if not (home / n).exists()], [])
            self.assertEqual([n for n in self.GONE if (home / n).exists()], [])
            self.assertEqual(sorted(p.name for p in home.iterdir()), ['.cache', '.config', '.gnupg', '.local'])


if __name__ == '__main__':
    unittest.main()
