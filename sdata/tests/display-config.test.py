#!/usr/bin/env python3
"""Settings > Display: Apply keeps what monitors.lua has for displays that aren't connected.

Runs the real page in Quickshell, offscreen, with a home of its own, no session bus and a stand-in
for hyprctl, then reads the file it wrote with Lua. Skipped when qs is not installed.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import re
import subprocess
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, ROOT

DRIVER = '''import QtQuick
import Quickshell

ShellRoot {
    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 700
        Loader {
            id: loader
            anchors.fill: parent
            source: "modules/settings/DisplayConfig.qml"
        }
    }
    Timer {
        property int applied: 0
        interval: 1500
        running: true
        repeat: true
        onTriggered: {
            const page = loader.item;
            if (!page || page.monitors.length === 0)
                return;
            if (applied < 2) {
                applied += 1;
                page.applyAllChanges();
                return;
            }
            page.keepChanges();
            console.log("TEST DONE " + JSON.stringify(page.monitors.map(mon => mon.name)));
            Qt.quit();
        }
    }
}
'''
LAPTOP = {'id': 0, 'name': 'eDP-1', 'description': 'Laptop Panel', 'width': 1920, 'height': 1200, 'refreshRate': 60.0,
          'x': 2560, 'y': 0, 'scale': 1.25, 'transform': 0, 'disabled': False, 'mirrorOf': 'none', 'focused': True,
          'availableModes': ['1920x1200@60.00Hz']}
DOCKED = {**LAPTOP, 'id': 1, 'name': 'DP-1', 'description': 'Dell U2723QE', 'width': 3840, 'height': 2160, 'x': 0,
          'scale': 1.5, 'focused': False, 'availableModes': ['3840x2160@60.00Hz']}
FILE = '''-- ii_hdr_mode:DP-1 = 2
hl.monitor({
    output = "DP-1",
    mode = "3840x2160@59.997002",
    position = "0x0",
    scale = "1.5",
    transform = 0,
    bitdepth = 10,
    vrr = 1,
    cm = "hdr",
    sdrbrightness = 1.200,
    max_luminance = 750,
})

hl.monitor({
    output = "eDP-1",
    mode = "1920x1200@60.000000",
    position = "auto-center-right",
    scale = "1.25",
    transform = 0,
})

-- ii_position_offset:HDMI-A-1 = auto-center-up,40,-20
hl.monitor({
    output = "HDMI-A-1",
    disabled = true,
    mode = "1920x1080@60.000000",
    position = "360x-1100",
    scale = "1",
    transform = 1,
    icc = "/home/me/.icc-profiles/tv.icc",
})

hl.monitor({
    output = "desc:Laptop Panel",
    scale = "2",
})
hl.monitor({ output = "DP-7", scale = "1" })
local wide = "2"
hl.monitor({
    output = "DP-8",
    scale = wide,
})

hl.workspace_rule({ workspace = "2", monitor = "DP-1" })
'''
READ = '''
local found = {}
hl = { workspace_rule = function() end, get_monitors = function() return {} end,
    monitor = function(m)
        local fields = {}
        for k, v in pairs(m) do fields[#fields + 1] = ("%q:%q"):format(k, tostring(v)) end
        found[#found + 1] = "{" .. table.concat(fields, ",") .. "}"
    end }
dofile(arg[1])
print("[" .. table.concat(found, ",") .. "]")
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class DisplayConfigTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='display-config-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        cls.tree = qs_harness.copy_shell(cls.base)
        (cls.tree / 'displaytest.qml').write_text(DRIVER)
        cls.bin = qs_harness.build_bin(cls.base, [*REAL, 'python3', 'sort'], {
            'hyprctl': '#!/bin/bash\n[[ "$*" != "monitors all -j" ]] || cat "$HOME/monitors.json"\n',
            **dict.fromkeys(['sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'zenity', 'quickshell', 'qs',
                             'gsettings', 'busctl', 'loginctl'], '#!/bin/bash\nexit 1\n')}, guarded=('hyprctl',))
        cases = {'undocked': (FILE, [LAPTOP]), 'docked': (FILE, [LAPTOP, DOCKED]),
                 'stock': ((ROOT / 'dots/.config/hypr/monitors.lua').read_text(), [LAPTOP])}
        with ThreadPoolExecutor(max_workers=3) as pool:
            cls.runs = dict(zip(cases, pool.map(cls.apply, cases, cases.values())))

    @classmethod
    def apply(cls, name, case):
        """The file after two Applies on the page, and what Lua reads in it."""
        text, monitors = case
        home = cls.base / name
        conf = home / '.config/hypr/monitors.lua'
        conf.parent.mkdir(parents=True)
        (home / 'run').mkdir(mode=0o700)
        conf.write_text(text)
        (home / 'monitors.json').write_text(json.dumps(monitors))
        out = qs_harness.run_qs(cls.tree / 'displaytest.qml', qs_harness.sealed_env(cls.bin, home, home / 'run'), 60)
        problems = qs_harness.read_run(out, 'TEST DONE', re.compile(r'DisplayConfig\.qml|displaytest'))[1]
        read = subprocess.run(['lua', '-', str(conf)], input=READ, text=True, capture_output=True)
        return problems + read.stderr.splitlines(), conf.read_text(), json.loads(read.stdout or '[]')

    def blocks(self, name):
        problems, text, blocks = self.runs[name]
        self.assertEqual(problems, [])
        self.assertEqual(len({b['output'] for b in blocks}), len(blocks), 'one block for each display')
        return text, {block['output']: block for block in blocks}

    def test_away_displays_keep_their_settings(self):
        text, blocks = self.blocks('undocked')
        self.assertEqual(set(blocks), {'eDP-1', 'DP-1', 'HDMI-A-1'})
        self.assertEqual(blocks['eDP-1']['position'], '0x0')
        # The default display was at 0x0, where the laptop's own screen is now.
        self.assertEqual(blocks['DP-1'], {
            'output': 'DP-1', 'mode': '3840x2160@59.997002', 'position': 'auto-center-right', 'scale': '1.5',
            'transform': '0', 'bitdepth': '10', 'vrr': '1', 'cm': 'hdr', 'sdrbrightness': '1.2', 'max_luminance': '750'})
        self.assertEqual(blocks['HDMI-A-1'], {
            'output': 'HDMI-A-1', 'disabled': 'true', 'mode': '1920x1080@60.000000', 'position': 'auto-center-up',
            'scale': '1', 'transform': '1', 'icc': '/home/me/.icc-profiles/tv.icc'})
        self.assertEqual(text.count('-- ii_hdr_mode:DP-1 = 2\nhl.monitor({'), 1)
        self.assertEqual(text.count('-- ii_position_offset:HDMI-A-1 = auto-center-up,40,-20\nhl.monitor({'), 1)
        self.assertIn('hl.workspace_rule({ workspace = "2", monitor = "DP-1" })', text)

    def test_connected_displays_are_written_once(self):
        blocks = self.blocks('docked')[1]
        self.assertEqual(set(blocks), {'eDP-1', 'DP-1', 'HDMI-A-1'})
        self.assertEqual(blocks['DP-1']['position'], '0x0')

    def test_the_stock_file_leaves_no_block_behind(self):
        self.assertEqual(set(self.blocks('stock')[1]), {'eDP-1'})


if __name__ == '__main__':
    unittest.main()
