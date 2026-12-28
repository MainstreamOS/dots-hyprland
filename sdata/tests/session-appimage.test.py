#!/usr/bin/env python3
"""What window restore saves for an app that runs from an AppImage.

Runs real programs from a folder standing in for the AppImage's mount, and has the shipped
session.py read them from /proc. The compositor's answers are made up.
"""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

SCRIPTS = Path(__file__).resolve().parents[2] / 'dots/.config/quickshell/ii/scripts'
FOLDER = tempfile.TemporaryDirectory(prefix='session-appimage-')
BASE = Path(FOLDER.name)
sys.dont_write_bytecode = True
os.environ.update(HOME=str(BASE), XDG_STATE_HOME=str(BASE / 'state'), XDG_DATA_HOME=str(BASE / 'data'),
                  XDG_RUNTIME_DIR=str(BASE / 'run'))
sys.path.insert(0, str(SCRIPTS / 'session'))
import session  # noqa: E402


class AppImageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.addClassCleanup(FOLDER.cleanup)
        cls.image = BASE / 'My apps/Foo-1.2.AppImage'
        cls.image.parent.mkdir()
        cls.image.write_bytes(b'\x7fELF\2\1\1\0AI\2')
        cls.mount = BASE / 'tmp/.mount_Foo-1.AbCdEf'
        cls.mount.mkdir(parents=True)
        for name, tool in (('foo', 'cat'), ('python3', 'bash')):
            shutil.copy(f'/usr/bin/{tool}', cls.mount / name)
        (cls.mount / 'app.sh').write_text('read -r _ < "$2"\n')
        # Reading it is what keeps each program running.
        cls.file = BASE / 'a file'
        os.mkfifo(cls.file)
        cls.env = {'PATH': '/usr/bin', 'APPIMAGE': str(cls.image), 'APPDIR': str(cls.mount)}
        entry = BASE / 'data/applications/mainstream-appimage-foo.desktop'
        entry.parent.mkdir(parents=True)
        entry.write_text(f'[Desktop Entry]\nType=Application\nName=Foo\nStartupWMClass=Foo\n'
                         f'Exec=env DESKTOPINTEGRATION=1 "{cls.image}" %U\nX-Mainstream-AppImage-Id=org.foo.App.desktop\n')

    def saved(self, *argv, env=None, cls='foo'):
        """The window session.py saves for a program started like this."""
        argv = [str(a) for a in argv]
        process = subprocess.Popen(argv, env=self.env if env is None else env, stdin=subprocess.DEVNULL)
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        deadline = time.monotonic() + 5
        while session.read_cmdline(process.pid) != argv and time.monotonic() < deadline:
            time.sleep(0.01)
        client = {'class': cls, 'pid': process.pid, 'workspace': {'id': 1}}
        session.hypr_json = lambda what, quiet=False: [client] if what == 'clients' else []
        window = session.capture_windows()[0]
        self.assertEqual(session.window_program(window), session.process_program(process.pid))
        return window

    def test_the_appimage_is_saved_with_the_arguments(self):
        window = self.saved(self.mount / 'foo', '-u', self.file)
        self.assertEqual(window['cmdline'], [str(self.image), '-u', str(self.file)])
        self.assertEqual(window['program'], 'foo')
        self.assertIn(f'exec_cmd("\\"{self.image}\\" -u ', session.build_expr(window))

    def test_one_opened_from_the_apps_list(self):
        window = self.saved(self.mount / 'foo', self.file, env={**self.env, 'DESKTOPINTEGRATION': '1'})
        self.assertEqual(window['cmdline'], ['env', 'DESKTOPINTEGRATION=1', str(self.image), str(self.file)])
        self.assertEqual(window['program'], 'foo')
        self.assertIn(f'exec_cmd("env DESKTOPINTEGRATION=1 \\"{self.image}\\" ', session.build_expr(window))

    def test_scripts_inside(self):
        for runtime in (self.mount / 'python3', '/usr/bin/bash'):
            with self.subTest(runtime=runtime):
                self.assertEqual(self.saved(runtime, self.mount / 'app.sh', '--new', self.file)['cmdline'],
                                 [str(self.image), '--new', str(self.file)])

    def test_options_of_the_appimages_own_launcher_do_not_pile_up(self):
        self.assertEqual(self.saved(self.mount / 'foo', '-u', '-n', '-u', '-n', self.file)['cmdline'],
                         [str(self.image), '-u', '-n', str(self.file)])

    def test_a_program_started_from_an_appimage(self):
        for argv in (['/usr/bin/cat', self.file], ['/usr/bin/cat', self.file, self.mount / 'foo']):
            with self.subTest(argv=argv):
                self.assertEqual(self.saved(*argv)['cmdline'], [str(a) for a in argv])

    def test_an_environment_that_was_written_over(self):
        for cls, known in (('foo', True), ('Foo', True), ('org.foo.App', True), ('bar', False)):
            with self.subTest(cls=cls):
                window = self.saved(self.mount / 'foo', self.file, env={}, cls=cls)
                self.assertEqual(window['cmdline'], [*(['env', 'DESKTOPINTEGRATION=1', str(self.image)] if known else [str(self.mount / 'foo')]),
                                                     str(self.file)])
        # Not the installed copy of the same app.
        self.assertEqual(self.saved('/usr/bin/cat', self.file, env={})['cmdline'], ['/usr/bin/cat', str(self.file)])

    def test_an_appimage_that_is_gone(self):
        env = {**self.env, 'APPIMAGE': str(BASE / 'Gone.AppImage')}
        self.assertEqual(self.saved(self.mount / 'foo', self.file, env=env)['cmdline'],
                         [str(self.mount / 'foo'), str(self.file)])

    def test_windows_saved_before_this_was_kept(self):
        self.assertEqual(session.window_program({'cmdline': ['/usr/bin/kitty', '-1']}), 'kitty')


if __name__ == '__main__':
    unittest.main()
