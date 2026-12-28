#!/usr/bin/env python3
"""The updater's file step, run whole from a scratch clone into a scratch home: a file it can't
write is named and tried again at login and by the next update, and Settings choices saved in
general.lua come through a power cut. Every privileged or live tool is a stand-in."""
from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
STUBS = {name: f'echo "{name} is a stub" >&2; exit 1' for name in (
    'sudo', 'pkexec', 'run0', 'pacman', 'qs', 'hyprctl', 'uv', 'gsettings', 'dbus-send', 'systemd-run',
    'kwriteconfig6', 'kwriteconfig5', 'notify-send')}
STUBS['systemctl'] = 'exit 1'
GENERAL = '.config/hypr/hyprland/general.lua'


class Fixture:
    """A clone moved from release 4.0.0 to 5.0.0, as updatems leaves it, and a home at 4.0.0."""

    def __init__(self, tmp):
        self.tmp = Path(tmp)
        self.home, self.clone, stubs = self.tmp / 'home', self.tmp / 'clone', self.tmp / 'stubs'
        for d in (self.home, self.clone / 'dots/.config', stubs, self.tmp / 'run', self.tmp / 'tmp'):
            d.mkdir(parents=True)
        for name, body in STUBS.items():
            (stubs / name).write_text(f'#!/usr/bin/env bash\n{body}\n')
            (stubs / name).chmod(0o755)
        self.env = {
            'HOME': str(self.home), 'PATH': f'{stubs}:/usr/bin:/bin', 'LANG': 'C.UTF-8', 'TMPDIR': str(self.tmp / 'tmp'),
            'XDG_RUNTIME_DIR': str(self.tmp / 'run'), 'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
            'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@t', 'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@t',
            'DOTS_SKIP_PULL': '1',
        }
        for name in STUBS:
            if shutil.which(name, path=self.env['PATH']) != str(stubs / name):
                raise AssertionError(f'{name} is not the stand-in')
        shutil.copy2(ROOT / 'setup', self.clone)
        shutil.copytree(ROOT / 'sdata', self.clone / 'sdata', ignore=shutil.ignore_patterns('tests', 'dist-arch', '__pycache__'))
        shutil.copy2(ROOT / '.updateignore', self.clone)
        dots = self.clone / 'dots/.config'
        shutil.copytree(ROOT / 'dots/.config/hypr', dots / 'hypr')
        for name in ('themes', 'hyprland'):
            shutil.copytree(ROOT / 'dots/.config/quickshell/ii/scripts' / name, dots / 'quickshell/ii/scripts' / name,
                            ignore=shutil.ignore_patterns('__pycache__'))
        new = (dots / 'hypr/hyprland/general.lua').read_text()
        self.rounding = re.search(r'^        rounding = (\d+),', new, re.M).group(1)
        self.git('init', '-q', '-b', 'mainstream')
        self.release('4.0.0', re.sub(r'^        rounding = \d+,', '        rounding = 6,', new, flags=re.M), 'old')
        shutil.copytree(dots, self.home / '.config', dirs_exist_ok=True)
        self.release('5.0.0', new, 'new', added=True)

    def git(self, *args):
        return subprocess.run(['git', '-C', str(self.clone), *args], check=True, capture_output=True, text=True,
                              env=self.env).stdout

    def release(self, tag, general, text, added=False):
        dots = self.clone / 'dots/.config'
        (dots / 'hypr/hyprland/general.lua').write_text(general)
        (dots / 'app').mkdir(exist_ok=True)
        (dots / 'app/app.conf').write_text(text + '\n')
        if added:
            (dots / 'app/deep').mkdir()
            (dots / 'app/deep/more.conf').write_text(text + '\n')
        self.git('add', '-A')
        self.git('commit', '-q', '-m', tag)
        self.git('tag', tag)

    def update(self, choice='backup'):
        return subprocess.run(['bash', './setup', 'exp-update', '--skip-notice', '--non-interactive', '--default-choice', choice],
                              cwd=self.clone, env=self.env, capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)

    def login(self):
        log = self.home / '.local/state/mainstream/exp-update.log'
        log.unlink(missing_ok=True)
        subprocess.run(['bash', str(self.clone / 'sdata/subcmd-exp-update/finish-deferred.sh'), '--login'],
                       env=self.env, check=True, capture_output=True, timeout=60, stdin=subprocess.DEVNULL)
        return log.read_text() if log.exists() else ''

    def deferred(self):
        path = self.clone / '.update-deferred'
        return [line.split('\t')[2] for line in path.read_text().splitlines()] if path.exists() else []

    def text(self, path):
        return (self.home / path).read_text()

    def choose(self):
        """What Settings > Decorations, Layouts and Display save in general.lua."""
        path = self.home / GENERAL
        text = path.read_text()
        for old, new in ((r'^        gaps_in = .*', '        gaps_in = 13,'), (r'^        layout = .*', '        layout = "master",'),
                         (r'^    cursor = \{', '    cursor = {\n        default_monitor = "DP-9",')):
            text, n = re.subn(old, new, text, count=1, flags=re.M)
            assert n == 1, old
        path.write_text(text)


