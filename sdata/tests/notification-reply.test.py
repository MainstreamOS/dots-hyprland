#!/usr/bin/env python3
"""A reply typed in the Island goes to the notification it was started for, and to no other.

Runs the real NotificationsPanel.qml offscreen, with no bus and stand-ins for every tool. Its
list, its live notifications and the sending are the test's own.
"""
from pathlib import Path
import re
import tempfile
import unittest

import qs_harness

# Never allowed to run for real; the rest are quiet probes other singletons start.
REFUSED = ['sudo', 'pkexec', 'run0', 'systemctl', 'gsettings', 'notify-send', 'busctl', 'qs', 'quickshell',
           'pkill', 'pgrep', 'loginctl', 'pacman', 'checkupdates', 'flock', 'setsid']
QUIET = ['hyprctl', 'nmcli', 'curl', 'xdg-open', 'which', 'python3', 'fc-list', 'jq', 'git', 'pidof', 'cava',
         'ddcutil', 'brightnessctl', 'wpctl', 'pactl', 'id', 'df', 'pacman-conf', 'lspci', 'nvidia-smi']
WATCHED = re.compile(r'NotificationsPanel|replytest')
# What the panel is given instead of the desktop's own notifications.
SWAPS = {
    'readonly property var entries: IslandState.notifications':
        'property var entries: []\n    property var live: []\n    property var sent: []',
    '(Notifications.list.find(': '(root.live.find(',
    'Notifications.sendReply(targetId, text)': '(root.sent.push(targetId + ": " + text), true)',
}
DRIVER = '''
import QtQuick
import Quickshell
import qs.modules.ii.dynamicIsland
import qs.services

ShellRoot {
    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 400
        implicitHeight: 300
        property int checks: 0
        property var steps: []
        property var box: null
        readonly property var x: note("X", 1)
        readonly property var y: note("Y", 2)
        readonly property var a: note("A", 3, "key-a")
        readonly property var b: note("B", 4, "key-b")

        NotificationsPanel { id: panel; anchors.fill: parent }

        // The Island loads the panel again after a text or call had its place.
        property var kept: [{ notificationId: 3, replyDraft: "", actionPending: false }]
        Loader {
            id: again
            active: false
            sourceComponent: NotificationsPanel { entries: [win.a, win.b]; live: win.kept }
        }
        function reload(on) { again.active = on; }
        function checkAgain(what, text, replying) {
            checks++;
            const got = [again.item?.entry?.summary ?? "nothing", find(again.item)?.text ?? "nothing", again.item?.replying];
            if (JSON.stringify(got) !== JSON.stringify(["A", text, replying]))
                console.log("TEST FAIL " + what + ": " + JSON.stringify(got));
        }
        function checkKept(what, text) {
            checks++;
            if (kept[0].replyDraft !== text) console.log("TEST FAIL " + what + ": kept " + JSON.stringify(kept[0].replyDraft));
        }

        function note(name, id, key) {
            return { id: "n" + id, notificationId: id, phoneKey: key ?? "", summary: name, body: "", actions: [] };
        }
        function draft(id, text) { return [{ notificationId: id, replyDraft: text, actionPending: false }]; }
        function find(item) {
            if (item?.placeholderText !== undefined && item.text !== undefined) return item;
            for (const child of item?.children ?? []) {
                const found = find(child);
                if (found) return found;
            }
            return null;
        }
        // A reply to A, third of four, with the keyboard given up to a sidebar.
        function typing() {
            panel.cancelReply();
            panel.live = [];
            panel.entries = [x, y, a, b];
            panel.currentIndex = 2;
            panel.replying = true;
            box.text = "for A";
            panel.releaseFocus();
        }
        function check(what, shown, text, replying) {
            checks++;
            const got = [panel.entry?.summary ?? "nothing", box.text, panel.replying];
            if (JSON.stringify(got) !== JSON.stringify([shown, text, replying]))
                console.log("TEST FAIL " + what + ": " + JSON.stringify(got));
        }
        function sends(what, line) {
            checks++;
            panel.sent = [];
            panel.submitReply();
            if (panel.sent.join() !== line) console.log("TEST FAIL " + what + ": sent " + JSON.stringify(panel.sent));
        }

        Component.onCompleted: steps = [
            () => box = find(panel),
            () => { typing(); panel.entries = [x, a, b]; },
            () => { check("another alert went away", "A", "for A", true); sends("another alert went away", "3: for A"); },
            () => { typing(); panel.entries = [x, y, note("A", 93, "key-a"), b]; },
            () => { check("the phone service started over", "A", "for A", true); sends("the phone service started over", "93: for A"); },
            () => { typing(); panel.entries = [x, y, b]; },
            () => { check("A went away", "B", "", false); sends("A went away", ""); },
            () => { typing(); panel.entries = []; },
            () => check("every alert went away", "nothing", "", false),
            () => { typing(); panel.entries = [note("new", 9), x, y, a, b]; },
            () => { check("a new notification came in", "A", "for A", true); sends("a new notification came in", "3: for A"); },
            () => panel.cancelReply(),
            () => check("done, and the new one never alerted", "A", "", false),
            () => { typing(); panel.entries = [note("new", 9), x, y, a, b]; IslandState.notificationAlerts++; },
            () => { check("a new alert came in", "A", "for A", true); panel.cancelReply(); },
            () => check("done, and the new alert has its turn", "new", "", false),
            () => { typing(); panel.cancelReply(); panel.replying = true; panel.entries = [note("new", 9), x, y, a, b]; },
            () => check("a new notification came in before the first letter", "A", "", true),
            () => { typing(); panel.cancelReply(); panel.entries = [note("new", 9), x, y, a, b]; },
            () => check("a new notification came in with no reply open", "new", "", false),
            () => { typing(); panel.live = draft(4, "for B"); panel.entries = [x, y, b]; },
            () => { check("A went away and B has an unsent reply", "B", "for B", true); sends("B's unsent reply", "4: for B"); },
            () => { typing(); panel.live = draft(4, "for B"); panel.entries = [x, a, b]; },
            () => check("the list moved past B's unsent reply", "A", "for A", true),
            () => { typing(); panel.entries = [x, a, b]; panel.cancelReply(); },
            () => check("canceled after the list moved", "A", "", false),
            () => reload(true),
            () => { checkAgain("first opened", "", false); again.item.replying = true; find(again.item).text = "for A"; reload(false); },
            () => { checkKept("a call took the panel's place", "for A"); reload(true); },
            () => { checkAgain("back after the call", "for A", true); again.item.dropReply(); reload(false); },
            () => { checkKept("closed on purpose", ""); reload(true); },
            () => { checkAgain("back after closing it", "", false); kept[0].replyDraft = "for A"; kept[0].actionPending = true;
                    again.item.replying = true; again.item.dropReply(); checkKept("closed while it was being sent", "for A"); reload(false); }
        ]
        Timer {
            interval: 60
            repeat: true
            running: true
            onTriggered: {
                const step = win.steps.shift();
                if (step) return step();
                console.log("TEST DONE checks=" + win.checks + " ");
                Qt.quit();
            }
        }
    }
}
'''


