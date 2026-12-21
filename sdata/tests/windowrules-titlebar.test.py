#!/usr/bin/env python3
"""Check per-app title bar window rules in windowrules.py and plugins.lua.

Runs windowrules.py and the shipped Lua config against a stub hl table in a
temporary HOME, so it never touches the live desktop or compositor.
"""
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
CONFIG = ROOT / 'dots/.config'
SCRIPT = CONFIG / 'quickshell/ii/scripts/hyprland/windowrules.py'

spec = importlib.util.spec_from_file_location('windowrules', SCRIPT)
windowrules = importlib.util.module_from_spec(spec)
spec.loader.exec_module(windowrules)


def run_lua(home, source, hyprbars_loaded=True):
    plugin_stub = (
        'hl.plugin = { load = function() end, hyprbars = { add_button = function(b) buttons[#buttons + 1] = b end } }'
        if hyprbars_loaded else
        'hl.plugin = { load = function() end }'
    )
    stub = f'''
package.path = "{CONFIG}/hypr/?.lua;" .. package.path
local function anything()
    local t = {{}}
    return setmetatable(t, {{ __index = function() return t end, __call = function() return t end }})
end
rules = {{}}
configs = {{}}
buttons = {{}}
hl = anything()
hl.window_rule = function(r)
    if not {str(hyprbars_loaded).lower()} and r["hyprbars:no_bar"] ~= nil then
        error("hl.window_rule: unknown field 'hyprbars:no_bar'")
    end
    rules[#rules + 1] = r
    return r
end
hl.config = function(c) configs[#configs + 1] = c end
hl.get_config = function() return 1, nil end
{plugin_stub}
'''
    proc = subprocess.run(
        ['lua', '-'],
        input=stub + source,
        text=True,
        capture_output=True,
        env={'HOME': str(home), 'PATH': '/usr/bin:/bin'},
    )
    if proc.returncode != 0:
        raise AssertionError(f'lua exited {proc.returncode}:\n{proc.stderr}')
    return proc.stdout


class WindowRulesTitleBarTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.home = Path(self._tmp.name)
        self.custom = self.home / '.config/hypr/custom'
        self.hyprland = self.home / '.config/hypr/hyprland'
        self.custom.mkdir(parents=True)
        self.hyprland.mkdir(parents=True)
        self.rules_json = self.hyprland / 'userrules.json'
        self.rules_lua = self.hyprland / 'userrules.lua'
        self.tb_flag = self.custom / 'titlebars.enabled'

    def tearDown(self):
        self._tmp.cleanup()

    def set_global_titlebars(self, enabled):
        self.tb_flag.write_text('1\n' if enabled else '0\n')

    def save_rules(self, rules):
        err = windowrules.validate(rules)
        self.assertIsNone(err, err)
        windowrules.save(str(self.rules_json), str(self.rules_lua), rules, reload=False)

    def load_both(self, hyprbars_loaded=True):
        script = f'''
dofile("{self.rules_lua}")
dofile("{CONFIG}/hypr/hyprland/plugins.lua")
configs = {{}}
buttons = {{}}
MainstreamApplyPluginConfig()
local hb = nil
for _, c in ipairs(configs) do
    if c.plugin and c.plugin.hyprbars then hb = c.plugin.hyprbars end
end
local out = {{}}
for _, r in ipairs(rules) do
    if r.name ~= "mainstream-opaque-windows" then
        local cls = (r.match and r.match.class) or ""
        local nb = r["hyprbars:no_bar"]
        out[#out + 1] = cls .. "|" .. tostring(nb) .. "|" .. tostring(r.float)
    end
end
print("RULES=" .. table.concat(out, ";"))
print("WANTS=" .. tostring(MainstreamUserRuleWantsTitleBar))
print("ENABLED=" .. tostring(hb and hb.enabled))
print("HEIGHT=" .. tostring(hb and hb.bar_height))
print("BUTTONS=" .. tostring(#buttons))
'''
        raw = run_lua(self.home, script, hyprbars_loaded=hyprbars_loaded)
        parsed = {}
        for line in raw.strip().splitlines():
            k, _, v = line.partition('=')
            parsed[k] = v
        return parsed

    def test_validation_accepts_on_off_and_rejects_invalid(self):
        for val in ('on', 'off'):
            rule = [{'match': {'class': '^(kitty)$'}, 'effects': {'titleBar': val}}]
            self.assertIsNone(windowrules.validate(rule), val)
        for bad in (True, False, 'yes', 'show', '', 1):
            rule = [{'match': {'class': '^(kitty)$'}, 'effects': {'titleBar': bad}}]
            self.assertIsNotNone(windowrules.validate(rule), bad)

    def test_roundtrip_json_load(self):
        rules = [
            {'name': 'No bar on Kitty', 'enabled': True,
             'match': {'class': '^(kitty)$'}, 'effects': {'titleBar': 'off'}},
            {'name': 'Bar on Steam', 'enabled': True,
             'match': {'class': '^(steam)$'}, 'effects': {'titleBar': 'on'}},
        ]
        self.save_rules(rules)
        loaded, err = windowrules.load(str(self.rules_json))
        self.assertIsNone(err)
        self.assertEqual(loaded, rules)

    def test_global_on_with_per_app_off(self):
        self.set_global_titlebars(True)
        self.save_rules([
            {'enabled': True, 'match': {'class': '^(kitty)$'}, 'effects': {'titleBar': 'off'}},
        ])
        res = self.load_both()
        self.assertEqual(res['RULES'], '^(kitty)$|true|nil')
        self.assertEqual(res['WANTS'], 'false')
        self.assertEqual(res['ENABLED'], 'true')
        self.assertEqual(res['HEIGHT'], '30')
        self.assertEqual(res['BUTTONS'], '3')

    def test_global_off_with_per_app_on_adds_catchall_before_rule(self):
        self.set_global_titlebars(False)
        self.save_rules([
            {'enabled': True, 'match': {'class': '^(steam)$'}, 'effects': {'titleBar': 'on'}},
        ])
        res = self.load_both()
        self.assertEqual(res['RULES'], '.*|true|nil;^(steam)$|false|nil')
        self.assertEqual(res['WANTS'], 'true')
        self.assertEqual(res['ENABLED'], 'true')
        self.assertEqual(res['HEIGHT'], '30')
        self.assertEqual(res['BUTTONS'], '3')

    def test_global_off_with_only_off_or_disabled_on_keeps_hyprbars_off(self):
        self.set_global_titlebars(False)
        self.save_rules([
            {'enabled': True, 'match': {'class': '^(kitty)$'}, 'effects': {'titleBar': 'off'}},
            {'enabled': False, 'match': {'class': '^(steam)$'}, 'effects': {'titleBar': 'on'}},
        ])
        res = self.load_both()
        self.assertEqual(res['RULES'], '^(kitty)$|true|nil')
        self.assertEqual(res['WANTS'], 'false')
        self.assertEqual(res['ENABLED'], 'false')
        self.assertEqual(res['HEIGHT'], '0')
        self.assertEqual(res['BUTTONS'], '0')

    def test_cold_boot_without_hyprbars_loaded_produces_no_errors(self):
        self.set_global_titlebars(False)
        self.save_rules([
            {'enabled': True, 'match': {'class': '^(firefox)$'},
             'effects': {'float': True, 'titleBar': 'off'}},
            {'enabled': True, 'match': {'class': '^(steam)$'},
             'effects': {'titleBar': 'on'}},
        ])
        res = self.load_both(hyprbars_loaded=False)
        # Firefox keeps its float rule without hyprbars:no_bar; titleBar-only Steam rule is skipped.
        self.assertEqual(res['RULES'], '^(firefox)$|nil|true')
        self.assertEqual(res['WANTS'], 'true')
        self.assertEqual(res['ENABLED'], 'nil')

    def test_later_on_rule_overrides_earlier_off_rule(self):
        self.set_global_titlebars(True)
        self.save_rules([
            {'enabled': True, 'match': {'class': '^(firefox)$'}, 'effects': {'titleBar': 'off'}},
            {'enabled': True, 'match': {'class': '^(firefox)$', 'title': 'Library'},
             'effects': {'titleBar': 'on'}},
        ])
        res = self.load_both()
        self.assertEqual(res['RULES'], '^(firefox)$|true|nil;^(firefox)$|false|nil')


if __name__ == '__main__':
    unittest.main()