class Base(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self._tmp.name)

    def tearDown(self):
        subprocess.run(['chmod', '-R', 'u+rwX', self._tmp.name], check=True)
        self._tmp.cleanup()

    def assertChoicesKept(self):
        text = self.f.text(GENERAL)
        self.assertIn('        gaps_in = 13,', text)
        self.assertIn('        layout = "master",', text)
        self.assertIn('default_monitor = "DP-9"', text)
        self.assertIn(f'        rounding = {self.f.rounding},', text, 'an old default is no choice')


class UnwrittenFilesTests(Base):
    APP = ['dots/.config/app/app.conf', 'dots/.config/app/deep/more.conf']

    def lock(self, on=True):
        """A folder that takes no writes, as one that belongs to root."""
        app = self.f.home / '.config/app'
        (app / 'app.conf').chmod(0o444 if on else 0o644)
        app.chmod(0o555 if on else 0o755)

    def test_everything_written_leaves_no_list(self):
        out = self.f.update()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual((self.f.text('.config/app/app.conf'), self.f.deferred()), ('new\n', []))
        self.assertIn('Dotfiles update completed successfully!', out.stdout)
        self.assertNotIn("couldn't be written", out.stdout)

    def test_a_file_it_could_not_write_is_named_and_listed(self):
        self.lock()
        out = self.f.update()
        self.assertEqual(out.returncode, 0, 'a folder that belongs to root must not fail every update')
        self.assertEqual(self.f.text('.config/app/app.conf'), 'old\n')
        self.assertEqual(sorted(self.f.deferred()), self.APP)
        self.assertIn("These files couldn't be written", out.stdout)
        for name in ('app.conf', 'deep/more.conf'):
            self.assertIn(f'  ~/.config/app/{name}\n', out.stdout)
        self.assertNotIn('completed successfully', out.stdout)
        self.assertIn('- New files created: 0', out.stdout)
        self.assertIn('- Files updated/conflicted: 1\n', out.stdout, 'general.lua alone')

    def test_the_next_login_puts_it_in(self):
        self.lock()
        self.f.update()
        self.lock(False)
        note = self.f.home / '.local/state/mainstream/relogin-needed'
        note.parent.mkdir(parents=True, exist_ok=True)
        note.write_text('x\n')
        self.f.login()
        self.assertEqual((self.f.text('.config/app/app.conf'), self.f.text('.config/app/deep/more.conf')), ('new\n', 'new\n'))
        self.assertEqual(self.f.deferred(), [])
        self.assertFalse(note.exists())

    def test_one_that_still_fails_stays_listed_once_and_ends_the_login_note(self):
        self.lock()
        self.f.update()
        note = self.f.home / '.local/state/mainstream/relogin-needed'
        note.parent.mkdir(parents=True, exist_ok=True)
        note.write_text('x\n')
        for _ in range(2):
            self.assertIn("couldn't be written", self.f.login())
        self.assertEqual(sorted(self.f.deferred()), self.APP)
        self.assertFalse(note.exists())

    def test_an_edited_one_that_still_fails_is_backed_up_once(self):
        (self.f.home / '.config/app/app.conf').write_text('mine\n')
        self.lock()
        self.f.update()
        for _ in range(2):
            self.f.login()
        kept = [p.read_text() for p in (self.f.clone / '.update-backups').iterdir() if 'app_app.conf.' in p.name]
        self.assertEqual(kept, ['mine\n'])

    def test_the_next_update_puts_it_in(self):
        self.lock()
        self.f.update()
        self.lock(False)
        self.f.release('5.1.0', (self.f.clone / 'dots' / GENERAL).read_text() + '-- 5.1\n', 'newer')
        out = self.f.update()
        self.assertEqual((out.returncode, self.f.text('.config/app/app.conf'), self.f.deferred()), (0, 'newer\n', []))
        self.assertNotIn("couldn't be written", out.stdout)

    def test_the_old_choice_keeps_the_file_when_the_copy_fails(self):
        app = self.f.home / '.config/app'
        app.chmod(0o555)
        self.f.update('old')
        self.assertEqual(self.f.text('.config/app/app.conf'), 'old\n')
        self.assertIn(self.APP[0], self.f.deferred())
        app.chmod(0o755)

    def test_without_a_list_the_release_does_not_count_as_applied(self):
        self.lock()
        (self.f.clone / '.update-deferred').symlink_to(self.f.tmp / 'gone/list')
        self.assertNotEqual(self.f.update().returncode, 0)

    def test_settings_choices_come_along_when_general_lua_waits_for_the_login(self):
        self.f.choose()
        general = self.f.home / GENERAL
        general.chmod(0o444)
        general.parent.chmod(0o555)
        self.f.update()
        self.assertIn(f'dots/{GENERAL}', self.f.deferred())
        self.assertIn('        rounding = 6,', self.f.text(GENERAL))
        general.parent.chmod(0o755)
        general.chmod(0o644)
        # Read-only like the file, and the login could need the same name within the second.
        shutil.rmtree(self.f.clone / '.update-backups')
        self.f.login()
        self.assertChoicesKept()
        self.assertEqual(self.f.deferred(), [])


