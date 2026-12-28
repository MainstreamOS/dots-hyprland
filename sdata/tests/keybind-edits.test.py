#!/usr/bin/env python3
"""Settings > Keyboard writing shortcuts into custom/keybinds.lua.

Runs the shipped edit_keybinds.py on files of its own and reads them back with the shipped
parser and with Lua, then the real page and the real recorder in Quickshell, offscreen. The
last part is skipped when qs is not installed.
"""
from pathlib import Path
import json
import re
import subprocess
import sys
import tempfile
import unittest

import lua_harness
import qs_harness
from qs_harness import QS, REAL, SHELL

SCRIPTS = SHELL / 'scripts/hyprland'
DEFAULTS = lua_harness.CONFIG / 'hypr/hyprland/keybinds.lua'
sys.dont_write_bytecode = True
sys.path.insert(0, str(SCRIPTS))
import get_keybinds_raw as raw_keybinds  # noqa: E402

# Which shortcuts a file leaves on, and the options each was given.
READ = '''
local on, order = {}, {}
local function key(k) return (k:gsub("%s", "")) end
local function show(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, k in ipairs(keys) do keys[i] = tostring(k) .. "=" .. show(v[k]) end
    return "{" .. table.concat(keys, ",") .. "}"
end
hl.bind = function(k, _, opts) order[#order + 1] = key(k); on[key(k)] = show(opts or {}) end
hl.unbind = function(k) on[key(k)] = nil end
dofile("%s")
for _, k in ipairs(order) do if on[k] then print(k .. " " .. on[k]); on[k] = nil end end
'''


class EditTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix='keybind-edits-')
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        self.file = self.home / 'keybinds.lua'

    def edit(self, op, shortcut, changes, text=None):
        """The file after `op` on the line binding `shortcut`, as the page sends it."""
        if text is not None:
            self.file.write_text(text)
        old = next(b for b in raw_keybinds.parse_file(str(self.file))['binds']
                   if ' + '.join(b['mods'] + [b['key']]) == shortcut)
        bind = {**{k: old[k] for k in ('bindType', 'mods', 'key', 'dispatcher', 'args', 'comment', 'isHidden')}, **changes}
        payload = {'lineNumber': old['lineNumber'], 'raw': old['raw'], 'mods': old['mods'], 'key': old['key'], 'bind': bind}
        done = subprocess.run([sys.executable, '-B', SCRIPTS / 'edit_keybinds.py', self.file, op, json.dumps(payload)],
                              text=True, capture_output=True)
        return done.returncode, self.file.read_text()

    def works(self):
        """What Lua is left with: the shortcuts that work and their options."""
        out = lua_harness.lua(self.home, READ.replace('%s")', f'{self.file}")'))
        return dict(line.split(' ', 1) for line in out.splitlines())

    def test_options_the_editor_does_not_know_stay(self):
        for options, kept in (
            ('{dont_inhibit = true, repeating = true, description = "Foo"}', '{description=Foo,dont_inhibit=true,repeating=true}'),
            ('{submap_universal = true}', '{submap_universal=true}'),
            ('{device = {inclusive = true, list = {"a, b", "c"}}, desc = "Foo"}',
             '{description=Foo,device={inclusive=true,list={1=a, b,2=c}}}'),
            ('{mouse = true, non_consuming = true, click = true}', '{click=true,mouse=true,non_consuming=true}'),
            ('{locked = 1 == 1, description = "a" .. "b"}', '{description=ab,locked=true}'),
            ('{description = \'Foo "bar"\'}', '{description=Foo "bar"}'),
            ('{description = "Tab\\tbed"}', '{description=Tab\tbed}'),
            ('{["dont_inhibit"] = true; locked = true}', '{dont_inhibit=true,locked=true}'),
            ('{description = "Foo", locked = false} -- my note', '{description=Foo,locked=false}'),
        ):
            with self.subTest(options=options):
                opts, _, note = options.partition(' -- ')
                code, text = self.edit('replace', 'SUPER + X', {'key': 'Y'},
                                       f'hl.bind("SUPER + X", hl.dsp.window.close(), {opts}){" -- " + note if note else ""}\n')
                self.assertEqual(code, 0)
                self.assertEqual(self.works(), {'SUPER+Y': kept})
                self.assertEqual(note, text.strip().partition('--')[2].strip())

    def test_a_description_goes_with_its_action(self):
        code, _ = self.edit('replace', 'SUPER + X', {'dispatcher': 'exec', 'args': 'kitty', 'comment': ''},
                            'hl.bind("SUPER + X", hl.dsp.window.close(), {description = "Close" .. "", dont_inhibit = true})\n')
        self.assertEqual(code, 0)
        self.assertEqual(self.works(), {'SUPER+X': '{dont_inhibit=true}'})

    def test_options_kept_outside_the_line_are_not_touched(self):
        for options in ('shared', 'with({locked = true})', '{} and {locked = true}'):
            with self.subTest(options=options):
                line = f'hl.bind("SUPER + X", hl.dsp.window.close(), {options})\n'
                self.assertEqual(self.edit('replace', 'SUPER + X', {'key': 'Y'}, line), (1, line))
                self.assertFalse(raw_keybinds.parse_file(str(self.file))['binds'][0]['optsEditable'])

    def test_the_defaults_use_only_options_the_editor_knows(self):
        for bind in raw_keybinds.parse_file(str(DEFAULTS))['binds']:
            options = raw_keybinds.match_bind(bind['raw'])[3]
            self.assertEqual(raw_keybinds.parse_opts(options)[1], [], bind['raw'])

    def test_back_to_a_default(self):
        close = 'hl.dsp.window.close()'
        back = {'mods': ['SUPER'], 'key': 'Q'}
        moved = f'hl.unbind("SUPER + Q")  -- settings override\nhl.bind("SUPER + W", {close})\n'
        # Moved in Settings: its unbind goes along, and the default is back by itself.
        self.assertEqual(self.edit('restore_default', 'SUPER + W', back, moved), (0, '\n'))
        # Unbound by hand, before or after it: the shortcut is written, where it works.
        for text in (f'hl.unbind("SUPER + Q")\nhl.bind("SUPER + W", {close})\n',
                     f'hl.bind("SUPER + W", {close})\nhl.unbind("super+q") -- mine\n'):
            code, text = self.edit('restore_default', 'SUPER + W', back, text)
            self.assertEqual((code, self.works()), (0, {'SUPER+Q': '{}'}), text)
        # The line does more than the default, so it is the one that stays.
        code, text = self.edit('restore_default', 'SUPER + W', back, moved.replace('()', '(), {dont_inhibit = true}'))
        self.assertEqual((code, self.works()), (0, {'SUPER+Q': '{dont_inhibit=true}'}), text)

    def test_an_edited_shortcut_is_not_taken_away_further_down(self):
        text = ('hl.bind("SUPER + Z", hl.dsp.exec_cmd("foo"))\n'
                'hl.unbind("SUPER + Q")  -- settings override\n'
                'hl.bind("SUPER + W", hl.dsp.window.close())\n')
        code, text = self.edit('replace', 'SUPER + Z', {'key': 'Q'}, text)
        self.assertEqual((code, self.works()), (0, {'SUPER+W': '{}', 'SUPER+Q': '{}'}), text)
        # The unbind an override carries moves with it, so deleting it still brings its default back.
        text = ('hl.unbind("SUPER + Q")  -- settings override\n'
                'hl.bind("SUPER + W", hl.dsp.window.close())\n'
                'hl.unbind("SUPER + T")\n')
        code, text = self.edit('replace', 'SUPER + W', {'key': 'T'}, text)
        self.assertEqual((code, self.works()), (0, {'SUPER+T': '{}'}), text)
        code, text = self.edit('delete_with_unbind_cleanup', 'SUPER + T', {}, text)
        self.assertEqual((code, text), (0, '\n'))


