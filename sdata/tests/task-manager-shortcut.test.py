#!/usr/bin/env python3
"""Ctrl+Shift+Esc opens the task manager that is installed: Resources as a package or a
Flatpak before any other.

Reads the command out of the shipped variables.lua and runs it with the real
launch_first_available.sh. The apps are stand-ins in a folder of their own.
"""
from pathlib import Path
import subprocess
import tempfile
import unittest

import lua_harness

LAUNCHER = lua_harness.CONFIG / 'hypr/hyprland/scripts/launch_first_available.sh'
FLATPAKS = '/var/lib/flatpak/exports/bin'


class TaskManagerShortcutTest(unittest.TestCase):
    def opened(self, *installed):
        with tempfile.TemporaryDirectory(prefix='task-manager-') as folder:
            base = Path(folder)
            for name in ('bin', 'flatpaks', 'home/.config/hypr/hyprland/scripts'):
                (base / name).mkdir(parents=True)
            (base / 'home/.config/hypr/hyprland/scripts' / LAUNCHER.name).symlink_to(LAUNCHER)
            for name in ('bash', 'env'):
                (base / 'bin' / name).symlink_to(f'/usr/bin/{name}')
            for app in installed:
                place = base / ('flatpaks' if app.startswith('net.') else 'bin') / app
                place.write_text(f'#!/usr/bin/bash\necho {app} "$@" >> {base}/opened\n')
                place.chmod(0o755)
            command = lua_harness.lua(base / 'home', 'dofile(package.searchpath("hyprland.variables", package.path)) print(taskManager)')
            self.assertIn(FLATPAKS, command)
            command = command.replace(FLATPAKS, str(base / 'flatpaks'))
            # The app is started in the background; its output ends when it does, which run() waits for.
            subprocess.run(['/usr/bin/bash', '-c', command], check=True, stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=10,
                           env={'HOME': str(base / 'home'), 'PATH': str(base / 'bin')})
            opened = base / 'opened'
            return opened.read_text().splitlines() if opened.exists() else []

    def test_what_opens(self):
        flatpak = 'net.nokyan.Resources'
        self.assertEqual(self.opened('resources'), ['resources'])
        self.assertEqual(self.opened('resources', 'gnome-system-monitor'), ['resources'])
        self.assertEqual(self.opened(flatpak), [flatpak])
        self.assertEqual(self.opened(flatpak, 'btop', 'kitty'), [flatpak])
        self.assertEqual(self.opened('gnome-system-monitor'), ['gnome-system-monitor'])
        self.assertEqual(self.opened('btop', 'kitty'), ['kitty -1 fish -c btop'])
        self.assertEqual(self.opened(), [])


if __name__ == '__main__':
    unittest.main()