class PowerCutTests(Base):
    def cut(self):
        """The part of an update up to a power cut: general.lua is replaced, nothing is put back."""
        subprocess.run(['bash', '-c', '''
            source "$REPO_ROOT/sdata/lib/decorations-carry.sh"
            deco_carry_begin; deco_carry_snapshot "$HOME/$1"; cp "$REPO_ROOT/dots/$1" "$HOME/$1"
            [[ -f "$DECO_CARRY_DIR/yours/general.lua" ]]''', 'bash', GENERAL],
                       env=self.f.env | {'REPO_ROOT': str(self.f.clone)}, check=True, timeout=30)

    def test_choices_go_through_an_update(self):
        self.f.choose()
        self.f.update()
        self.assertChoicesKept()
        self.assertFalse((self.f.clone / '.update-carry').exists())

    def test_the_next_run_puts_them_back(self):
        self.f.choose()
        self.cut()
        self.assertNotIn('gaps_in = 13,', self.f.text(GENERAL))
        self.f.update()
        self.assertChoicesKept()
        self.assertFalse((self.f.clone / '.update-carry').exists())

    def test_also_when_the_next_run_brings_a_later_release(self):
        self.f.choose()
        self.cut()
        self.f.release('5.1.0', (self.f.clone / 'dots' / GENERAL).read_text().replace(
            f'        rounding = {self.f.rounding},', '        rounding = 21,'), 'newer')
        self.f.rounding = '21'
        self.f.update()
        self.assertChoicesKept()

    def test_a_choice_made_since_wins(self):
        self.f.choose()
        self.cut()
        general = self.f.home / GENERAL
        general.write_text(re.sub(r'^        gaps_in = .*', '        gaps_in = 2,', general.read_text(), count=1, flags=re.M))
        self.f.update()
        self.assertIn('        gaps_in = 2,', self.f.text(GENERAL))

    def test_git_leaves_the_folder_alone(self):
        self.f.choose()
        self.cut()
        self.f.update()
        self.cut()
        self.assertEqual(self.f.git('status', '--porcelain'), '')


if __name__ == '__main__':
    unittest.main()
