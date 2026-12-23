pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.modules.common
import qs.modules.common.utils

// Hyprland can't read config.json, so the switch is mirrored into hypr/custom/transparency.enabled ("0" off, absent on)
// and pushed live to the opaque window rule and the title bars, without a reload.
Singleton {
    id: root

    readonly property bool wanted: Config.options.appearance.transparency.enable
    // Settings and the Welcome app load this too; only the main shell writes the flag.
    property bool _mirrorEnabled: false
    property alias flagRead: flag.flagRead
    property alias flagOn: flag.flagOn
    property bool writePending: false

    function sync() {
        if (!root._mirrorEnabled || !Config.ready || !root.flagRead || root.flagOn === root.wanted)
            return;
        if (writer.running) {
            root.writePending = true;
            return;
        }
        root.writePending = false;
        const on = root.wanted;
        root.flagOn = on;
        writer.command = ["sh", "-c", 'printf %s "$2" > "$1" && hyprctl eval "$3"', "sh", flag.path, on ? "1" : "0",
            `hl.window_rule({ name = "mainstream-opaque-windows", enabled = ${!on} }) `
            + "if MainstreamApplyPluginConfig then MainstreamApplyPluginConfig() end"];
        writer.running = true;
    }

    onWantedChanged: syncDelay.restart()
    on_MirrorEnabledChanged: syncDelay.restart()
    Connections {
        target: Config
        function onReadyChanged() { syncDelay.restart(); }
    }
    Timer {
        id: syncDelay
        interval: 150
        onTriggered: root.sync()
    }

    Process {
        id: writer
        onExited: {
            if (root.writePending)
                syncDelay.restart();
        }
    }

    HyprFlagFile {
        id: flag
        name: "transparency"
        onLoaded: syncDelay.restart()
        onLoadFailed: syncDelay.restart()
    }

    // A reload reads the flag again, so whatever it found is checked against the switch.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (root._mirrorEnabled && event.name === "configreloaded")
                flag.reload();
        }
    }
}
