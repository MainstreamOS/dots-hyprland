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

    signal finished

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
                // The helper's reasons start lowercase, written for the log.
                const reason = HelperUtils.helperReason(applyErr.text, "gaming-tuning");
                root.lastError = HelperUtils.failureMessage(code, reason.charAt(0).toUpperCase() + reason.slice(1));
            }
            root.finished();
        }
    }
}
