#!/usr/bin/env python3
"""Runs updatems against a local origin and records the hop and the arguments it hands
exp-update, which a stand-in ./setup in the fixture clone writes down."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
UPDATEMS = ROOT / 'sdata/update/updatems'

SETUP = '''#!/usr/bin/env bash
{ echo "ARGS $*"; echo "PREV $(git rev-parse -q --verify 'HEAD@{1}^{commit}')"; echo "HEAD $(git rev-parse HEAD)"; } >>"$UPDATEMS_TEST_LOG"
'''
STUBS = {
    'pacman': '[[ "$1 $2" == "-Qq mainstream-system" ]]',
    'sudo': 'echo "sudo is a stub" >&2; exit 1',
    'pkexec': 'echo "pkexec is a stub" >&2; exit 1',
    'run0': 'echo "run0 is a stub" >&2; exit 1',
    'qs': 'exit 1',
    'hyprctl': 'exit 1',
    'systemctl': 'exit 0',
}


class Fixture:
    """An origin with commits A, B and C (A tagged 1.0.2 and 2.0.0, B tagged 2.1.0 annotated),
    and a clone parked on the commit its marker says was applied."""

    def __init__(self, tmp, levels=()):
        self.tmp = Path(tmp)
        self.log = self.tmp / 'setup.log'
        home = self.tmp / 'home'
        stubs = self.tmp / 'stubs'
        for d in (home, stubs, self.tmp / 'run'):
            d.mkdir()
        for name, body in STUBS.items():
            (stubs / name).write_text(f'#!/usr/bin/env bash\n{body}\n')
            (stubs / name).chmod(0o755)
        self.env = {
            'HOME': str(home), 'PATH': f'{stubs}:/usr/bin:/bin', 'LANG': 'C.UTF-8',
            'XDG_RUNTIME_DIR': str(self.tmp / 'run'), 'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
            'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@t', 'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@t',
            'UPDATEMS_TEST_LOG': str(self.log),
            'MAINSTREAM_DOTFILES_DIR': str(self.tmp / 'clone'),
            'MAINSTREAM_DOTFILES_REPO': str(self.tmp / 'origin.git'),
        }
        work = self.tmp / 'work'
        self.git('init', '-q', '-b', 'mainstream', str(work))
        (work / 'setup').write_text(SETUP)
        (work / 'setup').chmod(0o755)
        (work / 'dots/.config').mkdir(parents=True)
        self.commits = {}
        for name, change in (('A', 'a1'), ('B', 'a2'), ('C', 'a3')):
            (work / 'dots/.config/a.conf').write_text(change + '\n')
            # The commits named in levels carry an updatems-system with the own-copy safeguards.
            script = work / 'sdata/update/updatems-system'
            if name in levels:
                script.parent.mkdir(parents=True, exist_ok=True)
                script.write_text('#!/usr/bin/env bash\nUPDATE_SOURCE_LEVEL=1\n')
            elif script.exists():
                script.unlink()
            self.git('-C', str(work), 'add', '-A')
            self.git('-C', str(work), 'commit', '-q', '-m', name)
            self.commits[name] = self.git('-C', str(work), 'rev-parse', 'HEAD').strip()
        self.git('-C', str(work), 'tag', '1.0.2', self.commits['A'])
        self.git('-C', str(work), 'tag', '2.0.0', self.commits['A'])
        self.git('-C', str(work), 'tag', '-a', '-m', '2.1.0', '2.1.0', self.commits['B'])
        self.git('clone', '-q', '--bare', str(work), str(self.tmp / 'origin.git'))
        self.git('clone', '-q', '--branch', 'mainstream', str(self.tmp / 'origin.git'), str(self.tmp / 'clone'))

    def git(self, *args):
        return subprocess.run(['git', *args], check=True, capture_output=True, text=True, env=self.env).stdout

    def short(self, name, length=None):
        """The commit's short name: at a given length, or as updatems writes it."""
        if length:
            return self.commits[name][:length]
        return self.git('-C', self.env['MAINSTREAM_DOTFILES_DIR'], 'rev-parse', '--short', self.commits[name]).strip()

    def run(self, applied, marker, *flags, before=None):
        """Parks the clone on the applied commit, writes the marker, runs updatems; returns
        (exp-update arguments, hop start, hop end, what it warned, the marker after)."""
        clone = self.tmp / 'clone'
        self.git('-C', str(clone), 'reset', '-q', '--hard', self.commits[applied])
        (clone / '.updatems-applied-tag').write_text(marker + '\n')
        self.log.unlink(missing_ok=True)
        if before:
            before()
        out = subprocess.run(['bash', str(UPDATEMS), *flags], capture_output=True, text=True, env=self.env, timeout=60)
        if out.returncode != 0:
            raise AssertionError(f'updatems exited {out.returncode}:\n{out.stdout}\n{out.stderr}')
        lines = self.log.read_text().splitlines() if self.log.exists() else []
        record = dict(line.split(' ', 1) if ' ' in line else (line, '') for line in lines)
        names = {sha: name for name, sha in self.commits.items()}
        return (record.get('ARGS', '').split(), names.get(record.get('PREV')), names.get(record.get('HEAD')),
                out.stderr, (clone / '.updatems-applied-tag').read_text().strip())


