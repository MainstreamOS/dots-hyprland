pragma ComponentBehavior: Bound

import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * What SystemKernels and SystemSecurity share: a status script polled while a
 * page watches, and one root helper run at a time through pkexec.
 */
Scope {
    id: root

    required property string scriptPath
    required property string helperPath
    // A JSON object, or a file holding one, read in place of the script.
    required property string mockEnv
    property string unsupportedReason: ""
    // Takes a parsed status object, and returns false when it is not one.
    property var applyFields: s => false

    property bool loaded: false
    // The last probe gave no usable answer. What was read before stays.
    property bool probeFailed: false

    readonly property string unsupportedText: {
        switch (root.unsupportedReason) {
        case "":
            return "";
        case "snapshot":
            return Translation.tr("You started this session from a snapshot. Restart into the installed system to change these settings.");
        case "boot-tools":
            return Translation.tr("These settings need Mainstream's Limine boot tools, which this system does not use.");
        default:
            return Translation.tr("These settings cannot be changed on this system.");
        }
    }

    readonly property bool stateKnown: root.loaded && !root.probeFailed
    readonly property string pendingPill: root.probeFailed ? Translation.tr("Unknown") : Translation.tr("Checking…")

    property string busyAction: ""
    readonly property bool busy: root.busyAction !== ""

    // Closing Settings while the helper runs would cut a change short.
    property bool closeRefused: false
    onBusyChanged: {
        if (!root.busy)
            root.closeRefused = false;
    }

    // A helper run ends in helperFinished, unless pkexec turned it away: then in
    // helperMissing when the helper is not there, or in nothing on a cancel.
    signal helperFinished(string action, string context, int code, string detail)
    signal helperMissing(string context)
    signal watchAdded
    signal watchRemoved

    property int watchers: 0

    function watch() {
        root.watchers += 1;
        root.watchAdded();
        if (root.watchers === 1)
            root.refresh(true);
    }

    function unwatch() {
        root.watchers = Math.max(0, root.watchers - 1);
        root.watchRemoved();
    }

    // Set by Settings while its window is not the active one. Coming back to
    // it right after a probe finished reads nothing new.
    property bool paused: false
    property real lastFinished: 0
    onPausedChanged: {
        if (!root.paused && root.watchers > 0 && Date.now() - root.lastFinished >= 5000)
            root.refresh(false);
    }

    Timer {
        id: pollTimer
        interval: 30000
        repeat: true
        running: root.watchers > 0 && !root.busy && !root.paused && root.mockEnv.length === 0
        onTriggered: root.refresh(false)
    }

    property string lastStatus: ""
    property bool forceApply: false
    property bool refreshQueued: false
    property bool statusBusy: false
    property int generation: 0

    function refresh(force) {
        if (pollTimer.running)
            pollTimer.restart();
        if (force)
            root.forceApply = true;
        if (root.mockEnv.length > 0 && root.mockEnv.startsWith("{")) {
            root.applyStatus(root.mockEnv);
            return;
        }
        if (root.statusBusy) {
            root.refreshQueued = true;
            return;
        }
        root.statusBusy = true;
        statusProc.startedAt = root.generation;
        statusProc.command = root.mockEnv.length > 0
            ? ["cat", "--", root.mockEnv]
            : ["bash", root.scriptPath];
        statusProc.running = true;
    }

    Process {
        id: statusProc
        property int startedAt: 0
        stdout: StdioCollector {
            id: statusOut
        }
        onExited: root.statusFinished()
    }

    function statusFinished() {
        root.statusBusy = false;
        root.lastFinished = Date.now();
        if (statusProc.startedAt === root.generation)
            root.applyStatus(statusOut.text);
        else
            root.refreshQueued = true;
        if (root.refreshQueued) {
            root.refreshQueued = false;
            Qt.callLater(() => root.refresh(false));
        }
    }

    function parseJson(text) {
        try {
            return JSON.parse(String(text ?? "").trim());
        } catch (e) {
            return null;
        }
    }

    function applyStatus(text) {
        const force = root.forceApply;
        root.forceApply = false;
        if (!force && root.loaded && text === root.lastStatus)
            return;
        root.lastStatus = text;

        const s = root.parseJson(text);
        if (!s || typeof s !== "object" || Array.isArray(s) || !root.applyFields(s)) {
            root.lastStatus = "";
            root.probeFailed = true;
            return;
        }
        root.probeFailed = false;
        root.loaded = true;
    }

    // context is handed back with the result: the kernel or the message scope.
    function runHelper(action, context, args) {
        root.busyAction = action;
        helperProc.action = action;
        helperProc.context = context;
        helperProc.command = ["pkexec", root.helperPath, ...args];
        helperProc.running = true;
    }

    Process {
        id: helperProc
        property string action: ""
        property string context: ""
        stderr: StdioCollector {
            id: helperErr
        }
        onExited: code => root.finishHelper(code)
    }

    Process {
        id: helperCheck
        property string context: ""
        command: ["sh", "-c", 'test -x "$0"', root.helperPath]
        onExited: code => {
            if (root.busyAction !== "")
                return;
            if (code !== 0)
                root.helperMissing(helperCheck.context);
        }
    }

    function finishHelper(code) {
        const action = helperProc.action;
        const context = helperProc.context;
        root.busyAction = "";

        if (code === 126 || code === 127) {
            // pkexec uses 126/127 both when the user dismisses the auth prompt
            // and when the helper binary is missing. Stay quiet on cancel, and
            // show an update notice only if the helper does not exist.
            helperCheck.context = context;
            helperCheck.running = true;
        } else {
            root.helperFinished(action, context, code, helperErr.text.trim());
        }

        root.generation += 1;
        root.refresh(true);
    }
}
