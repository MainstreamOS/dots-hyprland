#!/usr/bin/env python3
"""The colors Qt and KDE apps get: the Kvantum theme and kdeglobals, in Light and in Dark.

Runs the real generator on the shipped files, copied to a temporary folder.
"""
from pathlib import Path
import configparser
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

DOTS = Path(__file__).resolve().parents[2] / 'dots/.config'
GENERATOR = DOTS / 'quickshell/ii/scripts/colors/generate_kvantum_theme.py'
PALETTES = {
    'dark': dict(surface='#131315', background='#131315', on_surface='#e4e2e3', on_surface_variant='#c8c6c7',
                 surface_container_lowest='#0e0e10', surface_container='#1f1f21', surface_container_high='#2a2a2b',
                 surface_container_highest='#353536', surface_variant='#474648', outline='#929092', primary='#c0c7d5',
                 on_primary='#2a313c', primary_container='#404753', primary_fixed='#dce3f1', primary_fixed_dim='#c0c7d5',
                 inverse_primary='#585f6b', secondary='#c3c6cf', error='#ffb4ab'),
    'light': dict(surface='#fcf8f8', background='#fcf8f8', on_surface='#1c1b1c', on_surface_variant='#474648',
                  surface_container_lowest='#ffffff', surface_container='#f0eded', surface_container_high='#ebe7e7',
                  surface_container_highest='#e5e2e2', surface_variant='#e4e1e3', outline='#787678', primary='#585f6b',
                  on_primary='#ffffff', primary_container='#dce3f1', primary_fixed='#dce3f1', primary_fixed_dim='#c0c7d5',
                  inverse_primary='#c0c7d5', secondary='#5b5e67', error='#ba1a1a'),
}


def contrast(a, b):
    def luminance(color):
        parts = [int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)]
        parts = [p / 12.92 if p <= 0.03928 else ((p + 0.055) / 1.055) ** 2.4 for p in parts]
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


class QtAppColorsTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix='qt-app-colors-')
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        shutil.copytree(DOTS / 'Kvantum', self.home / 'Kvantum')
        self.kde = self.home / 'kdeglobals'
        shutil.copy(DOTS / 'kdeglobals', self.kde)

    def generate(self, mode):
        (self.home / 'colors.json').write_text(json.dumps(PALETTES[mode]))
        run = subprocess.run([sys.executable, '-B', str(GENERATOR), '--colors', str(self.home / 'colors.json')],
                             env={'PATH': '/usr/bin', 'HOME': str(self.home), 'XDG_CONFIG_HOME': str(self.home)},
                             stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
        self.assertEqual((run.returncode, run.stderr), (0, ''))

    def groups(self):
        parsed = configparser.RawConfigParser(strict=False)
        parsed.optionxform = str
        # configparser reads "[Colors:Header][Inactive]" as the first name alone.
        parsed.read_string(self.kde.read_text().replace('[Colors:Header][Inactive]', '[Colors:Header Inactive]'))
        return parsed

    def test_text_can_be_read_in_both_modes(self):
        for mode in ('light', 'dark', 'light'):
            self.generate(mode)
            groups = self.groups()
            for name in groups.sections():
                if not name.startswith('Colors:'):
                    continue
                group = groups[name]
                signals = 3 if name == 'Colors:Selection' else 4.5  # on the accent, which can be a middle tone
                for text, enough in (('Normal', 4.5), ('Active', 4.5), ('Inactive', 3), ('Link', signals), ('Negative', signals),
                                     ('Neutral', signals), ('Positive', signals), ('Visited', signals)):
                    with self.subTest(mode=mode, group=name, text=text):
                        self.assertGreaterEqual(contrast(group['Foreground' + text], group['BackgroundNormal']), enough)
                        self.assertGreaterEqual(contrast(group['Foreground' + text], group['BackgroundAlternate']), 2.5)
            self.assertEqual(groups['Colors:View']['BackgroundNormal'], PALETTES[mode]['surface'])
            theme = (self.home / 'Kvantum/MaterialYou/MaterialYou.kvconfig').read_text()
            self.assertIn(f"\nwindow.color={PALETTES[mode]['surface']}\n", theme)
            self.assertIn(f"\ntext.color={PALETTES[mode]['on_surface']}\n", theme)

    def test_only_the_colors_change(self):
        """Fonts, icons and what KDE apps saved stay as they were, comments and order included."""
        self.kde.write_text(self.kde.read_text() + '\n[KFileDialog Settings]\nColor=mine\nView Style=DetailTree\n')
        before = self.kde.read_text().splitlines()
        os.chmod(self.kde, 0o600)
        self.generate('light')
        after = self.kde.read_text().splitlines()
        self.assertEqual(len(before), len(after))
        changed = [(a, b) for a, b in zip(before, after) if a != b]
        self.assertGreater(len(changed), 60)
        for old, new in changed:
            self.assertRegex(old, r'^(Background|Foreground|Decoration)\w+=#|^Color=#')
            self.assertEqual(old.partition('=')[0], new.partition('=')[0])
        self.assertEqual(self.kde.stat().st_mode & 0o777, 0o600)
        self.assertEqual([f.name for f in self.home.iterdir() if f.name.startswith('.kde')], [])

    def test_a_scheme_picked_in_kde_s_own_settings_stays(self):
        for text in (self.kde.read_text().replace('ColorScheme=MaterialYouDark', 'ColorScheme=BreezeClassic'),
                     self.kde.read_text().replace('ColorScheme=MaterialYouDark\n', ''), '[General]\nfont=x\n', ''):
            self.kde.write_text(text)
            self.generate('light')
            self.assertEqual(self.kde.read_text(), text)

    def test_a_linked_file_stays_a_link_and_a_missing_one_is_no_error(self):
        real = self.home / 'mine'
        self.kde.rename(real)
        self.kde.symlink_to(real)
        self.generate('light')
        self.assertTrue(self.kde.is_symlink())
        self.assertIn(PALETTES['light']['surface'], real.read_text())
        self.kde.unlink()
        self.generate('dark')
        self.assertFalse(self.kde.exists())

    def test_an_update_carries_the_colors_over(self):
        def merge(release):
            (self.home / 'release').write_text(release)
            run = subprocess.run(['bash', '-c', 'source "$1"; kdeglobals_with_own_colors "$2" "$3"', 'bash',
                                  str(DOTS.parents[1] / 'sdata/lib/functions.sh'), str(self.home / 'release'), str(self.kde)],
                                 env={'PATH': '/usr/bin', 'HOME': str(self.home), 'TMPDIR': str(self.home)},
                                 stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
            return Path(run.stdout).read_text() if run.returncode == 0 else run.stdout
        shipped = self.kde.read_text()
        self.assertEqual(merge(shipped), '')
        self.generate('light')
        self.assertEqual(merge(shipped), self.kde.read_text())
        # What a release changes elsewhere comes in, and a color group it adds.
        newer = shipped.replace('XftSubPixel=none', 'XftSubPixel=rgb') + '\n[Colors:New]\nBackgroundNormal=#123456\n'
        self.assertEqual(merge(newer), self.kde.read_text().replace('XftSubPixel=none', 'XftSubPixel=rgb')
                         + '\n[Colors:New]\nBackgroundNormal=#123456\n')
        self.kde.write_text(self.kde.read_text().replace('ColorScheme=MaterialYouDark', 'ColorScheme=BreezeClassic'))
        self.assertEqual(merge(shipped), '')
        self.kde.write_text('')
        self.assertEqual(merge(shipped), '')

    def test_a_file_that_cannot_be_changed_leaves_the_rest_working(self):
        folder = self.home / 'store'
        folder.mkdir()
        self.kde.rename(folder / 'kdeglobals')
        self.kde.symlink_to(folder / 'kdeglobals')
        folder.chmod(0o500)
        self.addCleanup(folder.chmod, 0o700)
        for damage in (None, b'\nName=caf\xe9\n'):
            if damage:
                self.kde.unlink()
                self.kde.write_bytes((DOTS / 'kdeglobals').read_bytes() + damage)
            before = self.kde.read_bytes()
            shutil.rmtree(self.home / 'Kvantum/MaterialYou', ignore_errors=True)
            with self.subTest(damage=damage):
                with self.assertRaisesRegex(AssertionError, "KDE's colors were left as they are"):
                    self.generate('light')
                self.assertEqual(self.kde.read_bytes(), before)
                self.assertTrue((self.home / 'Kvantum/MaterialYou/MaterialYou.kvconfig').is_file())
        self.assertEqual([p.name for p in folder.iterdir()], ['kdeglobals'])

    def test_an_update_colors_the_file_for_those_already_in_light(self):
        colors = self.home / 'state/quickshell/user/generated/colors.json'
        colors.parent.mkdir(parents=True)
        config = self.home / 'config.json'
        shipped = self.kde.read_text()

        def migrate(qt_apps, *options):
            config.write_text(json.dumps({'appearance': {'wallpaperTheming': {'enableQtApps': qt_apps}}}))
            subprocess.run(['bash', '-c', 'source "$1"; shift; config_migrations_run "$@"', 'bash',
                            str(DOTS.parents[1] / 'sdata/lib/config-migrations.sh'), *options, str(config)], check=True, timeout=30,
                           env={'PATH': '/usr/bin', 'HOME': str(self.home), 'XDG_CONFIG_HOME': str(self.home), 'XDG_STATE_HOME': str(self.home / 'state')},
                           stdin=subprocess.DEVNULL, capture_output=True)
            return self.kde.read_text()
        self.assertEqual(migrate(True), shipped)  # no palette made yet
        colors.write_text(json.dumps(PALETTES['light']))
        self.assertEqual(migrate(False), shipped)
        self.assertEqual(migrate(True, '--hypr-only'), shipped)
        self.assertIn(PALETTES['light']['surface'], migrate(True))
        self.assertFalse((self.home / 'Kvantum/MaterialYou').exists())

    def test_nothing_is_written_twice(self):
        self.generate('light')
        before = self.kde.stat()
        self.generate('light')
        self.assertEqual((before.st_ino, before.st_mtime_ns), (self.kde.stat().st_ino, self.kde.stat().st_mtime_ns))


if __name__ == '__main__':
    unittest.main()
