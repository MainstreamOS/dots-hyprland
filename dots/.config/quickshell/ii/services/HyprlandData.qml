pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

/**
 * Provides access to some Hyprland data not available in Quickshell.Hyprland.
 */
Singleton {
    id: root
    property var windowList: []
    property var addresses: []
    property var windowByAddress: ({})
    property var workspaces: []
    property var workspaceIds: []
    property var workspaceById: ({})
    property var activeWorkspace: null
    property var monitors: []
    property var layers: ({})

    // Convenient stuff

    function isSpecialWorkspace(workspace) {
        if (workspace?.type) return workspace.type === "special";
        if (workspace?.address) return workspace.address.startsWith("special:");
        return (workspace?.id ?? 0) < 0 || workspace?.name?.startsWith("special:") === true;
    }

    function workspaceAddress(workspace) {
        if (workspace?.address) return workspace.address;
        return workspace?.id ? String(workspace.id) : "";
    }

    // Upstream's workspace/toplevel IPC cache can miss an openwindow event
    // when 0.57 sends an address instead of the renamed display label. Use
    // Wayland's fullscreen flag and our JSON membership, not that cache.
    function activeWorkspaceHasFullscreen(monitorName = "") {
        return ToplevelManager.toplevels.values.some(toplevel => {
            if (!toplevel.fullscreen) return false;
            const win = root.clientForToplevel(toplevel);
            const monitor = root.monitors.find(m => m.id === win?.monitor && (!monitorName || m.name === monitorName));
            if (!monitor) return false;
            const active = root.isSpecialWorkspace(monitor.specialWorkspace) ? monitor.specialWorkspace : monitor.activeWorkspace;
            const address = root.workspaceAddress(active);
            return address !== "" && address === root.workspaceAddress(win?.workspace);
        });
    }

    function toplevelsForWorkspace(workspace) {
        return ToplevelManager.toplevels.values.filter(toplevel => {
            const address = `0x${toplevel.HyprlandToplevel?.address}`;
            var win = HyprlandData.windowByAddress[address];
            return win?.workspace?.id === workspace;
        })
    }

    function hyprlandClientsForWorkspace(workspace) {
        return root.windowList.filter(win => win.workspace.id === workspace);
    }

    function clientForToplevel(toplevel) {
        if (!toplevel || !toplevel.HyprlandToplevel) {
            return null;
        }
        const address = `0x${toplevel?.HyprlandToplevel?.address}`;
        return root.windowByAddress[address];
    }

    // Internals
    property bool _pendingClients: false
    property bool _pendingMonitors: false
    property bool _pendingLayers: false
    property bool _pendingWorkspaces: false
    property var _inFlightQueries: []
    property var _fallbackQueries: []
    property string _monitorsText: ""

    function _flushPending() {
        if (batchProc.running || fallbackProc.running) return;
        const queries = [];
        if (root._pendingClients) queries.push("clients");
        if (root._pendingMonitors) queries.push("monitors");
        if (root._pendingLayers) queries.push("layers");
        if (root._pendingWorkspaces) {
            queries.push("workspaces");
            queries.push("activeworkspace");
        }
        if (queries.length === 0) return;
        root._pendingClients = false;
        root._pendingMonitors = false;
        root._pendingLayers = false;
        root._pendingWorkspaces = false;
        root._inFlightQueries = queries;
        batchProc.command = ["hyprctl", "--batch", queries.map(q => `j/${q}`).join(";")];
        batchProc.running = true;
    }

    // Returns false when the text is not JSON, such as "unsafe state" from
    // activeworkspace while no monitor has focus.
    function _applyQueryResult(query, jsonText) {
        let parsed;
        try {
            parsed = JSON.parse(jsonText);
        } catch (e) {
            return false;
        }
        const wantsArray = query !== "layers" && query !== "activeworkspace";
        if (Array.isArray(parsed) !== wantsArray)
            return false;
        if (query === "clients") {
            root.windowList = parsed;
            let tempWinByAddress = {};
            for (let i = 0; i < root.windowList.length; ++i) {
                const win = root.windowList[i];
                tempWinByAddress[win.address] = win;
            }
            root.windowByAddress = tempWinByAddress;
            root.addresses = root.windowList.map(win => win.address);
        } else if (query === "monitors") {
            // Window events refresh monitors too, so skip the reassignment
            // (and every binding on it) when nothing in them changed.
            if (jsonText !== root._monitorsText) {
                root._monitorsText = jsonText;
                root.monitors = parsed;
            }
        } else if (query === "layers") {
            root.layers = parsed;
        } else if (query === "workspaces") {
            // Filter out invalid workspace ids (e.g. lock-screen temp workspace 2147483647 - N)
            root.workspaces = parsed.filter(ws => ws.id >= 1 && ws.id <= 100);
            let tempWorkspaceById = {};
            for (let i = 0; i < root.workspaces.length; ++i) {
                const ws = root.workspaces[i];
                tempWorkspaceById[ws.id] = ws;
            }
            root.workspaceById = tempWorkspaceById;
            root.workspaceIds = root.workspaces.map(ws => ws.id);
        } else if (query === "activeworkspace") {
            root.activeWorkspace = parsed;
        }
        return true;
    }

    function updateWindowList() {
        root._pendingClients = true;
        root._flushPending();
    }

    function updateLayers() {
        root._pendingLayers = true;
        root._flushPending();
    }

    function updateMonitors() {
        root._pendingMonitors = true;
        root._flushPending();
    }

    function updateWorkspaces() {
        root._pendingWorkspaces = true;
        root._flushPending();
    }

    function updateAll() {
        root._pendingClients = true;
        root._pendingMonitors = true;
        root._pendingLayers = true;
        root._pendingWorkspaces = true;
        root._flushPending();
    }

    // For changes Hyprland sends no event about, such as windows moving when
    // a layer's reserved space appears or goes. Shares the event debounce,
    // so a caller never adds a second query to a burst already coming.
    function refreshSoon() {
        root._pendingClients = true;
        root._pendingMonitors = true;
        root._pendingLayers = true;
        root._pendingWorkspaces = true;
        updateAllDebounceTimer.restart();
    }

    function biggestWindowForWorkspace(workspaceId) {
        const windowsInThisWorkspace = HyprlandData.windowList.filter(w => w.workspace.id == workspaceId);
        return windowsInThisWorkspace.reduce((maxWin, win) => {
            const maxArea = (maxWin?.size?.[0] ?? 0) * (maxWin?.size?.[1] ?? 0);
            const winArea = (win?.size?.[0] ?? 0) * (win?.size?.[1] ?? 0);
            return winArea > maxArea ? win : maxWin;
        }, null);
    }

    Component.onCompleted: {
        updateAll();
    }

    // The shell's own space-reserving layers, plus any from other programs.
    function _reservingLayer(namespace) {
        if (!namespace.startsWith("quickshell:"))
            return true;
        return ["quickshell:bar", "quickshell:verticalBar", "quickshell:dynamicIsland",
            "quickshell:dockReservation", "quickshell:sidebarLeft", "quickshell:osk"].includes(namespace);
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            const name = event.name;
            // Ignore events that never mutate clients, monitors, layers, or workspaces.
            if (name === "screencast" || name === "screencastv2"
                || name === "activelayout" || name === "bell"
                || name === "scrolloverview" || name === "submap")
                return;

            // A layer that reserves space changes the monitors' reserved area
            // without any other event. Hover pop-ups and OSDs reserve nothing.
            if (name === "openlayer" || name === "closelayer") {
                if (!root._reservingLayer(String(event.data ?? "")))
                    return;
                root._pendingMonitors = true;
                updateAllDebounceTimer.restart();
                return;
            }

            // Map each event to only the Hyprland JSON queries it can affect,
            // coalesced into a single `hyprctl --batch` invocation after 50ms.
            // Monitors ride along on window events because reserved space and
            // DPMS state change with no event of their own.
            if (name === "windowtitle" || name === "windowtitlev2"
                || name === "activewindow" || name === "activewindowv2"
                || name === "changefloatingmode" || name === "pin"
                || name === "urgent" || name === "togglegroup"
                || name === "moveintogroup" || name === "moveoutofgroup"
                || name === "windowgroup" || name === "lockgroups"
                || name === "ignoregrouplock") {
                root._pendingClients = true;
                root._pendingMonitors = true;
            } else if (name === "openwindow" || name === "closewindow"
                || name === "movewindow" || name === "movewindowv2"
                || name === "fullscreen") {
                root._pendingClients = true;
                root._pendingWorkspaces = true;
                root._pendingMonitors = true;
            } else if (name === "workspace" || name === "workspacev2"
                || name === "focusedmon" || name === "focusedmonv2"
                || name === "activespecial" || name === "activespecialv2"
                || name === "createworkspace" || name === "createworkspacev2"
                || name === "destroyworkspace" || name === "destroyworkspacev2"
                || name === "renameworkspace") {
                root._pendingWorkspaces = true;
                root._pendingMonitors = true;
            } else if (name === "moveworkspace" || name === "moveworkspacev2") {
                root._pendingClients = true;
                root._pendingWorkspaces = true;
                root._pendingMonitors = true;
            } else {
                root._pendingClients = true;
                root._pendingMonitors = true;
                root._pendingLayers = true;
                root._pendingWorkspaces = true;
            }
            updateAllDebounceTimer.restart();
        }
    }

    // Coalesce bursts of Hyprland events into a single batched hyprctl call. A burst
    // is anything within 50ms — beyond that, it's a separate user action
    // and worth re-querying.
    Timer {
        id: updateAllDebounceTimer
        interval: 50
        repeat: false
        onTriggered: root._flushPending()
    }

    // Split concatenated top-level JSON values from `hyprctl --batch` by brace/bracket
    // depth (Hyprland's `j/layers` emits literal `\n\n` inside its JSON body).
    function _splitJsonBatch(text) {
        const docs = [];
        const len = text.length;
        let depth = 0;
        let inString = false;
        let escaped = false;
        let start = -1;
        for (let i = 0; i < len; ++i) {
            const ch = text.charCodeAt(i);
            if (inString) {
                if (escaped) {
                    escaped = false;
                } else if (ch === 92) { // '\'
                    escaped = true;
                } else if (ch === 34) { // '"'
                    inString = false;
                }
                continue;
            }
            if (ch === 34) { // '"'
                inString = true;
                continue;
            }
            if (ch === 123 || ch === 91) { // '{' or '['
                if (depth === 0)
                    start = i;
                depth += 1;
            } else if (ch === 125 || ch === 93) { // '}' or ']'
                depth -= 1;
                if (depth === 0 && start >= 0) {
                    docs.push(text.slice(start, i + 1));
                    start = -1;
                } else if (depth < 0) {
                    depth = 0;
                    start = -1;
                }
            }
        }
        return docs;
    }

    function _hasPending() {
        return root._pendingClients || root._pendingMonitors || root._pendingLayers || root._pendingWorkspaces;
    }

    Process {
        id: batchProc
        stdout: StdioCollector {
            id: batchCollector
            onStreamFinished: {
                const text = batchCollector.text.trim();
                // No output at all means hyprctl reached no compositor, which
                // the single queries would not either.
                if (!text) return;
                const queries = root._inFlightQueries;
                if (queries.length === 1) {
                    root._applyQueryResult(queries[0], text);
                    return;
                }
                // A reply that is not JSON shifts every part after it, so when
                // the parts do not line up, ask for each one on its own.
                const parts = root._splitJsonBatch(text);
                const failed = parts.length !== queries.length ? queries
                    : queries.filter((query, i) => !root._applyQueryResult(query, parts[i]));
                root._fallbackQueries = failed;
            }
        }
        onExited: {
            if (root._fallbackQueries.length > 0)
                root._runFallback();
            else if (root._hasPending())
                root._flushPending();
        }
    }

    function _runFallback() {
        const query = root._fallbackQueries[0];
        root._fallbackQueries = root._fallbackQueries.slice(1);
        fallbackProc.query = query;
        fallbackProc.command = ["hyprctl", "-j", query];
        fallbackProc.running = true;
    }

    Process {
        id: fallbackProc
        property string query: ""
        stdout: StdioCollector {
            id: fallbackCollector
            onStreamFinished: root._applyQueryResult(fallbackProc.query, fallbackCollector.text.trim())
        }
        onExited: {
            if (root._fallbackQueries.length > 0)
                root._runFallback();
            else if (root._hasPending())
                root._flushPending();
        }
    }
}
