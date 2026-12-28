pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

// Says when title bars or the scrolling overview have no build for the installed Hyprland, and when they're back.
// mainstream-system's rebuild scripts leave the result in /var/lib/<plugin>/status.
Singleton {
    id: root

    // Only the main shell announces; Settings loads the same services.
    property bool enabled: false
    property string statusDir: "/var/lib"

    function check() {
        if (!probe.running) probe.running = true;
    }

    function take(line) {
        const [name, state, version] = line.split(" ");
        if (!(name in root.shownFor)) return;
        if (state === "off") {
            if (root.shownFor[name] !== version) root.announce(name, true, version);
        } else if (root.shownFor[name] !== "") {
            if (state === "loaded") root.announce(name, false, "");
            else if (state === "unwanted") root.remember(name, "");
        }
    }

    function announce(name, off, version) {
        const bars = name === "hyprbars";
        const title = off
            ? (bars ? Translation.tr("Title bars aren't available right now") : Translation.tr("The scrolling overview isn't available right now"))
            : (bars ? Translation.tr("Title bars are working again") : Translation.tr("The scrolling overview is working again"));
        const body = off
            ? (bars ? Translation.tr("They don't work with the new version of Hyprland yet. Mainstream tries again every day, and once they're ready, they'll be back the next time you log in.") : Translation.tr("It doesn't work with the new version of Hyprland yet. Mainstream tries again every day, and once it's ready, it'll be back the next time you log in."))
            : (bars ? Translation.tr("They now work with the new version of Hyprland.") : Translation.tr("It now works with the new version of Hyprland."));
        Quickshell.execDetached(["notify-send", "-a", "Mainstream", "-i", "preferences-desktop", title, body]);
        root.remember(name, version);
    }

    // The Hyprland version each one was last announced as off for, so it's said once per version.
    readonly property var shownFor: ({ hyprbars: noticeState.hyprbars, scrolloverview: noticeState.scrolloverview })
    function remember(name, version) {
        noticeState[name] = version;
        noticeStateFile.writeAdapter();
    }

    // The running Hyprland decides: after an update it keeps the old plugin until the next login.
    Process {
        id: probe
        command: ["bash", "-c", `
            plugins=$(hyprctl plugin list -j) || exit
            for name in hyprbars scrolloverview; do
                if [[ $name == hyprbars && $(head -c 1 "$2" 2>/dev/null) == 0 ]]; then
                    echo "$name unwanted"
                elif [[ $plugins == *'"name": "'$name'"'* ]]; then
                    echo "$name loaded"
                elif grep -qx state=failed "$1/$name/status" 2>/dev/null; then
                    echo "$name off $(sed -n 's/^hyprland_version=//p' "$1/$name/status")"
                fi
            done`, "plugin-notices", root.statusDir,
            `${FileUtils.trimFileProtocol(Directories.config)}/hypr/custom/titlebars.enabled`]
        stdout: SplitParser {
            onRead: line => root.take(line)
        }
    }

    FileView {
        id: noticeStateFile
        path: Directories.pluginNoticesStatePath
        watchChanges: false
        printErrors: false
        JsonAdapter {
            id: noticeState
            property string hyprbars: ""
            property string scrolloverview: ""
        }
    }

    // A failed rebuild is known at login. One that hasn't been tried yet runs five minutes after boot.
    Timer {
        interval: 60 * 1000
        running: root.enabled
        onTriggered: root.check()
    }
    Timer {
        interval: 10 * 60 * 1000
        running: root.enabled
        onTriggered: root.check()
    }
}
