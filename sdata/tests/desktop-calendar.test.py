#!/usr/bin/env python3
"""The desktop calendar follows the date, and builds its grid again only on a new day.

Runs the real widget in Quickshell, offscreen, on a clock the test sets. Skipped when qs is
not installed.
"""
from pathlib import Path
import re
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL

DRIVER = '''import QtQuick
import Quickshell
import qs.modules.common
import qs.services.core
import qs.services.settings
import qs.services
import qs.modules.ii.background.widgets.calendar

ShellRoot {
    id: t
    property int checks: 0
    property int built: 0
    function check(what, got, expected) {
        checks++;
        if (JSON.stringify(got) !== JSON.stringify(expected))
            console.log("TEST FAIL " + what + ": " + JSON.stringify(got) + ", not " + JSON.stringify(expected));
    }
    // What is highlighted, and the month being looked at.
    function shown() {
        const day = [].concat(...calendar.weeks).filter(cell => cell.isToday).map(cell => cell.day);
        return [day, calendar.today.getDate(), calendar.viewingDate.getMonth() + 1];
    }
    function clock(...when) { DateTime.clock = { date: new Date(...when) }; }

    FloatingWindow {
        implicitWidth: 500
        implicitHeight: 500
        CalendarWidget {
            id: calendar
            screenWidth: 1920; screenHeight: 1080
            scaledScreenWidth: 1920; scaledScreenHeight: 1080
            wallpaperScale: 1
            onWeeksChanged: t.built++
        }
    }
    Timer {
        interval: 1000
        running: true
        onTriggered: {
            t.clock(2026, 11, 30, 23, 58);
            t.check("before midnight", t.shown(), [[30], 30, 12]);
            t.built = 0;
            t.clock(2026, 11, 30, 23, 59);
            t.clock(2026, 11, 30, 23, 59, 30);
            t.check("ticks on the same day", t.built, 0);
            t.clock(2026, 11, 31, 0, 0);
            t.check("after midnight", t.shown(), [[31], 31, 12]);
            t.clock(2027, 0, 1, 7, 15);
            t.check("the next year, after a night suspended", t.shown(), [[1], 1, 1]);
            calendar.monthShift = 1;
            t.check("the next month", t.shown(), [[], 1, 2]);
            t.clock(2027, 1, 1, 0, 0);
            t.check("the next month, a month later", t.shown(), [[], 1, 3]);
            console.log("TEST DONE checks=" + t.checks + " ");
            Qt.quit();
        }
    }
}
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class DesktopCalendarTest(unittest.TestCase):
    maxDiff = None

    def test_the_date_follows_the_clock(self):
        with tempfile.TemporaryDirectory(prefix='desktop-calendar-') as folder:
            base = Path(folder)
            tree = qs_harness.copy_shell(base)
            (tree / 'calendartest.qml').write_text(DRIVER)
            refuse = '#!/bin/bash\nexit 1\n'
            bin_dir = qs_harness.build_bin(base, REAL, dict.fromkeys(
                ['hyprctl', 'sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'busctl', 'gsettings', 'qs', 'pgrep',
                 'loginctl'], refuse), guarded=('hyprctl', 'sudo', 'pkexec'))
            home = base / 'home'
            (home / 'run').mkdir(parents=True, mode=0o700)
            out = qs_harness.run_qs(tree / 'calendartest.qml', qs_harness.sealed_env(bin_dir, home, home / 'run'), 30)
            self.assertEqual(qs_harness.read_run(out, 'TEST DONE', re.compile(r'Calendar|calendartest'))[1], [])


if __name__ == '__main__':
    unittest.main()
