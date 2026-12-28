#!/usr/bin/env python3
"""Wallpaper and theme changes end with the picture, the video and the colors of the last one.

switchwall.sh and apply-theme.sh run whole, in a sandbox with a /proc, a /dev and a home of its own:
they kill every mpvpaper they find, signal every kitty and write to every terminal. matugen, magick,
ffmpeg and the rest are stand-ins that take their time and note what they were asked. Skipped when
bubblewrap can't make such a sandbox.
"""
from pathlib import Path
import json
import os
import subprocess
import tempfile
import unittest

from qs_harness import REAL, SHELL, build_bin, sandbox_works

HOME = '/home/t'
TOOLS = [*REAL, 'jq', 'flock', 'sha256sum', 'cksum', 'cut', 'mktemp', 'cmp', 'xargs', 'sort', 'setsid', 'nohup',
         'timeout', 'realpath', 'id', 'wc', 'echo']
# A picture or video here is a text file: its color, then how many seconds reading it takes.
STAND_INS = {
    'matugen': '''#!/usr/bin/bash
mode=dark; source=
while (( $# )); do case "$1" in
    hex) source=$2; shift ;;
    image) read -r source wait < "$2"; sleep "${wait:-0}"; shift ;;
    --mode) mode=$2; shift ;;
esac; shift; done
echo "$source $mode" >> /box/matugen.log
printf '{"primary": "#aaaaaa", "source_color": "%s", "mode": "%s"}' "$source" "$mode" > "$XDG_STATE_HOME/quickshell/user/generated/colors.json"
''',
    'python3': '''#!/usr/bin/bash
[[ $1 == */generate_colors_material.py ]] || exec /usr/bin/python3 "$@"
[[ $2 == --path ]] && read -r color wait < "$3" || color=$3
sleep "${wait:-0}"
printf '$onBackground: %s;\\n$source: %s;\\n' "$color" "$color"
''',
    'magick': '''#!/usr/bin/bash
for arg; do from=${arg%"[0]"}; [[ -f $from ]] && break; done
read -r color wait < "$from"; sleep "${wait:-0}"
cat "$from" > "${@: -1}"
''',
    'ffmpeg': '#!/usr/bin/bash\n[[ -f $3 ]] && cat "$3" > "${@: -1}"\n',
    'mpvpaper': '#!/usr/bin/bash\necho "${@: -1}" >> /box/mpvpaper.log\nsleep 100 & wait\n',
    'hyprctl': '''#!/usr/bin/bash
echo "$*" >> /box/hyprctl.log
[[ $1 == monitors ]] && echo '[{"name": "DP-1", "width": 1920, "height": 1080, "transform": 0}]'
exit 0
''',
    'gsettings': '''#!/usr/bin/bash
cd /box/gsettings || exit 1
case $1 in
    get) cat "$3" ;;
    set) if [[ $4 =~ ^[0-9]+$ ]]; then echo "$4"; else echo "'$4'"; fi > "$3" ;;
    list-recursively) for key in *; do echo "$2 $key $(<"$key")"; done ;;
esac
''',
    'xdg-user-dir': '#!/usr/bin/bash\necho "$HOME"\n',
    'zenity': '#!/usr/bin/bash\ncat /box/pick 2>/dev/null\n',
    **{name: f'#!/usr/bin/bash\necho "$0 $*" >> /box/refused.log\nexit 1\n' for name in (
        'sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'kitty', 'secret-tool', 'curl', 'qs', 'quickshell',
        'hyprpicker', 'gdbus', 'busctl', 'dbus-send', 'pacman')},
}
# Until everything but the players has been over for a while: the login background and the
# overview's copy are made after a run has ended.
SETTLE = '''
wait $(jobs -p)
idle=0
for _ in {1..200}; do
    busy=
    for p in /proc/[0-9]*; do
        read -r comm 2>/dev/null < "$p/comm" || continue
        [[ $comm == @(bwrap|mpvpaper|sleep) || $p == /proc/$$ ]] || busy=1
    done
    [[ $busy ]] && idle=0 || (( ++idle < 5 )) || break
    /usr/bin/sleep 0.1
done
'''
RUNNING = 'for p in /proc/[0-9]*; do read -r c 2>/dev/null < $p/comm && [[ $c == mpvpaper ]] && tr "\\0" "\\n" < $p/cmdline | tail -1; done'


