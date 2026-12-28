import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.services.settings
import qs.modules.common

// Runs one case of shell-services.test.py against the real services, offscreen. Each case is a
// list of steps: a step waits until its condition holds (or its time passes), then runs.
// The stand-in tools log their calls to $SVC_CTL/calls.log, which the steps read.
ShellRoot {
    id: t

    readonly property string caseName: Quickshell.env("SVC_CASE") || ""
    readonly property string ctl: Quickshell.env("SVC_CTL") || ""
    property int checks: 0
    property int failures: 0
    property bool finished: false
    property var steps: []
    property real stepStarted: 0

    function log(text) {
        console.log("TEST " + text);
    }
    function fail(message) {
        t.failures += 1;
        t.log(`FAIL ${t.caseName}: ${message}`);
    }
    function ok(condition, what) {
        t.checks += 1;
        if (!condition)
            t.fail(what);
    }
    function eq(actual, expected, what) {
        t.checks += 1;
        const a = JSON.stringify(actual);
        const e = JSON.stringify(expected);
        if (a !== e)
            t.fail(`${what}: got ${a}, expected ${e}`);
    }
    function calls(prefix) {
        const request = new XMLHttpRequest();
        request.open("GET", `file://${t.ctl}/calls.log`, false);
        request.send();
        return request.responseText.split("\n").filter(line => line.startsWith(prefix));
    }
    function writeCtl(name, text) {
        ctlFile.path = `${t.ctl}/${name}`;
        ctlFile.setText(text);
    }

    // until: () => bool, or after: ms; then: () => void. A step whose condition never holds fails.
    function step(spec) {
        t.steps.push(spec);
    }

    FileView {
        id: ctlFile
        blockWrites: true
        printErrors: false
    }
    FileView {
        id: uptimeFile
        path: "/proc/uptime"
        blockLoading: true
    }

    property int monitorsChanges: 0
    Connections {
        target: t.caseName === "hyprland" ? HyprlandData : null
        function onMonitorsChanged() {
            t.monitorsChanges += 1;
        }
    }
    property var stopwatchSeen: []
    Connections {
        target: t.caseName === "stopwatch" ? TimerService : null
        function onStopwatchTimeChanged() {
            t.stopwatchSeen.push({ at: Date.now(), phase: (TimerService.stopwatchTime % 100) * 10 + Date.now() % 10 });
        }
    }

    function hyprlandCase() {
        t.step({ until: () => HyprlandData.windowList.length === 1 && HyprlandData.monitors.length === 1
                && HyprlandData.workspaces.length === 1, then: () => {
            const batch = t.calls("hyprctl --batch");
            t.eq(batch.length, 1, "one batched query at startup");
            t.eq(t.calls("hyprctl -j").sort(), ["hyprctl -j activeworkspace", "hyprctl -j clients", "hyprctl -j layers",
                "hyprctl -j monitors", "hyprctl -j workspaces"], "a batch that does not line up is asked again one by one");
            t.eq(HyprlandData.activeWorkspace, null, "activeworkspace stays unset while unsafe");
            t.eq(HyprlandData.windowList[0].title, 'a {b} "c"', "the title came through whole");
            t.eq(HyprlandData.workspaceIds, [1], "the lock workspace is filtered out");
            t.eq(HyprlandData.monitors[0].reserved, [0, 40, 0, 0], "monitors applied");
            t.ok(HyprlandData.layers["DP-1"] !== undefined, "layers applied");
            t.ok(HyprlandData._reservingLayer("quickshell:bar"), "the bar reserves space");
            t.ok(HyprlandData._reservingLayer("quickshell:dockReservation"), "the dock reserves space");
            t.ok(HyprlandData._reservingLayer("waybar"), "another program's layer may reserve space");
            t.ok(!HyprlandData._reservingLayer("quickshell:popup"), "bar pop-ups reserve none");
            t.ok(!HyprlandData._reservingLayer("quickshell:onScreenDisplay"), "the OSD reserves none");
            t.monitorsChanges = 0;
            Quickshell.execDetached(["rm", "-f", `${t.ctl}/unsafe`]);
        }});
        t.step({ after: 300, then: () => HyprlandData.updateAll() });
        t.step({ until: () => HyprlandData.activeWorkspace !== null, then: () => {
            t.eq(t.calls("hyprctl --batch").length, 2, "a second batch");
            t.eq(t.calls("hyprctl -j").length, 5, "a batch that lines up needs no single queries");
            t.eq(HyprlandData.activeWorkspace.id, 1, "activeworkspace applied");
            t.eq(t.monitorsChanges, 0, "unchanged monitors are not reassigned");
            t.writeCtl("reserved", "0");
        }});
        t.step({ after: 200, then: () => HyprlandData.updateMonitors() });
        t.step({ until: () => t.monitorsChanges === 1, then: () => {
            t.eq(HyprlandData.monitors[0].reserved, [0, 0, 0, 0], "changed monitors are applied");
            t.eq(t.calls("hyprctl --batch").slice(-1), ["hyprctl --batch j/monitors"], "a monitors-only batch");
        }});
    }

    function stopwatchCase() {
        t.step({ until: () => Persistent.ready, then: () => {
            GlobalStates.barOpen = false;
            GlobalStates.sidebarRightOpen = true;
            TimerService.stopwatchReset();
            TimerService.stopwatchResume();
            t.stopwatchSeen = [];
        }});
        t.step({ after: 1000, then: () => {
            t.ok(TimerService._stopwatchHighResVisible, "centiseconds are on screen");
            // The offscreen event loop keeps up with most 10 ms ticks; 50 ms ticks give 20.
            t.ok(t.stopwatchSeen.length >= 50, `centiseconds tick often (${t.stopwatchSeen.length} in 1 s)`);
            GlobalStates.sidebarRightOpen = false;
            Config.options.background.widgets.timers.enable = true;
            t.stopwatchSeen = [];
        }});
        t.step({ after: 3100, then: () => {
            t.ok(!TimerService._stopwatchHighResVisible && TimerService._stopwatchLowResVisible, "only whole seconds are on screen");
            const seen = t.stopwatchSeen.slice(1); // the first is the switch itself
            t.ok(seen.length >= 2 && seen.length <= 4, `about one tick a second (${seen.length} in 3 s)`);
            t.ok(seen.every(s => s.phase < 150), `ticks land just after each stopwatch second (${JSON.stringify(seen.map(s => s.phase))})`);
            Config.options.background.widgets.timers.enable = false;
            t.stopwatchSeen = [];
        }});
        t.step({ after: 1500, then: () => {
            t.eq(t.stopwatchSeen.length, 0, "no ticks while nothing shows the stopwatch");
            Config.options.background.widgets.timers.enable = true;
        }});
        t.step({ after: 1200, then: () => {
            t.stopwatchSeen = [];
            GlobalStates.sidebarRightOpen = true;
        }});
        t.step({ after: 100, then: () => {
            t.ok(t.stopwatchSeen.length >= 3, `centiseconds start at once when the sidebar opens (${t.stopwatchSeen.length} in 100 ms)`);
            TimerService.stopwatchPause();
        }});
    }

    function uptimeText() {
        uptimeFile.reload();
        const seconds = Number(uptimeFile.text().split(" ")[0]);
        const days = Math.floor(seconds / 86400);
        const hours = Math.floor((seconds % 86400) / 3600);
        const minutes = Math.floor((seconds % 3600) / 60);
        let formatted = "";
        if (days > 0) formatted += `${days}d`;
        if (hours > 0) formatted += `${formatted ? ", " : ""}${hours}h`;
        if (minutes > 0 || !formatted) formatted += `${formatted ? ", " : ""}${minutes}m`;
        return formatted;
    }

    function uptimeCase() {
        t.step({ until: () => DateTime.uptime !== "0h, 0m", then: () => {
            t.eq(DateTime.uptime, t.uptimeText(), "read at startup");
            GlobalStates.sidebarRightOpen = true;
        }});
        t.step({ after: 300, then: () => {
            t.eq(DateTime.uptime, t.uptimeText(), "read again when the sidebar opens");
            GlobalStates.sidebarRightOpen = false;
        }});
    }

    function diskCase() {
        t.step({ until: () => Config.ready, then: () => {
            GlobalStates.barOpen = false;
            ResourceUsage.islandWatchers = 1;
        }});
        t.step({ after: 1000, then: () => {
            t.eq(t.calls("df").length, 0, "no df while nothing shows disk usage");
            t.ok(ResourceUsage.memoryTotal > 1, "other readings still tick");
            Config.options.background.widgets.resources.enable = true;
        }});
        t.step({ after: 1050, then: () => {
            const count = t.calls("df").length;
            t.ok(count >= 4, `df on every tick while the desktop widget shows it (${count} in 1 s at 200 ms)`);
            t.eq(ResourceUsage.diskUsedPercentage, 0.25, "disk usage read");
        }});
    }

    function noticesCase() {
        const failed = version => `state=failed\nhyprland_version=${version}\nlast_attempt=now\n`;
        const recovered = "state=recovered\nrecovered_from=1.0.0-1\nhyprland_version=1.0.0-1\n";
        // set: files to write before a look; expected: every title shown so far.
        const look = (what, set, expected) => {
            t.step({ after: 50, then: () => {
                for (const name in set) t.writeCtl(name, set[name]);
                PluginNotices.check();
            }});
            t.step({ after: 700, then: () => {
                t.eq(t.calls("notify-send").map(line => line.slice(12)).sort(), expected.slice().sort(), what);
            }});
        };
        const bars = "Title bars aren't available right now", overview = "The scrolling overview isn't available right now";
        const said = [];
        PluginNotices.statusDir = t.ctl;
        t.step({ until: () => Config.ready, then: () => {} });
        look("nothing while Hyprland can't be asked", { "hyprbars/status": failed("1.0.0-1") }, said);
        look("nothing while the old plugin still runs after an update", { "plugins": "hyprbars scrolloverview" }, said);
        look("title bars are missing", { "plugins": "scrolloverview" }, [bars]);
        look("not said twice for one version", {}, [bars]);
        look("the overview is missing too", { "plugins": "", "scrolloverview/status": failed("1.0.0-1") }, [bars, overview]);
        look("fixed, but not loaded before the next login", { "hyprbars/status": recovered }, [bars, overview]);
        look("back", { "plugins": "hyprbars" }, [bars, overview, "Title bars are working again"]);
        look("back is said once", {}, [bars, overview, "Title bars are working again"]);
        look("the next version breaks it again", { "plugins": "", "hyprbars/status": failed("1.1.0-1") },
            [bars, overview, "Title bars are working again", bars]);
        look("title bars switched off by choice", { "../config/hypr/custom/titlebars.enabled": "0", "hyprbars/status": failed("1.2.0-1") },
            [bars, overview, "Title bars are working again", bars]);
        look("and on again once they work", { "../config/hypr/custom/titlebars.enabled": "1", "plugins": "hyprbars" },
            [bars, overview, "Title bars are working again", bars]);
    }

    function phoneCase() {
        t.step({ until: () => Config.ready, then: () => { PhoneCalls.alertsWanted = true; } });
        t.step({ until: () => PhoneCalls.probeCompleted, then: () => {
            t.eq(t.calls("python3").length, 1, "one probe when phone services turn on");
            PhoneCalls.alertsWanted = false;
        }});
        t.step({ after: 200, then: () => { PhoneCalls.alertsWanted = true; } });
        t.step({ after: 500, then: () => {
            t.eq(t.calls("python3"), ["python3 calls.py available", "python3 calls.py available"],
                "turning phone services back on asks the backends again");
        }});
        t.step({ after: 1500, then: () => {
            t.eq(t.calls("python3").length, 2, "no polling with no Bluetooth peer");
        }});
    }

    function foldersCase() {
        const names = ["$(hyprctl ran)", "`hyprctl ran`", 'a" ]; hyprctl ran; [ "', "plain folder"];
        t.step({ until: () => Config.ready, then: () => {
            for (const name of names) Quickshell.execDetached(["mkdir", "-p", `${t.ctl}/${name}`]);
        }});
        for (const name of names) {
            t.step({ after: 300, then: () => Wallpapers.setDirectory(`${t.ctl}/${name}`) });
            t.step({ after: 300, then: () => {
                t.eq(decodeURIComponent(String(Wallpapers.directory)), `file://${t.ctl}/${name}`, "the wallpaper picker opens the folder");
                t.eq(t.calls("hyprctl ran").length, 0, `and runs nothing in its name: ${name}`);
            }});
        }
    }

    function gpuCase() {
        t.step({ until: () => Config.ready, then: () => { GpuUsage.islandWatchers = 1; } });
        t.step({ until: () => GpuUsage.dGpuAvailable, then: () => {
            t.eq(GpuUsage.dGpuName, "NVIDIA GeForce RTX 4060 Laptop GPU", "a sleeping card keeps its name");
            t.eq(GpuUsage.dGpuUsage, 0, "and reads idle");
            t.ok(GpuUsage.dGpuAsleep, "and shows as asleep");
            t.eq(GpuUsage.dGpuVramTotalGB, 8, "with its VRAM size");
        }});
        t.step({ after: 1050, then: () => {
            const count = t.calls("dgpu").length;
            t.ok(count >= 4, `a sleeping card is still polled (${count} in 1 s at 200 ms)`);
            t.ok(GpuUsage.dGpuAvailable, "and stays listed");
        }});
    }

    Timer {
        interval: 20
        repeat: true
        running: t.steps.length > 0 && !t.finished
        onTriggered: {
            const now = Date.now();
            if (t.stepStarted === 0)
                t.stepStarted = now;
            const spec = t.steps[0];
            const waited = now - t.stepStarted;
            let ready;
            if (spec.until) {
                ready = spec.until();
                if (!ready && waited > (spec.timeout ?? 8000)) {
                    t.fail(`step ${t.checks}: condition never held`);
                    t.finish();
                    return;
                }
            } else {
                ready = waited >= spec.after;
            }
            if (!ready)
                return;
            t.steps.shift();
            t.stepStarted = 0;
            try {
                spec.then();
            } catch (e) {
                t.fail(`step threw: ${e}`);
            }
            if (t.steps.length === 0)
                t.finish();
        }
    }

    function finish() {
        if (t.finished)
            return;
        t.finished = true;
        t.log(`DONE ${t.caseName} checks=${t.checks} failures=${t.failures}`);
        leaving.start();
    }

    Timer {
        id: leaving
        interval: 1
        onTriggered: Qt.quit()
    }

    Timer {
        interval: 40000
        running: true
        onTriggered: {
            t.fail(`timed out with ${t.steps.length} steps left`);
            t.finish();
        }
    }

    Component.onCompleted: {
        const cases = {
            "hyprland": t.hyprlandCase,
            "stopwatch": t.stopwatchCase,
            "uptime": t.uptimeCase,
            "disk": t.diskCase,
            "phone": t.phoneCase,
            "gpu": t.gpuCase,
            "notices": t.noticesCase,
            "folders": t.foldersCase,
        };
        if (!cases[t.caseName]) {
            t.fail(`no case named "${t.caseName}"`);
            t.finish();
            return;
        }
        cases[t.caseName]();
        t.steps = t.steps.slice();
    }
}
