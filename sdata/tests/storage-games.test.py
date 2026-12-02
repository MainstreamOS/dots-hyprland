#!/usr/bin/env python3
"""Check that Settings > Storage tells games apart from other big files.
Builds a fake Home with Steam, Heroic and Lutris records; touches nothing else.
"""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'dots/.config/quickshell/ii/scripts/storage/storage.py'
BIG = 101 * 1024 * 1024
# Leftover folders count from this size in the tests, so they need no real 100 MB of data.
LEFTOVER = 64 * 1024
GAMES = ['Game "A"', 'Linked', 'Moved Game', 'Control', 'The Witcher 3', 'Pokémon', 'Adios', 'Some GOG Game',
         'Amazon Game', 'Battle.net', 'EA app', 'Leftover', 'Old Game']
LARGE = ['Krita.AppImage', 'backup.zip', 'loose.iso', 'movie.mkv']


def big(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, 'wb') as handle:
        handle.truncate(BIG)


def data(path, size):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b'x' * size)


def prefix(path):
    (path / 'drive_c').mkdir(parents=True, exist_ok=True)
    (path / 'user.reg').write_text('WINE REGISTRY Version 2\n')


def manifest(folder, appid, name, installdir):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / f'appmanifest_{appid}.acf').write_text(
        '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"%s"\n\t"installdir"\t\t"%s"\n}\n' % (appid, name, installdir))


class StorageGamesTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        home = self.home = Path(self.tmp.name) / 'home'
        drives = self.drives = Path(self.tmp.name) / 'drives'
        environment = mock.patch.dict(os.environ, {'HOME': str(home)})
        environment.start()
        self.addCleanup(environment.stop)
        for key in ('XDG_DATA_HOME', 'XDG_CONFIG_HOME', 'XDG_CACHE_HOME'):
            os.environ.pop(key, None)

        steam = home / '.local/share/Steam/steamapps'
        steam.mkdir(parents=True)
        (steam / 'libraryfolders.vdf').write_text(
            '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n'
            '\t"2"\n\t{\n\t\t"path"\t\t"/mnt/old-place"\n\t\t"contentid"\t\t"111"\n\t}\n}\n'
            % (steam.parent, home / 'SteamLibrary'))
        manifest(steam, 3658110, 'Proton 10.0', 'Proton 10.0')
        data(steam / 'common/Proton 10.0/proton', 4096)
        manifest(steam, 1070560, 'Odd Runtime', 'OddRuntime')
        (steam / 'common/OddRuntime').mkdir(parents=True)
        (steam / 'common/OddRuntime/toolmanifest.vdf').write_text('"manifest"\n{\n}\n')
        manifest(steam, 570, 'Linked', 'Linked')
        (steam / 'common').mkdir(exist_ok=True)
        data(home / 'Stash/Linked/game.dat', 32768)
        big(home / 'Stash/Linked/big.pak')
        (steam / 'common/Linked').symlink_to(home / 'Stash/Linked')
        data(steam / 'common/Leftover/download.bin', 2 * LEFTOVER)
        data(steam / 'common/Old logs/log.txt', 100)

        library = home / 'SteamLibrary/steamapps'
        library.mkdir(parents=True)
        (library / 'appmanifest_440.acf').write_text(
            '// written by "Steam" {\n"AppState"\n{\n\t"appid"\t\t"440"\n\t"Name"\t\t"Game \\"A\\""\n'
            '\t"installdir"\t\t"Game A"\n}\n')
        big(library / 'common/Game A/data.pak')
        data(library / 'common/Game A/bin.dat', 8192)
        data(library / 'compatdata/440/pfx/system.reg', 8192)
        data(library / 'workshop/content/440/mod.bin', 8192)
        big(library / 'downloading/440/chunk.bin')

        lutris = home / '.var/app/net.lutris.Lutris/data/lutris'
        (lutris / 'games').mkdir(parents=True)
        with contextlib.closing(sqlite3.connect(lutris / 'pga.db')) as db:
            db.execute('CREATE TABLE games (id INTEGER, name TEXT, slug TEXT, directory TEXT, configpath TEXT, installed INTEGER)')
            db.executemany('INSERT INTO games VALUES (?, ?, ?, ?, ?, ?)', [
                (2, 'Control', 'control', '', 'control-1', 1),
                (3, 'Gone', 'gone', str(home / 'Games/gone'), 'gone-1', 1),
                (4, 'Game A in Lutris', 'game-a', str(library / 'common/Game A'), 'game-a-1', 1),
                (5, 'Removed', 'removed', str(home / 'Games/Removed'), 'removed-1', 0),
                (6, 'The Witcher 3', 'witcher', '', 'witcher-1', 1),
                (7, 'Pokémon', 'pokemon', '', 'pokemon-1', 1),
                (8, 'Downloaded', 'downloaded', '', 'downloaded-1', 1),
            ])
            db.commit()
        (lutris / 'games/control-1.yml').write_text(
            'game:\n  exe: %s\n  prefix: %s\nsystem: {}\n'
            % (home / 'Games/Control/bin/x64/control.exe', home / 'Prefixes/control'))
        big(home / 'Games/Control/data_pack2/stream0-generic-001.rmdblob')
        data(home / 'Games/Control/bin/x64/control.exe', 4096)
        prefix(home / 'Prefixes/control')
        data(home / 'Prefixes/control/drive_c/save.dat', 16384)
        (home / 'Games/Removed').mkdir(parents=True)
        (lutris / 'games/witcher-1.yml').write_text(
            'game:\n  exe: %s\n' % (home / 'Downloads/Witcher3/bin/x64/witcher3.exe'))
        big(home / 'Downloads/Witcher3/content/texture.cache')
        data(home / 'Downloads/Witcher3/bin/x64/witcher3.exe', 4096)
        # PyYAML, which Lutris saves with, writes "é" as \xE9 inside double quotes.
        (lutris / 'games/pokemon-1.yml').write_text(
            'game:\n  exe: "%s/Games/Pok\\xE9mon/game.exe"\n' % home)
        data(home / 'Games/Pokémon/game.exe', 4096)
        (lutris / 'games/downloaded-1.yml').write_text('game:\n  exe: %s\n' % (home / 'Downloads/setup.exe'))
        data(home / 'Downloads/setup.exe', 4096)

        heroic = home / '.config/heroic'
        (heroic / 'legendaryConfig/legendary').mkdir(parents=True)
        (heroic / 'GamesConfig').mkdir(parents=True)
        (heroic / 'legendaryConfig/legendary/installed.json').write_text(json.dumps({
            '0dlc': {'title': 'Adios: Extra', 'install_path': str(home / 'Epic/Adios'), 'is_dlc': True},
            'adios': {'title': 'Adios', 'install_path': str(home / 'Epic/Adios')},
            'missing': {'title': 'Missing', 'install_path': str(home / 'Epic/Missing')},
        }))
        (heroic / 'GamesConfig/adios.json').write_text(json.dumps({'adios': {'winePrefix': str(home / 'Epic/Prefixes/Adios')}}))
        big(home / 'Epic/Adios/Content/Paks/Adios.pak')
        data(home / 'Epic/Adios/Adios.exe', 8192)
        prefix(home / 'Epic/Prefixes/Adios')
        data(home / 'Epic/Prefixes/Adios/drive_c/save.dat', 16384)
        (heroic / 'gog_store').mkdir()
        (heroic / 'gog_store/installed.json').write_text(json.dumps({'installed': [
            {'appName': '1207658924', 'install_path': str(home / 'Games/Heroic/Some GOG Game')}]}))
        data(home / 'Games/Heroic/Some GOG Game/game.bin', 4096)
        (heroic / 'nile_config/nile').mkdir(parents=True)
        (heroic / 'nile_config/nile/installed.json').write_text(json.dumps([
            {'id': 'amzn1', 'path': str(home / 'Games/Heroic/Amazon Game')}]))
        data(home / 'Games/Heroic/Amazon Game/game.bin', 4096)
        (heroic / 'sideload_apps').mkdir()
        bnet = home / 'Games/Heroic/Prefixes/Battle.net'
        ea = home / 'Games/Heroic/Prefixes/EA app'
        (heroic / 'sideload_apps/library.json').write_text(json.dumps({'games': [
            {'app_name': 'bnet', 'title': 'Battle.net',
             'install': {'executable': str(bnet / 'drive_c/Program Files (x86)/Battle.net/Battle.net Launcher.exe')}},
            {'app_name': 'ea', 'title': 'EA app', 'install': {'executable': str(ea / 'drive_c/Program Files/EA/EADesktop.exe')}},
            {'app_name': 'krita', 'title': 'Krita', 'install': {'executable': str(home / 'AppImages/Krita.AppImage')}},
        ]}))
        prefix(bnet)
        data(bnet / 'drive_c/Program Files (x86)/Battle.net/Battle.net Launcher.exe', 4096)
        prefix(ea)
        data(ea / 'drive_c/Program Files/EA/EADesktop.exe', 4096)
        big(home / 'AppImages/Krita.AppImage')

        prefix(home / 'Games/umu/umu-default')
        prefix(home / 'Bottled/other')
        big(home / 'Bottled/other/drive_c/Program Files/Store/game.bin')
        big(home / 'GOG Games/Old Game/data.bin')
        data(home / 'GOG Games/Old Game/game.bin', 2 * LEFTOVER)
        big(home / 'Games/loose.iso')
        big(home / 'Videos/movie.mkv')
        big(home / 'Downloads/backup.zip')

        # A drive whose library Steam lists under the place it used to be mounted, and a stranger's drive.
        moved = drives / 'moved/SteamLibrary'
        (moved / 'libraryfolder.vdf').parent.mkdir(parents=True)
        (moved / 'libraryfolder.vdf').write_text('"libraryfolder"\n{\n\t"contentid"\t\t"111"\n}\n')
        manifest(moved / 'steamapps', 730, 'Moved Game', 'Moved Game')
        data(moved / 'steamapps/common/Moved Game/game.bin', 4096)
        stranger = drives / 'windows/SteamLibrary'
        (stranger / 'libraryfolder.vdf').parent.mkdir(parents=True)
        (stranger / 'libraryfolder.vdf').write_text('"libraryfolder"\n{\n\t"contentid"\t\t"999"\n}\n')
        manifest(stranger / 'steamapps', 1091500, 'Other Game', 'Other Game')
        data(stranger / 'steamapps/common/Other Game/game.bin', 4096)

        spec = importlib.util.spec_from_file_location('storage_under_test', SCRIPT)
        self.storage = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.storage)
        self.storage.LARGEST_FILE_MIN = LEFTOVER
        self.storage.mounts = lambda: [(str(drives / 'moved'), '/dev/sdy1', 'ext4'),
                                       (str(drives / 'windows'), '/dev/sdz1', 'ntfs3')]

    def output(self, command):
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            getattr(self.storage, command)()
        return json.loads(buffer.getvalue())

    def games(self):
        return {game['name']: game for game in self.output('games')['entries']}

    def large(self):
        return sorted(entry['name'] for entry in self.output('large')['entries'])

    def test_largest_files_leave_games_out(self):
        self.assertEqual(self.large(), LARGE)

    def test_games_are_listed_once_with_their_launcher(self):
        entries = self.output('games')['entries']
        self.assertEqual(len(entries), len({entry['name'] for entry in entries}))
        sizes = [entry['size'] for entry in entries]
        self.assertEqual(sizes, sorted(sizes, reverse=True))
        found = {entry['name']: entry for entry in entries}
        self.assertEqual(sorted(found), sorted(GAMES))
        self.assertEqual(found['Game "A"']['launcher'], 'Steam')
        self.assertEqual(found['Game "A"']['url'], 'steam://nav/games/details/440')
        self.assertEqual(found['Game "A"']['icon'], 'steam_icon_440')
        self.assertEqual(found['Control']['launcher'], 'Lutris')
        self.assertEqual(found['Control']['icon'], 'lutris_control')
        self.assertEqual(found['Adios']['apps'], ['com.heroicgameslauncher.hgl', 'heroic'])
        self.assertEqual(found['Leftover']['launcher'], '')
        self.assertEqual(found['Leftover']['apps'], [])

    def test_game_folders_come_from_the_program(self):
        found = self.games()
        self.assertEqual(found['Control']['path'], str(self.home / 'Games/Control'))
        self.assertEqual(found['The Witcher 3']['path'], str(self.home / 'Downloads/Witcher3'))
        self.assertEqual(found['Pokémon']['path'], str(self.home / 'Games/Pokémon'))
        self.assertEqual(found['Battle.net']['path'], str(self.home / 'Games/Heroic/Prefixes/Battle.net'))
        self.assertEqual(found['EA app']['path'], str(self.home / 'Games/Heroic/Prefixes/EA app'))

    def test_sizes_include_prefix_compatdata_and_workshop(self):
        found = self.games()
        self.assertGreaterEqual(found['Adios']['size'], 8192 + 16384)
        self.assertGreaterEqual(found['Control']['size'], 4096 + 16384)
        self.assertGreaterEqual(found['Game "A"']['size'], 3 * 8192)
        self.assertGreaterEqual(found['Linked']['size'], 32768)

    def test_shared_folder_counts_once(self):
        config = self.home / '.config/heroic/GamesConfig/adios.json'
        config.write_text(json.dumps({'adios': {'winePrefix': str(self.home / 'Prefixes/control')}}))
        data(self.home / 'Prefixes/control/drive_c/big.dat', 1024 * 1024)
        found = self.games()
        both = found['Adios']['size'] + found['Control']['size']
        self.assertLess(both, 2 * 1024 * 1024)
        self.assertGreaterEqual(both, 1024 * 1024)

    def test_unreadable_records_are_skipped(self):
        (self.home / '.config/heroic/legendaryConfig/legendary/installed.json').write_text('{not json')
        (self.home / '.var/app/net.lutris.Lutris/data/lutris/pga.db').write_bytes(b'not a database')
        found = self.games()
        self.assertNotIn('Adios', found)
        self.assertNotIn('Control', found)
        self.assertIn('Game "A"', found)

    def test_records_of_another_shape_are_skipped(self):
        home = self.home
        sideload = home / '.config/heroic/sideload_apps/library.json'
        library = json.loads(sideload.read_text())
        library['games'] += [{'app_name': 'blank', 'title': 'Blank', 'install': ''},
                             {'app_name': 'word', 'title': 'Word', 'install': 'C:\\Games\\word.exe'}, 'loose']
        sideload.write_text(json.dumps(library))
        (home / '.config/heroic/GamesConfig/adios.json').write_text(json.dumps({'adios': 'x'}))
        flatpak = home / '.var/app/com.heroicgameslauncher.hgl/config/heroic'
        for name, value in (('legendaryConfig/legendary/installed.json', [1]),
                            ('gog_store/installed.json', {'installed': 5}),
                            ('nile_config/nile/installed.json', [5, 'x']),
                            ('sideload_apps/library.json', {'games': 5})):
            (flatpak / name).parent.mkdir(parents=True, exist_ok=True)
            (flatpak / name).write_text(json.dumps(value))
        (home / '.local/share/Steam/config').mkdir()
        (home / '.local/share/Steam/config/libraryfolders.vdf').write_text('"libraryfolders"\t\t"x"\n')
        (home / 'SteamLibrary/steamapps/appmanifest_20.acf').write_text('"AppState"\t\t"x"\n')
        (home / 'SteamLibrary/steamapps/appmanifest_30.acf').write_text(
            '"AppState"\n{\n\t"appid"\n\t{\n\t}\n\t"installdir"\t\t"Game A"\n}\n')
        other = home / '.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps'
        other.mkdir(parents=True)
        (other / 'libraryfolders.vdf').write_text(
            '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"/nowhere"\n\t\t"contentid"\n\t\t{\n\t\t\t"a"\t\t"b"\n'
            '\t\t}\n\t}\n}\n')
        odd = self.drives / 'odd'
        (odd / 'SteamLibrary').mkdir(parents=True)
        (odd / 'SteamLibrary/libraryfolder.vdf').write_text('"libraryfolder"\t\t"x"\n')
        mounts = self.storage.mounts()
        self.storage.mounts = lambda: [*mounts, (str(odd), '/dev/sdx1', 'ext4')]
        self.assertEqual(sorted(self.games()), sorted(GAMES))
        self.assertEqual(self.large(), LARGE)
        usage = {entry['id']: entry for entry in self.storage.home_usage()}
        self.assertGreater(usage['games']['size'], 0)

    def test_mounts_that_could_hang_are_told_apart(self):
        self.storage.mountinfo = lambda: iter([
            ('/', '/dev/sda2', 'ext4'), ('/mnt/nas', 'server:/share', 'nfs4'), ('/mnt/auto', 'systemd-1', 'autofs'),
            ('/mnt/up', 'systemd-1', 'autofs'), ('/mnt/up', '/dev/sdb1', 'ext4'), ('/mnt/ntfs', '/dev/sdc1', 'fuseblk'),
            ('/run/user/1000/gvfs', 'gvfsd-fuse', 'fuse.gvfsd-fuse'), ('/mnt/pool', 'pool', 'fuse.mergerfs'),
            ('/mnt/ssh', 'me@host:', 'fuse.sshfs')])
        touchable = self.storage.touchable
        for path in ('/home/someone/Games', '/mnt/nasty/Games', '/mnt/up/Games', '/mnt/ntfs/Games',
                     '/mnt/nas/../Games', '/mnt/pool/Games'):
            self.assertTrue(touchable(path), path)
        for path in ('/mnt/nas', '/mnt/nas/SteamLibrary', '/mnt/auto/Games', '/run/user/1000/gvfs/smb-share:server=x',
                     '/mnt/ssh/Games', 'Games'):
            self.assertFalse(touchable(path), path)

    def test_games_on_a_network_share_are_left_alone(self):
        nas = self.drives / 'nas'
        listed = list(self.storage.mountinfo())
        self.storage.mountinfo = lambda: iter([*listed, (str(nas), 'server:/games', 'nfs4')])
        installed = self.home / '.config/heroic/legendaryConfig/legendary/installed.json'
        records = json.loads(installed.read_text())
        records['shared'] = {'title': 'Shared', 'install_path': str(nas / 'Shared')}
        installed.write_text(json.dumps(records))
        data(nas / 'Shared/game.bin', 4096)
        (self.home / '.local/share/Steam/config').mkdir()
        (self.home / '.local/share/Steam/config/libraryfolders.vdf').write_text(
            '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n}\n' % (nas / 'SteamLibrary'))
        manifest(nas / 'SteamLibrary/steamapps', 220, 'Network Game', 'Network Game')
        data(nas / 'SteamLibrary/steamapps/common/Network Game/game.bin', 4096)
        self.assertEqual(sorted(self.games()), sorted(GAMES))


if __name__ == '__main__':
    unittest.main()
