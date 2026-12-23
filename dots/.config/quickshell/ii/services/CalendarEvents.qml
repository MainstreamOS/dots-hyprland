pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.modules.common
import qs.modules.common.functions
import qs.services.settings

/**
 * Calendar events from evolution-data-server — the same calendars GNOME
 * Calendar shows, including online accounts added through Online Accounts.
 * Refreshed when the right sidebar opens, when the bar clock's popup opens
 * (at most once a minute), and every 15 minutes; installs without the
 * calendar bundle just get an empty map (the helper prints []).
 */
Singleton {
    id: root

    property var eventsByDate: ({})
    property bool accountsAppAvailable: false
    readonly property bool syncing: fetchProc.running && _syncMode
    property bool _syncMode: false
    property real _lastFetch: 0

    function keyFor(year, month, day) { // JS 0-based month, like Todo
        return `${year}-${String(month + 1).padStart(2, "0")}-${String(day).padStart(2, "0")}`
    }

    function getEventsForDate(year, month, day) {
        return root.eventsByDate[keyFor(year, month, day)] ?? []
    }

    function _fetch(syncMode) {
        if (fetchProc.running) return
        root._syncMode = syncMode
        root._lastFetch = Date.now()
        fetchProc.running = true
    }

    function refresh() { _fetch(false) }

    // For surfaces that open on hover, so passing the pointer over them doesn't start the helper every time.
    function refreshIfOlderThan(ms) {
        if (Date.now() - root._lastFetch >= ms) refresh()
    }

    function sync() { _fetch(true) }

    Process {
        id: fetchProc
        command: {
            const script = FileUtils.trimFileProtocol(`${Directories.scriptPath}/calendar/eds-events.py`)
            return root._syncMode ? [script, "--sync"] : [script, "--if-unlocked"]
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (this.text || "").trim()
                if (raw.length === 0) return
                try {
                    const list = JSON.parse(raw)
                    const map = {}
                    for (const ev of list) {
                        if (!map[ev.date]) map[ev.date] = []
                        map[ev.date].push(ev)
                    }
                    for (const k in map) {
                        map[k].sort((a, b) => {
                            const ka = a.allDay ? "" : (a.start ?? "")
                            const kb = b.allDay ? "" : (b.start ?? "")
                            return ka < kb ? -1 : ka > kb ? 1 : 0
                        })
                    }
                    root.eventsByDate = map
                } catch (e) {
                    // keep the previous map on parse trouble
                }
            }
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged() {
            if (GlobalStates.sidebarRightOpen) root.refresh()
        }
    }

    Connections {
        target: KeyringStorage
        function onLoadedChanged() {
            if (KeyringStorage.loaded && (Network.online || !startupTimer.running)) {
                startupTimer.stop()
                root.refresh()
            }
        }
    }

    Connections {
        target: Network
        function onOnlineChanged() {
            if (Network.online) {
                startupTimer.stop()
                root.refresh()
            }
        }
    }

    // Fallback for offline sessions so local/cached calendars still load
    // without racing Wi-Fi or a locked login keyring at t = 0s.
    Timer {
        id: startupTimer
        interval: 5000
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        interval: 15 * 60 * 1000
        running: true
        repeat: true
        onTriggered: root.refresh()
    }

    Process {
        id: accountsCheckProc
        command: ["sh", "-c", "command -v gnome-online-accounts-gtk"]
        onExited: (exitCode, exitStatus) => root.accountsAppAvailable = (exitCode === 0)
    }

    Component.onCompleted: {
        if (Network.online)
            refresh()
        else
            startupTimer.start()
        accountsCheckProc.running = true
    }
}
