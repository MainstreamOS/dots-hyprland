#!/usr/bin/env python3
"""Check that the Transparency switch's flag makes windows and title bars solid in the shipped
Hyprland config, and that the saved title bar opacity is left alone.
Requires Lua; runs the config against a stub, so it never contacts the compositor.
"""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
CONFIG = ROOT / 'dots/.config'

# Any hl.* name is a callable that returns itself, so the whole config runs; the calls a check
# needs are recorded instead.
STUB = '''
local function anything()
    local t = {}
    return setmetatable(t, { __index = function() return t end, __call = function() return t end })
end
rules = {}
named = {}
configs = {}
hl = anything()
-- Like Hyprland, a rule given a name that already exists updates that rule.
hl.window_rule = function(r)
    if r.name and named[r.name] then
        if r.enabled ~= nil then named[r.name].enabled = r.enabled end
        return named[r.name]
    end
    rules[#rules + 1] = r
    if r.name then named[r.name] = r end
    return r
end
hl.config = function(c) configs[#configs + 1] = c end
hl.get_config = function() return 1, nil end
hl.plugin = { load = function() end, hyprbars = { add_button = function() end } }
'''


def lua(home, source):
    prelude = f'package.path = "{CONFIG}/hypr/?.lua;" .. package.path\n' + STUB
    return subprocess.run(['lua', '-'], input=prelude + source, text=True, capture_output=True,
                          check=True, env={'HOME': str(home), 'PATH': '/usr/bin:/bin'}).stdout


class TransparencySwitchTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.custom = self.home / '.config/hypr/custom'
        self.custom.mkdir(parents=True)
        self.flag = self.custom / 'transparency.enabled'

    def tearDown(self):
        self.tmp.cleanup()

    def set_flag(self, value):
        if value is None:
            self.flag.unlink(missing_ok=True)
        else:
            self.flag.write_text(value)

    def test_flag_reading(self):
        for value, on in [(None, True), ('0', False), ('0\n', False), (' 0 ', False), ('1', True),
                          ('', True), ('yes', True)]:
            self.set_flag(value)
            out = lua(self.home, 'print(require("hyprland.transparency").enabled())')
            self.assertEqual(out.strip(), 'true' if on else 'false', value)

    def test_opaque_window_rule(self):
        # rules.lua is skipped with dontLoadDefaultRules, while plugins.lua always loads.
        for files in [('rules.lua', 'plugins.lua'), ('plugins.lua',)]:
            load = ''.join(f'dofile("{CONFIG}/hypr/hyprland/{name}")\n' for name in files)
            for value, enabled in [(None, False), ('1', False), ('0', True)]:
                self.set_flag(value)
                out = lua(self.home, load + '''
local found = {}
for _, r in ipairs(rules) do
    if r.name == "mainstream-opaque-windows" then found[#found + 1] = r end
end
assert(#found == 1, "expected one opaque rule, got " .. #found)
local r = found[1]
assert(r.opaque == true and r.match.class == ".*")
for _, other in ipairs(rules) do assert(other == r or other.opaque == nil, "another rule sets opaque") end
print(r.enabled)
''')
                self.assertEqual(out.strip(), 'true' if enabled else 'false', (files, value))

    def test_title_bar_alpha(self):
        saved = {'titlebars.opacity': '0.5333\n', 'titlebars.opacityLight': '0.3\n', 'titlebars.color': '#202020\n'}
        for name, text in saved.items():
            (self.custom / name).write_text(text)
        for value, alpha in [(None, '88'), ('1', '88'), ('0', 'ff')]:
            self.set_flag(value)
            out = lua(self.home, f'dofile("{CONFIG}/hypr/hyprland/plugins.lua")\n' + '''
configs = {}
MainstreamApplyPluginConfig()
for _, c in ipairs(configs) do
    if c.plugin and c.plugin.hyprbars then print(c.plugin.hyprbars.bar_color) end
end
''')
            self.assertEqual(out.strip(), f'rgba(202020{alpha})', value)
        for name, text in saved.items():
            self.assertEqual((self.custom / name).read_text(), text)

    def test_shell_switches_live(self):
        # The shell's own command, run against a stub hyprctl, then the Lua it sends replayed
        # in the loaded config: the flag, the window rule and the title bar all follow.
        service = (CONFIG / 'quickshell/ii/services/core/Transparency.qml').read_text()
        script = re.search(r'writer\.command = \["sh", "-c", \'([^\']+)\'', service).group(1)
        template, tail = re.search(r'`(hl\.window_rule\([^`]+)`\s*\+ "([^"]+)"', service).groups()
        stub = self.home / 'bin'
        stub.mkdir()
        capture = self.home / 'eval.lua'
        (stub / 'hyprctl').write_text(f'#!/bin/sh\n[ "$1" = eval ] && printf %s "$2" > "{capture}"\n')
        (stub / 'hyprctl').chmod(0o755)
        (self.custom / 'titlebars.opacity').write_text('0.5333\n')
        for on, enabled, alpha in [(False, 'true', 'ff'), (True, 'false', '88')]:
            lua_text = template.replace('${!on}', 'false' if on else 'true') + tail
            subprocess.run(['sh', '-c', script, 'sh', str(self.flag), '1' if on else '0', lua_text], check=True,
                           env={'PATH': f'{stub}:/usr/bin:/bin'})
            self.assertEqual(self.flag.read_text(), '1' if on else '0')
            out = lua(self.home, f'''
dofile("{CONFIG}/hypr/hyprland/rules.lua")
dofile("{CONFIG}/hypr/hyprland/plugins.lua")
named["mainstream-opaque-windows"].enabled = {'true' if on else 'false'}
configs = {{}}
assert(load(io.open("{capture}"):read("a")))()
print(named["mainstream-opaque-windows"].enabled)
for _, c in ipairs(configs) do
    if c.plugin and c.plugin.hyprbars then print(c.plugin.hyprbars.bar_color) end
end
''').split()
            self.assertEqual(out, [enabled, f'rgba(333333{alpha})'], on)
        self.assertEqual((self.custom / 'titlebars.opacity').read_text(), '0.5333\n')


if __name__ == '__main__':
    unittest.main()
