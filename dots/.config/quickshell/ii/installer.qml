//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000
//@ pragma Env QT_SCALE_FACTOR=1

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services
import qs.services.network
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.widgets
import "modules/settings/connectivity"

ApplicationWindow {
    id: root
    visible: true
    width: 700
    height: designHeight
    readonly property int designHeight: 800
    minimumWidth: 500
    minimumHeight: 600
    // Deliberately not translated. This string is the window's identity, not
    // a label: the rule that floats the installer matches on it, and the
    // dispatch that centers the window builds a regex from it. Translating it
    // would leave the installer tiled and the centering aimed at nothing, on
    // the live image, with nothing logged to say why.
    title: "Welcome"
    color: Appearance.m3colors.m3surfaceContainerLow

    // What this machine needs plugged in before it can be installed, written by
    // the live session for the Macs whose built-in input or Wi-Fi cannot work
    // there. Empty on every other machine.
    property string macNotice: ""
    FileView {
        path: "/run/mainstream-mac-notice"
        // text() is a call, so it is read here rather than bound: a binding
        // through it would be evaluated once, while the file is still loading,
        // and never again.
        onLoaded: root.macNotice = (text() || "").trim()
    }

    // ── Monitor data ──
    property var monitors: []
    property var pendingChanges: ({})
    // Targets the Lua-config tree introduced in Hyprland 0.55.
    property string monitorsConfPath: `${Quickshell.env("HOME")}/.config/hypr/monitors.lua`
    // Set true when "Start Install" is pressed; the writeProc → reloadProc
    // chain consumes it once the apply has fully landed and then launches
    // Calamares. Keeps the install button behaviour atomic without racing
    // hyprctl reload.
    property bool startInstallQueued: false

    function refreshMonitors() {
        monitorProc.running = true;
    }

    // Re-center on the active screen after a monitor scale apply.
    //
    // Why hyprctl instead of Screen.*: on Hyprland/Wayland the QScreen
    // attached properties don't reliably notify when the compositor changes
    // a per-monitor scale at runtime, so reading Screen.width/height after a
    // reload returns the *previous* logical size. hyprctl monitors -j is the
    // source of truth — pixel width/height + scale give the logical
    // compositor size, and x/y give the monitor origin in the virtual
    // desktop (matters for multi-monitor).
    function recenter() {
        recenterProc.running = false;
        recenterProc.running = true;
    }

    Process {
        id: recenterProc
        command: ["hyprctl", "-j", "--batch",
            "monitors ; getoption plugin:hyprbars:enabled ; getoption plugin:hyprbars:bar_height"]
        // Collected whole. SplitParser with an empty marker hands over each
        // raw pipe read as it arrives, so anything past the first chunk showed
        // up as truncated JSON and was swallowed by the catch below.
        stdout: StdioCollector {
            onStreamFinished: {
                // One JSON document per batched request, blank lines between.
                const parts = this.text.split(/\n{3,}/);
                try {
                    let mons = JSON.parse(parts[0]);
                    if (!mons || mons.length === 0) return;
                    let mon = mons.find(m => m.focused) || mons[0];
                    let scale = mon.scale || 1.0;
                    // Hyprland transforms 1/3/5/7 are 90°/270° rotations.
                    let rot = (mon.transform || 0) % 2 === 1;
                    let pxW = rot ? mon.height : mon.width;
                    let pxH = rot ? mon.width  : mon.height;
                    let logicalW = pxW / scale;
                    let logicalH = pxH / scale;
                    let tx = Math.round(mon.x + (logicalW - root.width)  / 2);
                    let ty = Math.round(mon.y + (logicalH - root.height) / 2);
                    // On a short screen the centered window would start under
                    // the bar: keep it, and its title bar when one is drawn,
                    // inside the area the panels leave free.
                    let titleBar = 0;
                    try {
                        if (JSON.parse(parts[1]).bool)
                            titleBar = JSON.parse(parts[2]).int || 0;
                    } catch (e) {}
                    let res = mon.reserved || [0, 0, 0, 0];
                    // A window taller than that area cannot be placed in it,
                    // so the compositor is asked for the height that fits (a
                    // height set from here is not taken up), and the window
                    // is placed when the resize brings this back round.
                    let fitH = Math.max(root.minimumHeight,
                        Math.min(root.designHeight, Math.floor(logicalH - res[1] - res[3] - titleBar)));
                    // Asked for once per height: a compositor that answers
                    // with another size must not be asked again and again.
                    if (fitH !== root.height && fitH !== root.lastFitHeight) {
                        root.lastFitHeight = fitH;
                        let fitTitle = (root.title || "")
                            .replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
                        fitResizeProc.command = [
                            "hyprctl", "dispatch",
                            `hl.dsp.window.resize({ x = ${root.width}, y = ${fitH}, window = [[title:^${fitTitle}$]] })`
                        ];
                        fitResizeProc.running = false;
                        fitResizeProc.running = true;
                        return;
                    }
                    root.lastFitHeight = fitH;
                    let maxX = mon.x + logicalW - res[2] - root.width;
                    let maxY = mon.y + logicalH - res[3] - root.height;
                    tx = Math.max(mon.x + res[0], Math.min(tx, maxX));
                    ty = Math.max(mon.y + res[1] + titleBar, Math.min(ty, maxY));
                    // Asking for a position it has already asked for is what
                    // turned a resize into a move into another resize, forking
                    // two hyprctl processes each time round. A genuinely new
                    // target is always honored; only a repeat is dropped.
                    if (tx === root.lastRecenterX && ty === root.lastRecenterY)
                        return;
                    root.lastRecenterX = tx;
                    root.lastRecenterY = ty;
                    // Wayland xdg-shell does not allow clients to set their
                    // own x/y after creation — assigning root.x/root.y is a
                    // no-op on Hyprland. Ask the compositor to move us via
                    // a hyprctl dispatch keyed on our title.
                    let titleRegex = (root.title || "")
                        .replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
                    if (!titleRegex) return;
                    // Hyprland 0.55 Lua mode: `hyprctl dispatch <bare-name>`
                    // wraps as `return hl.dispatch(<argv joined>)` and chokes
                    // on legacy hyprlang dispatcher names. Use the Lua-form
                    // hl.dsp.window.move with x/y for pixel-exact positioning
                    // (relative defaults to false → absolute coords).
                    recenterMoveProc.command = [
                        "hyprctl", "dispatch",
                        `hl.dsp.window.move({ x = ${tx}, y = ${ty}, window = [[title:^${titleRegex}$]] })`
                    ];
                    recenterMoveProc.running = false;
                    recenterMoveProc.running = true;
                } catch (e) {
                    console.log("installer: could not read monitors for recenter:", e);
                }
            }
        }
    }

    Process { id: recenterMoveProc; command: [] }
    Process { id: fitResizeProc; command: [] }

    // Where the last move asked for, so the same request is not made twice.
    property int lastRecenterX: -100000
    property int lastRecenterY: -100000
    property int lastFitHeight: -1

    // Debounce — give hyprctl reload a beat to land before we query so we
    // don't read the pre-apply geometry.
    Timer {
        id: recenterTimer
        interval: 220
        repeat: false
        onTriggered: root.recenter()
    }

    // The bar reserves its strip of the screen only once it is up, which at
    // session start is after this window has been placed.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "openlayer" || event.name === "closelayer")
                recenterTimer.restart();
        }
    }

    Screen.onWidthChanged:  recenterTimer.restart()
    Screen.onHeightChanged: recenterTimer.restart()
    onWidthChanged:  recenterTimer.restart()
    onHeightChanged: recenterTimer.restart()

    function parseMode(modeStr) {
        let match = modeStr.match(/^(\d+)x(\d+)@([\d.]+)Hz$/);
        if (!match) return null;
        return {
            width: parseInt(match[1]),
            height: parseInt(match[2]),
            refreshRate: parseFloat(match[3]),
            label: `${match[1]}x${match[2]} @ ${parseFloat(match[3]).toFixed(2)} Hz`
        };
    }

    function snapScale(scale) {
        // Nearest 1/120 — the grid Wayland scales actually land on. Keeps
        // DisplayConfig-written values like 4/3 intact on round-trip.
        return Math.round(scale * 120) / 120;
    }

    // Build one multi-line `hl.monitor({ ... })` block. Mirrors the shape
    // Settings → Display writes from buildMonitorBlock() in DisplayConfig.qml
    // so a file written here can be round-trip-edited by that panel later.
    // Installer-scoped subset (mode / position / scale + transform / vrr /
    // disabled passthrough) — HDR / ICC / bitdepth aren't exposed in the
    // installer UI and stay on Hyprland's auto-detected defaults.
    function buildMonitorBlock(name, m, mon) {
        let snapped = snapScale(m.scale);
        let scale = (Math.round(snapped * 1e6) / 1e6).toString();
        let mode = `${m.width}x${m.height}@${m.refreshRate.toFixed(6)}`;

        let lines = [];
        lines.push(`hl.monitor({`);
        lines.push(`    output = "${name}",`);
        if (mon.disabled) {
            lines.push(`    disabled = true,`);
        } else {
            lines.push(`    mode = "${mode}",`);
            // "auto" lets Hyprland arrange monitors left-to-right in
            // connection order — safer than hardcoding "0x0" for every
            // output, which would stack them on a multi-monitor setup.
            // The user can fine-tune positioning later in Settings → Display.
            lines.push(`    position = "auto",`);
            lines.push(`    scale = "${scale}",`);
            if ((mon.transform ?? 0) !== 0) lines.push(`    transform = ${mon.transform},`);
            if ((mon.vrr ?? 0) !== 0)       lines.push(`    vrr = ${mon.vrr},`);
        }
        lines.push(`})`);
        return lines.join("\n");
    }

    function updatePending(monName, key, value) {
        let p = Object.assign({}, pendingChanges[monName] ?? {});
        p[key] = value;
        pendingChanges[monName] = p;
        pendingChanges = Object.assign({}, pendingChanges);
    }

    function updatePendingBatch(monName, obj) {
        let p = Object.assign({}, pendingChanges[monName] ?? {}, obj);
        pendingChanges[monName] = p;
        pendingChanges = Object.assign({}, pendingChanges);
    }

    function applyMonitorChanges() {
        // Writing from an empty list produces a file with nothing in it, and
        // the reload that follows makes every output fall back to a guessed
        // mode right as the installer hands over. DisplayConfig guards the
        // same way.
        if (root.monitors.length === 0) {
            console.log("installer: no monitors read yet, not writing monitors.lua");
            return false;
        }
        let blocks = [];
        monitors.forEach(mon => {
            let p = pendingChanges[mon.name] ?? {};
            let m = Object.assign({}, mon, p);
            blocks.push(buildMonitorBlock(mon.name, m, mon));
        });
        // Blank line between blocks matches DisplayConfig's output style and
        // keeps the file readable when Settings → Display rewrites it.
        let fileContent = blocks.join("\n\n") + "\n";
        writeProc.command = ["python3", "-c", "import sys; open(sys.argv[1], 'w').write(sys.argv[2])",
                             root.monitorsConfPath, fileContent];
        writeProc.running = false;
        writeProc.running = true;
        return true;
    }

    Process {
        id: monitorProc
        command: ["hyprctl", "monitors", "all", "-j"]
        // Whole-output collector for the same reason as recenterProc: this
        // JSON carries every mode of every output and does not fit one read.
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    let parsed = JSON.parse(this.text);
                    root.monitors = parsed;
                } catch (e) {
                    console.log("installer: could not read the monitor list:", e);
                }
            }
        }
    }

    Process {
        id: writeProc
        onExited: (exitCode) => {
            if (exitCode === 0) {
                reloadProc.running = true;
            } else {
                root.applyFailed(Translation.tr("Could not save the display settings."));
            }
        }
    }

    // The one place that knows how to hand over to the installer.
    function launchInstaller() {
        // The live image's helper sizes the installer window for this screen.
        Quickshell.execDetached(["sh", "-c",
            "[ -x /usr/local/bin/calamares-fit-window ] && /usr/local/bin/calamares-fit-window; exec sudo -E calamares"]);
        Qt.quit();
    }

    // Shown in place of a silent dead button when the apply chain breaks.
    property string applyError: ""
    function applyFailed(message) {
        root.applyError = message;
        root.startInstallQueued = false;
    }

    Process {
        id: reloadProc
        command: ["hyprctl", "reload"]
        onExited: {
            // Nothing below matters once the installer is taking over, and
            // this is the busiest moment of the live session. Re-reading the
            // monitors and re-centering here cost another two or three
            // processes and a full rebuild of the display rows for a window
            // about to close.
            if (root.startInstallQueued) {
                root.startInstallQueued = false;
                root.launchInstaller();
                return;
            }
            Qt.callLater(root.refreshMonitors);
            recenterTimer.restart();
        }
    }

    Component.onCompleted: {
        // A reload triggered by any watched file changing would take this
        // instance down with its in-flight processes, which during the apply
        // chain means the write or the reload disappears and Calamares never
        // starts. settings.qml switches this off for the same reason.
        Quickshell.watchFiles = false;
        refreshMonitors();
        recenterTimer.restart();
    }

    ShownWifiNetworks {
        id: shownNetworks
    }

    // ── Main content ──
    ColumnLayout {
        anchors {
            fill: parent
            margins: root.width > 600 ? 40 : 20
            // The Start Install button floats over this layout; without room
            // reserved for it, it covered the bottom of the Wi-Fi list and
            // took the clicks meant for the last network.
            bottomMargin: (root.width > 600 ? 40 : 20) + 60
        }
        spacing: 0

        // Centered content (no outer scroll)
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                id: contentColumn
                width: Math.min(parent.width, 600)
                anchors {
                    top: parent.top
                    bottom: parent.bottom
                    horizontalCenter: parent.horizontalCenter
                }
                spacing: 20

                // ── Welcome header ──
                StyledText {
                    text: Translation.tr("Welcome")
                    font.pixelSize: 32
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnLayer1
                    Layout.alignment: Qt.AlignHCenter
                }

                    // ── This machine needs something plugged in ──
                    NoticeBox {
                        visible: root.macNotice.length > 0
                        Layout.fillWidth: true
                        materialIcon: "usb"
                        text: root.macNotice
                    }

                    // ── Internet notice ──
                    // As tall as the taller message, so a change of connection during a password prompt cannot
                    // move the Wi-Fi list below.
                    Item {
                        id: internetNotice
                        // Limited counts, as it does for Ethernet: NetworkManager's check can fail on a working network.
                        readonly property bool online: Network.ethernet || Network.wifiStatus === "connected" || Network.wifiStatus === "limited"
                        Layout.fillWidth: true
                        implicitHeight: Math.max(onlineNotice.implicitHeight, offlineNotice.implicitHeight)

                        NoticeBox {
                            id: onlineNotice
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: internetNotice.online
                            materialIcon: "check_circle"
                            text: Translation.tr("Internet connected — you're ready to install.")
                        }
                        NoticeBox {
                            id: offlineNotice
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !internetNotice.online
                            materialIcon: "wifi"
                            text: Translation.tr("An internet connection is required for full installation. Please connect to Wi-Fi below before starting the installer.")
                        }
                    }

                    // ── Display section ──
                    ContentSection {
                        icon: "monitor"
                        title: Translation.tr("Display")
                        // One Apply, because applying has only ever been one
                        // thing: the whole file is rewritten and the
                        // compositor reloaded whichever monitor's button was
                        // pressed. A button per monitor offered a choice that
                        // was never carried out, and on two screens it meant
                        // two reloads and two flashes to do one job.
                        headerExtra: [
                            RippleButton {
                                implicitWidth: applyRow.implicitWidth + 24
                                implicitHeight: 34
                                buttonRadius: Appearance.rounding.full
                                colBackground: Appearance.colors.colPrimary
                                colBackgroundHover: Appearance.colors.colPrimaryHover
                                onClicked: {
                                    root.applyError = "";
                                    root.applyMonitorChanges();
                                }
                                contentItem: RowLayout {
                                    id: applyRow
                                    anchors.centerIn: parent
                                    spacing: 6
                                    MaterialSymbol {
                                        text: "check"
                                        iconSize: 18
                                        color: Appearance.colors.colOnPrimary
                                    }
                                    StyledText {
                                        text: Translation.tr("Apply")
                                        color: Appearance.colors.colOnPrimary
                                    }
                                }
                            }
                        ]

                        Repeater {
                            model: root.monitors

                            delegate: ColumnLayout {
                                id: monDelegate
                                required property var modelData

                                property var mon: modelData
                                property string monName: mon.name
                                property var pending: root.pendingChanges[monName] ?? {}

                                property var modeModel: {
                                    let seen = new Set();
                                    let out = [];
                                    (mon.availableModes || []).forEach(modeStr => {
                                        let m = root.parseMode(modeStr);
                                        if (!m) return;
                                        let key = `${m.width}x${m.height}@${Math.round(m.refreshRate)}`;
                                        if (seen.has(key)) return;
                                        seen.add(key);
                                        out.push(m);
                                    });
                                    out.sort((a, b) => {
                                        let pd = (b.width * b.height) - (a.width * a.height);
                                        return pd !== 0 ? pd : b.refreshRate - a.refreshRate;
                                    });
                                    return out;
                                }

                                Layout.fillWidth: true
                                spacing: 0

                                // Monitor name label (only if multiple monitors)
                                StyledText {
                                    visible: root.monitors.length > 1
                                    text: monDelegate.monName
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colSubtext
                                    Layout.bottomMargin: 4
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: modeScaleColumn.implicitHeight
                                    radius: Appearance.rounding.normal
                                    color: Appearance.colors.colLayer2

                                    ColumnLayout {
                                        id: modeScaleColumn
                                        anchors { left: parent.left; right: parent.right }
                                        spacing: 0

                                        // ── Mode row ──
                                        Item {
                                            id: modeRow
                                            Layout.fillWidth: true
                                            implicitHeight: 44
                                            property bool popupOpen: modePopup.visible

                                            Rectangle {
                                                anchors.fill: parent
                                                topLeftRadius: Appearance.rounding.normal
                                                topRightRadius: Appearance.rounding.normal
                                                color: modeArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
                                                Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                            }

                                            RowLayout {
                                                anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
                                                spacing: 8
                                                StyledText {
                                                    text: Translation.tr("Mode")
                                                    font.pixelSize: Appearance.font.pixelSize.normal
                                                    color: Appearance.colors.colOnLayer2
                                                }
                                                Item { Layout.fillWidth: true }
                                                StyledText {
                                                    text: {
                                                        let p = monDelegate.pending;
                                                        let m = monDelegate.mon;
                                                        return `${p.width ?? m.width}×${p.height ?? m.height} @ ${(p.refreshRate ?? m.refreshRate).toFixed(2)} Hz`;
                                                    }
                                                    font.pixelSize: Appearance.font.pixelSize.small
                                                    color: Appearance.colors.colSubtext
                                                }
                                                MaterialSymbol {
                                                    text: "keyboard_arrow_down"
                                                    iconSize: Appearance.font.pixelSize.larger
                                                    color: Appearance.colors.colSubtext
                                                    rotation: modeRow.popupOpen ? 180 : 0
                                                    Behavior on rotation { NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                                }
                                            }

                                            MouseArea {
                                                id: modeArea
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: modePopup.visible ? modePopup.close() : modePopup.open()
                                            }

                                            Popup {
                                                id: modePopup
                                                y: modeRow.height + 4
                                                width: modeRow.width
                                                padding: 8
                                                enter: Transition { PropertyAnimation { properties: "opacity"; to: 1; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                                                exit:  Transition { PropertyAnimation { properties: "opacity"; to: 0; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                                                background: Item {
                                                    StyledRectangularShadow { target: modeBg }
                                                    Rectangle { id: modeBg; anchors.fill: parent; radius: Appearance.rounding.normal; color: Appearance.m3colors.m3surfaceContainerHigh }
                                                }
                                                contentItem: ListView {
                                                    implicitHeight: Math.min(contentHeight, 300)
                                                    clip: true
                                                    spacing: 2
                                                    model: monDelegate.modeModel
                                                    delegate: Rectangle {
                                                        required property var modelData
                                                        width: ListView.view.width
                                                        height: 36
                                                        radius: Appearance.rounding.small
                                                        property bool isCurrent: {
                                                            let p = monDelegate.pending;
                                                            let m = monDelegate.mon;
                                                            return modelData.width === (p.width ?? m.width) &&
                                                                   modelData.height === (p.height ?? m.height) &&
                                                                   Math.abs(modelData.refreshRate - (p.refreshRate ?? m.refreshRate)) < 0.1;
                                                        }
                                                        color: modeDlgMouse.containsMouse
                                                            ? (isCurrent ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colLayer3Hover)
                                                            : (isCurrent ? Appearance.colors.colSecondaryContainer : "transparent")
                                                        Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                                        StyledText {
                                                            anchors { verticalCenter: parent.verticalCenter; left: parent.left; leftMargin: 12 }
                                                            text: modelData.label
                                                            font.pixelSize: Appearance.font.pixelSize.normal
                                                            color: isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer3
                                                        }
                                                        MouseArea {
                                                            id: modeDlgMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                root.updatePendingBatch(monDelegate.monName, {
                                                                    width: modelData.width,
                                                                    height: modelData.height,
                                                                    refreshRate: modelData.refreshRate,
                                                                });
                                                                modePopup.close();
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

                                        // ── Scale row ──
                                        Item {
                                            id: scaleRow
                                            Layout.fillWidth: true
                                            implicitHeight: 44
                                            property bool popupOpen: scalePopup.visible
                                            property var scaleOptions: [
                                                { label: "100%", value: 1.0   },
                                                { label: "125%", value: 1.25  },
                                                { label: "150%", value: 1.5   },
                                                { label: "167%", value: 5/3   },
                                                { label: "188%", value: 1.875 },
                                                { label: "200%", value: 2.0   },
                                            ]

                                            Rectangle {
                                                anchors.fill: parent
                                                bottomLeftRadius: Appearance.rounding.normal
                                                bottomRightRadius: Appearance.rounding.normal
                                                color: scaleArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
                                                Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                            }

                                            RowLayout {
                                                anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
                                                spacing: 8
                                                StyledText {
                                                    text: Translation.tr("Scale")
                                                    font.pixelSize: Appearance.font.pixelSize.normal
                                                    color: Appearance.colors.colOnLayer2
                                                }
                                                Item { Layout.fillWidth: true }
                                                StyledText {
                                                    text: `${Math.round((monDelegate.pending.scale ?? monDelegate.mon.scale) * 100)}%`
                                                    font.pixelSize: Appearance.font.pixelSize.small
                                                    color: Appearance.colors.colSubtext
                                                }
                                                MaterialSymbol {
                                                    text: "keyboard_arrow_down"
                                                    iconSize: Appearance.font.pixelSize.larger
                                                    color: Appearance.colors.colSubtext
                                                    rotation: scaleRow.popupOpen ? 180 : 0
                                                    Behavior on rotation { NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                                }
                                            }

                                            MouseArea {
                                                id: scaleArea
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: scalePopup.visible ? scalePopup.close() : scalePopup.open()
                                            }

                                            Popup {
                                                id: scalePopup
                                                y: scaleRow.height + 4
                                                width: scaleRow.width
                                                padding: 8
                                                enter: Transition { PropertyAnimation { properties: "opacity"; to: 1; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                                                exit:  Transition { PropertyAnimation { properties: "opacity"; to: 0; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                                                background: Item {
                                                    StyledRectangularShadow { target: scaleBg }
                                                    Rectangle { id: scaleBg; anchors.fill: parent; radius: Appearance.rounding.normal; color: Appearance.m3colors.m3surfaceContainerHigh }
                                                }
                                                contentItem: ListView {
                                                    implicitHeight: contentHeight
                                                    clip: true
                                                    spacing: 2
                                                    model: scaleRow.scaleOptions
                                                    delegate: Rectangle {
                                                        required property var modelData
                                                        width: ListView.view.width
                                                        height: 36
                                                        radius: Appearance.rounding.small
                                                        property bool isCurrent: Math.abs((monDelegate.pending.scale ?? monDelegate.mon.scale) - modelData.value) < 0.001
                                                        color: scaleDlgMouse.containsMouse
                                                            ? (isCurrent ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colLayer3Hover)
                                                            : (isCurrent ? Appearance.colors.colSecondaryContainer : "transparent")
                                                        Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                                        StyledText {
                                                            anchors { verticalCenter: parent.verticalCenter; left: parent.left; leftMargin: 12 }
                                                            text: modelData.label
                                                            font.pixelSize: Appearance.font.pixelSize.normal
                                                            color: isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer3
                                                        }
                                                        MouseArea {
                                                            id: scaleDlgMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                root.updatePending(monDelegate.monName, "scale", modelData.value);
                                                                scalePopup.close();
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── Wi-Fi section ──
                    ContentSection {
                        icon: "wifi"
                        title: "Wi-Fi"

                        headerExtra: [
                            RippleButton {
                                visible: Network.wifiEnabled
                                implicitWidth: 90
                                implicitHeight: 32
                                buttonRadius: Appearance.rounding.full
                                colBackground: Appearance.colors.colLayer2
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                onClicked: Network.rescanWifi()

                                contentItem: RowLayout {
                                    anchors.centerIn: parent
                                    spacing: 4
                                    MaterialSymbol {
                                        text: "refresh"
                                        iconSize: 16
                                        color: Appearance.colors.colOnLayer2
                                    }
                                    StyledText {
                                        text: Translation.tr("Scan")
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnLayer2
                                    }
                                }
                            }
                        ]

                        ConfigRow {
                            ConfigSwitch {
                                text: Translation.tr("Enable Wi-Fi")
                                checked: Network.wifiEnabled
                                onCheckedChanged: if (checked !== Network.wifiEnabled) Network.enableWifi(checked)
                            }
                        }

                        StyledIndeterminateProgressBar {
                            visible: Network.wifiScanning
                            Layout.fillWidth: true
                        }

                        // Connected network
                        ConnectivityWifiItem {
                            visible: Network.wifiEnabled && shownNetworks.active !== null
                            wifiNetwork: shownNetworks.active
                            Layout.fillWidth: true
                        }

                        // Available networks (scrollable, fills remaining space)
                        Rectangle {
                            visible: Network.wifiEnabled && shownNetworks.availableNetworks.length > 0
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 80
                            radius: Appearance.rounding.small
                            color: "transparent"
                            clip: true

                            Flickable {
                                id: wifiFlickable
                                anchors.fill: parent
                                contentHeight: wifiListColumn.implicitHeight
                                clip: true
                                flickableDirection: Flickable.VerticalFlick
                                boundsBehavior: Flickable.StopAtBounds

                                ColumnLayout {
                                    id: wifiListColumn
                                    width: wifiFlickable.width
                                    spacing: 4

                                    Repeater {
                                        model: ScriptModel {
                                            values: shownNetworks.availableNetworks
                                        }

                                        ConnectivityWifiItem {
                                            required property var modelData
                                            wifiNetwork: modelData
                                            Layout.fillWidth: true
                                        }
                                    }
                                }

                                ScrollBar.vertical: ScrollBar {
                                    policy: ScrollBar.AsNeeded
                                }
                            }
                        }

                        // Empty state
                        ColumnLayout {
                            visible: Network.wifiEnabled && shownNetworks.availableNetworks.length === 0 && !Network.wifiScanning && shownNetworks.active === null
                            Layout.fillWidth: true
                            Layout.topMargin: 10
                            Layout.bottomMargin: 10
                            spacing: 8

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: 48
                                implicitHeight: 48
                                radius: 24
                                color: Appearance.colors.colLayer3

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "wifi_find"
                                    iconSize: 24
                                    color: Appearance.colors.colSubtext
                                }
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignHCenter
                                text: Translation.tr("No networks found — click Scan")
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }
                }
            }

    }

    // Whatever went wrong in the apply chain, said out loud. Before this the
    // button simply stopped responding with nothing on screen to explain it.
    Rectangle {
        visible: root.applyError.length > 0
        anchors {
            bottom: parent.bottom
            horizontalCenter: parent.horizontalCenter
            bottomMargin: 80
        }
        z: 11
        implicitWidth: Math.min(applyErrorRow.implicitWidth + 24, root.width - 40)
        implicitHeight: 36
        radius: Appearance.rounding.small
        color: Appearance.m3colors.m3errorContainer
        RowLayout {
            id: applyErrorRow
            anchors.centerIn: parent
            spacing: 6
            MaterialSymbol {
                text: "error"
                iconSize: 18
                color: Appearance.m3colors.m3onErrorContainer
            }
            StyledText {
                text: root.applyError
                color: Appearance.m3colors.m3onErrorContainer
                font.pixelSize: Appearance.font.pixelSize.small
            }
        }
    }

    // ── Start Install button (floating over content) ──
    RippleButton {
        anchors {
            bottom: parent.bottom
            horizontalCenter: parent.horizontalCenter
            bottomMargin: 24
        }
        z: 10
        implicitWidth: 220
        implicitHeight: 48
        buttonRadius: Appearance.rounding.full
        colBackground: Appearance.colors.colPrimary
        colBackgroundHover: Appearance.colors.colPrimaryHover

        onClicked: {
            // Everything pending is written and the compositor reloaded
            // before handing off, so Calamares opens at the chosen scale.
            root.applyError = "";
            root.startInstallQueued = true;
            // The monitor list may not have arrived yet. Rather than write a
            // config built from nothing, go straight to the installer with the
            // display left exactly as the live session set it up.
            if (!root.applyMonitorChanges()) {
                root.startInstallQueued = false;
                root.launchInstaller();
            }
        }

        contentItem: RowLayout {
            anchors.centerIn: parent
            spacing: 8
            MaterialSymbol {
                text: "install_desktop"
                iconSize: 22
                color: Appearance.colors.colOnPrimary
            }
            StyledText {
                text: Translation.tr("Start Install")
                font.pixelSize: Appearance.font.pixelSize.larger
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnPrimary
            }
        }
    }
}
