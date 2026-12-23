import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.settings.display

ContentSection {
    id: monitorSection

    // A settings-card row that opens a SelectPopup: label on the left, value and chevron on
    // the right. An unavailable row is dimmed and explains why on hover.
    component DropdownRow: Item {
        id: dropdownRow
        property string label
        property string valueText: dropdownPopup.options[dropdownPopup.currentIndex]?.label ?? ""
        property alias options: dropdownPopup.options
        property alias currentIndex: dropdownPopup.currentIndex
        property alias maxVisibleRows: dropdownPopup.maxVisibleRows
        property bool available: true
        property string unavailableText
        property real topRadius: 0
        property real bottomRadius: 0
        signal selected(var modelData, int index)

        Layout.fillWidth: true
        implicitHeight: 44
        opacity: available ? 1.0 : 0.4

        Rectangle {
            anchors.fill: parent
            topLeftRadius: dropdownRow.topRadius
            topRightRadius: dropdownRow.topRadius
            bottomLeftRadius: dropdownRow.bottomRadius
            bottomRightRadius: dropdownRow.bottomRadius
            color: dropdownArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
            Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
        }

        RowLayout {
            anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
            spacing: 8
            StyledText {
                text: dropdownRow.label
                font.pixelSize: Appearance.font.pixelSize.normal
                color: Appearance.colors.colOnLayer2
            }
            Item { Layout.fillWidth: true }
            StyledText {
                text: dropdownRow.valueText
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }
            MaterialSymbol {
                text: "keyboard_arrow_down"
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colSubtext
                rotation: dropdownPopup.visible ? 180 : 0
                Behavior on rotation { NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }
            }
        }

        MouseArea {
            id: dropdownArea
            anchors.fill: parent
            hoverEnabled: true
            enabled: dropdownRow.available
            cursorShape: Qt.PointingHandCursor
            onClicked: dropdownPopup.visible ? dropdownPopup.close() : dropdownPopup.open()
        }

        // The MouseArea is off while unavailable, so hover comes from here.
        HoverHandler { id: dropdownHover }

        Loader {
            anchors.fill: parent
            active: !dropdownRow.available && dropdownRow.unavailableText !== "" && dropdownHover.hovered
            sourceComponent: StyledToolTip {
                extraVisibleCondition: false
                alternativeVisibleCondition: !dropdownRow.available && dropdownRow.unavailableText !== "" && dropdownHover.hovered
                y: (dropdownRow.height - implicitHeight) / 2
                text: dropdownRow.unavailableText
            }
        }

        SelectPopup {
            id: dropdownPopup
            onSelected: (modelData, index) => dropdownRow.selected(modelData, index)
        }
    }

    // SDR or HDR heading inside the Fine Tune card.
    component FineTuneHeader: Item {
        property alias text: fineTuneHeaderText.text
        property bool dimmed: false
        Layout.fillWidth: true
        implicitHeight: visible ? 32 : 0
        clip: true
        opacity: dimmed ? 0.38 : 1.0
        Behavior on opacity { NumberAnimation { duration: 150 } }
        Behavior on implicitHeight { NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

        Rectangle {
            anchors { top: parent.top; left: parent.left; right: parent.right }
            implicitHeight: 1
            color: Appearance.m3colors.m3outlineVariant
            opacity: 0.5
        }
        StyledText {
            id: fineTuneHeaderText
            anchors { left: parent.left; verticalCenter: parent.verticalCenter; leftMargin: 16 }
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colSubtext
        }
    }

    // One Fine Tune slider; modelData is { label, prop, minV, maxV, step, dec }.
    component FineTuneSlider: Item {
        id: fineTuneSlider
        required property var modelData
        property real value
        property bool dimmed: false
        property color accent
        signal edited(real value)

        Layout.fillWidth: true
        implicitHeight: visible ? 44 : 0
        clip: true
        opacity: dimmed ? 0.38 : 1.0
        enabled: !dimmed
        Behavior on opacity { NumberAnimation { duration: 150 } }
        Behavior on implicitHeight { NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

        Rectangle {
            anchors { top: parent.top; left: parent.left; right: parent.right }
            implicitHeight: 1
            color: Appearance.m3colors.m3outlineVariant
            opacity: 0.25
        }
        RowLayout {
            anchors { fill: parent; leftMargin: 24; rightMargin: 16 }
            spacing: 10
            StyledText {
                text: fineTuneSlider.modelData.label
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colOnLayer2
                Layout.minimumWidth: 172
            }
            Slider {
                id: fineSlider
                Layout.fillWidth: true
                from:     fineTuneSlider.modelData.minV
                to:       fineTuneSlider.modelData.maxV
                stepSize: fineTuneSlider.modelData.step
                value: fineTuneSlider.value
                onMoved: fineTuneSlider.edited(value)
                background: Rectangle {
                    x: fineSlider.leftPadding
                    y: fineSlider.topPadding + fineSlider.availableHeight / 2 - height / 2
                    width: fineSlider.availableWidth; height: 3; radius: 2
                    color: Appearance.colors.colLayer3
                    Rectangle {
                        width: fineSlider.visualPosition * parent.width
                        height: parent.height; radius: 2
                        color: fineTuneSlider.accent
                    }
                }
                handle: Rectangle {
                    x: fineSlider.leftPadding + fineSlider.visualPosition * (fineSlider.availableWidth - width)
                    y: fineSlider.topPadding + fineSlider.availableHeight / 2 - height / 2
                    width: 14; height: 14; radius: 7
                    color: fineSlider.pressed ? Qt.lighter(fineTuneSlider.accent, 1.2) : fineTuneSlider.accent
                    Behavior on color { ColorAnimation { duration: 80 } }
                }
            }
            StyledText {
                text: fineTuneSlider.value.toFixed(fineTuneSlider.modelData.dec)
                font.pixelSize: Appearance.font.pixelSize.small
                font.family: "monospace"
                color: Appearance.colors.colSubtext
                horizontalAlignment: Text.AlignRight
                Layout.minimumWidth: 56
            }
        }
    }

    // Horizontal or Vertical Offset row in the Position card.
    component OffsetRow: Item {
        id: offsetRow
        property string label
        property int value
        property int minValue
        property int maxValue
        // A drag writes the mode and both offsets at once, which moves the
        // box's bounds and makes it re-clamp the value it was still showing.
        // That is the box catching up, not the user typing.
        property bool dragging: false
        signal edited(int value)

        Layout.fillWidth: true
        implicitHeight: 44

        RowLayout {
            anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
            spacing: 8
            StyledText {
                text: offsetRow.label
                font.pixelSize: Appearance.font.pixelSize.normal
                color: Appearance.colors.colOnLayer2
            }
            Item { Layout.fillWidth: true }
            ConfigSpinBox {
                id: offsetSpinBox
                // Wide enough for the steppers plus five
                // digits of offset. Below that the middle is
                // squeezed to nothing and the number has
                // nowhere to sit.
                Layout.preferredWidth: 140
                from: offsetRow.minValue
                to: offsetRow.maxValue
                value: offsetRow.value
                onValueChanged: {
                    if (offsetRow.dragging) return;
                    if (value !== offsetRow.value)
                        offsetRow.edited(value);
                }

                // SpinBox severs its declarative `value` binding the
                // moment the user types in it or clicks a stepper, so
                // re-sync the shown number whenever the stored one changes
                // (reset button, or a position-mode switch clamping it).
                Connections {
                    target: offsetRow
                    function onValueChanged() {
                        if (offsetSpinBox.value !== offsetRow.value)
                            offsetSpinBox.value = offsetRow.value;
                    }
                }
            }
            StyledText {
                text: "px"
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }

            MouseArea {
                id: resetOffsetArea
                implicitWidth: 30
                implicitHeight: 30
                cursorShape: Qt.PointingHandCursor
                hoverEnabled: true
                enabled: offsetRow.value !== 0
                onClicked: offsetRow.edited(0)

                Rectangle {
                    anchors.fill: parent
                    radius: Appearance.rounding.small
                    color: resetOffsetArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
                    Behavior on color { ColorAnimation { duration: 150 } }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "restart_alt"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colSubtext
                        opacity: resetOffsetArea.enabled ? 1.0 : 0.35
                        Behavior on opacity { NumberAnimation { duration: 150 } }
                    }

                    StyledToolTip {
                        visible: resetOffsetArea.containsMouse
                        text: Translation.tr("Reset to 0")
                    }
                }
            }
        }
    }

    // Supplied by DisplayConfig's monitor Loader (via setSource initial properties
    // or property assignment). Null-safe defaults keep standalone loading clean.
    property var displayConfigPage: null
    property var modelData: null
    property int index: 0

    // Hold Enabled switch animations off until initial displayConfigPage + modelData
    // bindings have settled so disabled monitors snap to off without animating.
    property bool _switchReady: false
    Component.onCompleted: Qt.callLater(() => {
        if (monitorSection.displayConfigPage && monitorSection.modelData)
            monitorSection._switchReady = true;
    })
    onDisplayConfigPageChanged: {
        if (displayConfigPage && modelData && !_switchReady)
            Qt.callLater(() => monitorSection._switchReady = true);
    }
    onModelDataChanged: {
        if (displayConfigPage && modelData && !_switchReady)
            Qt.callLater(() => monitorSection._switchReady = true);
    }

    readonly property var mon: modelData ?? ({})
    readonly property string monName: mon.name ?? ""
    readonly property var pending: (displayConfigPage && monName)
        ? (displayConfigPage.pendingChanges[monName] ?? ({}))
        : ({})
    readonly property var availableModes: mon.availableModes || []
    readonly property color monColor: {
        const colors = displayConfigPage?.monitorColors;
        if (colors && colors.length > 0)
            return colors[index % colors.length];
        return Appearance.colors.colPrimary;
    }
    readonly property bool showPositionCard: (displayConfigPage?.defaultMonitor ?? "") !== "" &&
                                             monName !== (displayConfigPage?.defaultMonitor ?? "")

    // From capabilitiesProc's driver check. Defaults to true when no
    // caps entry exists (hardware not known to be dangerous) so
    // working features are never incorrectly blocked.
    readonly property bool vrrSupported: {
        let caps = displayConfigPage?.monitorCapabilities?.[monitorSection.monName];
        if (caps) return caps.vrr ?? false;
        return true;
    }
    readonly property bool tenBitSupported: {
        let caps = displayConfigPage?.monitorCapabilities?.[monitorSection.monName];
        if (caps) return caps.tenBit ?? false;
        return true;
    }
    // HDR always runs at 10-bit, so it needs both the panel and the driver.
    readonly property bool hdrSupported: {
        let caps = displayConfigPage?.monitorCapabilities?.[monitorSection.monName];
        if (caps) return (caps.hdr ?? false) && (caps.tenBit ?? false);
        return false;
    }
    readonly property bool iccActive: (pending.iccProfile ?? "") !== ""
    readonly property bool hdrSelected: {
        let cm = pending.colorMode ?? "srgb";
        return cm === "hdr" || cm === "hdredid";
    }
    // An ICC profile wins over HDR when the file is written, and
    // HDR then forces 10-bit.
    readonly property bool hdrInEffect: hdrSelected && !iccActive
    // Pill set: Auto, DCI P3, Adobe RGB and Display P3, plus BT2020
    // when the panel's CTA-861 Colorimetry Data Block lists it and
    // HDR when hdrSupported. A previously-saved
    // mode that's not in the set (e.g. cm = srgb from an older
    // config) is also restored so the picker doesn't silently drop
    // the user's current selection.
    readonly property var supportedColorModes: {
        let caps = displayConfigPage?.monitorCapabilities?.[monitorSection.monName];
        let cur = monitorSection.pending.colorMode ?? "srgb";
        let modes = [
            { key: "auto",  label: Translation.tr("Auto") },
            { key: "dcip3", label: "DCI P3" },
            { key: "adobe", label: "Adobe RGB" },
            { key: "dp3",   label: "Display P3" },
        ];
        // Caps-driven extras, inserted in the order they're listed
        // here (immediately before any HDR pill we append below).
        if (caps?.colorBT2020) modes.push({ key: "wide", label: "BT2020" });
        // Restore a saved mode that's not in the list above so the
        // user's current pill stays selectable. Label is upper-cased
        // so unknown / legacy mode names visually stand out from the
        // curated pill set above.
        let alreadyHave = modes.some(m => m.key === cur);
        if (!alreadyHave && cur !== "hdr" && cur !== "hdredid")
            modes.push({ key: cur, label: cur.toUpperCase() });
        if (monitorSection.hdrSupported)
            modes.push({ key: "hdr", label: "HDR" });
        return modes;
    }

    icon: "tv"
    title: `${mon.name ?? ""}  —  ${mon.make ?? ""} ${mon.model ?? ""}${(displayConfigPage?.defaultMonitor ?? "") === monName && monName !== "" ? ` (${Translation.tr("Default")})` : ""}`

    // Enable / disable + Set Default
    RowLayout {
        Layout.fillWidth: true
        spacing: 6

        ConfigSwitch {
            objectName: "monitorEnabledSwitch"
            buttonIcon: "power_settings_new"
            text: Translation.tr("Enabled")
            animateChanges: monitorSection._switchReady
            checked: monitorSection.pending.enabled ?? true
            onCheckedChanged: {
                if (checked === (monitorSection.pending.enabled ?? true)) return;
                monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "enabled", checked);
            }
        }

        // Set Default button — lights up with monColor when this is the default
        MouseArea {
            id: setDefaultArea
            implicitWidth: 30
            implicitHeight: 30
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            property bool isDefault: (monitorSection.displayConfigPage?.defaultMonitor ?? "") === monitorSection.monName && monitorSection.monName !== ""

            onClicked: monitorSection.displayConfigPage?.setDefaultMonitor(monitorSection.monName)

            Rectangle {
                anchors.fill: parent
                radius: Appearance.rounding.small
                color: setDefaultArea.isDefault
                    ? monitorSection.monColor
                    : (setDefaultArea.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2)
                border.width: setDefaultArea.isDefault ? 0 : 1
                border.color: Appearance.colors.colOutlineVariant
                Behavior on color { ColorAnimation { duration: 150 } }

                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "home"
                    iconSize: Appearance.font.pixelSize.normal
                    color: setDefaultArea.isDefault
                        ? Appearance.colors.colOnPrimary
                        : Appearance.colors.colSubtext
                    Behavior on color { ColorAnimation { duration: 150 } }
                }

                StyledToolTip {
                    visible: setDefaultArea.containsMouse
                    text: setDefaultArea.isDefault
                        ? Translation.tr("This is the default monitor (position 0×0)")
                        : Translation.tr("Set as default monitor")
                }
            }
        }
    }

    // ── Unified settings card ─────────────────────────────────────
    Rectangle {
        id: settingsCard
        Layout.fillWidth: true
        color: Appearance.colors.colLayer2
        radius: Appearance.rounding.normal
        clip: true
        implicitHeight: settingsCardCol.implicitHeight

        ColumnLayout {
            id: settingsCardCol
            anchors { left: parent.left; right: parent.right; top: parent.top }
            spacing: 0

            // ── Row: Mode ──────────────────────────────────────────
            DropdownRow {
                label: Translation.tr("Mode")
                topRadius: Appearance.rounding.normal
                maxVisibleRows: 8

                readonly property int currentWidth: monitorSection.pending.width ?? monitorSection.mon.width ?? 0
                readonly property int currentHeight: monitorSection.pending.height ?? monitorSection.mon.height ?? 0
                readonly property real currentRate: monitorSection.pending.refreshRate ?? monitorSection.mon.refreshRate ?? 0

                readonly property var modeModel: {
                    let seen = new Set();
                    let out = [];
                    monitorSection.availableModes.forEach(modeStr => {
                        let m = monitorSection.displayConfigPage?.parseMode(modeStr);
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

                valueText: `${currentWidth}×${currentHeight} @ ${currentRate.toFixed(2)} Hz`
                options: modeModel
                // The closest rate wins: hyprctl reports a 59.94 Hz mode as 59.93999.
                currentIndex: {
                    let best = -1;
                    let bestDiff = 0.1;
                    modeModel.forEach((o, i) => {
                        if (o.width !== currentWidth || o.height !== currentHeight) return;
                        const diff = Math.abs(o.refreshRate - currentRate);
                        if (diff < bestDiff) {
                            best = i;
                            bestDiff = diff;
                        }
                    });
                    return best;
                }
                onSelected: (modelData, index) => monitorSection.displayConfigPage?.updatePendingBatch(monitorSection.monName, {
                    width: modelData.width,
                    height: modelData.height,
                    refreshRate: modelData.refreshRate,
                })
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

            // ── Row: Scale ─────────────────────────────────────────
            DropdownRow {
                label: Translation.tr("Scale")
                maxVisibleRows: 4

                readonly property real currentScale: monitorSection.pending.scale ?? monitorSection.mon.scale ?? 1

                // Only scales that render pixel-perfectly on this
                // monitor make the list: a scale must be a multiple of
                // 1/120 (Wayland apps receive scales in 120ths) AND
                // divide the mode into whole logical pixels. Each
                // panel shows only its clean steps from this ladder.
                readonly property var scaleOptions: {
                    const w = monitorSection.pending.width  ?? monitorSection.mon.width ?? 0;
                    const h = monitorSection.pending.height ?? monitorSection.mon.height ?? 0;
                    const ladder = [
                        { label: "100%", k: 120 },
                        { label: "107%", k: 128 },
                        { label: "120%", k: 144 },
                        { label: "125%", k: 150 },
                        { label: "133%", k: 160 },
                        { label: "150%", k: 180 },
                        { label: "160%", k: 192 },
                        { label: "167%", k: 200 },
                        { label: "188%", k: 225 },
                        { label: "200%", k: 240 },
                    ];
                    const opts = ladder
                        .filter(o => (w * 120) % o.k === 0 && (h * 120) % o.k === 0)
                        .map(o => ({ label: o.label, value: o.k / 120 }));
                    // Keep a saved scale that's off the ladder selectable on its monitor.
                    const cur = currentScale;
                    if (cur && !opts.some(o => Math.abs(o.value - cur) < 0.006)) {
                        opts.push({ label: `${Math.round(cur * 100)}%`, value: cur });
                        opts.sort((a, b) => a.value - b.value);
                    }
                    return opts;
                }

                valueText: `${Math.round(currentScale * 100)}%`
                options: scaleOptions
                currentIndex: scaleOptions.findIndex(o => Math.abs(o.value - currentScale) < 0.006)
                onSelected: (modelData, index) => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "scale", modelData.value)
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

            // ── Row: Rotation ──────────────────────────────────────
            DropdownRow {
                label: Translation.tr("Orientation")

                readonly property int currentTransform: monitorSection.pending.transform ?? monitorSection.mon.transform ?? 0
                readonly property var rotationOptions: [
                    { label: Translation.tr("Landscape"),          value: 0 },
                    { label: Translation.tr("Portrait"),           value: 1 },
                    { label: Translation.tr("Landscape (Flipped)"), value: 2 },
                    { label: Translation.tr("Portrait (Flipped)"), value: 3 },
                ]

                options: rotationOptions
                currentIndex: rotationOptions.findIndex(o => o.value === currentTransform)
                valueText: currentIndex >= 0 ? rotationOptions[currentIndex].label : Translation.tr("0°")
                onSelected: (modelData, index) => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "transform", modelData.value)
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

            // ── Row: Duplicate screen ─────────────────────────────
            DropdownRow {
                label: Translation.tr("Duplicate screen")
                visible: (monitorSection.displayConfigPage?.monitors?.length ?? 0) > 1

                readonly property string currentMirror: monitorSection.pending.mirror ?? ""
                // A display that already duplicates this one can't be its source as well.
                readonly property var mirrorOptions: {
                    let opts = [{ label: Translation.tr("Off (extend)"), value: "" }];
                    const allMonitors = monitorSection.displayConfigPage?.monitors ?? [];
                    const allPending = monitorSection.displayConfigPage?.pendingChanges ?? ({});
                    for (const other of allMonitors) {
                        if (other.name === monitorSection.monName) continue;
                        const otherMirror = (allPending[other.name]?.mirror) ?? "";
                        opts.push({ label: other.name, value: other.name, enabled: otherMirror !== monitorSection.monName });
                    }
                    return opts;
                }

                options: mirrorOptions
                currentIndex: mirrorOptions.findIndex(o => o.value === currentMirror)
                valueText: currentMirror === "" ? Translation.tr("Off (extend)") : currentMirror
                onSelected: (modelData, index) => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "mirror", modelData.value)
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

            // ── Row: VRR ───────────────────────────────────────────
            DropdownRow {
                label: "VRR"
                available: monitorSection.vrrSupported
                unavailableText: Translation.tr("VRR is not supported by this display or driver.")

                readonly property var vrrOptions: [
                    { label: Translation.tr("Off"),              value: 0 },
                    { label: Translation.tr("Always On"),        value: 1 },
                    { label: Translation.tr("Fullscreen Only"),  value: 2 },
                ]

                options: vrrOptions
                currentIndex: vrrOptions.findIndex(o => o.value === (monitorSection.pending.vrr ?? 0))
                valueText: currentIndex >= 0 ? vrrOptions[currentIndex].label : Translation.tr("Off")
                onSelected: (modelData, index) => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "vrr", modelData.value)
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

            // ── Row: 10-bit ────────────────────────────────────────
            DropdownRow {
                label: "10-bit"
                bottomRadius: Appearance.rounding.normal
                // HDR writes bitdepth = 10 whatever this says, so it shows On and stays put.
                available: monitorSection.tenBitSupported && !monitorSection.hdrInEffect
                unavailableText: !monitorSection.tenBitSupported
                    ? Translation.tr("10-bit color is not supported by this display or driver.")
                    : Translation.tr("HDR always uses 10-bit color, so this stays on while HDR is on.")

                readonly property bool is10bit: monitorSection.hdrInEffect || (monitorSection.pending.bitdepth ?? 8) === 10
                readonly property var tenBitOptions: [
                    { label: Translation.tr("Off"), value: false },
                    { label: Translation.tr("On"),  value: true  },
                ]

                options: tenBitOptions
                currentIndex: tenBitOptions.findIndex(o => o.value === is10bit)
                valueText: is10bit ? Translation.tr("On") : Translation.tr("Off")
                onSelected: (modelData, index) => {
                    if (is10bit === modelData.value) return;
                    monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "bitdepth", modelData.value ? 10 : 8);
                }
            }
        }
    }

    // Position relative to default monitor (lazy-loaded; hidden for the default monitor itself)
    Loader {
        id: positionCardLoader
        Layout.fillWidth: true
        active: monitorSection.showPositionCard
        visible: active
        sourceComponent: ColumnLayout {
            spacing: 4

            Item { implicitHeight: 8 }

            Rectangle {
                id: positionCard
                Layout.fillWidth: true
                color: Appearance.colors.colLayer2
                radius: Appearance.rounding.normal
                clip: true
                implicitHeight: positionCardCol.implicitHeight

                ColumnLayout {
                    id: positionCardCol
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    spacing: 0

                    readonly property var offsetBounds: monitorSection.displayConfigPage?.offsetBoundsFor(monitorSection.pending.positionMode)
                        ?? ({ xMin: 0, xMax: 0, yMin: 0, yMax: 0 })

                    DropdownRow {
                        label: Translation.tr("Position")
                        topRadius: Appearance.rounding.normal
                        bottomRadius: Appearance.rounding.normal

                        readonly property string currentMode: monitorSection.pending.positionMode ?? "auto-center-right"
                        readonly property var positionOptions: [
                            { label: Translation.tr("To Right of Default Display"), value: "auto-center-right" },
                            { label: Translation.tr("To Left of Default Display"),  value: "auto-center-left"  },
                            { label: Translation.tr("Above Default Display"),       value: "auto-center-up"    },
                            { label: Translation.tr("Below Default Display"),       value: "auto-center-down"  },
                        ]

                        options: positionOptions
                        currentIndex: positionOptions.findIndex(o => o.value === currentMode)
                        valueText: currentIndex >= 0 ? positionOptions[currentIndex].label : Translation.tr("To Right of Default")
                        onSelected: (modelData, index) => {
                            if (!monitorSection.displayConfigPage) return;
                            let newMode = modelData.value;
                            let off = monitorSection.displayConfigPage.clampOffset(newMode,
                                monitorSection.pending.offsetX ?? 0,
                                monitorSection.pending.offsetY ?? 0);
                            monitorSection.displayConfigPage.updatePendingBatch(monitorSection.monName, {
                                positionMode: newMode,
                                offsetX: off.x,
                                offsetY: off.y,
                            });
                        }
                    }

                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

                    // Manual nudge applied on top of the auto-centered position
                    // above, say two monitors of different physical height
                    // won't sit flush when centered, so this lets the user shift
                    // one until the bezels line up. Baked into a literal pixel
                    // `position` at Apply time (see buildMonitorBlock) since the
                    // auto-center-* keyword itself carries no offset syntax; the
                    // original mode + offset are preserved in an
                    // `-- ii_position_offset:` comment (same trick as
                    // ii_hdr_mode) so they round-trip correctly next time this
                    // page reads monitors.lua.
                    OffsetRow {
                        label: Translation.tr("Horizontal Offset")
                        value: monitorSection.pending.offsetX ?? 0
                        minValue: positionCardCol.offsetBounds.xMin
                        maxValue: positionCardCol.offsetBounds.xMax
                        dragging: monitorSection.displayConfigPage?.draggingMonitor ?? false
                        onEdited: value => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "offsetX", value)
                    }

                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

                    OffsetRow {
                        label: Translation.tr("Vertical Offset")
                        value: monitorSection.pending.offsetY ?? 0
                        minValue: positionCardCol.offsetBounds.yMin
                        maxValue: positionCardCol.offsetBounds.yMax
                        dragging: monitorSection.displayConfigPage?.draggingMonitor ?? false
                        onEdited: value => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "offsetY", value)
                    }
                }
            }

            // Same visibility as positionCard above, since this note only makes
            // sense once there's a Position/offset section to explain.
            SubtleNoticeBox {
                Layout.fillWidth: true
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                Layout.topMargin: 8
                text: Translation.tr("Offset is capped so a display won't overlap the default display.")
            }
        }
    }

    // ── Color Management card ─────────────────────────────────────
    // Dimmed and disabled while an ICC profile is active: the profile
    // replaces Hyprland's color management, so the cm/HDR/calibration
    // controls here and below would be no-ops.
    Rectangle {
        id: colorMgmtCard
        Layout.fillWidth: true
        Layout.topMargin: 8
        color: Appearance.colors.colLayer2
        radius: Appearance.rounding.normal
        clip: true
        implicitHeight: colorMgmtCol.implicitHeight
        enabled: !monitorSection.iccActive
        opacity: enabled ? 1.0 : 0.38
        Behavior on opacity { NumberAnimation { duration: 150 } }

        ColumnLayout {
            id: colorMgmtCol
            anchors { left: parent.left; right: parent.right; top: parent.top }
            spacing: 0

            // ── Header ────────────────────────────────────────────
            Item {
                Layout.fillWidth: true
                implicitHeight: 44
                RowLayout {
                    anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
                    spacing: 8
                    MaterialSymbol {
                        text: "palette"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer2
                        // Aggressive gap close: the Material Symbols
                        // font's em-box leaves several pixels of
                        // whitespace inside the icon's bounding box,
                        // and tweaking RowLayout.spacing alone wasn't
                        // enough to overcome it. Force the painted
                        // width as the layout slot AND pull the next
                        // item further left with a negative right
                        // margin so the visible glyph ends up flush
                        // against "Color Management".
                        Layout.preferredWidth: paintedWidth
                        Layout.rightMargin: -11
                    }
                    StyledText {
                        text: Translation.tr("Color Management")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer2
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Appearance.m3colors.m3outlineVariant; opacity: 0.5 }

            // ── Color mode pill selector ───────────────────────────
            Item {
                Layout.fillWidth: true
                implicitHeight: 52

                RowLayout {
                    anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
                    spacing: 6

                    Item { Layout.fillWidth: true }

                    Repeater {
                        model: monitorSection.supportedColorModes

                        delegate: MouseArea {
                            id: cmPillArea
                            required property var modelData
                            required property int index
                            property bool isActive: {
                                let cm = monitorSection.pending.colorMode ?? "srgb";
                                // hdredid is a sub-mode of hdr, so the HDR pill stays active
                                if (modelData.key === "hdr") return cm === "hdr" || cm === "hdredid";
                                return cm === modelData.key;
                            }
                            implicitWidth: cmPill.implicitWidth
                            implicitHeight: 30
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true

                            onClicked: {
                                let updates = { colorMode: modelData.key };
                                // HDR forces 10-bit and defaults to "Fullscreen Only" mode —
                                // safer than Always On since it leaves the SDR desktop alone
                                // and only flips into HDR for fullscreen clients that ask
                                // for it (via render:cm_auto_hdr).
                                if (modelData.key === "hdr" || modelData.key === "hdredid") {
                                    updates.bitdepth = 10;
                                    if (!(monitorSection.pending.hdrMode > 0))
                                        updates.hdrMode = 1;
                                } else {
                                    updates.hdrMode = 0;
                                }
                                monitorSection.displayConfigPage?.updatePendingBatch(monitorSection.monName, updates);
                            }

                            Rectangle {
                                id: cmPill
                                anchors.fill: parent
                                implicitWidth: cmPillTxt.implicitWidth + 20
                                radius: Appearance.rounding.full
                                color: cmPillArea.isActive
                                    ? monitorSection.monColor
                                    : (cmPillArea.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2)
                                border.width: cmPillArea.isActive ? 0 : 1
                                border.color: Appearance.colors.colOutlineVariant
                                Behavior on color { ColorAnimation { duration: 100 } }

                                StyledText {
                                    id: cmPillTxt
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: cmPillArea.isActive
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnLayer1
                                }
                            }
                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        }
                    }
                }
            }

            // ── HDR activation dropdown (HDR-capable monitors only) ─
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: Appearance.m3colors.m3outlineVariant
                opacity: 0.5
                visible: monitorSection.hdrSelected
            }

            DropdownRow {
                visible: monitorSection.hdrSelected
                label: Translation.tr("HDR Mode")
                bottomRadius: Appearance.rounding.normal

                readonly property var hdrModeOptions: [
                    { label: Translation.tr("Fullscreen Only"), value: 1 },
                    { label: Translation.tr("Always On"),       value: 2 },
                ]

                options: hdrModeOptions
                currentIndex: hdrModeOptions.findIndex(o => o.value === (monitorSection.pending.hdrMode || 1))
                valueText: currentIndex >= 0 ? hdrModeOptions[currentIndex].label : Translation.tr("Fullscreen Only")
                onSelected: (modelData, index) => monitorSection.displayConfigPage?.updatePendingBatch(monitorSection.monName, {
                    hdrMode: modelData.value,
                    bitdepth: 10,
                })
            }
        }
    }

    // ── Calibrate Monitor for HDR card ───────────────────────────
    // First in the HDR-tuning sequence: visual test patterns
    // catch panel behavior the EDID-seeded defaults can't (ABL,
    // real perceived black floor, sustained-vs-peak luminance).
    // Run this once, then use Fine Tune below for nudges.
    Loader {
        id: calibrateHdrLoader
        Layout.fillWidth: true
        Layout.topMargin: 8
        active: monitorSection.hdrSelected
        visible: active
        sourceComponent: Rectangle {
            color: Appearance.colors.colLayer2
            radius: Appearance.rounding.normal
            clip: true
            implicitHeight: 52
            enabled: !monitorSection.iccActive
            opacity: enabled ? 1.0 : 0.38
            Behavior on opacity { NumberAnimation { duration: 150 } }

            Rectangle {
                anchors.fill: parent
                radius: Appearance.rounding.normal
                color: calibrateArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
                Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
            }

            RowLayout {
                anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
                spacing: 10

                MaterialSymbol {
                    text: "tune"
                    iconSize: Appearance.font.pixelSize.larger
                    color: monitorSection.monColor
                }
                StyledText {
                    text: Translation.tr("Calibrate Monitor for HDR")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer2
                    Layout.fillWidth: true
                }
                MaterialSymbol {
                    text: "chevron_right"
                    iconSize: Appearance.font.pixelSize.larger
                    color: Appearance.colors.colSubtext
                }
            }

            MouseArea {
                id: calibrateArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    hdrCalLoader.active = false;
                    hdrCalLoader.active = true;
                }
            }
        }
    }

    // ── Fine Tune card (separate from Color Management) ──────────
    // Second: numeric nudges to the values produced by Calibrate
    // (or the EDID-seeded defaults if Calibrate hasn't been run).
    // Lazy-loaded when HDR is selected, and its sliders are lazy-loaded
    // when the Fine Tune accordion is expanded.
    Loader {
        id: fineTuneCardLoader
        Layout.fillWidth: true
        Layout.topMargin: 8
        active: monitorSection.hdrSelected
        visible: active
        sourceComponent: Rectangle {
            id: fineTuneCard
            color: Appearance.colors.colLayer2
            radius: Appearance.rounding.normal
            clip: true
            enabled: !monitorSection.iccActive
            opacity: enabled ? 1.0 : 0.38
            Behavior on opacity { NumberAnimation { duration: 150 } }
            implicitHeight: fineTuneCol.implicitHeight

            ColumnLayout {
                id: fineTuneCol
                anchors { left: parent.left; right: parent.right; top: parent.top }
                spacing: 0

                // ── Fine Tune dropdown header ─────────────────────────
                Item {
                    id: fineTuneHeader
                    Layout.fillWidth: true
                    implicitHeight: 44

                    property bool expanded: false

                    Rectangle {
                        anchors.fill: parent
                        topLeftRadius:     Appearance.rounding.normal
                        topRightRadius:    Appearance.rounding.normal
                        bottomLeftRadius:  fineTuneHeader.expanded ? 0 : Appearance.rounding.normal
                        bottomRightRadius: fineTuneHeader.expanded ? 0 : Appearance.rounding.normal
                        color: fineTuneTitleArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
                        Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                    }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
                        spacing: 8
                        MaterialSymbol {
                            text: "sliders"
                            iconSize: Appearance.font.pixelSize.larger
                            color: monitorSection.monColor
                        }
                        StyledText {
                            text: Translation.tr("Fine Tune")
                            font.pixelSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnLayer2
                        }
                        Item { Layout.fillWidth: true }
                        MaterialSymbol {
                            text: "keyboard_arrow_down"
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colSubtext
                            rotation: fineTuneHeader.expanded ? 180 : 0
                            Behavior on rotation { NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                        }
                    }

                    MouseArea {
                        id: fineTuneTitleArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: fineTuneHeader.expanded = !fineTuneHeader.expanded
                    }
                }

                Loader {
                    id: fineTuneSlidersLoader
                    Layout.fillWidth: true
                    active: fineTuneHeader.expanded
                    visible: active
                    sourceComponent: ColumnLayout {
                        spacing: 0

                        // ── Fine-tune: SDR ─────────────────────────────────────
                        // SDR settings only apply with HDR Always On.
                        FineTuneHeader {
                            text: "SDR"
                            dimmed: (monitorSection.pending.hdrMode || 1) === 1
                        }

                        Repeater {
                            model: [
                                { label: Translation.tr("SDR Brightness"),        prop: "sdrBrightness",   minV: 0.5, maxV: 3.0, step: 0.01,  dec: 3 },
                                { label: Translation.tr("SDR Saturation"),        prop: "sdrSaturation",   minV: 0.5, maxV: 2.0, step: 0.01,  dec: 3 },
                                { label: Translation.tr("SDR Minimum Luminance"), prop: "sdrMinLuminance", minV: 0.0, maxV: 0.1, step: 0.001, dec: 4 },
                                { label: Translation.tr("SDR Max Luminance"),     prop: "sdrMaxLuminance", minV: 80,  maxV: 1000, step: 5,     dec: 0 },
                            ]
                            delegate: FineTuneSlider {
                                dimmed: (monitorSection.pending.hdrMode || 1) === 1
                                accent: monitorSection.monColor
                                value: monitorSection.pending[modelData.prop] ?? monitorSection.displayConfigPage?.hdrDefaults?.[modelData.prop] ?? 0
                                onEdited: value => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, modelData.prop, value)
                            }
                        }

                        // ── Fine-tune: HDR ─────────────────────────────────────
                        FineTuneHeader {
                            text: "HDR"
                        }

                        Repeater {
                            model: [
                                { label: Translation.tr("HDR Minimum Luminance"), prop: "minLuminance",    minV: 0.0, maxV: 0.5,  step: 0.001, dec: 4 },
                                { label: Translation.tr("HDR Maximum Luminance"), prop: "maxLuminance",    minV: 100, maxV: 2000, step: 10,    dec: 0 },
                                { label: Translation.tr("HDR Average Luminance"), prop: "maxAvgLuminance", minV: 100, maxV: 1600, step: 10,    dec: 0 },
                            ]
                            delegate: FineTuneSlider {
                                accent: monitorSection.monColor
                                value: monitorSection.pending[modelData.prop] ?? monitorSection.displayConfigPage?.hdrDefaults?.[modelData.prop] ?? 0
                                onEdited: value => monitorSection.displayConfigPage?.updatePending(monitorSection.monName, modelData.prop, value)
                            }
                        }
                    }
                }
            }
        }
    }

    // ── HDR Calibration window loader ─────────────────────────────
    Loader {
        id: hdrCalLoader
        active: false
        source: "../HdrCalibration.qml"
        onLoaded: {
            if (!monitorSection.displayConfigPage) return;
            let p = monitorSection.pending;
            let d = monitorSection.displayConfigPage.hdrDefaults;
            const vals = {
                maxLuminance:    p.maxLuminance    ?? d.maxLuminance,
                maxAvgLuminance: p.maxAvgLuminance ?? d.maxAvgLuminance,
                minLuminance:    p.minLuminance    ?? d.minLuminance,
                sdrMaxLuminance: p.sdrMaxLuminance ?? d.sdrMaxLuminance,
                sdrMinLuminance: p.sdrMinLuminance ?? d.sdrMinLuminance,
                sdrBrightness:   p.sdrBrightness   ?? d.sdrBrightness,
                sdrSaturation:   p.sdrSaturation   ?? d.sdrSaturation,
            };
            item.monitorName        = monitorSection.monName;
            item.fullscreenOnly     = (p.hdrMode || 1) === 1;
            item.valMaxLuminance    = vals.maxLuminance;
            item.valMaxAvgLuminance = vals.maxAvgLuminance;
            item.valMinLuminance    = vals.minLuminance;
            item.valSdrMaxLuminance = vals.sdrMaxLuminance;
            item.valSdrMinLuminance = vals.sdrMinLuminance;
            item.valSdrBrightness   = vals.sdrBrightness;
            item.valSdrSaturation   = vals.sdrSaturation;
            // Pass previous values for review comparison (null if never calibrated)
            let isCal = monitorSection.displayConfigPage.hdrCalibratedMonitors[monitorSection.monName] ?? false;
            item.previousValues = isCal ? vals : null;
            item.done.connect(function(values) {
                if (!monitorSection.displayConfigPage) return;
                monitorSection.displayConfigPage.updatePendingBatch(monitorSection.monName, values);
                // Marks the monitor calibrated, so the next run shows previous values
                let cal = Object.assign({}, monitorSection.displayConfigPage.hdrCalibratedMonitors);
                cal[monitorSection.monName] = true;
                monitorSection.displayConfigPage.hdrCalibratedMonitors = cal;
                // Auto-apply: write to monitors.lua and reload Hyprland.
                // applyAllChanges always serialises every monitor's
                // pendingChanges, so the just-calibrated values land
                // in the file alongside any other in-progress edits.
                monitorSection.displayConfigPage.applyAllChanges();
                hdrCalLoader.active = false;
            });
            item.cancelled.connect(function() { hdrCalLoader.active = false; });
            // The test patterns have to show on the monitor being calibrated.
            const screen = Array.from(Qt.application.screens).find(s => s.name === monitorSection.monName);
            if (screen) item.screen = screen;
            item.showFullScreen();
        }
    }

    // ── ICC Profile card ──────────────────────────────────────────
    // An active profile replaces cm and HDR (see buildMonitorBlock),
    // so the Color Management cards above dim while one is set.
    // Requires Hyprland ≥ 0.55 with USE_ICC=1 (older builds silently
    // ignore the `icc =` directive).
    Rectangle {
        id: iccCard
        Layout.fillWidth: true
        Layout.topMargin: 8
        color: Appearance.colors.colLayer2
        radius: Appearance.rounding.normal
        clip: true
        implicitHeight: iccCardCol.implicitHeight

        ColumnLayout {
            id: iccCardCol
            anchors { left: parent.left; right: parent.right; top: parent.top }
            spacing: 0

            // ── Header row with Import button ─────────────────────
            Item {
                Layout.fillWidth: true
                implicitHeight: 52

                Rectangle {
                    anchors.fill: parent
                    topLeftRadius: Appearance.rounding.normal
                    topRightRadius: Appearance.rounding.normal
                    color: iccImportArea.containsMouse ? Appearance.colors.colLayer3 : "transparent"
                    Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                }

                RowLayout {
                    anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
                    spacing: 10

                    MaterialSymbol {
                        text: "upload_file"
                        iconSize: Appearance.font.pixelSize.larger
                        color: monitorSection.monColor
                    }
                    StyledText {
                        text: Translation.tr("Import ICC Profile")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer2
                    }

                    // Always visible so nobody misses that a profile
                    // takes precedence over the cm/HDR controls above.
                    Rectangle {
                        implicitWidth: iccBadgeTxt.implicitWidth + 14
                        implicitHeight: iccBadgeTxt.implicitHeight + 6
                        radius: height / 2
                        color: Appearance.colors.colLayer3
                        border.width: 1
                        border.color: Appearance.colors.colOutlineVariant
                        StyledText {
                            id: iccBadgeTxt
                            anchors.centerIn: parent
                            text: Translation.tr("Overrides color management")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                        }
                    }

                    Item { Layout.fillWidth: true }

                    MaterialSymbol {
                        text: "chevron_right"
                        iconSize: Appearance.font.pixelSize.larger
                        color: Appearance.colors.colSubtext
                    }
                }

                MouseArea {
                    id: iccImportArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: monitorSection.displayConfigPage?.importIccProfile(monitorSection.monName)
                }
            }

            // ── Profile list ──────────────────────────────────────
            Repeater {
                model: monitorSection.displayConfigPage?.iccProfiles ?? []

                delegate: Item {
                    id: iccProfileRow
                    required property var modelData
                    required property int index

                    property bool isActive: monitorSection.pending.iccProfile === modelData.path
                    property bool isLast: index === (monitorSection.displayConfigPage?.iccProfiles?.length ?? 0) - 1

                    Layout.fillWidth: true
                    implicitHeight: 40

                    // Delete confirmation state
                    property bool confirmingDelete: false

                    Rectangle {
                        anchors.fill: parent
                        topLeftRadius: 0
                        topRightRadius: 0
                        bottomLeftRadius: iccProfileRow.isLast ? Appearance.rounding.normal : 0
                        bottomRightRadius: iccProfileRow.isLast ? Appearance.rounding.normal : 0
                        color: iccRowHover.containsMouse && !iccProfileRow.confirmingDelete
                            ? Appearance.colors.colLayer3 : "transparent"
                        Behavior on color { ColorAnimation { duration: 100 } }
                    }

                    Rectangle {
                        anchors { left: parent.left; right: parent.right; top: parent.top }
                        implicitHeight: 1
                        color: Appearance.m3colors.m3outlineVariant
                        opacity: 0.5
                    }

                    // Clicking anywhere in the row toggles the radio. Declared
                    // before the rows so the delete and confirm buttons sit on top.
                    MouseArea {
                        id: iccRowHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: !iccProfileRow.confirmingDelete
                        onClicked: monitorSection.displayConfigPage?.updatePending(monitorSection.monName, "iccProfile", iccProfileRow.isActive ? "" : iccProfileRow.modelData.path)
                    }

                    // Normal row content
                    RowLayout {
                        anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
                        spacing: 8
                        visible: !iccProfileRow.confirmingDelete

                        // Radio indicator
                        Item {
                            implicitWidth: 20
                            implicitHeight: 20
                            Rectangle {
                                anchors.centerIn: parent
                                width: 16; height: 16
                                radius: 8
                                color: "transparent"
                                border.width: 2
                                border.color: iccProfileRow.isActive
                                    ? monitorSection.monColor
                                    : Appearance.colors.colOutlineVariant
                                Behavior on border.color { ColorAnimation { duration: 100 } }
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 8; height: 8
                                    radius: 4
                                    color: monitorSection.monColor
                                    visible: iccProfileRow.isActive
                                }
                            }
                        }

                        // Profile name + (optional) source-monitor tag.
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: nameTxt.implicitHeight
                            RowLayout {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8
                                StyledText {
                                    id: nameTxt
                                    text: iccProfileRow.modelData.name
                                    font.pixelSize: Appearance.font.pixelSize.normal
                                    color: iccProfileRow.isActive
                                        ? monitorSection.monColor
                                        : Appearance.colors.colOnLayer2
                                }
                                // Tag showing which monitor this profile was
                                // imported for. Lets the user tell at a glance
                                // when the same display library lists profiles
                                // earmarked for different physical panels.
                                StyledText {
                                    visible: (iccProfileRow.modelData.importedFor ?? "") !== ""
                                    text: `· ${iccProfileRow.modelData.importedFor}`
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colSubtext
                                }
                            }
                        }

                        // Delete button
                        MouseArea {
                            implicitWidth: 22
                            implicitHeight: 22
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: iccProfileRow.confirmingDelete = true
                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "remove"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }

                    // Confirmation row
                    RowLayout {
                        anchors { fill: parent; leftMargin: 16; rightMargin: 12 }
                        spacing: 8
                        visible: iccProfileRow.confirmingDelete

                        MaterialSymbol {
                            text: "warning"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.m3colors.m3error
                        }
                        StyledText {
                            text: Translation.tr("Delete \"%1\"?").arg(iccProfileRow.modelData?.name ?? "")
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnLayer2
                            Layout.fillWidth: true
                        }
                        // Confirm delete
                        MouseArea {
                            implicitWidth: 52
                            implicitHeight: 24
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                monitorSection.displayConfigPage?.deleteIccProfile(iccProfileRow.modelData.path);
                                iccProfileRow.confirmingDelete = false;
                            }
                            Rectangle {
                                anchors.fill: parent
                                radius: Appearance.rounding.small
                                color: Appearance.m3colors.m3error
                                StyledText {
                                    anchors.centerIn: parent
                                    text: Translation.tr("Delete")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.m3colors.m3onError
                                }
                            }
                        }
                        // Cancel
                        MouseArea {
                            implicitWidth: 52
                            implicitHeight: 24
                            cursorShape: Qt.PointingHandCursor
                            onClicked: iccProfileRow.confirmingDelete = false
                            Rectangle {
                                anchors.fill: parent
                                radius: Appearance.rounding.small
                                color: Appearance.colors.colLayer3
                                border.width: 1
                                border.color: Appearance.colors.colOutlineVariant
                                StyledText {
                                    anchors.centerIn: parent
                                    text: Translation.tr("Cancel")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnLayer2
                                }
                            }
                        }
                    }
                }
            }

            // Empty state
            Item {
                Layout.fillWidth: true
                implicitHeight: 40
                visible: (monitorSection.displayConfigPage?.iccProfiles?.length ?? 0) === 0

                Rectangle {
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    implicitHeight: 1
                    color: Appearance.m3colors.m3outlineVariant
                    opacity: 0.5
                }
                StyledText {
                    anchors.centerIn: parent
                    text: Translation.tr("No profiles imported")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                }
            }
        }
    }

    Loader {
        id: wsSubsectionLoader
        Layout.fillWidth: true
        active: (monitorSection.displayConfigPage?.monitors?.length ?? 0) > 1
        visible: active
        sourceComponent: ContentSubsection {
            id: wsSubsection
            title: Translation.tr("Custom Workspaces")
            tooltip: Translation.tr("Assign workspaces to this monitor")

            // How many 10-workspace rows this monitor currently shows
            property int rowCount: monitorSection.displayConfigPage?.wsRowCounts?.[monitorSection.monName] ?? 1

            function setRowCount(n) {
                if (!monitorSection.displayConfigPage) return;
                let rc = Object.assign({}, monitorSection.displayConfigPage.wsRowCounts);
                rc[monitorSection.monName] = Math.max(1, n);
                monitorSection.displayConfigPage.wsRowCounts = rc;
            }

            // Clear workspace assignments for a range when a row is removed
            function clearRowAssignments(rowIndex) {
                if (!monitorSection.displayConfigPage) return;
                let a = Object.assign({}, monitorSection.displayConfigPage.workspaceAssignments);
                let start = rowIndex * 10 + 1;
                let end   = rowIndex * 10 + 10;
                for (let ws = start; ws <= end; ws++) {
                    if (a[ws] === monitorSection.monName) delete a[ws];
                }
                monitorSection.displayConfigPage.workspaceAssignments = a;
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                // Dynamic workspace rows — row 0 shares its line with the Custom pill
                Repeater {
                    model: wsSubsection.rowCount

                    delegate: RowLayout {
                        id: wsRow
                        required property int index
                        Layout.fillWidth: true
                        spacing: 4

                        property int rowIndex: index
                        property bool isLastRow: rowIndex === wsSubsection.rowCount - 1

                        // Custom mode toggle — only shown on the first row, inline with pills
                        MouseArea {
                            visible: wsRow.rowIndex === 0
                            implicitWidth: customPill.implicitWidth
                            implicitHeight: 26
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: {
                                if (!monitorSection.displayConfigPage) return;
                                if (monitorSection.displayConfigPage.wsBindingMode === "custom") {
                                    monitorSection.displayConfigPage.wsBindingMode = "default";
                                    monitorSection.displayConfigPage.clearAllAssignments();
                                } else {
                                    monitorSection.displayConfigPage.wsBindingMode = "custom";
                                }
                            }
                            readonly property bool active: (monitorSection.displayConfigPage?.wsBindingMode ?? "default") === "custom"

                            Rectangle {
                                id: customPill
                                anchors.fill: parent
                                implicitWidth: customPillTxt.implicitWidth + 16
                                radius: Appearance.rounding.small
                                color: parent.active
                                    ? Appearance.colors.colPrimary
                                    : (parent.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2)
                                border.width: parent.active ? 0 : 1
                                border.color: Appearance.colors.colOutlineVariant
                                Behavior on color { ColorAnimation { duration: 100 } }

                                StyledText {
                                    id: customPillTxt
                                    anchors.centerIn: parent
                                    // Reflects the active state: "Enabled" when custom-mode
                                    // is on (pill is filled), "Enable" when it's off (pill
                                    // is the click-to-activate affordance).
                                    text: parent.parent.active
                                        ? Translation.tr("Enabled")
                                        : Translation.tr("Enable")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: parent.parent.active
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnLayer1
                                }
                            }
                        }

                        // 10 numbered pills for this row
                        Repeater {
                            model: 10
                            delegate: MouseArea {
                                id: wsPillArea
                                required property int index
                                property int wsNum: wsRow.rowIndex * 10 + index + 1
                                property bool assigned: (monitorSection.displayConfigPage?.workspaceAssignments?.[wsNum] ?? "") === monitorSection.monName
                                property string assignedTo: monitorSection.displayConfigPage?.workspaceAssignments?.[wsNum] ?? ""
                                property bool takenByOther: assignedTo !== "" && assignedTo !== monitorSection.monName
                                property bool isCustom: (monitorSection.displayConfigPage?.wsBindingMode ?? "default") === "custom"

                                implicitWidth: wsPill.implicitWidth
                                implicitHeight: 26
                                cursorShape: isCustom ? Qt.PointingHandCursor : Qt.ArrowCursor
                                enabled: isCustom

                                onClicked: monitorSection.displayConfigPage?.assignWorkspace(wsNum, monitorSection.monName)

                                Rectangle {
                                    id: wsPill
                                    anchors.fill: parent
                                    implicitWidth: Math.max(26, wsPillTxt.implicitWidth + 12)
                                    radius: Appearance.rounding.small
                                    color: {
                                        if (!wsPillArea.isCustom) return Appearance.colors.colLayer2;
                                        if (wsPillArea.assigned) return monitorSection.monColor;
                                        if (wsPillArea.takenByOther) return Appearance.colors.colLayer2;
                                        return wsPillArea.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2;
                                    }
                                    border.width: wsPillArea.assigned ? 0 : 1
                                    border.color: Appearance.colors.colOutlineVariant
                                    opacity: {
                                        if (!wsPillArea.isCustom) return 0.35;
                                        if (wsPillArea.takenByOther) return 0.35;
                                        return 1.0;
                                    }
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                    Behavior on opacity { NumberAnimation { duration: 150 } }

                                    StyledText {
                                        id: wsPillTxt
                                        anchors.centerIn: parent
                                        text: String(wsPillArea.wsNum)
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: wsPillArea.assigned
                                            ? Appearance.colors.colOnPrimary
                                            : Appearance.colors.colOnLayer1
                                    }
                                }
                            }
                        }

                        // Remove row button — shown on every row after the first
                        MouseArea {
                            visible: wsRow.isLastRow && wsRow.rowIndex > 0
                            implicitWidth: 26
                            implicitHeight: 26
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: {
                                wsSubsection.clearRowAssignments(wsRow.rowIndex);
                                wsSubsection.setRowCount(wsSubsection.rowCount - 1);
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: Appearance.rounding.small
                                color: parent.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2
                                border.width: 1
                                border.color: Appearance.colors.colOutlineVariant
                                Behavior on color { ColorAnimation { duration: 100 } }

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "remove"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer2
                                }
                            }
                        }

                        // Add row button — only shown on the last row
                        MouseArea {
                            visible: wsRow.isLastRow
                            implicitWidth: 26
                            implicitHeight: 26
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: wsSubsection.setRowCount(wsSubsection.rowCount + 1)

                            Rectangle {
                                anchors.fill: parent
                                radius: Appearance.rounding.small
                                color: parent.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2
                                border.width: 1
                                border.color: Appearance.colors.colOutlineVariant
                                Behavior on color { ColorAnimation { duration: 100 } }

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "add"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer2
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
