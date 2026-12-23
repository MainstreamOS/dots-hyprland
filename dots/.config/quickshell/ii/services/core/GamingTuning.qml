pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common.functions

// Settings > Gaming's runs of gaming-tuning. Kept here so a run and its result
// survive the page being left or rebuilt while the helper is still working.
Singleton {
    id: root

    // The helper's first argument while it runs: "scheduler" or "kernelopt".
    property string busyKind: ""
    readonly property bool busy: root.busyKind !== ""
    property string lastError: ""
    // Set by Settings when it refuses to close during a run.
    property bool closeRefused: false
    onBusyChanged: {
        if (!root.busy)
            root.closeRefused = false;
    }

    // Session-cached probe state for Settings > Gaming. Refreshed after apply() finishes.
    property bool helperPresent: false
    property bool schedulerInstalled: false
    property bool schedulerSupported: false
    property bool schedulerOn: false
    property bool schedulerActive: false
    property bool kernelOptsAvailable: false
    property string kernelCmdline: ""
    property string runningCmdline: ""
    property string runningThp: ""
    property bool ready: false
    property bool probedOnce: false

    signal finished
    signal probed

    function ensureProbed() {
        if (!root.probedOnce && !probeProc.running)
            root.refreshProbe();
    }

    function refreshProbe() {
        root.ready = false;
        probeProc.running = false;
        probeProc.running = true;
    }

    property int watchers: 0

    function watch() {
        root.watchers++;
        leaveTimer.stop();
    }

    function unwatch() {
        root.watchers--;
        if (root.watchers === 0)
            leaveTimer.restart();
    }

    // An error stays until the page has shown it and been left. The pause
    // covers the page being rebuilt on a theme change.
    Timer {
        id: leaveTimer
        interval: 1000
        onTriggered: {
            if (root.watchers === 0)
                root.lastError = "";
        }
    }

    function apply(args) {
        if (root.busy)
            return;
        root.lastError = "";
        root.busyKind = args[0];
        applyProc.command = ["pkexec", "/usr/local/bin/gaming-tuning"].concat(args);
        applyProc.running = true;
    }

    Process {
        id: applyProc
        stderr: StdioCollector {
            id: applyErr
        }
        onExited: code => {
            root.busyKind = "";
            if (code !== 0) {
                root.lastError = HelperUtils.failureMessage(code, HelperUtils.helperSentence(applyErr.text, "gaming-tuning"));
            }
            root.refreshProbe();
            root.finished();
        }
    }

    Process {
        id: probeProc
        command: ["sh", "-c",
            "test -x /usr/local/bin/gaming-tuning && echo helper=1 || echo helper=0; "
            + "test -x /usr/bin/scx_lavd && echo installed=1 || echo installed=0; "
            + "test -d /sys/kernel/sched_ext && echo supported=1 || echo supported=0; "
            + "systemctl is-enabled mainstream-scx-lavd.service >/dev/null 2>&1 && echo enabled=1 || echo enabled=0; "
            + "systemctl is-active mainstream-scx-lavd.service >/dev/null 2>&1 && echo active=1 || echo active=0; "
            + "test -f /etc/kernel/cmdline && command -v limine-update >/dev/null 2>&1 && echo kernelopts=1 || echo kernelopts=0; "
            + "echo \"thp=$(grep -o '\\[[a-z]*\\]' /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null | tr -d '[]')\"; "
            + "echo \"cmdline=$(cat /etc/kernel/cmdline 2>/dev/null)\"; "
            + "echo \"running=$(cat /proc/cmdline 2>/dev/null)\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = this.text;
                // Each answer is matched on its own line. The command lines
                // are in this output too, and a kernel parameter ending in
                // "enabled=1" must not read as the scheduler being on.
                const flag = k => new RegExp("^" + k + "=1$", "m").test(out);
                const val = k => {
                    const m = out.match(new RegExp("^" + k + "=(.*)$", "m"));
                    return m ? m[1].trim() : "";
                };
                root.helperPresent = flag("helper");
                root.schedulerInstalled = flag("installed");
                root.schedulerSupported = flag("supported");
                root.schedulerOn = flag("enabled");
                root.schedulerActive = flag("active");
                root.kernelOptsAvailable = flag("kernelopts");
                root.runningThp = val("thp");
                root.kernelCmdline = val("cmdline");
                root.runningCmdline = val("running");
                root.probedOnce = true;
                root.ready = true;
                root.probed();
            }
        }
    }
}