DRIVER = '''import QtQuick
import Quickshell
import qs.services.settings
import qs.modules.settings.keybinds
import qs.modules.settings.keyboard

ShellRoot {
    id: t
    property int checks: 0
    function check(what, got, wanted) {
        checks++;
        if (JSON.stringify(got) !== JSON.stringify(wanted))
            console.log("TEST FAIL " + what + ": " + JSON.stringify(got) + ", not " + JSON.stringify(wanted));
    }
    function own(key) { return HyprlandKeybindsRaw.userData.binds.find(b => b.key === key); }
    function bind(key, dispatcher, args = "") {
        return { bindType: "bind", mods: ["SUPER"], key: key, dispatcher: dispatcher, args: args, comment: "", isHidden: false };
    }
    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 700
        KeybindsSection { id: section; width: 800 }
        KeybindEditDialog { id: dialog; dispatchers: names }
        KeybindCaptureItem { id: recorder }
        Dispatchers { id: names }
    }
    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            if (!HyprlandKeybindsRaw.loaded) return;
            running = false;

            // On a US layout, by what Qt says was pressed: key, keycode, modifiers.
            const shift = Qt.ShiftModifier, pad = Qt.KeypadModifier, held = Qt.MetaModifier;
            for (const [what, key, code, mods, wanted] of [
                ["Super+Q", Qt.Key_Q, 24, held, "Q"], ["Super+Shift+Q", Qt.Key_Q, 24, held | shift, "Q"],
                ["Super+1", Qt.Key_1, 10, held, "1"], ["Super+=", Qt.Key_Equal, 21, held, "equal"],
                ["Super+Shift+=", Qt.Key_Plus, 21, held | shift, "code:21"],
                ["Super+Shift+[", Qt.Key_BraceLeft, 34, held | shift, "code:34"],
                ["Super+Shift+]", Qt.Key_BraceRight, 35, held | shift, "code:35"],
                ["Super+Shift+`", Qt.Key_AsciiTilde, 49, held | shift, "code:49"],
                ["number pad 1", Qt.Key_1, 87, held | pad, "code:87"], ["number pad End", Qt.Key_End, 87, held | pad, "code:87"],
                ["number pad +", Qt.Key_Plus, 86, held | pad, "code:86"], ["number pad Enter", Qt.Key_Enter, 104, held | pad, "KP_Enter"],
                ["Shift+End", Qt.Key_End, 115, shift, "End"], ["Shift+Space", Qt.Key_Space, 65, shift, "space"],
                ["Shift+F1", Qt.Key_F1, 67, shift, "F1"], ["Shift+Tab", Qt.Key_Backtab, 23, shift, "Tab"],
                // Where + has a key of its own, and where digits take Shift.
                ["German +", Qt.Key_Plus, 35, held, "plus"], ["French 1", Qt.Key_1, 10, held | shift, "code:10"],
            ])
                check(what, recorder._qtKeyToHypr(key, code, mods), wanted);

            for (const [key, wanted] of [["X", true], ["Y", false]]) {
                section._dialogMode = "edit";
                section._dialogBind = own(key);
                section._configureAndShowDialog(dialog);
                check("Apply for " + key, dialog._canApply(), wanted);
                dialog.show = false;
            }

            section.actionAdd(bind("F", "fullscreen", "0"));   // on by default: nothing to write
            section.actionAdd(bind("Q", "killactive"));     // unbound earlier: written
            section.actionEdit(own("Z"), bind("P", "pin")); // unbound earlier: stays, as that default
            finish.start();
        }
    }
    Timer {
        id: finish
        interval: 1500
        onTriggered: { console.log("TEST DONE checks=" + t.checks + " "); Qt.quit(); }
    }
}
'''
FILE = '''hl.unbind("SUPER + Q")
hl.unbind("SUPER + P")
hl.bind("SUPER + X", hl.dsp.window.close(), {dont_inhibit = true})
hl.bind("SUPER + Y", hl.dsp.window.close(), shared)
hl.bind("SUPER + Z", hl.dsp.window.pin())
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class PageTests(unittest.TestCase):
    def test_the_page(self):
        with tempfile.TemporaryDirectory(prefix='keybind-page-') as folder:
            base = Path(folder)
            tree = qs_harness.copy_shell(base)
            (tree / 'keybindtest.qml').write_text(DRIVER)
            refuse = '#!/bin/bash\nexit 1\n'
            bin_dir = qs_harness.build_bin(base, [*REAL, 'python3'], {
                'hyprctl': '#!/bin/bash\necho "$*" >> "$HOME/hyprctl.log"\n',
                **dict.fromkeys(['sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'busctl', 'gsettings', 'qs'], refuse),
            }, guarded=('hyprctl', 'sudo', 'pkexec'))
            home = base / 'home'
            for name, text in (('hyprland', '''hl.bind("SUPER + F", hl.dsp.window.fullscreen({mode = "fullscreen"}), {description = "Fullscreen"})
hl.bind("SUPER + Q", hl.dsp.window.close(), {description = "Close"})
hl.bind("SUPER + P", hl.dsp.window.pin(), {description = "Pin"})
'''), ('custom', FILE)):
                (home / f'.config/hypr/{name}').mkdir(parents=True)
                (home / f'.config/hypr/{name}/keybinds.lua').write_text(text)
            (home / 'run').mkdir(mode=0o700)
            out = qs_harness.run_qs(tree / 'keybindtest.qml', qs_harness.sealed_env(bin_dir, home, home / 'run'), 60)
            problems = qs_harness.read_run(out, 'TEST DONE', re.compile(r'Keybind|Dispatchers|keybindtest'))[1]
            self.assertEqual(problems, [])
            self.assertEqual((home / '.config/hypr/custom/keybinds.lua').read_text(),
                             FILE.replace('hl.bind("SUPER + Z", hl.dsp.window.pin())\n', '')
                             + 'hl.bind("SUPER + Q", hl.dsp.window.close())\nhl.bind("SUPER + P", hl.dsp.window.pin())\n')


if __name__ == '__main__':
    unittest.main()
