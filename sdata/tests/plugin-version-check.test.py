#!/usr/bin/env python3
"""Check that a Hyprland plugin built for another version is never left where anything can load it:
the login check, the hot corner, the rebuild scripts, account repair, and the load line older
installers wrote into custom/general.lua. Requires Lua; runs against stubs, so it never contacts the compositor.
"""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

from bash_lift import function, lift
from lua_harness import CONFIG, STUB, lua

ROOT = Path(__file__).resolve().parents[2]
OVERVIEW_LINE = 'hl.plugin.load("/home/sam/.local/share/hyprland/plugins/scrolloverview.so")'

HYPRLAND = '''
hl.version = function() return RUNNING end
hl.plugin = { load = function(so) print("load " .. so:match("[^/]+$")) end }
local open = io.open
io.open = function(file, mode) return open((file:gsub("^/var/lib/hyprland%-plugins", os.getenv("HOME") .. "/state")), mode) end
'''


class PluginVersionCheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.plugins = self.home / '.local/share/hyprland/plugins'
        self.plugins.mkdir(parents=True)
        self.custom = self.home / '.config/hypr/custom'
        self.custom.mkdir(parents=True)
        (self.home / 'state').mkdir()
        self.env = {'HOME': str(self.home), 'PATH': '/usr/bin:/bin'}

    def tearDown(self):
        self.tmp.cleanup()

    def installed(self, version):
        (self.home / 'state/hyprland-version').write_text(version + '\n')

    def plugin(self, name, built_for):
        (self.plugins / f'{name}.so').write_text(f'{name} for {built_for}\n')
        if built_for:
            (self.plugins / f'{name}.so.builtfor').write_text(f'{built_for}\nabc123\n')

    def files(self):
        return sorted(p.name for p in self.plugins.iterdir() if not p.name.endswith('.builtfor'))

    def clear(self):
        for p in self.plugins.iterdir():
            p.unlink()

    def config(self, running='0.57.2', before=''):
        return f'RUNNING = "{running}"\n{HYPRLAND}{before}\ndofile("{CONFIG}/hypr/hyprland/plugins.lua")\n'

    def start(self, running='0.57.2', before=''):
        """What the config asks Hyprland to load; `before` sets up a session that is already running."""
        return lua(self.home, self.config(running, before)).splitlines()

    def test_matching_plugins_load(self):
        self.installed('0.57.2-5')
        self.plugin('scrolloverview', '0.57.2-5')
        self.plugin('hyprbars', '0.57.2-5')
        self.assertEqual(self.start(), ['load scrolloverview.so', 'load hyprbars.so'])
        self.assertEqual(self.files(), ['hyprbars.so', 'scrolloverview.so'])

    def test_refused_plugin_is_set_aside(self):
        # Another release, a rebuild of the same release, and one nobody can say anything about.
        for built_for in ['0.58.0-1', '0.57.2-4', '']:
            with self.subTest(built_for):
                self.clear()
                self.installed('0.57.2-5')
                self.plugin('scrolloverview', built_for)
                self.plugin('hyprbars', '0.57.2-5')
                self.assertEqual(self.start(), ['load hyprbars.so'])
                self.assertEqual(self.files(), ['hyprbars.so', 'scrolloverview.so.stale'])

    def test_older_snapshot_and_back(self):
        self.plugin('scrolloverview', '0.57.2-5')
        self.installed('0.56.1-2')
        self.assertEqual(self.start('0.56.1'), [])
        self.assertEqual(self.files(), ['scrolloverview.so.stale'])
        self.installed('0.57.2-5')
        self.assertEqual(self.start(), ['load scrolloverview.so'])
        self.assertEqual(self.files(), ['scrolloverview.so'])
        self.assertEqual((self.plugins / 'scrolloverview.so').read_text(), 'scrolloverview for 0.57.2-5\n')

    def test_new_build_wins_over_the_one_set_aside(self):
        self.installed('0.57.2-5')
        self.plugin('scrolloverview', '0.57.2-5')
        (self.plugins / 'scrolloverview.so.stale').write_text('old\n')
        self.assertEqual(self.start(), ['load scrolloverview.so'])
        self.assertEqual((self.plugins / 'scrolloverview.so').read_text(), 'scrolloverview for 0.57.2-5\n')

    def test_updated_while_the_session_runs(self):
        # Built for the new Hyprland while the old one is still running.
        self.installed('0.58.0-1')
        self.plugin('scrolloverview', '0.58.0-1')
        self.assertEqual(self.start('0.57.2'), [])
        self.assertEqual(self.start('0.58.0'), ['load scrolloverview.so'])

    def test_running_plugins_stay_listed(self):
        # An update still building its plugins: a reload must not unload the ones in use, or move their files.
        self.installed('0.58.0-1')
        self.plugin('scrolloverview', '0.57.2-5')
        self.plugin('hyprbars', '0.57.2-5')
        running = 'hl.plugin.scrolloverview = { overview = print }\nhl.plugin.hyprbars = { add_button = print }'
        self.assertEqual(self.start('0.57.2', before=running), ['load scrolloverview.so', 'load hyprbars.so'])
        self.assertEqual(self.files(), ['hyprbars.so', 'scrolloverview.so'])

    def test_version_not_recorded(self):
        # The record can lag behind when a rebuild stops early, or without pacman, where nothing rebuilds.
        for version in ['0.57.1-1', '0.57.1']:
            with self.subTest(version):
                self.installed(version)
                self.plugin('scrolloverview', version)
                self.assertEqual(self.start('0.57.2'), [])
                self.assertEqual(self.start('0.57.1'), ['load scrolloverview.so'])

    def test_snapshot_from_before_the_record(self):
        self.plugin('scrolloverview', '0.57.2-5')
        for _ in range(2):
            self.assertNotIn('load scrolloverview.so', self.start('0.55.4'))
            self.assertEqual(self.files(), ['scrolloverview.so.stale'])
        self.assertIn('load scrolloverview.so', self.start('0.57.2'))

    def test_unknown_build_stays_aside(self):
        self.installed('0.57.2-5')
        self.plugin('scrolloverview', '')
        self.start()
        (self.home / 'state/hyprland-version').unlink()
        self.start('0.55.4')
        self.assertEqual(self.files(), ['scrolloverview.so.stale'])

    def test_unmanaged_systems_pass(self):
        self.plugin('scrolloverview', '')
        self.assertIn('load scrolloverview.so', self.start())
        self.assertEqual(self.files(), ['scrolloverview.so'])
        # A development build's package version says nothing about what hl.version() returns.
        self.installed('0.57.2.r12.gabc1234-1')
        self.plugin('scrolloverview', '0.57.2.r12.gabc1234-1')
        self.assertIn('load scrolloverview.so', self.start('0.58.0'))

    def test_hot_corner_asks_first(self):
        qml = (CONFIG / 'quickshell/ii/modules/ii/bar/HotCornerOverviewAction.qml').read_text()
        block = re.search(r'id: soReloadProc\s+command: \["bash", "-c",\s+(.+?)\]\s+\}', qml, re.S).group(1)
        command = ''.join(re.findall(r'"((?:[^"\\]|\\.)*)"', block)).replace('\\"', '"')
        self.installed('0.57.2-5')
        stub, log = self.home / 'bin', self.home / 'log'
        stub.mkdir()
        # Answers like hyprctl: runs the Lua in the loaded config, and fails when it does.
        (stub / 'hyprctl').write_text(f'''#!/bin/sh
if [ "$1" = eval ]; then printf '%s\\n' "$2" > "{self.home}/eval.lua"; exec lua "{self.home}/session.lua"; fi
echo "$*" >> "{log}"
''')
        (stub / 'hyprctl').chmod(0o755)
        (self.home / 'session.lua').write_text(STUB + self.config() + f'dofile("{self.home}/eval.lua")\n')
        env = self.env | {'PATH': f'{stub}:/usr/bin:/bin'}
        for built_for, loads in [('0.58.0-1', []), ('0.57.2-5', [f'plugin load {self.plugins}/scrolloverview.so'])]:
            self.plugin('scrolloverview', built_for)
            log.write_text('')
            subprocess.run(['bash', '-c', command], env=env, capture_output=True)
            self.assertEqual(log.read_text().splitlines(), loads, built_for)

    def test_rebuild_never_loses_a_plugin(self):
        # `reload`: the login check sets the new build aside before its stamp is written. `stop`: nothing gets placed.
        place = {'done': 'cp "$built" "$so"', 'reload': 'cp "$built" "$so"; mv "$so" "$so.stale"', 'stop': 'exit 1'}
        for script in ['scrolloverview/rebuild.sh', 'hyprbars/rebuild.sh', 'dist-arch/mainstream-system/scrolloverview-rebuild.sh',
                       'dist-arch/mainstream-system/hyprbars-rebuild.sh', 'subcmd-install/3.files.sh']:
            text = (ROOT / 'sdata' / script).read_text()
            name = 'scrolloverview' if 'scrolloverview' in script else 'hyprbars'
            so = self.plugins / f'{name}.so'
            if 'files' in script:
                step = lift(text, '  mv -f "$_staged_so"').split('  echo')[0]
                step = step.replace('mv -f "$_staged_so" "$plugin_dir/$so_filename"', 'place')
            else:
                at = text.index('    install -m 755 ')
                step = text[text.rindex('\nfor target in', 0, at):text.index('\ndone\n', at) + 6]
                step = re.sub(r'^    install -m 755 .*$', '    place', step, flags=re.M)
            for event, action in place.items():
                for start in ['so', 'so.stale']:
                    with self.subTest(script, event=event, start=start):
                        self.clear()
                        (self.plugins / f'{name}.{start}').write_text('old\n')
                        (self.home / 'built').write_text('new\n')
                        script_text = f'''set -uo pipefail
so={so}; built={self.home}/built; TARGETS=("$so"); STAMP_TMP={self.home}/stamp; HYPR_VER=0.58.0-1; BUILT_SHA=abc
plugin_dir={self.plugins}; so_filename={name}.so
place() {{ {action}; }}
log() {{ :; }}; chown() {{ :; }}; install() {{ cp "${{@: -2}}"; }}; target_has_local_path() {{ return 0; }}
_hyprland_stamp_version() {{ echo 0.58.0-1; }}
{step}'''
                        subprocess.run(['bash', '-c', script_text], capture_output=True, env=self.env)
                        self.assertEqual(len(self.files()), 1)
                        if event != 'stop':
                            self.assertEqual((self.plugins / self.files()[0]).read_text(), 'new\n')
                            self.assertEqual((self.plugins / f'{name}.so.builtfor').read_text().split('\n')[0], '0.58.0-1')

    def test_setup_counts_one_set_aside(self):
        text = (ROOT / 'sdata/subcmd-install/3.files.sh').read_text()
        script = ('try() { :; }\n_hyprland_stamp_version() { :; }\n_build_hyprland_plugin_fresh() { return 1; }\n' +
                  lift(text, 'function _ensure_hyprland_plugin(){').replace('sudo ', 'false ') +
                  '_ensure_hyprland_plugin hyprbars url branch dir hyprbars.so')
        for file, kept in [('hyprbars.so', True), ('hyprbars.so.stale', True), ('other.so', False)]:
            with self.subTest(file):
                self.clear()
                (self.plugins / file).write_text('built earlier\n')
                out = subprocess.run(['bash', '-c', script], env=self.env, capture_output=True)
                self.assertEqual(out.returncode == 0, kept, out.stderr)

    def test_account_repair(self):
        source = (ROOT / 'sdata/lib/provision-user.sh').read_text()
        text = function(source, '_pu_copy_as') + function(source, 'provision_plugins')
        text = text.replace('/var/lib/hyprland-plugins', f'{self.home}/state').replace('/home/*', f'{self.home}/others/*')
        log, donor = self.home / 'log', self.home / 'others/admin/.local/share/hyprland/plugins'
        # Every change has to go through _pu_as, which cannot open a /dev/stdin that belongs to root.
        # AFTER_COPY is what happens between a new build and its stamp.
        stubs = f'''set -euo pipefail
_pu_as() {{ shift; [[ " $* " != *" /dev/stdin "* ]] || return 1; OWNER=1 "$@"; [[ "$*" != *"/hyprbars.so 755" ]] || eval "$AFTER_COPY"; }}
mv() {{ [[ -v OWNER ]] || exit 9; command mv "$@"; }}; rm() {{ [[ -v OWNER ]] || exit 9; command rm "$@"; }}
_pu_home() {{ echo "{self.home}"; }}; _pu_log() {{ :; }}; _pu_warn() {{ :; }}; _pu_trusted_dir() {{ :; }}
id() {{ return 1; }}; provision_home_of() {{ :; }}; pacman() {{ return 1; }}; systemctl() {{ echo "$*" >> "{log}"; }}
'''
        reload = f'command mv "{self.plugins}/hyprbars.so" "{self.plugins}/hyprbars.so.stale"'
        self.installed('0.58.0-1')
        donor.mkdir(parents=True)
        # What the account ends up with, whether a rebuild is asked for, and what the next login loads. The
        # rebuild only sees accounts that still have the plugin or the one set aside.
        for has_donor, after_copy, left, asked, loads in [(False, '', 'so.stale', 1, []),
                                                          (True, '', 'so', 0, ['load hyprbars.so']),
                                                          (True, reload, 'so.stale', 0, ['load hyprbars.so']),
                                                          (True, 'return 1', 'so.stale', 1, [])]:
            for start in [('so',), ('so.stale',), ('so', 'so.stale')]:
                for built_for in ['0.57.2-5', '']:
                    with self.subTest(has_donor=has_donor, after_copy=after_copy, start=start, built_for=built_for):
                        self.clear()
                        log.write_text('')
                        self.plugin('hyprbars', built_for)
                        for suffix in start:
                            (self.plugins / f'hyprbars.{suffix}').write_text('old\n')
                        if 'so' not in start:
                            (self.plugins / 'hyprbars.so').unlink()
                        if has_donor:
                            (donor / 'hyprbars.so').write_text('new\n')
                            (donor / 'hyprbars.so.builtfor').write_text('0.58.0-1\n')
                        subprocess.run(['bash', '-c', stubs + text + 'if ! provision_plugins sam; then exit 1; fi'], check=True,
                                       env=self.env | {'AFTER_COPY': after_copy}, capture_output=True)
                        self.assertEqual(self.files(), [f'hyprbars.{left}'])
                        self.assertEqual(log.read_text().count('start --no-block hyprbars-rebuild.service'), asked)
                        self.assertEqual(self.start('0.58.0'), loads)
                        if loads:
                            self.assertEqual((self.plugins / 'hyprbars.so').read_text(), 'new\n')

    def migrate(self, text, dry_run='false'):
        target = self.custom / 'general.lua'
        target.write_text(text)
        body = function((ROOT / 'sdata/lib/migrations.sh').read_text(), 'migrate_custom_general_plugin_load')
        out = subprocess.run(['bash', '-euo', 'pipefail', '-c', body + '\nmigrate_custom_general_plugin_load'], text=True,
                             capture_output=True, check=True, env=self.env | {'DRY_RUN': dry_run})
        return target.read_text(), out.stdout

    def test_installer_lines_removed(self):
        mine = '-- Your own general overrides.\n\nhl.config({ general = { gaps_in = 6 } })\n'
        bars = OVERVIEW_LINE.replace('scrolloverview', 'hyprbars')
        iso = f'-- scrolloverview plugin — built from source at install time\n{OVERVIEW_LINE}\n\n'
        setup = f'-- hyprbars plugin load directive (built from source at install time)\n{bars}\n\n'
        toggled = ('-- hyprbars plugin — built from source at install time\n'
                   f'-- TitleBars.qml toggles the comment prefix on this exact line.\n{bars}\n\n')
        off = toggled.replace('hl.plugin', '-- hl.plugin')
        settings = f'-- hyprbars plugin load directive\n{bars}\n\n'
        for before, after in [(iso + mine, mine), (iso + setup + mine, mine), (toggled + iso + mine, mine),
                              (iso + off + mine, off + mine), (mine + iso, mine), (settings + mine, mine)]:
            with self.subTest(before):
                self.assertEqual(self.migrate(before, 'true')[0], before)
                text, said = self.migrate(before)
                self.assertEqual(text, after)
                self.assertTrue(said)

    def test_linked_file_stays_a_link(self):
        real = self.home / 'mine.lua'
        real.touch()
        (self.custom / 'general.lua').symlink_to(real)
        self.migrate(f'-- scrolloverview plugin — built from source at install time\n{OVERVIEW_LINE}\n\n-- mine\n')
        self.assertTrue((self.custom / 'general.lua').is_symlink())
        self.assertEqual(real.read_text(), '-- mine\n')

    def test_runs_while_reloads_are_held(self):
        # Hyprland reloads on any edit it sees, and before the copy it would reload the old plugins.lua.
        update = (ROOT / 'sdata/subcmd-exp-update/0.run.sh').read_text()
        steps = [update.index(s) for s in ['\n  exp_take_holds\n', '\n  source "${REPO_ROOT}/sdata/lib/migrations.sh"\n',
                                           '\n  migrate_custom_general_plugin_load\n', '\n  exp_reload_hypr\n']]
        self.assertEqual(steps, sorted(steps))
        self.assertIn('\n  migrate_custom_general_plugin_load\n', (ROOT / 'sdata/subcmd-install/3.files.sh').read_text())
        self.assertNotIn('\nmigrate_custom_general_plugin_load\n', (ROOT / 'sdata/lib/migrations.sh').read_text())

    def test_own_lines_kept(self):
        for text in ['', 'hl.config({})', OVERVIEW_LINE + '\n', f'-- my overview\n{OVERVIEW_LINE}\n',
                     '-- scrolloverview plugin — built from source at install time\nhl.plugin.load("/opt/mine.so")\n']:
            with self.subTest(text):
                self.assertEqual(self.migrate(text), (text, ''))


if __name__ == '__main__':
    unittest.main()
