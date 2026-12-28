#!/usr/bin/env python3
"""What a new account gets in its region: the catalog of its language when the region has none of its
own (Translation.qml, mainstream-share.py), its usual clock and date order, and Welcome's row for
them. Also Welcome's pages with the Dynamic Island. The real shell files run off-screen with a home
of their own. Skipped when qs is not installed."""
from pathlib import Path
import ast
import json
import os
import re
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, ROOT

QUIET = '#!/usr/bin/bash\nexit 0\n'
STAND_INS = dict.fromkeys(('sudo', 'pkexec', 'run0', 'systemctl', 'pacman', 'pacman-conf', 'flatpak', 'notify-send', 'hyprctl', 'qs', 'quickshell',
                           'gsettings', 'gdbus', 'busctl', 'zenity', 'python3', 'jq', 'curl', 'checkupdates', 'xdg-open', 'nmcli', 'flock'), QUIET)
CATALOGS = {'es_ES': 'es_MX', 'de_AT': 'de_DE', 'fr_CA': 'fr_FR', 'pt_PT': 'pt_BR', 'zh_HK': 'zh_TW', 'zh_MO': 'zh_TW', 'zh_SG': 'zh_CN',
            'de_DE': 'de_DE', 'en_GB': 'en_US', 'en_US': 'en_US', 'sv_SE': 'sv_SE', 'es_CL': 'es_CL'}