def box_command(box, shell):
    command = ['bwrap', '--unshare-all', '--die-with-parent', '--ro-bind', '/usr', '/usr', '--symlink', 'usr/bin', '/bin',
               '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/lib64', '/lib64', '--proc', '/proc', '--dev', '/dev',
               '--tmpfs', '/tmp', '--tmpfs', HOME, '--bind', str(box / 'home'), HOME, '--bind', str(box), '/box',
               '--ro-bind', str(shell), f'{HOME}/.config/quickshell/ii', '--ro-bind', str(box / 'passwd'), '/etc/passwd']
    if Path('/usr/share/sddm/themes').is_dir():
        command += ['--tmpfs', '/usr/share/sddm', '--dir', '/usr/share/sddm/themes/pixie/assets/backgrounds']
    return [*command, '--clearenv', '--setenv', 'PATH', '/box/bin', '--setenv', 'HOME', HOME,
            '--setenv', 'XDG_RUNTIME_DIR', '/tmp', '--setenv', 'XDG_CONFIG_HOME', f'{HOME}/.config',
            '--setenv', 'XDG_STATE_HOME', f'{HOME}/.local/state', '--setenv', 'XDG_CACHE_HOME', f'{HOME}/.cache',
            '--setenv', 'ILLOGICAL_IMPULSE_VIRTUAL_ENV', '/box/venv', '--setenv', 'LANG', 'C.UTF-8', '--chdir', HOME,
            '/usr/bin/bash', '-c']


