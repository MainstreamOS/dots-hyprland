pragma Singleton

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services.core

/*
 * Says so, at most once a week, when Settings > Storage could free a lot of
 * space or the system disk is nearly full. Nothing else points people at that
 * page, and it only measures anything while it is open.
 */
Singleton {
    id: root

    readonly property real reclaimableBytes: 10 * 1073741824
    readonly property real fullFraction: 0.9
    readonly property real quietMs: 7 * 24 * 3600 * 1000

    // Only the main shell reminds; Settings loads the same singleton.
    property bool _remindEnabled: false

    property real _reclaimable: 0
    property real _fullest: 0
    property int _systemDisks: 0

    function load() {}

    function check() {
        if (!root._remindEnabled || !Config.ready || !Config.options.storage.reminder || scan.running) return;
        if (Date.now() - reminderState.lastReminded < root.quietMs) return;
        root._reclaimable = 0;
        root._fullest = 0;
        root._systemDisks = 0;
        scan.running = true;
    }

    function take(line) {
        let entry;
        try {
            entry = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (entry.kind === "disk" && (entry.mount === "/" || entry.mount === "/home")) {
            const size = entry.used + entry.free;
            root._systemDisks += 1;
            if (size > 0) root._fullest = Math.max(root._fullest, entry.used / size);
        } else if (entry.kind === "clean") {
            // What's kept on purpose, like Resolve's saved packages or shader caches, isn't worth a reminder.
            root._reclaimable += (entry.size ?? 0) - (entry.kept ?? 0);
        }
    }

    function formatSize(bytes) {
        const gigabytes = bytes / 1073741824;
        return Translation.tr("%1 GB").arg(gigabytes < 100 ? gigabytes.toFixed(1) : Math.round(gigabytes));
    }

    function decide() {
        const full = root._fullest >= root.fullFraction;
        const lots = root._reclaimable >= root.reclaimableBytes;
        if (!full && !lots) return;
        let title;
        let body;
        if (full) {
            title = Translation.tr("The disk is %1% full").arg(Math.round(root._fullest * 100));
            // With / and /home apart, the total mixes both, so it promises nothing for the full one.
            body = root._systemDisks === 1 && root._reclaimable >= 1073741824
                ? Translation.tr("Settings > Storage can free %1 now.").arg(root.formatSize(root._reclaimable))
                : Translation.tr("Settings > Storage shows what is using the space.");
        } else {
            title = Translation.tr("%1 can be freed").arg(root.formatSize(root._reclaimable));
            body = Translation.tr("Settings > Storage can clear old package versions, caches, the Trash and other leftovers.");
        }
        reminderState.lastReminded = Date.now();
        reminderStateFile.writeAdapter();
        notifier.command = ["notify-send", "-a", "Mainstream", "-i", "drive-harddisk",
            "-A", `open=${Translation.tr("Open Storage")}`, title, body];
        notifier.running = true;
    }

    // Sizing the Trash and caches reads every file in them, so it keeps out of the way.
    Process {
        id: scan
        command: ["nice", "-n", "19", "ionice", "-c", "3", "python3", "-B",
            Quickshell.shellPath("scripts/storage/storage.py"), "cleanups"]
        stdout: SplitParser {
            onRead: line => root.take(line)
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) root.decide();
        }
    }

    // notify-send prints the chosen action and exits once the notification is
    // answered or dismissed.
    Process {
        id: notifier
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() === "open") Session.openSettings("StorageConfig.qml");
            }
        }
    }

    FileView {
        id: reminderStateFile
        path: Directories.storageReminderStatePath
        watchChanges: false
        onLoadFailed: error => {
            if (error == FileViewError.FileNotFound) writeAdapter();
        }
        JsonAdapter {
            id: reminderState
            property real lastReminded: 0
        }
    }

    // A login is a poor moment for a disk scan, so the first waits a while.
    Timer {
        interval: 15 * 60 * 1000
        running: root._remindEnabled
        onTriggered: {
            root.check();
            daily.running = true;
        }
    }

    Timer {
        id: daily
        interval: 24 * 3600 * 1000
        repeat: true
        onTriggered: root.check()
    }
}
