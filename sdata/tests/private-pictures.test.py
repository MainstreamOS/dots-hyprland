#!/usr/bin/env python3
"""Screenshots, clipboard pictures and the like stay in the account's own runtime folder, and the
region selector and screen translator close with a message when the screen can't be captured.
Recording never uses the picture, so it carries on.

The selector and translator run off-screen in Quickshell, their windows swapped for plain items.
grim, notify-send and everything else on PATH are stand-ins. Skipped when qs is not installed.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, SHELL

WATCHED = re.compile(r'picturetest|RegionSelection|ScreenTranslatorPanel|CliphistImage|TempScreenshotProcess|Directories')
QUIET = ['sudo', 'pkexec', 'run0', 'pacman', 'systemctl', 'loginctl', 'quickshell', 'qs', 'nmcli', 'curl', 'xdg-open',
         'which', 'fc-list', 'upower', 'busctl', 'gsettings', 'git', 'python3', 'secret-tool', 'pkill', 'pgrep',
         'pidof', 'wl-copy', 'wf-recorder', 'magick', 'tesseract', 'hyprctl', 'df', 'id', 'flock', 'setsid']
STAND_INS = {
    **dict.fromkeys(QUIET, '#!/usr/bin/bash\nexit 1\n'),
    'grim': '#!/usr/bin/bash\n[[ -z "$GRIM_FAILS" ]] || exit 1\necho a picture > "${!#}"\n',
    'cliphist': '#!/usr/bin/bash\ncat >/dev/null; echo P3 1 1 255 0 0 0\n',
    'notify-send': '#!/usr/bin/bash\nprintf "%s|" "$@" >> "$HOME/told"; echo >> "$HOME/told"\n',
}
DRIVER = '''import QtQuick
import Quickshell
import qs.modules.common
import qs.modules.common.widgets.shell
import qs.modules.ii.regionSelector
import qs.modules.ii.screenTranslator

ShellRoot {
    id: test
    readonly property var names: ["Copy", "Edit", "Search", "CharRecognition", "Record", "RecordWithSound", "Translator"]
    property int at: -1
    property bool dismissed: false
    function next(): void {
        loader.sourceComponent = null;
        test.dismissed = false;
        test.at++;
        if (test.at >= test.names.length) {
            console.log("TEST DONE pictures checks=" + test.at);
            Qt.quit();
            return;
        }
        loader.sourceComponent = test.names[test.at] === "Translator" ? translator : selector;
        settle.restart();
    }
    Component { id: selector; RegionSelection { screen: Quickshell.screens[0]; action: RegionSelection.SnipAction[test.names[test.at]]; onDismiss: test.dismissed = true } }
    Component { id: translator; ScreenTranslatorPanel { screen: Quickshell.screens[0]; onDismiss: test.dismissed = true } }
    Loader { id: loader }
    CliphistImage { id: clipping; entry: "7\\t[[ binary data 5 KiB png 10x10 ]]"; maxWidth: 10; maxHeight: 10 }
    Timer {
        id: settle
        interval: 700
        onTriggered: {
            console.log("TEST SAW", test.names[test.at], "shown=" + loader.item.visible, "dismissed=" + test.dismissed);
            if (test.at === 0) console.log("TEST CLIP", clipping.source);
            test.next();
        }
    }
    Component.onCompleted: { Directories._clearCachesEnabled = true; Qt.callLater(test.next); }
}
'''


def windowless(text):
    """The panel as a plain item, since layer windows need a compositor."""
    text, n = re.subn(r'^PanelWindow \{', 'StandInWindow {', text, count=1, flags=re.M)
    text, m = re.subn(r'^    WlrLayershell\.namespace.*?^    anchors \{.*?^    \}\n', '', text, count=1, flags=re.M | re.S)
    assert (n, m) == (1, 1)
    return text.replace('ScreencopyView {', 'StandInCopy {')


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class CaptureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='private-pictures-')
        cls.addClassCleanup(cls.tmp.cleanup)
        base = Path(cls.tmp.name)
        tree = qs_harness.copy_shell(base)
        for panel in ('regionSelector/RegionSelection.qml', 'screenTranslator/ScreenTranslatorPanel.qml'):
            path = tree / 'modules/ii' / panel
            path.write_text(windowless(path.read_text()))
            (path.parent / 'StandInWindow.qml').write_text(
                'import QtQuick\n\nFocusScope {\n    property var screen\n    property color color\n    property var mask\n}\n')
            (path.parent / 'StandInCopy.qml').write_text(
                'import QtQuick\n\nItem {\n    property bool live\n    property var captureSource\n}\n')
        qs_harness.executable(tree / 'scripts/images/find-regions-venv.sh', '#!/usr/bin/bash\necho "[]"\n')
        (tree / 'picturetest.qml').write_text(DRIVER)
        cls.bin = qs_harness.build_bin(base, REAL + ['base64', 'jq'], STAND_INS)

        def run(case):
            home = base / case
            (home / 'run').mkdir(parents=True, mode=0o700)
            env = qs_harness.sealed_env(cls.bin, home, home / 'run', GRIM_FAILS='yes' if case == 'fails' else '')
            out = qs_harness.run_qs(tree / 'picturetest.qml', env, 60)
            lines, problems, _ = qs_harness.read_run(out, 'TEST DONE pictures ', WATCHED)
            saw = {m[1]: (m[2], m[3]) for m in (re.search(r'TEST SAW (\w+) shown=(\w+) dismissed=(\w+)', line) for line in lines) if m}
            told = (home / 'told').read_text().splitlines() if (home / 'told').exists() else []
            clip = next((line.split('TEST CLIP ')[1].strip() for line in lines if 'TEST CLIP ' in line), '')
            return home, saw, problems, told, clip
        with ThreadPoolExecutor() as pool:
            cls.works, cls.fails = pool.map(run, ('works', 'fails'))

    def test_a_capture_that_works(self):
        home, saw, problems, told, clip = self.works
        self.assertEqual(problems, [])
        self.assertEqual(saw, dict.fromkeys(saw, ('true', 'false')))
        self.assertEqual(len(saw), 7)
        self.assertEqual(told, [])
        self.assertEqual(len(list((home / 'run/quickshell/media/screenshot').glob('image-*'))), 1)
        self.assertEqual(clip, f'{home}/run/quickshell/media/cliphist/7')

    def test_a_capture_that_fails(self):
        _, saw, problems, told, _ = self.fails
        self.assertEqual(problems, [])
        for name, seen in saw.items():
            with self.subTest(name):
                self.assertEqual(seen, ('true', 'false') if name.startswith('Record') else ('false', 'true'))
        self.assertEqual(len(saw), 7)
        self.assertEqual(len(told), 5, told)
        self.assertTrue(all("Couldn't take a screenshot" in line for line in told), told)


class PlaceTests(unittest.TestCase):
    def test_nothing_uses_the_shared_folder(self):
        for path in SHELL.rglob('*'):
            if path.suffix in ('.qml', '.js', '.sh', '.py') and 'tests' not in path.parts and path.is_file():
                # An account always has a runtime folder; ":-" is only what stands in for one.
                self.assertNotRegex(path.read_text(errors='replace'), r'(?<!:-)/tmp/quickshell', path)

    def test_recording_picture(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            home, run = base / 'home', base / 'run'
            (home / 'Videos').mkdir(parents=True)
            (home / 'Videos/recording_1.mp4').write_text('video\n')
            run.mkdir(mode=0o700)
            bin_dir = qs_harness.build_bin(base, REAL + ['seq'], {
                **dict.fromkeys(['hyprctl', 'jq', 'wf-recorder', 'xdg-open', 'slurp', 'pactl'], '#!/usr/bin/bash\nexit 1\n'),
                'pgrep': '#!/usr/bin/bash\n[[ ! -e "$HOME/stopped" ]]\n',
                'pkill': '#!/usr/bin/bash\n: > "$HOME/stopped"\n',
                'ffmpeg': '#!/usr/bin/bash\necho a frame > "${!#}"\n',
                'notify-send': '#!/usr/bin/bash\nprintf "%s|" "$@" > "$HOME/told"\n'})
            env = qs_harness.sealed_env(bin_dir, home, run)
            subprocess.run(['/usr/bin/bash', str(SHELL / 'scripts/videos/record.sh')], env=env, stdin=subprocess.DEVNULL,
                           check=True, timeout=30, capture_output=True)
            self.assertRegex((home / 'told').read_text(), rf'string:image-path:{run}/quickshell/recording-thumb-')
            subprocess.run(['/usr/bin/bash', str(SHELL / 'scripts/cpu/coretemp.sh')],
                           env=env | {'PATH': f'{bin_dir}:/usr/bin'}, check=True, timeout=30)
            self.assertTrue((run / 'quickshell').is_dir())


if __name__ == '__main__':
    unittest.main()