@unittest.skipUnless(sandbox_works(), 'bubblewrap can\'t make a sandbox here')
class WallpaperTests(unittest.TestCase):
    shell = SHELL

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='wallpaper-colors-')
        self.addCleanup(tmp.cleanup)
        self.box = box = Path(tmp.name)
        self.home = home = box / 'home'
        self.config_file = home / '.config/illogical-impulse/config.json'
        self.generated = home / '.local/state/quickshell/user/generated'
        for folder in (self.config_file.parent, self.generated, home / '.config/hypr/custom/scripts',
                       home / '.config/quickshell/ii', home / 'pictures', box / 'gsettings', box / 'venv/bin'):
            folder.mkdir(parents=True)
        build_bin(box, TOOLS, STAND_INS, guarded=('sudo', 'pkexec', 'systemctl', 'notify-send', 'mpvpaper', 'hyprctl'))
        (box / 'passwd').write_text(f't:x:{os.getuid()}:{os.getgid()}::{HOME}:/usr/bin/bash\n')
        (box / 'venv/bin/activate').write_text('deactivate() { :; }\n')
        for key, value in {'color-scheme': "'prefer-dark'", 'gtk-theme': "'adw-gtk3-dark'", 'cursor-theme': "'Mine'",
                           'cursor-size': '24'}.items():
            (box / 'gsettings' / key).write_text(value + '\n')
        (home / '.local/share/icons/Mine/cursors').mkdir(parents=True)
        self.write_config({})

    def write_config(self, background, accent='', indent=4, **more):
        # Four spaces, as the shell writes it.
        self.config_file.write_text(json.dumps({
            'appearance': {'palette': {'type': 'scheme-tonal-spot', 'accentColor': accent},
                           'wallpaperTheming': {'enableAppsAndShell': True, 'enableTerminal': False, 'enableQtApps': False,
                                                'terminalGenerationProps': {'forceDarkMode': True}}},
            'background': {'wallpaperPath': '', 'thumbnailPath': '', 'videoFrameRate': 0, **background}, **more}, indent=indent))

    def picture(self, name, color, wait=0):
        path = self.home / 'pictures' / name
        path.parent.mkdir(exist_ok=True)
        path.write_text(f'{color} {wait}\n')
        return f'{HOME}/pictures/{name}'

    def theme(self, slug, file, color, accent='', interface=None):
        folder = self.home / '.config/mainstream/themes' / slug
        folder.mkdir(parents=True)
        (folder / file).write_text(f'{color} 0\n')
        config = json.loads(self.config_file.read_text())
        config['appearance']['palette']['accentColor'] = accent
        (folder / 'config.json').write_text(json.dumps(config))
        (folder / 'meta.json').write_text(json.dumps({'wallpaperFile': file, 'mode': 'dark'}))
        if interface:
            (folder / 'interface.json').write_text(json.dumps(interface))
        return f'{HOME}/.config/mainstream/themes/{slug}/{file}'

    def run_in_box(self, script, timeout=50):
        lines = ('switchwall=~/.config/quickshell/ii/scripts/colors/switchwall.sh\n'
                 'apply=~/.config/quickshell/ii/scripts/themes/apply-theme.sh\n' + script + SETTLE + RUNNING)
        out = self.box / 'out.txt'
        # A file, since a pipe would be held open by the video players.
        with open(out, 'w') as said:
            done = subprocess.run([*box_command(self.box, self.shell), lines], stdin=subprocess.DEVNULL, stdout=said,
                                  stderr=subprocess.STDOUT, timeout=timeout)
        self.said = out.read_text()
        self.assertEqual(done.returncode in (0, 1), True, self.said)
        # What still played at the end comes last, one line per monitor.
        self.playing = [line for line in self.said.splitlines() if line.startswith(HOME) and line.endswith(('.mp4', '.webm'))]
        self.config = json.loads(self.config_file.read_text())
        return self.said

    def colors(self):
        return json.loads((self.generated / 'colors.json').read_text())['source_color']

    def stylesheet(self):
        return (self.generated / 'material_colors.scss').read_text().split('$source: ')[1].split(';')[0]

    def overview(self):
        copy = (self.home / '.config/hypr/custom/overview.wallpaper').read_text().strip()
        return (self.home / copy.removeprefix(HOME + '/')).read_text().split()[0]

    def portal_restarts(self):
        return (self.box / 'refused.log').read_text().count('systemctl --user restart xdg-desktop-portal-gtk.service')

    def restored_at_login(self):
        return 'mpvpaper -p' in (self.home / '.config/hypr/custom/scripts/__restore_video_wallpaper.sh').read_text()

    def assert_look(self, path, color):
        self.assertEqual((self.config['background']['wallpaperPath'], self.colors(), self.stylesheet(), self.overview()),
                         (path, color, color, color), self.said)

    def test_the_last_of_two_picks_wins(self):
        slow, quick = self.picture('slow.jpg', '#111111', 1), self.picture('quick.jpg', '#222222')
        self.run_in_box(f'"$switchwall" --mode dark --image {slow} & sleep 0.5; "$switchwall" --mode dark --image {quick}; wait')
        self.assert_look(quick, '#222222')

    def test_a_mode_click_right_after_a_pick_keeps_the_pick(self):
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')}, accent='#444444')
        pick = self.picture('slow.jpg', '#111111', 1)
        self.run_in_box(f'"$switchwall" --mode dark --image {pick} & sleep 0.5; "$switchwall" --noswitch --mode light; wait')
        self.assert_look(pick, '#111111')
        self.assertEqual(self.config['appearance']['palette']['accentColor'], '')
        self.assertEqual(json.loads((self.generated / 'colors.json').read_text())['mode'], 'light')
        # The file dialogs read the colors when their service starts, so that starts again, once.
        self.assertEqual(self.portal_restarts(), 1)
        self.run_in_box('"$switchwall" --noswitch --mode dark')
        self.assertEqual(self.portal_restarts(), 1)

    def test_five_clicks_in_a_row(self):
        paths = [self.picture(f'{n}.jpg', f'#{n}{n}{n}{n}{n}{n}', 0.4) for n in range(1, 6)]
        self.run_in_box(''.join(f'"$switchwall" --mode dark --image {path} & sleep 0.15\n' for path in paths) + 'wait')
        self.assert_look(paths[-1], '#555555')
        self.assertIn(self.portal_restarts(), (1, 2, 3))
        # The ones in between are never built.
        self.assertLess(len((self.box / 'matugen.log').read_text().splitlines()), 5)

    def test_a_pick_made_while_a_theme_applies_lands_after_it(self):
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')})
        self.theme('mine', 'wallpaper.jpg', '#777777')
        (self.home / '.config/mainstream/themes/mine/wallpaper.jpg').write_text('#777777 1\n')
        (self.home / '.config/mainstream/themes/mine/meta.json').write_text('{"wallpaperFile": "wallpaper.jpg", "mode": "light"}')
        pick = self.picture('pick.jpg', '#222222')
        self.run_in_box(f'bash "$apply" mine & sleep 0.4; "$switchwall" --mode dark --image {pick}; wait; echo')
        self.assertIn('OK', self.said)
        self.assert_look(pick, '#222222')
        # The mode is the theme's, since the pick only carried the one that was on before it.
        self.assertEqual((self.box / 'gsettings/color-scheme').read_text(), "'prefer-light'\n")

    def test_a_theme_applied_during_a_pick_is_never_dropped(self):
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')})
        wallpaper = self.theme('mine', 'wallpaper.jpg', '#777777')
        pick = self.picture('slow.jpg', '#111111', 1)
        self.run_in_box(f'"$switchwall" --mode dark --image {pick} & sleep 0.5; bash "$apply" mine; wait')
        self.assertIn('OK', self.said)
        self.assert_look(wallpaper, '#777777')

    def test_a_theme_that_fails_puts_the_old_look_back(self):
        old = self.picture('old.mp4', '#333333')
        self.write_config({'wallpaperPath': old})
        self.theme('broken', 'wallpaper.jpg', '#777777')
        (self.box / 'bin/matugen').write_text(STAND_INS['matugen'].replace(
            'echo "$source', '[[ $source == "#777777" ]] && exit 1\necho "$source', 1))
        self.run_in_box('"$switchwall" --noswitch --mode dark; bash "$apply" broken')
        self.assertIn('rolling back', self.said)
        self.assert_look(old, '#333333')
        self.assertEqual(self.playing, [old])

    def test_a_video_starts_and_stops_with_an_accent_theme(self):
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')})
        video = self.theme('video', 'wallpaper.mp4', '#666666', accent='#ABCDEF')
        picture = self.theme('picture', 'wallpaper.jpg', '#777777', accent='#FEDCBA')
        self.run_in_box('bash "$apply" video')
        self.assertEqual(self.playing, [video], self.said)
        self.assertTrue(self.restored_at_login())
        self.assertEqual((self.colors(), self.config['appearance']['palette']['accentColor']), ('#ABCDEF', '#ABCDEF'))
        self.assertEqual((self.home / self.config['background']['thumbnailPath'].removeprefix(HOME + '/')).read_text(), '#666666 0\n')
        # An accent never counts as the picture's own color.
        self.assertFalse((self.generated / 'source-color-for-image.cache').exists())
        self.assertFalse((self.generated / 'wallpaper/path.txt').exists())
        self.run_in_box('bash "$apply" video; bash "$apply" picture')
        self.assertEqual(self.playing, [], self.said)
        self.assertFalse(self.restored_at_login())
        self.assertEqual((self.config['background']['wallpaperPath'], self.colors()), (picture, '#FEDCBA'))

    def test_an_accent_goes_on_without_its_video(self):
        gone = f'{HOME}/pictures/gone.mp4'
        self.write_config({'wallpaperPath': gone}, accent='#ABCDEF')
        self.run_in_box('"$switchwall" --noswitch; echo "ended $?"')
        self.assertIn('ended 0', self.said)
        self.assertEqual((self.colors(), self.config['background']['wallpaperPath']), ('#ABCDEF', gone))
        (self.generated / 'colors.json').unlink()
        (self.box / 'bin/mpvpaper').unlink()
        self.run_in_box('"$switchwall" --noswitch; echo "ended $?"')
        self.assertEqual(self.colors(), '#ABCDEF', self.said)

    def test_each_video_has_a_still_of_its_own(self):
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')})
        stills = []
        for slug, color in (('one', '#111111'), ('two', '#222222')):
            self.theme(slug, 'wallpaper.mp4', color)
            self.run_in_box(f'bash "$apply" {slug}')
            still = self.config['background']['thumbnailPath']
            self.assertEqual((self.home / still.removeprefix(HOME + '/')).read_text(), f'{color} 0\n')
            self.assertEqual(self.overview(), color)
            stills.append(still)
        # Another video saved over the first theme's.
        (self.home / '.config/mainstream/themes/one/wallpaper.mp4').write_text('#444444 0.0\n')
        self.run_in_box('bash "$apply" one')
        stills.append(self.config['background']['thumbnailPath'])
        self.assertEqual(self.overview(), '#444444')
        self.assertEqual(len(set(stills)), 3, stills)

    def test_the_shell_starting_leaves_the_config_alone(self):
        still = self.home / '.config/hypr/custom/scripts/mpvpaper_thumbnails/wall.mp4.jpg'
        still.parent.mkdir(parents=True)
        still.write_text('#111111 0\n')
        video = self.picture('wall.mp4', '#111111')
        self.write_config({'wallpaperPath': video, 'thumbnailPath': f'{HOME}/' + str(still.relative_to(self.home))})
        before = (self.config_file.read_text(), self.config_file.stat().st_ino)
        self.run_in_box('"$switchwall" --noswitch --picture-only --keep-slideshow')
        self.assertEqual((self.config_file.read_text(), self.config_file.stat().st_ino), before)
        self.assertEqual(self.playing, [video], self.said)

    def test_the_picker_opens_with_an_accent_too(self):
        pick = self.picture('pick.jpg', '#222222')
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')}, accent='#ABCDEF')
        self.run_in_box('"$switchwall"; echo')
        self.assertIn('Aborted', self.said)
        self.assertEqual(self.config['appearance']['palette']['accentColor'], '#ABCDEF')
        (self.box / 'pick').write_text(pick + '\n')
        self.run_in_box('"$switchwall"')
        self.assert_look(pick, '#222222')

    def test_a_theme_whose_cursor_is_gone_keeps_the_one_in_use(self):
        self.write_config({'wallpaperPath': self.picture('old.jpg', '#333333')})
        self.theme('gone', 'wallpaper.jpg', '#777777', interface={'cursorTheme': 'NotHere', 'cursorSize': 32})
        self.theme('here', 'wallpaper.jpg', '#777777', interface={'cursorTheme': 'Other', 'cursorSize': 20})
        self.theme('none', 'wallpaper.jpg', '#777777', interface={'cursorSize': 48})
        (self.home / '.icons/Other/cursors').mkdir(parents=True)
        for slug, theme, size, pushed in (('gone', 'Mine', 32, ['setcursor Mine 32']), ('here', 'Other', 20, ['setcursor Other 20']),
                                          ('none', 'Other', 48, [])):
            with self.subTest(theme=slug):
                (self.box / 'hyprctl.log').unlink(missing_ok=True)
                self.run_in_box(f'bash "$apply" {slug}')
                self.assertEqual(((self.box / 'gsettings/cursor-theme').read_text(), (self.box / 'gsettings/cursor-size').read_text()),
                                 (f"'{theme}'\n", f'{size}\n'))
                self.assertEqual([line for line in (self.box / 'hyprctl.log').read_text().splitlines() if 'setcursor' in line], pushed)


if __name__ == '__main__':
    unittest.main()
