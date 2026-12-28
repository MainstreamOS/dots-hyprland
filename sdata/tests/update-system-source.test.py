#!/usr/bin/env python3
"""updatems-system installs the system half from root's own copy of the release, and only an
official commit that is not older than the one installed last. The copy's functions are lifted
out and run against throwaway repositories; root's paths point into a temporary folder, and
the test account stands in for root as the copy's owner."""
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE = (ROOT / 'sdata/update/updatems-system').read_text()
LEVEL = int(re.search(r'(?m)^UPDATE_SOURCE_LEVEL=([0-9]+)$', SOURCE)[1])
FUNCTIONS = ('_source_url', '_sgit', '_source_refuse', '_source_level', '_release_name', '_clone_own_copy',
             '_checkout_own_copy', '_own_copy_idle', '_use_own_copy')


def lifted(tmp):
    body = ''
    for name in FUNCTIONS:
        match = re.search(rf'(?ms)^{name}\(\) {{(?:  #[^\n]*)?\n.*?^}}\n', SOURCE) or re.search(rf'(?m)^{name}\(\) {{ .*}}\n', SOURCE)
        assert match, name
        body += match.group(0)
    swaps = (
        ('"$(stat -c %u "$SOURCE_DIR" 2>/dev/null)" != 0', f'"$(stat -c %u "$SOURCE_DIR" 2>/dev/null)" != {os.getuid()}'),
        ('mkdir -p -m 0755 /var/lib/mainstream/update', f'mkdir -p -m 0755 {tmp}/state'),
        ('conf=/etc/mainstream/update-source.conf', f'conf={tmp}/update-source.conf'),
        # The official URL is never fetched from a test.
        ('url=https://github.com/MainstreamOS/dots-hyprland.git', f'url=file://{tmp}/no-such-repository'),
    )
    for old, new in swaps:
        assert body.count(old) == 1, old
        body = body.replace(old, new)
    return body


def git(*args, cwd=None):
    subprocess.run(['git', '-c', 'user.email=t@t', '-c', 'user.name=t', '-c', 'init.defaultBranch=mainstream', *args],
                   cwd=cwd, check=True, capture_output=True)


class OwnCopyTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)
        # The official repository: release 0.9.0 from before Mainstream kept its own copy, releases
        # 1.0.0 and 1.1.0, then one Edge commit on the branch.
        self.official = self.tmp / 'official'
        self.official.mkdir()
        git('init', '-q', cwd=self.official)
        script = self.official / 'sdata/update/updatems-system'
        script.parent.mkdir(parents=True)
        script.write_text('#!/bin/bash\n')
        (self.official / 'file').write_text('zero\n')
        git('add', '-A', cwd=self.official)
        git('commit', '-qm', 'zero', cwd=self.official)
        git('tag', '0.9.0', cwd=self.official)
        # Releases with the first safeguards, but not the ones added since.
        script.write_text('#!/bin/bash\nUPDATE_SOURCE_LEVEL=1\n')
        git('add', '-A', cwd=self.official)
        git('commit', '-qm', 'level 1', cwd=self.official)
        git('tag', '0.9.5', cwd=self.official)
        script.write_text(f'#!/bin/bash\nUPDATE_SOURCE_LEVEL={LEVEL}\n')
        for n, text in enumerate(('one', 'two', 'three')):
            (self.official / 'file').write_text(text + '\n')
            git('add', '-A', cwd=self.official)
            git('commit', '-qm', text, cwd=self.official)
            if n < 2:
                git('tag', f'1.{n}.0', cwd=self.official)
        conf = self.tmp / 'update-source.conf'
        conf.write_text(f'url=file://{self.official}\n')
        conf.chmod(0o644)
        self.clone = self.tmp / 'clone'
        git('clone', '-q', f'file://{self.official}', str(self.clone))
        # The test account owns both the clone and root's copy here.
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        runuser = self.bin / 'runuser'
        runuser.write_text(f'#!/bin/bash\nprintf "%s\\n" "$2" >>{self.tmp}/ran-as\nshift 3\nexec "$@"\n')
        runuser.chmod(0o755)

    def tearDown(self):
        self._tmp.cleanup()

    def ran_as(self):
        path = self.tmp / 'ran-as'
        return path.read_text().split() if path.exists() else []

    def install(self, ref, edge=False, level=LEVEL, person='person'):
        """Points the clone at `ref` and runs the check; returns (refused, file in root's copy)."""
        if ref:
            git('checkout', '-q', '--detach', ref, cwd=self.clone)
        script = (
            'set -u\nsay() { :; }\nwarn() { printf "%s\\n" "$1" >&2; }\nt() { printf "%s" "$1"; }\n'
            'id() { case ${!#} in person) echo 1000 ;; mainstream-build) echo 950 ;; root) echo 0 ;; *) return 1 ;; esac; }\n'
            f'stat() {{ if [[ $1 == -c && $2 == %u && $3 == {self.tmp}/update-source.conf ]]; then echo 0; else command stat "$@"; fi; }}\n'
            + lifted(self.tmp) +
            f"SOURCE_DIR={self.tmp}/state/dots-hyprland\nSOURCE_STAMP={self.tmp}/state/system-commit\n"
            "SOURCE_TAG_REGEX='^[0-9]{1,2}\\.[0-9]+\\.[0-9]+$'\nSOURCE_COMMIT=\"\"\n"
            f'UPDATE_SOURCE_LEVEL={level}\nUMS_PERSON="{person}"\n'
            f"EDGE_REQUESTED={int(edge)}\nREPO_DIR={self.clone}\n"
            f'_use_own_copy {self.clone}\n'
            'printf "%s\\n" "$SOURCE_COMMIT" >"$SOURCE_STAMP"\n'
            'cat "$REPO_DIR/file"\nprintf "NAME %s\\n" "$(_release_name)"\n'
        )
        out = subprocess.run(['bash', '-c', script], capture_output=True, text=True, timeout=120,
                             env={'PATH': f'{self.bin}:/usr/bin:/bin', 'HOME': str(self.tmp)})
        if out.returncode != 0:
            return True, None
        lines = out.stdout.strip().splitlines()
        self.name = lines[-1].removeprefix('NAME ')
        return False, '\n'.join(lines[:-1])

    def test_releases_install_in_order_and_never_go_back(self):
        self.assertEqual(self.install('1.0.0'), (False, 'one'))
        self.assertEqual(self.install('1.1.0'), (False, 'two'))
        self.assertEqual(self.install('1.0.0'), (True, None))

    def test_an_edge_commit_needs_an_edge_update(self):
        self.install('1.1.0')
        self.assertEqual(self.install('mainstream'), (True, None))
        self.assertEqual(self.install('mainstream', edge=True), (False, 'three'))
        self.assertEqual(self.install('mainstream'), (False, 'three'), 'the commit installed last may come again')

    def test_turning_edge_off_goes_back_to_the_newest_release_and_no_further(self):
        self.install('1.1.0')
        self.assertEqual(self.install('mainstream', edge=True), (False, 'three'))
        self.assertEqual(self.install('1.1.0'), (False, 'two'))
        self.assertEqual(self.install('mainstream', edge=True), (False, 'three'))
        self.assertEqual(self.install('1.0.0'), (True, None))

    def test_files_changed_in_the_clone_are_not_what_gets_installed(self):
        self.install('1.1.0')
        (self.clone / 'file').write_text('changed\n')
        refused, installed = self.install('1.1.0')
        self.assertEqual((refused, installed), (False, 'two'))

    def test_a_commit_only_the_clone_has_is_refused(self):
        git('checkout', '-q', '--detach', '1.1.0', cwd=self.clone)
        (self.clone / 'file').write_text('local\n')
        git('commit', '-qam', 'local', cwd=self.clone)
        self.assertEqual(self.install('HEAD'), (True, None))

    def test_a_clone_pointed_at_another_repository_gains_nothing(self):
        other = self.tmp / 'other'
        git('clone', '-q', f'file://{self.official}', str(other))
        (other / 'file').write_text('other\n')
        git('commit', '-qam', 'other', cwd=other)
        git('tag', '9.9.9', cwd=other)
        git('remote', 'set-url', 'origin', f'file://{other}', cwd=self.clone)
        git('fetch', '-q', '--tags', 'origin', cwd=self.clone)
        self.assertEqual(self.install('9.9.9'), (True, None))

    def test_offline_a_copy_that_holds_the_commit_still_installs(self):
        self.install('1.1.0')
        self.official.rename(self.tmp / 'official.away')
        self.assertEqual(self.install('1.1.0'), (False, 'two'))
        self.assertEqual(self.install('1.0.0'), (True, None))

    def lock_left_behind(self):
        """What a power cut during a checkout leaves in root's copy."""
        lock = self.tmp / 'state/dots-hyprland/.git/index.lock'
        lock.write_text('')
        (lock.parent / 'left-by-the-cut').write_text('')
        return lock

    def test_a_copy_a_power_cut_left_locked_is_downloaded_again(self):
        self.install('1.0.0')
        lock = self.lock_left_behind()
        self.assertEqual(self.install('1.1.0'), (False, 'two'))
        self.assertFalse(lock.exists())
        self.assertFalse((lock.parent / 'left-by-the-cut').exists())
        self.assertEqual(self.name, '1.1.0')

    def test_offline_a_locked_copy_is_kept_for_the_next_run(self):
        self.install('1.1.0')
        lock = self.lock_left_behind()
        self.official.rename(self.tmp / 'official.away')
        self.assertEqual(self.install('1.1.0'), (True, None))
        self.assertTrue((lock.parent / 'left-by-the-cut').exists())

    def test_a_copy_another_run_is_checking_out_is_left_alone(self):
        self.install('1.0.0')
        lock = self.lock_left_behind()
        with lock.open('a'):
            self.assertEqual(self.install('1.1.0'), (True, None))
        self.assertTrue((lock.parent / 'left-by-the-cut').exists())

    def test_a_commit_that_is_not_in_the_repository_never_costs_the_copy(self):
        self.install('1.1.0')
        lock = self.lock_left_behind()
        (self.clone / 'file').write_text('local\n')
        git('commit', '-qam', 'local', cwd=self.clone)
        self.assertEqual(self.install('HEAD'), (True, None))
        self.assertTrue((lock.parent / 'left-by-the-cut').exists())

    def test_a_release_from_before_the_own_copy_is_refused_even_on_a_first_run(self):
        self.assertEqual(self.install('0.9.0'), (True, None), 'its own updatems-system would install from the clone')
        self.assertEqual(self.install('1.0.0'), (False, 'one'))
        self.assertEqual(self.install('0.9.0'), (True, None))

    def test_the_release_is_named_from_roots_own_copy(self):
        self.install('1.1.0')
        self.assertEqual(self.name, '1.1.0')
        self.install('mainstream', edge=True)
        head = subprocess.run(['git', 'rev-parse', 'mainstream'], cwd=self.official, capture_output=True,
                              text=True, check=True).stdout.strip()
        self.assertEqual(self.name, f'edge-{head[:12]}')

    def test_a_source_file_anyone_could_write_is_ignored(self):
        (self.tmp / 'update-source.conf').chmod(0o666)
        self.assertEqual(self.install('1.1.0'), (True, None), 'the official URL, which stands in unreachable here')


    def test_the_clones_commit_is_read_as_the_caller_whoever_owns_the_path(self):
        # The path leads to a folder of root's when its owner is looked up.
        self.assertEqual(self.install('1.1.0', person='person'), (False, 'two'))
        self.assertEqual(set(self.ran_as()), {'person'})

    def test_no_account_but_a_persons_reads_the_clone(self):
        for person in ('root', 'mainstream-build', 'nobody-known', ''):
            with self.subTest(person=person):
                self.assertEqual(self.install('1.1.0', person=person), (True, None))
        self.assertEqual(self.ran_as(), [])

    def test_a_folder_git_takes_for_a_repository_by_its_files_is_refused(self):
        git('clone', '-q', '--bare', f'file://{self.official}', str(self.tmp / 'bare'))
        shutil.rmtree(self.clone)
        (self.tmp / 'bare').rename(self.clone)
        self.assertEqual(self.install(None, edge=True), (True, None))

    def test_a_commit_the_clone_lacks_starts_no_command_its_settings_name(self):
        git('config', 'core.repositoryFormatVersion', '1', cwd=self.clone)
        git('config', 'extensions.partialClone', 'origin', cwd=self.clone)
        git('config', 'remote.origin.uploadpack', f'touch {self.tmp}/started; false', cwd=self.clone)
        (self.clone / '.git/HEAD').write_text('1' * 40 + '\n')
        self.assertEqual(self.install(None), (True, None))
        self.assertFalse((self.tmp / 'started').exists())

    def test_a_release_without_the_newest_safeguards_is_refused(self):
        self.assertEqual(self.install('0.9.5'), (True, None))
        self.assertEqual(self.install('1.1.0'), (False, 'two'))
        self.assertEqual(self.install('0.9.5', edge=True), (True, None))

    def test_a_pc_at_the_level_before_takes_a_release_with_the_new_one(self):
        self.assertEqual(self.install('0.9.5', level=1), (False, 'zero'))
        self.assertEqual(self.install('1.1.0', level=1), (False, 'two'))
        # The copy it hands over to looks again, at its own level.
        self.assertEqual(self.install('1.1.0'), (False, 'two'))


