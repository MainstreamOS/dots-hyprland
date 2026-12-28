#!/usr/bin/env python3
"""Rows on the Settings pages that offered or kept a value they shouldn't.

Runs the real pages in Quickshell, offscreen, with a home of their own, no bus, and stand-ins
for every tool. Skipped when qs is not installed.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import re
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL

DRIVER = '''import QtQuick
import Quickshell
import qs.modules.common
import qs.modules.common.functions
import qs.modules.settings
import qs.modules.settings.windowrules

ShellRoot {
    id: t
    readonly property string wanted: Quickshell.env("TEST_CASE")
    property int checks: 0
    function check(what, got, expected) {
        checks++;
        if (JSON.stringify(got) !== JSON.stringify(expected))
            console.log("TEST FAIL " + what + ": " + JSON.stringify(got) + ", not " + JSON.stringify(expected));
    }
    function find(item, wants) {
        if (!item) return null;
        if (wants(item)) return item;
        for (const child of [...(item.children ?? []), ...(item.contentItem ? [item.contentItem] : [])]) {
            const found = find(child, wants);
            if (found) return found;
        }
        return null;
    }
    function shown(item, text) { return find(item, i => i.visible && typeof i.text === "string" && i.text.includes(text)) !== null; }

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 900
        Loader {
            id: page
            anchors.fill: parent
            source: "modules/settings/" + (t.wanted === "zoom" ? "BackgroundConfig" : t.wanted === "rules" ? "windowrules/WindowRulesSection" : "PowerConfig") + ".qml"
        }
    }

    function power() {
        const combo = find(page.item, i => typeof i.choiceEnabled === "function" && Array.from(i.model ?? []).some(m => m.value === "hibernate"));
        const offered = t.wanted === "yes" || t.wanted === "challenge";
        check("Hibernate offered", combo.choiceEnabled(1), offered);
        check("the others offered", [0, 2, 3].every(i => combo.choiceEnabled(i)), true);
        check("for the session menu", Session.canHibernate, offered);
        // What is set already still shows as set.
        page.item.powerButtonAction = "hibernate";
        check("the choice shown", [combo.currentIndex, combo.displayText], [1, "Hibernate"]);
    }

    function zoom() {
        const spin = find(page.item, i => i.from === 10 && i.to === 200 && typeof i.increase === "function");
        for (let i = 101; i <= 120; i++) {
            spin.increase();
            check("+ to " + i, [spin.value, Math.round(Config.options.background.parallax.workspaceZoom * 100)], [i, i]);
        }
        for (let i = 119; i >= 100; i--) {
            spin.decrease();
            check("- to " + i, spin.value, i);
        }
    }

    function rules() {
        const editor = page.item;
        editor.openEditor(editor.rules.length);
        check("nothing filled in", editor.draftSaveable, false);
        editor.dClass = "^(kitty)$";
        check("no effect yet", editor.draftSaveable, false);
        editor.dFloat = true;
        check("a class and an effect", editor.draftSaveable, true);
        editor.dCustom = [{ field: "", value: "" }];
        const typeInto = (hint, text) => {
            const box = find(editor, i => i.visible && (i.placeholderText ?? "").startsWith(hint) && typeof i.insert === "function");
            box.remove(0, box.length);
            box.insert(0, text);
        };
        for (const [field, value, good] of [
            ["idle_inhibit", "always", false], ["opacity", "0.9 0.8", false], ["idle_inhibit", '"always"', true],
            ["opacity", '"0.9 0.8"', true], ["xray", "true", true], ["Xray", "true", false], ["xray", "", true],
            ["size", "{900, 600}", true], ["size", "{os.exit()}", false],
        ]) {
            typeInto("Effect", field);
            typeInto("Value", value);
            check("typed", editor.dCustom, [{ field: field, value: value }]);
            check(field + " = " + value, editor.draftSaveable, good);
            check("the reason for " + field + " = " + value, shown(editor, "This rule can't be saved yet."), !good);
        }
        typeInto("Effect", "idle_inhibit");
        typeInto("Value", '"always"');
        editor.saveDraft();
    }

    Timer {
        interval: 1500
        running: true
        onTriggered: {
            finish.start();
            t.wanted === "zoom" ? t.zoom() : t.wanted === "rules" ? t.rules() : t.power();
        }
    }
    Timer {
        id: finish
        interval: 700
        onTriggered: { console.log("TEST DONE checks=" + t.checks + " "); Qt.quit(); }
    }
}
'''
BUSCTL = '''#!/bin/bash
[[ $* == *login1.Manager\\ CanHibernate && $TEST_CASE != silent ]] || exit 1
echo "s \\"$TEST_CASE\\""
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class SettingsRowTests(unittest.TestCase):
    CASES = ('yes', 'challenge', 'no', 'na', 'silent', 'zoom', 'rules')

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='settings-rows-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        cls.tree = qs_harness.copy_shell(cls.base)
        (cls.tree / 'rowstest.qml').write_text(DRIVER)
        refuse = '#!/bin/bash\nexit 1\n'
        cls.bin = qs_harness.build_bin(cls.base, [*REAL, 'python3'], {
            'busctl': BUSCTL, 'hyprctl': '#!/bin/bash\n',
            **dict.fromkeys(['sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'gsettings', 'loginctl', 'qs',
                             'lspci', 'zenity'], refuse)}, guarded=('busctl', 'hyprctl', 'pkexec', 'sudo'))
        with ThreadPoolExecutor(max_workers=4) as pool:
            cls.problems = dict(zip(cls.CASES, pool.map(cls.run_case, cls.CASES)))

    @classmethod
    def run_case(cls, case):
        home = cls.base / case
        (home / '.config/hypr/hyprland').mkdir(parents=True)
        (home / '.config/quickshell').mkdir()
        (home / '.config/quickshell/ii').symlink_to(cls.tree)
        (home / 'run').mkdir(mode=0o700)
        env = qs_harness.sealed_env(cls.bin, home, home / 'run', TEST_CASE=case)
        out = qs_harness.run_qs(cls.tree / 'rowstest.qml', env, 30)
        return qs_harness.read_run(out, 'TEST DONE', re.compile(
            r'PowerConfig|BackgroundConfig|WindowRules|Session\\.qml|rowstest'))[1]

    def test_hibernate_is_offered_when_the_pc_can(self):
        for case in ('yes', 'challenge', 'no', 'na', 'silent'):
            with self.subTest(answer=case):
                self.assertEqual(self.problems[case], [])

    def test_wallpaper_zoom_steps_through_every_value(self):
        self.assertEqual(self.problems['zoom'], [])

    def test_a_window_rule_saves_only_when_the_script_takes_it(self):
        self.assertEqual(self.problems['rules'], [])
        saved = json.loads((self.base / 'rules/.config/hypr/hyprland/userrules.json').read_text())['rules']
        self.assertEqual([rule['custom'] for rule in saved], [[{'field': 'idle_inhibit', 'value': '"always"'}]])


if __name__ == '__main__':
    unittest.main()
