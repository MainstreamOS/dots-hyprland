pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services.core
Singleton {
    id: root

    property int clockSize: 100
    property string error: ""
    property bool themeAvailable: false
    property bool helperAvailable: false
    readonly property bool available: themeAvailable && helperAvailable
    readonly property bool busy: applyDelay.running || writer.running
    property int confirmedSize: 100
    property bool themeInstalled: false
    property bool formatsSupported: false
    readonly property bool formatsAvailable: themeInstalled && formatsSupported
    // Keys whose last write failed, so each page can say so by its own row.
    property var failedFormats: ({})
    property var pendingFormats: ({})

    function readClockSize(text, fallback) {
        let section = "General";
        let value = fallback;
        for (const line of text.split(/\r?\n/)) {
            const header = line.match(/^\s*\[([^\]]+)\]\s*(?:[;#].*)?$/);
            if (header) section = header[1];
            const match = section === "General" ? line.match(/^\s*clockSize\s*=\s*(\d+)\s*$/) : null;
            if (match) value = Math.max(50, Math.min(200, Number(match[1])));
        }
        return value;
    }

    function readSettings() {
        root.themeInstalled = defaults.text().length > 0;
        root.themeAvailable = root.readClockSize(defaults.text(), -1) !== -1;
        if (root.busy) return;
        root.confirmedSize = root.readClockSize(overrides.text(), root.readClockSize(defaults.text(), 100));
        root.clockSize = root.confirmedSize;
    }

    function setClockSize(value) {
        if (!root.available || !Number.isFinite(value)) return;
        const percent = Math.round(Math.max(50, Math.min(200, value)));
        if (percent === root.clockSize && !root.error.length) return;
        root.clockSize = percent;
        root.error = "";
        applyDelay.restart();
    }

    function applyNext() {
        if (writer.running || root.clockSize === root.confirmedSize) return;
        root.error = "";
        writer.sentSize = root.clockSize;
        writer.command = ["pkexec", "/usr/local/bin/sddm-bg-helper", "--clock-size", String(writer.sentSize)];
        writer.running = true;
    }

    // Welcome's first pick is what loads this, so it waits for the checks above.
    onFormatsAvailableChanged: writeNextFormat()

    function setLoginFormat(key, value) {
        root.pendingFormats[key] = String(value);
        root.writeNextFormat();
    }

    // The bar, the lock screen and the login screen share these, so a pick sets them all.
    function pickTimeFormat(value) {
        const edit = value === "hh:mm" ? "s/TIME12\\b/TIME/" : "s/TIME\\b/TIME12/";
        Quickshell.execDetached(["sed", "-i", edit, `${FileUtils.trimFileProtocol(Directories.config)}/hypr/hyprlock.conf`]);
        root.setLoginFormat("clockFormat", value);
        Config.options.time.format = value;
    }

    function pickDateFormat(value) {
        const order = value.replace("ddd, ", "");
        Config.options.time.dateFormat = value;
        Config.options.time.shortDateFormat = order;
        Config.options.time.dateWithYearFormat = `${order}${order[2]}yyyy`;
        root.setLoginFormat("dateFormat", value);
    }

    function writeNextFormat() {
        if (!root.formatsAvailable || formatWriter.running) return;
        const key = Object.keys(root.pendingFormats)[0];
        if (key === undefined) return;
        formatWriter.key = key;
        formatWriter.command = ["pkexec", "/usr/local/bin/sddm-bg-helper", "--login-format", key, root.pendingFormats[key]];
        delete root.pendingFormats[key];
        formatWriter.running = true;
    }

    FileView {
        id: defaults
        path: "/usr/share/sddm/themes/pixie/theme.conf"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: Qt.callLater(root.readSettings)
        onLoadFailed: Qt.callLater(root.readSettings)
    }
    FileView {
        id: overrides
        path: "/usr/share/sddm/themes/pixie/theme.conf.user"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: Qt.callLater(root.readSettings)
        onLoadFailed: Qt.callLater(root.readSettings)
    }
    Process {
        command: ["/usr/local/bin/sddm-bg-helper", "--supports-clock-size"]
        running: true
        onExited: code => root.helperAvailable = code === 0
    }
    Process {
        command: ["/usr/local/bin/sddm-bg-helper", "--supports-login-formats"]
        running: true
        onExited: code => root.formatsSupported = code === 0
    }
    Timer {
        id: applyDelay
        interval: 250
        onTriggered: root.applyNext()
    }
    Process {
        id: writer
        property int sentSize: 100
        onExited: code => {
            if (code === 0) {
                root.confirmedSize = sentSize;
            } else {
                root.error = Translation.tr("Could not update the login clock size.");
                if (root.clockSize === sentSize) root.clockSize = root.confirmedSize;
            }
            if (root.clockSize !== root.confirmedSize && root.clockSize !== sentSize) {
                applyDelay.restart();
            } else {
                overrides.reload();
            }
        }
    }
    Process {
        id: formatWriter
        property string key: ""
        onExited: code => {
            const failed = Object.assign({}, root.failedFormats);
            if (code === 0) delete failed[key];
            else failed[key] = true;
            root.failedFormats = failed;
            root.writeNextFormat();
        }
    }
}