class PersonTests(unittest.TestCase):
    def person(self, sudo_user):
        start = SOURCE.index('\nUMS_PERSON=')
        block = SOURCE[start:SOURCE.index('\nif [[ -r /usr/local/lib/mainstream-tr.sh', start)]
        out = subprocess.run(['bash', '-c', 'set -u\nREPO_DIR=/clone\nstat() { echo owner; }\n' + block
                              + '\nprintf %s "$UMS_PERSON"\n'], capture_output=True, text=True, timeout=30,
                             env={'PATH': '/usr/bin:/bin'} | ({} if sudo_user is None else {'SUDO_USER': sudo_user}))
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout

    def test_the_caller_comes_first_and_root_is_never_one(self):
        self.assertEqual(self.person('person'), 'person')
        for nobody in (None, '', 'root'):
            self.assertEqual(self.person(nobody), 'owner')


class CloneReadTests(unittest.TestCase):
    def test_nothing_in_the_accounts_clone_is_read_as_root_by_name(self):
        self.assertNotIn('.updatems-applied-tag', SOURCE, 'the release name comes from root\'s own copy')
        self.assertNotIn('$REPO_DIR/sdata/lib/tr.sh', SOURCE)


class StampTests(unittest.TestCase):
    def test_the_stamp_is_written_whatever_soft_step_failed(self):
        start = SOURCE.index('# What was installed, for the next run')
        block = SOURCE[start:SOURCE.index('\nfi\n', start) + 4]
        with tempfile.TemporaryDirectory() as tmp:
            stamp = pathlib.Path(tmp) / 'system-commit'
            script = f'RC=1\nSOURCE_COMMIT={"a" * 40}\nSOURCE_STAMP={stamp}\n' + block
            subprocess.run(['bash', '-c', script], check=True, timeout=30)
            self.assertEqual(stamp.read_text(), 'a' * 40 + '\n')

    def test_the_handover_only_runs_a_root_owned_script_at_the_same_level_or_higher(self):
        start = SOURCE.index('if [[ -z "${UPDATEMS_SYSTEM_REEXEC:-}"')
        condition = SOURCE[start:SOURCE.index('; then', start)]
        self.assertIn('stat -c %u "$REPO_DIR/sdata/update/updatems-system"', condition)
        self.assertIn('-ge UPDATE_SOURCE_LEVEL', condition)

    def test_this_script_declares_its_level_and_always_uses_its_own_copy(self):
        self.assertEqual(len(re.findall(r'(?m)^UPDATE_SOURCE_LEVEL=[0-9]+$', SOURCE)), 1)
        self.assertRegex(SOURCE, r'(?m)^_use_own_copy "\$REPO_DIR"$')
        self.assertNotIn('"$(stat -c %u "$REPO_DIR" 2>/dev/null)" != 0', SOURCE)


if __name__ == '__main__':
    if shutil.which('git') is None:
        raise SystemExit('git is needed')
    unittest.main()
