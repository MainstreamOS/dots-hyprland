#!/usr/bin/env python3
"""Automatic updates on the Dynamic Island: the item beside the clock in the closed pill, and
the open Island's title row with its banner and the small button beside it.

The Island is a panel window, which needs a compositor, so this lifts the two parts as they
are out of modules/ii/dynamicIsland/DynamicIsland.qml into a test component, around stand-ins
for the window they sit in, and the cases in auto-update-island/driver.qml run them against
the real AutoUpdate service. The service reads its state from files the cases write, as
Settings does, and real pointer events hover and press. Each Quickshell is started offscreen
with an empty environment, a home of its own, no session or system bus, and a PATH that holds
nothing but stand-ins and a few plain tools. Skipped when qs is not installed.

One case:  python3 sdata/tests/auto-update-island.test.py -k island   with AU_CASES='a regex'
Pictures of the pill and the title row, into a folder:  AU_ISLAND_SHOTS=/some/folder
On a desktop in use, give it a memory cap:
    systemd-run --user --wait --pipe -p MemoryMax=4G -- python3 sdata/tests/auto-update-island.test.py
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import re
import shutil
import tempfile
import textwrap
import unittest

import qs_harness
from qs_harness import QS, REAL, SHELL, executable

ISLAND = SHELL / 'modules/ii/dynamicIsland/DynamicIsland.qml'
KIT = Path(__file__).resolve().parent / 'auto-update-island'
# The service test's stand-ins for the account and for a running update.
STUBS = Path(__file__).resolve().parent / 'auto-update-service/stubs'
# Never for real from a test: each is the stand-in that records the attempt and fails.
REFUSED = ['sudo', 'pkexec', 'run0', 'pacman', 'makepkg', 'systemd-inhibit', 'systemctl', 'notify-send',
           'quickshell', 'checkupdates', 'loginctl', 'flock', 'setsid', 'pkill', 'pgrep']
# Started by other parts of the shell as they load; they get nothing.
QUIET = ['hyprctl', 'nmcli', 'curl', 'xdg-open', 'pacman-conf', 'which', 'python3', 'fc-list',
         'jq', 'upower', 'busctl', 'gsettings', 'git', 'pidof']
PLAYED = ['id', 'qs']
# Warnings from these files fail a case even when its own checks pass.
WATCHED = re.compile(r'IslandParts|islandtest|IslandState\.qml|AutoUpdate\.qml|ReleaseUpdates\.qml|Revealer\.qml')
TROUBLE = re.compile(r'WARN|ERROR|ReferenceError|TypeError|is not a type|not defined|Cannot |Binding loop')
# A state file that is not there yet is how a first start looks.
EXPECTED = re.compile(r'Read of .* failed: File does not exist')
ZONE = 'America/Chicago'
# What the parts read from the Island's window, which the test stands in for.
WINDOW = {'expanded', 'opened', 'displayedPanel', 'monitor', 'navigationHeight', 'compactWidth'}

# Opening a Settings page, recorded instead of done.
OPEN_SETTINGS = '#!/usr/bin/env bash\n{ printf \'%s\\x1f\' "$@"; echo; } >> "${AU_CTL:?}/open-settings.log"\n'
# The bar's popups are panel windows too. This one never opens.
POPUP = '''import QtQuick
import Quickshell

// Test stand-in for modules/ii/bar/StyledPopup.qml, whose window needs a compositor.
LazyLoader {
    readonly property real uiScale: 1
    property Item hoverTarget
    default property Item contentItem
    property real popupBackgroundMargin: 0
    property bool forceShow: false
    property bool showOnHover: true
    property bool keepOpenOnHover: false
    property bool popupHovered: false
    property bool hoverLingers: false
    readonly property bool pointerOver: false
    signal dismissed()
    signal pressedInside()
    active: false
    component: Item {}
}
'''


def braces(text):
    """Each brace that is QML or JavaScript structure rather than text in a string or a comment."""
    i, n = 0, len(text)
    while i < n:
        if text.startswith('//', i):
            end = text.find('\n', i)
            i = n if end < 0 else end
            continue
        if text.startswith('/*', i):
            i = text.index('*/', i) + 2
            continue
        c = text[i]
        if c in '"\'`':
            j = i + 1
            while text[j] != c:
                j += 2 if text[j] == '\\' else 1
            i = j + 1
            continue
        if c in '{}':
            yield i, c
        i += 1


def pairs(text):
    """Each opening brace's position, mapped to its closing brace's."""
    stack, found = [], {}
    for at, c in braces(text):
        if c == '{':
            stack.append(at)
        else:
            found[stack.pop()] = at
    return found


def element(text, name):
    """The QML element that declares `id: <name>`, from the start of its line to its closing brace."""
    found = re.search(rf'^[ \t]*id: {name}[ \t]*$', text, re.M)
    if not found:
        raise RuntimeError(f'DynamicIsland.qml has no element with id {name}; the test needs updating')
    closing = pairs(text)
    opener = max(start for start, end in closing.items() if start < found.start() < end)
    return textwrap.dedent(text[text.rfind('\n', 0, opener) + 1:closing[opener] + 1])


def first_behavior(block, prop):
    """The first `Behavior on <prop>` in an element."""
    found = re.search(rf'^[ \t]*Behavior on {prop} \{{', block, re.M)
    if not found:
        raise RuntimeError(f'the element has no Behavior on {prop}; the test needs updating')
    return textwrap.dedent(block[found.start():pairs(block)[found.end() - 1] + 1])


def parts_source():
    """The closed pill's row and the open Island's title row, around stand-ins for their window."""
    text = ISLAND.read_text()
    imports = '\n'.join(re.findall(r'^import .*$', text, re.M))
    width = re.search(r'^[ \t]*(readonly property real compactWidth: .*)$', text, re.M)
    if not width:
        raise RuntimeError('DynamicIsland.qml no longer works out compactWidth; the test needs updating')
    surface = element(text, 'surface')
    pieces = {
        'compactWidth': width.group(1),
        'behavior': first_behavior(surface, 'width'),
        'compactRow': element(text, 'compactRow'),
        'navigator': element(text, 'navigator'),
    }
    used = set(re.findall(r'\bwindow\.(\w+)', ' '.join(pieces.values())))
    if used - WINDOW:
        raise RuntimeError(f'the Island parts now read window.{", window.".join(sorted(used - WINDOW))}, '
                           'which the test does not stand in for')

    def indent(block, levels):
        return textwrap.indent(block, '    ' * levels).lstrip()

    return f'''pragma ComponentBehavior: Bound
{imports}

// Written by auto-update-island.test.py: two parts of modules/ii/dynamicIsland/DynamicIsland.qml
// as they are, around stand-ins for the Island's window, which needs a compositor.
Item {{
    id: parts
    readonly property QtObject island: window
    readonly property Item pill: surface
    readonly property Item pillRow: compactRow
    readonly property Item pillStatus: autoUpdateStatus
    readonly property Item openIsland: openSurface
    readonly property Item titleBar: navigator
    readonly property Item titleRowItem: titleRow
    implicitWidth: openSurface.width + 48
    implicitHeight: openSurface.y + openSurface.height + 16

    QtObject {{
        id: window
        property bool expanded: false
        property bool opened: true
        property string displayedPanel: "system"
        property var monitor: null
        readonly property real navigationHeight: 36 * Appearance.sizes.islandScale
        {pieces['compactWidth']}
    }}

    Timer {{
        id: closeTimer
    }}

    // The closed pill, as wide as the Island makes it.
    Rectangle {{
        id: surface
        x: Math.round((parts.width - width) / 2)
        y: 16
        width: window.compactWidth
        height: Appearance.sizes.baseBarHeight
        radius: Appearance.rounding.barFloat
        color: Appearance.barBackdrop
        {indent(pieces['behavior'], 2)}

        {indent(pieces['compactRow'], 2)}
    }}

    // The open Island's top row, with room either side where the sidebar buttons go.
    Rectangle {{
        id: openSurface
        x: Math.round((parts.width - width) / 2)
        y: surface.y + surface.height + 16
        width: Math.round((Appearance.sizes.mediaControlsWidth + 32) * Appearance.sizes.islandScale)
        height: window.navigationHeight + 32 * Appearance.sizes.islandScale
        radius: Appearance.rounding.barFloat
        color: Appearance.barBackdrop

        RowLayout {{
            anchors.fill: parent
            anchors.margins: 16 * Appearance.sizes.islandScale
            spacing: 8 * Appearance.sizes.islandScale

            Item {{ Layout.preferredWidth: window.navigationHeight }}

            {indent(pieces['navigator'], 3)}

            Item {{ Layout.preferredWidth: window.navigationHeight }}
        }}
    }}
}}
'''


def build_tree(base):
    """A copy of the shell with the lifted parts, the stand-ins and the test driver in it."""
    tree = qs_harness.copy_shell(base)
    (tree / 'modules/ii/bar/StyledPopup.qml').write_text(POPUP)
    executable(tree / 'scripts/settings/open-settings.sh', OPEN_SETTINGS)
    for name in ('update-live.sh', 'update-blocked.sh'):
        shutil.copy(STUBS / name, tree / 'scripts/update' / name)
    (tree / 'IslandParts.qml').write_text(parts_source())
    shutil.copy(KIT / 'driver.qml', tree / 'islandtest.qml')
    return tree


def build_bin(base):
    return qs_harness.build_bin(base, REAL, {**{name: STUBS / name for name in PLAYED},
                                             **dict.fromkeys(REFUSED, STUBS / 'refuse'),
                                             **dict.fromkeys(QUIET, STUBS / 'quiet')})


class Bench:
    """One tree and one PATH for every case; a home and a set of fixtures for each."""

    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='auto-update-island-')
        self.base = Path(self.tmp.name)
        self.tree = build_tree(self.base)
        self.bin = build_bin(self.base)
        self.count = 0

    def close(self):
        self.tmp.cleanup()

    def place(self):
        self.count += 1
        place = self.base / f'case{self.count}'
        for name in ('home/.local/state/mainstream', 'config', 'state', 'cache', 'data', 'run', 'ctl',
                     'sys/markers', 'sys/clone'):
            (place / name).mkdir(parents=True)
        (place / 'run').chmod(0o700)
        sys_dir = place / 'sys'
        # Automatic updates installed and turned on, as the service test lays them out.
        executable(sys_dir / 'entry', '#!/bin/sh\nexit 0\n')
        (sys_dir / 'markers/1000').write_text('tester\n')
        (sys_dir / 'boot_id').write_text('boot-1\n')
        (sys_dir / 'clone/.updatems-applied-tag').write_text('5.0.0\n')
        (place / 'home/.local/state/mainstream/auto-update.json').write_text('{}\n')
        return place

    def run_case(self, case):
        """Problems found, as text; empty when the case passed."""
        place = self.place()
        env = qs_harness.sealed_env(self.bin, place / 'home', place / 'run', xdg=place, TZ=ZONE,
                                    MAINSTREAM_DOTFILES_DIR=str(place / 'sys/clone'), AU_CASE=case,
                                    AU_CTL=str(place / 'ctl'), AU_SYS=str(place / 'sys'),
                                    AU_SHOTS=os.environ.get('AU_ISLAND_SHOTS', ''))
        out = qs_harness.run_qs(self.tree / 'islandtest.qml', env, 150)
        _, problems, _ = qs_harness.read_run(out, f'TEST DONE {case} ', WATCHED, TROUBLE, EXPECTED)
        return problems + qs_harness.logged(place / 'ctl', ('refused.log', 'misuse.log'))


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class IslandTests(unittest.TestCase):
    # The pill: each state's icon and words beside the clock, its tone, what a screen reader
    # hears, and the release dot giving way. The slide: the item slides in and out with the pill
    # around it, and the clock glides rather than jumps. The title banner: running and pending
    # hold the title, with the step, ahead of a waiting release. The lasting states: a restart,
    # a failure and the boot menu warning hold it until tapped, then wait on the small button.
    # The quiet states: waiting and done hold no title; the button carries a waiting update,
    # then the release again.
    CASES = ['pill', 'slide', 'title-banner', 'title-lasting', 'title-quiet']

    @classmethod
    def setUpClass(cls):
        cls.bench = Bench()

    @classmethod
    def tearDownClass(cls):
        cls.bench.close()

    def test_island(self):
        wanted = re.compile(os.environ.get('AU_CASES', ''))
        cases = [case for case in self.CASES if wanted.search(case)]
        self.assertTrue(cases, 'AU_CASES matches no case')
        with ThreadPoolExecutor(max_workers=3) as pool:
            results = list(pool.map(self.bench.run_case, cases))
        for case, problems in zip(cases, results):
            with self.subTest(case=case):
                self.assertEqual(problems, [], '\n'.join(problems))


class PartsTests(unittest.TestCase):
    """The lifting itself, which needs no Quickshell."""

    def test_the_parts_are_found_whole(self):
        source = parts_source()
        for name in ('compactRow', 'navigator', 'autoUpdateStatus', 'titleRow', 'workspacesWidget'):
            self.assertIn(f'id: {name}\n', source)
        self.assertEqual(sum(1 for _, c in braces(source) if c == '{'), sum(1 for _, c in braces(source) if c == '}'))

    def test_braces_in_strings_and_comments_are_text(self):
        text = 'A {\n  // }\n  s: "}" + \'{\' + `${x}}`\n  /* { */\n  id: x\n  B {\n  }\n}\nC {}\n'
        self.assertEqual(element(text, 'x'), text[:text.index('C {')].rstrip('\n'))


if __name__ == '__main__':
    unittest.main()
