#!/usr/bin/env python3
"""Read-only upgrade gate fixtures; does not run the privileged updater."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

from bash_lift import function

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / 'sdata/update/mainstream-update-helper').read_text()
FUNCTION = function(source, 'lua_config_ok') + function(source, 'hyprland_lua_preflight')

class UpgradeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.user = self.tmp / 'user/hyprland.lua'
        self.greeter = self.tmp / 'greeter/hyprland.lua'
        self.user.parent.mkdir()
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        # Marks what runs as the person, so the luac stub can tell who opens a file.
        for name, body in {'runuser': '[ "$1 $2 $3" = "-u sam --" ] || exit 9; shift 3; AS=sam exec "$@"',
                           'luac': f'echo "${{AS:-root}} ${{@: -1}}" >> {self.tmp}/opened; exec /usr/bin/luac "$@"'}.items():
            (self.bin / name).write_text(f'#!/bin/bash\n{body}\n')
            (self.bin / name).chmod(0o755)

    def run_check(self, version='0.57.0-1'):
        return subprocess.run(['bash', '-c',
            't() { printf "%s" "$1"; }; tf() { printf "$@"; }; ORIG_USER=sam\n' + FUNCTION +
            '\nhyprland_lua_preflight "$1" "$2" "$3"',
            'fixture', version, str(self.user), str(self.greeter)], capture_output=True, text=True, timeout=60,
            env={'PATH': f'{self.bin}:/usr/bin:/bin'})

    def check(self, version='0.57.0-1'):
        return self.run_check(version).returncode

    def test_configs_before_package_upgrade(self):
        self.assertEqual(self.check('0.56.2-3'), 0)
        self.assertNotEqual(self.check(), 0)
        self.user.write_text('hl.config({})\n')
        self.assertEqual(self.check(), 0)  # no greeter configured
        self.greeter.parent.mkdir()
        self.assertNotEqual(self.check(), 0)
        self.greeter.write_text('hl.config({})\n')
        self.assertEqual(self.check(), 0)
        self.user.write_text('this is not Lua\n')
        out = self.run_check()
        self.assertNotEqual(out.returncode, 0)
        self.assertIn(f'>>> Hyprland 0.57 requires a working Lua configuration: {self.user}\n', out.stdout)

    def test_the_persons_file_is_opened_as_the_person(self):
        self.user.write_text('hl.config({})\n')
        self.greeter.parent.mkdir()
        self.greeter.write_text('hl.config({})\n')
        self.assertEqual(self.check(), 0)
        self.assertEqual((self.tmp / 'opened').read_text(), f'sam {self.user}\nroot {self.greeter}\n')

    def test_only_plain_text_files_reach_luac(self):
        (self.tmp / 'source.lua').write_text('print(1)\n')
        subprocess.run(['luac', '-o', self.tmp / 'chunk', self.tmp / 'source.lua'], check=True)
        chunk = (self.tmp / 'chunk').read_bytes()
        for content in (chunk, b'# comment\n' + chunk):
            self.user.write_bytes(content)
            self.assertNotEqual(self.check(), 0)
        self.user.unlink()
        os.mkfifo(self.user)
        self.assertNotEqual(self.check(), 0)
        self.assertFalse((self.tmp / 'opened').exists())

    def test_gate_precedes_transaction(self):
        system = source.index('# ── 1. System +')
        aur = source.index('# ── 2. AUR')
        for step, transaction in (
            (source[system:aur], 'pacman_system_upgrade 2>&1'),
            (source[aur:], 'user_step 0 env HOME="$ORIG_HOME"'),
        ):
            gate = step.index('if ! hyprland_lua_preflight "$_hypr_target"')
            self.assertIn('exit 107', step[gate:step.index(transaction)])

if __name__ == '__main__': unittest.main()