class EdgeOffBeforeSafeguardsTests(unittest.TestCase):
    def test_turning_edge_off_waits_when_the_newest_release_predates_the_own_copy(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = Fixture(tmp, levels=('C',))
            args, _, head, _, marker = f.run('C', f'edge-{f.short("C")}')
            self.assertEqual((args, head), ([], None), 'the system half would refuse 2.1.0')
            self.assertEqual(marker, f'edge-{f.short("C")}')

    def test_turning_edge_off_goes_back_when_the_newest_release_has_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = Fixture(tmp, levels=('B', 'C'))
            args, _, head, _, marker = f.run('C', f'edge-{f.short("C")}')
            self.assertEqual(head, 'B')
            self.assertEqual(marker, '2.1.0')


class UpdatemsBaseTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self._tmp.name)
        self.base_args = ['exp-update', '--skip-notice', '--non-interactive', '--default-choice', 'backup', '-p']

    def tearDown(self):
        self._tmp.cleanup()

    def test_edge_hop_starts_at_the_applied_commit(self):
        args, prev, head, warned, marker = self.f.run('A', f'edge-{self.f.short("A")}', '--edge')
        self.assertEqual(args, self.base_args)
        self.assertEqual((prev, head), ('A', 'C'))
        self.assertNotIn('No usable base ref', warned)
        self.assertEqual(marker, f'edge-{self.f.short("C")}')

    def test_edge_marker_of_another_length_resolves(self):
        for length in (7, 12, 40):
            with self.subTest(length=length):
                args, prev, head, _, _ = self.f.run('B', f'edge-{self.f.short("B", length)}', '--edge')
                self.assertEqual((args, prev, head), (self.base_args, 'B', 'C'))

    def test_edge_marker_the_clone_lacks_compares_the_whole_tree(self):
        args, _, head, warned, _ = self.f.run('B', 'edge-0123456789', '--edge')
        self.assertEqual(args, self.base_args + ['--force'])
        self.assertEqual(head, 'C')
        self.assertIn('No usable base ref (edge-0123456789)', warned)

    def test_turning_edge_off_hops_from_the_edge_commit_to_the_release(self):
        args, prev, head, warned, marker = self.f.run('C', f'edge-{self.f.short("C")}')
        self.assertEqual((args, prev, head, marker), (self.base_args, 'C', 'B', '2.1.0'))
        self.assertNotIn('No usable base ref', warned)

    def test_an_automatic_update_holds_an_edge_commit_that_has_the_newest_release(self):
        args, prev, head, _, marker = self.f.run('C', f'edge-{self.f.short("C")}', '--keep-ahead')
        self.assertEqual((args, prev, head, marker), ([], None, None, f'edge-{self.f.short("C")}'))

    def test_an_automatic_update_moves_an_edge_commit_on_to_a_newer_release(self):
        args, prev, head, _, marker = self.f.run('A', f'edge-{self.f.short("A")}', '--keep-ahead')
        self.assertEqual((args, prev, head, marker), (self.base_args, 'A', 'B', '2.1.0'))

    def test_release_hop_starts_at_the_applied_tag(self):
        args, prev, head, _, marker = self.f.run('A', '2.0.0')
        self.assertEqual((args, prev, head, marker), (self.base_args, 'A', 'B', '2.1.0'))

    def test_truncated_1_0_3_hop_starts_at_1_0_2(self):
        args, prev, head, _, _ = self.f.run('B', '1.0.3')
        self.assertEqual((args, prev, head), (self.base_args, 'A', 'B'))

    def test_unknown_tag_compares_the_whole_tree(self):
        args, _, head, warned, _ = self.f.run('A', '1.9.9')
        self.assertEqual((args, head), (self.base_args + ['--force'], 'B'))
        self.assertIn('No usable base ref (1.9.9)', warned)

    def test_force_at_the_applied_release_reapplies(self):
        args, prev, head, _, _ = self.f.run('B', '2.1.0', '--force')
        self.assertEqual((args, prev, head), (self.base_args + ['--force'], 'B', 'B'))

    def test_force_at_the_applied_edge_commit_reapplies(self):
        args, prev, head, _, _ = self.f.run('C', f'edge-{self.f.short("C")}', '--edge', '--force')
        self.assertEqual((args, prev, head), (self.base_args + ['--force'], 'C', 'C'))

    def test_force_to_a_newer_release_keeps_the_hop(self):
        args, prev, head, _, _ = self.f.run('A', '2.0.0', '--force')
        self.assertEqual((args, prev, head), (self.base_args, 'A', 'B'))

    def test_a_lock_a_power_cut_left_behind_does_not_stop_the_update(self):
        lock = self.f.tmp / 'clone/.git/index.lock'
        clone = self.f.tmp / 'clone'

        def leave_lock():
            # Half moved, as the cut-off reset left it.
            (clone / 'dots/.config/a.conf').write_text('half\n')
            lock.write_text('')
        args, prev, head, _, marker = self.f.run('A', '2.0.0', before=leave_lock)
        self.assertEqual((args, prev, head, marker), (self.base_args, 'A', 'B', '2.1.0'))
        self.assertFalse(lock.exists())

    def test_a_lock_a_running_git_holds_is_not_taken_away(self):
        lock = self.f.tmp / 'clone/.git/index.lock'
        with lock.open('w'):
            pass
        lock.unlink()
        holder = []
        with self.assertRaises(AssertionError):
            self.f.run('A', '2.0.0', before=lambda: holder.append(lock.open('w')))
        self.assertTrue(lock.exists())
        holder[0].close()
        self.assertEqual((self.f.tmp / 'clone/.updatems-applied-tag').read_text(), '2.0.0\n')

    def test_choices_a_power_cut_stranded_are_not_stashed_away(self):
        yours = self.f.tmp / 'clone/.update-carry/yours/general.lua'
        yours.parent.mkdir(parents=True)
        yours.write_text('mine\n')
        self.f.run('A', '2.0.0')
        self.assertEqual(yours.read_text(), 'mine\n')

    def test_already_applied_runs_nothing(self):
        args, _, _, _, _ = self.f.run('C', f'edge-{self.f.short("C")}', '--edge')
        self.assertEqual(args, [])