LANGUAGES = '''
import QtQuick
import Quickshell
import qs.services.core
import qs.modules.common
ShellRoot {
    id: t
    property var codes: %s
    Timer {
        interval: 700; running: true; repeat: true
        property int at: -1
        onTriggered: {
            if (!Config.ready) return;
            console.log("TEST", at < 0 ? "auto" : t.codes[at], Translation.catalogCode, Translation.tr("Weather"));
            if (++at >= t.codes.length) Qt.quit();
            else Config.options.language.ui = t.codes[at];
        }
    }
}
'''
CLOCK = '''
import QtQuick
import Quickshell
import qs.modules.common
ShellRoot {
    Timer {
        interval: 600; running: true; repeat: true
        onTriggered: {
            if (!Config.ready) return;
            const time = Config.options.time;
            console.log("TEST", [time.format, time.dateFormat, time.shortDateFormat, time.dateWithYearFormat].join("|"));
            Qt.quit();
        }
    }
}
'''
WELCOME = '''
    Timer {
        interval: 2500; running: true
        onTriggered: {
            const walk = [root.currentCard];
            const turn = (index, step) => { root.goToCard(index, step); walk.push(root.currentCard); };
            while (root.currentCard < root.cardCount - 1) turn(root.currentCard + 1);
            const fills = root.sections.map(section => root.sectionFill(section));
            while (root.currentCard > 0) turn(root.currentCard - 1, -1);
            turn(root.sections[1].first); turn(root.sections[2].first); turn(root.sections[1].first);
            console.log("TEST pages", JSON.stringify([walk, fills]));
            GreeterAppearance.pickTimeFormat("h:mm ap");
            GreeterAppearance.pickDateFormat("ddd, dd.MM");
            quitting.start();
        }
    }
    Timer { id: quitting; interval: 1500; onTriggered: Qt.quit() }
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class RegionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='region-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        cls.tree = qs_harness.copy_shell(cls.base)
        # A login screen of its own, whose helper answers and whose pkexec only takes notes.
        greeter = cls.tree / 'services/settings/GreeterAppearance.qml'
        greeter.write_text(greeter.read_text().replace('/usr/share/sddm/themes/pixie', str(cls.base / 'pixie'))
                           .replace('/usr/local/bin/sddm-bg-helper', str(cls.base / 'helper')))
        (cls.base / 'pixie').mkdir()
        (cls.base / 'pixie/theme.conf').write_text('[General]\nclockSize=100\n')
        qs_harness.executable(cls.base / 'helper', '#!/usr/bin/bash\nread -rt 0.3 < <(:)\nexit 0\n')
        cls.bin = qs_harness.build_bin(cls.base, REAL, {**STAND_INS, 'pkexec': '#!/usr/bin/bash\necho "${*:2}" >> "$HOME/pkexec.log"\n'},
                                       guarded=('pkexec', 'sudo', 'hyprctl'))
        welcome = (cls.tree / 'welcome-tutorial.qml').read_text()
        end = welcome.rindex('}')
        (cls.tree / 'welcometest.qml').write_text(welcome[:end] + WELCOME + welcome[end:])
        (cls.tree / 'languagetest.qml').write_text(LANGUAGES % json.dumps(list(CATALOGS)))
        (cls.tree / 'clocktest.qml').write_text(CLOCK)

    def run_shell(self, driver, config=None, **env):
        place = Path(tempfile.mkdtemp(dir=self.base))
        self.home = place / 'home'
        self.config_file = self.home / '.config/illogical-impulse/config.json'
        for folder in (self.config_file.parent / 'translations', self.home / '.config/hypr', place / 'run'):
            folder.mkdir(parents=True)
        (place / 'run').chmod(0o700)
        (self.config_file.parent / 'translations/es_CL.json').write_text('{"Weather": "generated"}')
        (self.home / '.config/hypr/hyprlock.conf').write_text('    text = $TIME\n')
        if config is not None:
            self.config_file.write_text(config)
        out = qs_harness.run_qs(self.tree / driver, qs_harness.sealed_env(self.bin, self.home, place / 'run', **env), 50)
        lines, problems, _ = qs_harness.read_run(out, 'TEST ', re.compile(r'welcome|Translation|Config\.qml|GreeterAppearance'),
                                                 trouble=re.compile(r'ReferenceError|TypeError|is not a type|Binding loop'))
        self.assertEqual(problems, [])
        return [line.split('TEST ', 1)[1] for line in lines if 'TEST ' in line]

    def test_a_region_without_a_catalog_reads_its_language(self):
        said = self.run_shell('languagetest.qml', '{}', LANG='es_ES.UTF-8')
        shipped = {path.stem: json.loads(path.read_text()) for path in (self.tree / 'translations').glob('*.json')}
        expected = ['auto es_MX ' + shipped['es_MX']['Weather']]
        for code, catalog in CATALOGS.items():
            text = 'generated' if catalog == 'es_CL' else shipped.get(catalog, {'Weather': 'Weather'})['Weather']
            expected.append(f'{code} {catalog} {text}')
        self.assertEqual(said, expected)

    def test_the_files_menu_reads_the_same_catalog(self):
        # Its translation functions alone, since the rest needs Files.
        tree = ast.parse((ROOT / 'dots/.local/share/nautilus-python/extensions/mainstream-share.py').read_text())
        wanted = ('_catalog_language', '_system_language', '_load_translations')
        tree.body = [node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name in wanted]
        self.assertEqual(len(tree.body), len(wanted))
        with tempfile.TemporaryDirectory() as home:
            share = {'os': os, 'json': json, 'SHELL_CONFIG_DIR': home, 'SHELL_DIR': str(ROOT / 'dots/.config/quickshell/ii')}
            exec(compile(tree, 'mainstream-share.py', 'exec'), share)
            (Path(home) / 'translations').mkdir()
            (Path(home) / 'translations/es_CL.json').write_text('{"Weather": "generated"}')
            for code, catalog in CATALOGS.items():
                (Path(home) / 'config.json').write_text(json.dumps({'language': {'ui': code}}))
                shipped = ROOT / f'dots/.config/quickshell/ii/translations/{catalog}.json'
                text = json.loads(shipped.read_text())['Weather'] if shipped.is_file() else 'generated' if code == 'es_CL' else None
                self.assertEqual(share['_load_translations']().get('Weather'), text, code)

    def test_a_new_account_starts_on_its_regions_clock(self):
        for region, wanted in {'en_US': 'h:mm AP|ddd, MM/dd|MM/dd|MM/dd/yyyy', 'de_DE': 'hh:mm|ddd, dd.MM|dd.MM|dd.MM.yyyy',
                               'en_GB': 'hh:mm|ddd, dd/MM|dd/MM|dd/MM/yyyy', 'en_AU': 'h:mm AP|ddd, dd/MM|dd/MM|dd/MM/yyyy',
                               'ja_JP': 'hh:mm|ddd, MM/dd|MM/dd|MM/dd/yyyy'}.items():
            with self.subTest(region=region):
                # English with another region's formats, as the installer sets it.
                self.assertEqual(self.run_shell('clocktest.qml', LANG='en_US.UTF-8', LC_TIME=f'{region}.UTF-8'), [wanted])
                self.assertEqual(json.loads(self.config_file.read_text())['time']['format'], wanted.split('|')[0])

    def test_an_account_with_settings_keeps_its_clock(self):
        config = json.dumps({'time': {'format': 'h:mm AP', 'shortDateFormat': 'MM/dd', 'dateWithYearFormat': 'MM/dd/yyyy', 'dateFormat': 'ddd, MM/dd'}})
        self.assertEqual(self.run_shell('clocktest.qml', config, LANG='de_DE.UTF-8'), ['h:mm AP|ddd, MM/dd|MM/dd|MM/dd/yyyy'])
        self.assertEqual(self.config_file.read_text(), config)

    def test_welcome_leaves_the_bars_pages_out_with_the_island(self):
        for mode, skipped in (('bar', ()), ('island', (5, 9))):
            with self.subTest(mode=mode):
                said = self.run_shell('welcometest.qml', json.dumps({'bar': {'mode': mode}}), LANG='en_US.UTF-8')
                pages = [page for page in range(14) if page not in skipped]
                tour = pages[5]
                self.assertEqual(json.loads(said[0].split(' ', 1)[1]), [[*pages, *pages[-2::-1], tour, 13, tour], [1, 1, 1]])
                time = json.loads(self.config_file.read_text())['time']
                self.assertEqual([time[key] for key in ('format', 'dateFormat', 'shortDateFormat', 'dateWithYearFormat')],
                                 ['h:mm ap', 'ddd, dd.MM', 'dd.MM', 'dd.MM.yyyy'])
                self.assertEqual((self.home / '.config/hypr/hyprlock.conf').read_text(), '    text = $TIME12\n')
                self.assertEqual((self.home / 'pkexec.log').read_text().splitlines(),
                                 ['--login-format clockFormat h:mm ap', '--login-format dateFormat ddd, dd.MM'])


if __name__ == '__main__':
    unittest.main()
