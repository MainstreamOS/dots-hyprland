pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions

// Settings > Gaming's tearing switch. On/off is a flag file under custom/
// ("1"/"0", absent means on) that general.lua reads on every start and reload.
Singleton {
    id: root

    readonly property string flagPath: `${FileUtils.trimFileProtocol(Directories.config)}/hypr/custom/tearing.enabled`
    readonly property string customConfigPath: `${FileUtils.trimFileProtocol(Directories.config)}/hypr/custom/general.lua`

    property bool enabled: true
    property bool loaded: false
    // general.lua keeps tearing off while a screen is on Intel graphics.
    property bool intelScreen: false
    // An allow_tearing line in custom/general.lua loads later and wins.
    property bool customOverride: false

    function setEnabled(on: bool) {
        if (on === root.enabled)
            return;
        root.enabled = on;
        Quickshell.execDetached(["sh", "-c", 'printf %s "$2" > "$1"; hyprctl reload', "sh", root.flagPath, on ? "1" : "0"]);
    }

    FileView {
        id: flag
        path: root.flagPath
        printErrors: false
        onLoaded: {
            root.enabled = text().trim() !== "0";
            root.loaded = true;
        }
        onLoadFailed: {
            root.enabled = true;
            root.loaded = true;
        }
    }

    FileView {
        id: customConfig
        path: root.customConfigPath
        printErrors: false
        onLoaded: root.customOverride = text().split("\n").some(line => /\ballow_tearing\s*=/.test(line.split("--")[0]))
        onLoadFailed: root.customOverride = false
    }

    // The same test as general.lua's screenOnIntel().
    Process {
        id: intelCheck
        running: true
        command: ["sh", "-c", "for s in /sys/class/drm/card*-*/status; do "
            + "[ \"$(cat \"$s\" 2>/dev/null)\" = connected ] || continue; "
            + "grep -qE '^DRIVER=(i915|xe)$' \"${s%%-*}/device/uevent\" 2>/dev/null && exit 0; "
            + "done; exit 1"]
        onExited: code => root.intelScreen = code === 0
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "configreloaded") {
                flag.reload();
                customConfig.reload();
            }
            if (event.name === "configreloaded" || event.name.startsWith("monitoradded") || event.name.startsWith("monitorremoved")) {
                intelCheck.running = false;
                intelCheck.running = true;
            }
        }
    }
}