class RepairPinTests(unittest.TestCase):
    """Repair Install's own move of the clone, lifted out of it and run as the test account."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self._tmp.name)
        self.clone = self.f.tmp / 'clone'
        source = (ROOT / 'sdata/dist-arch/mainstream-system/mainstream-repair').read_text()
        start = source.index('# Never pin backwards.')
        self.body = source[start:source.index('\necho\n', start) + 1]

    def tearDown(self):
        self._tmp.cleanup()

    def pin(self, at, marker, latest='2.1.0', lock=None):
        """Damages the clone at commit `at`, then pins it; returns (commit, damaged, what it said)."""
        self.f.git('-C', str(self.clone), 'reset', '-q', '--hard', self.f.commits[at])
        # A clone no update has gone through yet names nothing here.
        (self.clone / '.git/info/exclude').write_text('')
        (self.clone / '.updatems-applied-tag').write_text(marker + '\n')
        (self.clone / 'dots/.config/a.conf').write_text('damaged\n')
        if lock:
            lock.write_text('')
        out = subprocess.run(
            ['bash', '-c', 'set -u\nrun_as_user() { "$@"; }\n'
             "TAG_REGEX='^[0-9]{1,2}\\.[0-9]+\\.[0-9]+$'\n"
             f'CLONE_DIR={self.clone}\nLATEST_TAG={latest}\n' + self.body],
            capture_output=True, text=True, env=self.f.env, timeout=60)
        self.assertEqual(out.returncode, 0, out.stderr)
        head = self.f.git('-C', str(self.clone), 'rev-parse', 'HEAD').strip()
        names = {sha: name for name, sha in self.f.commits.items()}
        return names[head], (self.clone / 'dots/.config/a.conf').read_text() == 'damaged\n', out.stdout

    def test_an_edge_commit_past_the_newest_release_is_repaired_in_place(self):
        marker = f'edge-{self.f.short("C")}'
        self.assertEqual(self.pin('C', marker), ('C', False, f'    pinned to {marker}\n'))

    def test_an_edge_commit_the_newest_release_is_past_moves_to_the_release(self):
        self.assertEqual(self.pin('A', f'edge-{self.f.short("A")}'), ('B', False, '    pinned to 2.1.0\n'))

    def test_an_edge_commit_the_clone_lacks_falls_back_to_the_release(self):
        self.assertEqual(self.pin('C', 'edge-0123456789'), ('B', False, '    pinned to 2.1.0\n'))

    def test_a_release_is_pinned_as_before(self):
        self.assertEqual(self.pin('A', '2.0.0'), ('B', False, '    pinned to 2.1.0\n'))

    def test_a_lock_left_behind_does_not_stop_the_repair(self):
        lock = self.clone / '.git/index.lock'
        self.assertEqual(self.pin('A', '2.0.0', lock=lock)[:2], ('B', False))
        self.assertFalse(lock.exists())
        self.assertIn('auto-stash', self.f.git('-C', str(self.clone), 'stash', 'list'))

    def test_what_updates_keep_in_the_clone_stays_out_of_the_stash(self):
        kept = ('.updatems-applied-tag', '.update-deferred', '.update-backups/a.conf.bak', '.update-carry/yours/general.lua')
        for name in kept[1:]:
            (self.clone / name).parent.mkdir(parents=True, exist_ok=True)
            (self.clone / name).write_text('kept\n')
        (self.clone / 'mine.txt').write_text('mine\n')
        self.pin('A', '2.0.0')
        for name in kept:
            self.assertTrue((self.clone / name).exists(), name)
        self.assertFalse((self.clone / 'mine.txt').exists(), 'a local file still goes into the stash')
        self.assertEqual((self.clone / '.updatems-applied-tag').read_text(), '2.0.0\n')

    def test_a_damaged_clone_set_aside_hands_over_what_updates_left(self):
        source = (ROOT / 'sdata/dist-arch/mainstream-system/mainstream-repair').read_text()
        start = source.index('_recover_corrupt_clone() {')
        body = source[start:source.index('\n}\n', start) + 3]
        for name in ('.updatems-applied-tag', '.update-deferred', '.update-carry/yours/general.lua'):
            (self.clone / name).parent.mkdir(parents=True, exist_ok=True)
            (self.clone / name).write_text('kept\n')
        old = self.f.tmp / 'sound'
        shutil.copytree(self.clone / '.git', old / '.git')
        out = subprocess.run(['bash', '-c', 'set -u\nrun_as_user() { "$@"; }\n'
                              f'CLONE_DIR={self.clone}\nREPO_URL={old}\nREPO_BRANCH=$(git -C {old} branch --show-current)\n'
                              + body + '_recover_corrupt_clone'],
                             capture_output=True, text=True, env=self.f.env, timeout=60)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(len(list(self.f.tmp.glob('clone.corrupt-*'))), 1)
        for name in ('.updatems-applied-tag', '.update-deferred', '.update-carry/yours/general.lua'):
            self.assertEqual((self.clone / name).read_text(), 'kept\n', name)

    def test_limine_is_repaired_only_where_it_is_mainstreams(self):
        source = (ROOT / 'sdata/dist-arch/mainstream-system/mainstream-repair').read_text()
        start = source.index('SETUP_ARGS="--force"')
        body = source[start:source.index('\nrun_as_user', start)]
        limine = self.f.tmp / 'limine'
        self.assertIn(' /etc/default/limine ', body)
        body = body.replace('/etc/default/limine', str(limine)) + '\nprintf %s "$SETUP_ARGS"\n'
        for text, want in ((None, '--force --skip-limine'), ('TARGET_OS_NAME="CachyOS"\n', '--force --skip-limine'),
                           ('#TARGET_OS_NAME="Mainstream OS"\n', '--force --skip-limine'),
                           ('ESP_PATH="/boot"\nTARGET_OS_NAME="Mainstream OS"\n', '--force')):
            with self.subTest(text=text):
                if text:
                    limine.write_text(text)
                out = subprocess.run(['bash', '-c', body], capture_output=True, text=True, env=self.f.env, timeout=20)
                self.assertEqual(out.stdout, want)


if __name__ == '__main__': unittest.main()
