import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import qs.modules.common
import qs.services

QuickToggleModel {
    id: root
    name: Translation.tr("Game mode")
    icon: "gamepad"
    tooltipText: Translation.tr("Game mode")

    // Written to the shell's overrides file, which Hyprland loads at every
    // start and reload, so Game mode stays on through both.
    readonly property var hyprlandSettings: ({
        "animations:enabled": 0,
        "decoration:shadow:enabled": 0,
        "decoration:blur:enabled": 0,
        "decoration:dim_inactive": 0,
        "general:gaps_in": 0,
        "general:gaps_out": 0,
        "general:border_size": 1,
        "decoration:rounding": 0
    })
    // Tearing is reset but never set: general.lua keeps it off on Intel, where
    // it freezes fullscreen games, and a value left in the file would win.
    readonly property list<string> resetKeys: Object.keys(hyprlandSettings).concat(["general:allow_tearing"])

    // Read from that file rather than from the live option, which Settings >
    // Decorations can also turn off.
    property bool applied: false
    property bool pending: false
    property bool pendingValue: false
    toggled: pending ? pendingValue : applied

    mainAction: () => {
        const on = !root.toggled;
        root.pendingValue = on;
        root.pending = true;
        pendingTimeout.restart();
        if (on) {
            HyprlandConfig.setMany(root.hyprlandSettings);
            root.raisePowerProfile();
        } else {
            HyprlandConfig.resetMany(root.resetKeys);
            root.restorePowerProfile();
        }
    }

    function raisePowerProfile() {
        if (!PowerProfiles.hasPerformanceProfile || PowerProfiles.profile === PowerProfile.Performance)
            return;
        Persistent.states.gameMode.previousPowerProfile = PowerProfiles.profile;
        PowerProfiles.profile = PowerProfile.Performance;
    }

    function restorePowerProfile() {
        const previous = Persistent.states.gameMode.previousPowerProfile;
        Persistent.states.gameMode.previousPowerProfile = -1;
        // A profile picked by hand while Game mode was on stays.
        if (previous >= 0 && PowerProfiles.profile === PowerProfile.Performance)
            PowerProfiles.profile = previous;
    }

    FileView {
        id: overrides
        path: HyprlandConfig.shellOverridesPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        // An earlier write or an unrelated reload can land first; the switch
        // keeps showing the click until the file agrees or the timeout passes.
        onLoaded: {
            root.applied = /^hl\.config\(\{animations=\{enabled=0\}\}\)\s*$/m.test(text());
            if (root.applied === root.pendingValue)
                root.pending = false;
        }
        onLoadFailed: {
            root.applied = false;
            if (!root.pendingValue)
                root.pending = false;
        }
    }

    // Every overrides edit ends in a reload, which also covers a write the
    // file watch missed.
    Connections {
        target: HyprlandConfig
        function onReloaded() {
            overrides.reload();
        }
    }

    Timer {
        id: pendingTimeout
        interval: 3000
        onTriggered: root.pending = false
    }
}