class NotificationReplyTests(unittest.TestCase):
    def test_a_reply_stays_with_its_notification(self):
        with tempfile.TemporaryDirectory(prefix='notif-reply-') as tmp:
            base = Path(tmp)
            tree = qs_harness.copy_shell(base)
            panel = tree / 'modules/ii/dynamicIsland/NotificationsPanel.qml'
            text = panel.read_text()
            for old, new in SWAPS.items():
                self.assertEqual(text.count(old), 1, f'NotificationsPanel.qml no longer has {old!r} once')
                text = text.replace(old, new)
            panel.write_text(text)
            (tree / 'replytest.qml').write_text(DRIVER)
            for name in ('home', 'run', 'ctl'):
                (base / name).mkdir()
            (base / 'run').chmod(0o700)
            refuse = '#!/usr/bin/env bash\nprintf "%s %s\\n" "${0##*/}" "$*" >> "$TEST_CTL/refused.log"\nexit 1\n'
            bin_dir = qs_harness.build_bin(base, qs_harness.REAL, {**dict.fromkeys(REFUSED, refuse),
                                           **dict.fromkeys(QUIET, '#!/usr/bin/env bash\nexit 0\n')}, guarded=REFUSED)
            env = qs_harness.sealed_env(bin_dir, base / 'home', base / 'run', TEST_CTL=str(base / 'ctl'))
            out = qs_harness.run_qs(tree / 'replytest.qml', env, 60)
            _, problems, _ = qs_harness.read_run(out, 'TEST DONE ', WATCHED, label='the test ')
            self.assertEqual(problems, [], '\n'.join(problems))


if __name__ == '__main__':
    unittest.main()
