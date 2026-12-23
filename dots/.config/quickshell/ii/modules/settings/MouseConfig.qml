import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.settings.cards
import qs.modules.common.functions as CF
import "hardware_cache.js" as HardwareCache

ContentPage {
    id: root
    forceWidth: true

    // One scroll direction to pick, drawn as windows with the device beside them.
    // The caption goes in as a child, so a search outlines it rather than the card.
    component ScrollCard: MouseArea {
        id: card
        property bool selected
        property bool natural
        property bool touchpad
        default property alias captionData: cardColumn.data
        readonly property color accent: card.selected ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
        readonly property color deviceFill: card.selected ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18) : Appearance.colors.colLayer3
        readonly property color deviceEdge: card.selected ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        cursorShape: Qt.PointingHandCursor
        implicitHeight: cardColumn.implicitHeight

        ColumnLayout {
            id: cardColumn
            width: parent.width
            spacing: 6
            PreviewChoiceFrame {
                selected: card.selected
                previewHeight: 130
                Item {
                    id: drawing
                    anchors.fill: parent
                    Repeater {
                        model: [[20, 14, 18, 10], [16, 22, 10, 18], [18, 10, 20, 14]]
                        Rectangle {
                            id: pageWindow
                            required property var modelData
                            required property int index
                            x: pageWindow.index * (drawing.width / 4 + 1); y: 0; width: drawing.width / 4 - 2; height: drawing.height
                            radius: 3; color: Appearance.colors.colLayer3
                            border.width: 1; border.color: Appearance.colors.colOutlineVariant
                            Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                                Rectangle { visible: pageWindow.index !== 1; x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                            }
                            Column { x: 4; y: 13; spacing: 3
                                Repeater { model: pageWindow.modelData; Rectangle { required property int modelData; width: modelData; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 } }
                            }
                            Rectangle { visible: pageWindow.index === 2; x: parent.width - 6; y: 9; width: 4; height: parent.height - 9; radius: 2; color: Appearance.colors.colLayer2
                                Rectangle { width: 4; height: 14; radius: 2; y: 2; color: card.accent; opacity: 0.7 }
                            }
                            MaterialSymbol { visible: pageWindow.index === 2; anchors.horizontalCenter: parent.horizontalCenter; y: Math.round(parent.height * 0.42); text: "arrow_upward"; iconSize: 14; color: card.accent; opacity: 0.7 }
                        }
                    }
                    // Mouse: the wheel, with the way to turn it below.
                    Rectangle {
                        visible: !card.touchpad
                        x: drawing.width - 42; y: 2
                        width: 28; height: 52; radius: 14
                        color: card.deviceFill
                        border.width: 1; border.color: card.deviceEdge
                        Rectangle { x: 13; y: 0; width: 1; height: 22; color: Appearance.colors.colOutlineVariant }
                        Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 7; width: 5; height: 14; radius: 3; color: Appearance.colors.colSubtext; opacity: 0.6 }
                    }
                    MaterialSymbol {
                        visible: !card.touchpad
                        x: drawing.width - 36
                        y: 58
                        text: card.natural ? "arrow_downward" : "arrow_upward"; iconSize: 16
                        color: card.accent
                    }
                    // Touchpad: two fingers, with the arrow on the side they move toward.
                    Rectangle {
                        visible: card.touchpad
                        x: drawing.width - 58; y: 2
                        width: 52; height: 50; radius: 6
                        color: card.deviceFill
                        border.width: 1; border.color: card.deviceEdge
                        Rectangle { x: 0; y: parent.height - 13; width: parent.width; height: 1; opacity: 0.35; color: card.deviceEdge }
                        MaterialSymbol { anchors.horizontalCenter: parent.horizontalCenter; y: card.natural ? 24 : 6; text: card.natural ? "arrow_downward" : "arrow_upward"; iconSize: 12; color: card.accent; opacity: 0.8 }
                        Repeater { model: [9, 25]; Rectangle { required property int modelData; x: modelData; y: card.natural ? 8 : 24; width: 10; height: 13; radius: 5; color: card.accent; opacity: 0.75 } }
                    }
                }
            }
        }
    }

    property bool ready:           false
    property bool leftHanded:      false
    property bool accelEnabled:    true
    property bool naturalScroll:   false
    property bool naturalScrollTP: true
    property bool touchpadEnabled: true
    property string touchpadDeviceName: HardwareCache.hasTouchpad() ? HardwareCache.getTouchpad().deviceName : ""
    property bool touchpadInternal: HardwareCache.hasTouchpad() ? HardwareCache.getTouchpad().internal : false
    property bool disableWhileTyping: true
    property bool disableWithMouse: false
    // Temporary UI test override. Remove this property and restore the three
    // visibility bindings below once touchpad-settings testing is complete.
    property bool forceTouchpadSettingsVisible: false
    property real sensitivity:     0.0

    // Targets the Lua-config tree introduced in Hyprland 0.55.
    readonly property string envConf:
        Quickshell.env("HOME") + "/.config/hypr/custom/env.lua"
    readonly property string hyprGeneralConf:
        Quickshell.env("HOME") + "/.config/hypr/hyprland/general.lua"
    // Read by the main shell's TouchpadAutoDisable, which does the switching.
    readonly property string disableWithMouseFlag:
        Quickshell.env("HOME") + "/.config/hypr/custom/touchpad.disableWithMouse"
    // Reads and writes env.lua's input table and the touchpad table inside it.
    readonly property string inputScript: Quickshell.shellPath("scripts/hypr/touchpad_option.py")

    Component.onCompleted: {
        tpNameProc.running = true
        if (!HardwareCache.gesturesSelfHealed()) {
            HardwareCache.markGesturesSelfHealed()
            root.applyGestures(false)
        }
    }

    // The page is kept between visits, and a touchpad may have been connected since.
    onVisibleChanged: if (visible) tpNameProc.running = true

    // A speed change still waiting on its timers goes out now, so leaving the
    // page right after one doesn't lose it.
    Component.onDestruction: {
        if (sensitivityApplyTimer.running) root._evalInput("sensitivity", root.sensitivity.toFixed(2))
        if (sensitivitySaveTimer.running) root._persistInput("sensitivity", root.sensitivity.toFixed(2))
    }

    // ── Touchpad gestures ─────────────────────────────────────────────────────
    // Each slot in Config.options.gestures maps to one hl.gesture() block.
    // Hyprland rejects re-defining a fingers+direction pair ("overshadowed"),
    // so changes rewrite the whole marker-fenced block in hyprland/general.lua
    // and take effect via a full hyprctl reload. gestures.py holds the mapping,
    // which the updater also runs to put the block back after a release
    // replaces general.lua.
    readonly property string gesturesScript: CF.FileUtils.trimFileProtocol(`${Directories.scriptPath}/hyprland/gestures.py`)

    // Exit codes: 0 = rewritten (reload), 1 = marker block missing (surface
    // an error), 2 = file already matches (no-op — lets Component.onCompleted
    // run this as a cheap self-heal after dots updates reset general.lua).
    // Only a change made here reports the error; the self-heal stays quiet.
    // The values go along as arguments: a choice just made may not have
    // reached config.json yet.
    function applyGestures(fromUser) {
        const g = Config.options.gestures
        const cmd = ["python3", "-I", root.gesturesScript, "apply", "--general", root.hyprGeneralConf]
        for (const slot of ["swipe3", "pinch3", "horizontal4", "up4", "down4"])
            cmd.push("--slot", slot + "=" + g[slot])
        if (fromUser) gestureWriter.reportFailure = true
        gestureWriter.command = cmd
        gestureWriter.running = false
        gestureWriter.running = true
    }

    Process {
        id: gestureWriter
        property bool reportFailure: false
        onExited: (exitCode, exitStatus) => {
            // A run stopped for a newer one leaves the report to that one.
            if (exitStatus !== 0) return
            if (exitCode === 0) {
                gestureReload.running = false
                gestureReload.running = true
            } else if (exitCode === 1 && gestureWriter.reportFailure) {
                Quickshell.execDetached(["notify-send",
                    Translation.tr("Gesture settings"),
                    Translation.tr("Couldn't update %1 — its gestures marker block is missing.").arg(root.hyprGeneralConf),
                    "-a", "Shell"])
            }
            gestureWriter.reportFailure = false
        }
    }

    Process {
        id: gestureReload
        command: ["hyprctl", "reload"]
    }

    // Mirrors scripts/hypr/touchpad_option.py scan(): finds the first
    // "<table> = {" block and returns the last assignment to key at depth 1.
    function _scanLuaKey(lines, table, key) {
        const opener = new RegExp("^\\s*" + table + "\\s*=\\s*\\{\\s*(--.*)?$")
        let start = -1
        for (let i = 0; i < lines.length; i++) {
            if (opener.test(lines[i])) {
                start = i
                break
            }
        }
        if (start < 0) return null
        const assignment = new RegExp("(^|[^\\w.])" + key + "\\s*=\\s*([^\\s,;{}]+)", "g")
        let depth = 1
        let found = null
        for (let i = start + 1; i < lines.length; i++) {
            const raw = lines[i]
            const commentIdx = raw.indexOf("--")
            const code = commentIdx >= 0 ? raw.slice(0, commentIdx) : raw
            assignment.lastIndex = 0
            let m
            while ((m = assignment.exec(code)) !== null) {
                const matchPos = m.index + m[1].length
                const before = code.slice(0, matchPos)
                let opens = 0, closes = 0
                for (let k = 0; k < before.length; k++) {
                    if (before[k] === "{") opens++
                    else if (before[k] === "}") closes++
                }
                if (depth + opens - closes === 1)
                    found = m[2]
            }
            for (let k = 0; k < code.length; k++) {
                if (code[k] === "{") depth++
                else if (code[k] === "}") depth--
            }
            if (depth <= 0) break
        }
        return found
    }

    // Reads env.lua once via FileView for both input/touchpad options and
    // the managed touchpad-enable block. Writes wait for root.ready.
    FileView {
        id: envConfFile
        path: root.envConf
        printErrors: false
        onLoaded: {
            const lines = envConfFile.text().split("\n")
            const on = value => value === "true" || value === "1"
            const vSens = root._scanLuaKey(lines, "input", "sensitivity")
            if (vSens !== null) root.sensitivity = parseFloat(vSens) || 0.0
            const vLeft = root._scanLuaKey(lines, "input", "left_handed")
            if (vLeft !== null) root.leftHanded = on(vLeft)
            const vAccel = root._scanLuaKey(lines, "input", "accel_profile")
            if (vAccel !== null) root.accelEnabled = vAccel.replace(/^["']|["']$/g, "") !== "flat"
            const vNat = root._scanLuaKey(lines, "input", "natural_scroll")
            if (vNat !== null) root.naturalScroll = on(vNat)
            const vNatTp = root._scanLuaKey(lines, "touchpad", "natural_scroll")
            if (vNatTp !== null) root.naturalScrollTP = on(vNatTp)
            const vDwt = root._scanLuaKey(lines, "touchpad", "disable_while_typing")
            if (vDwt !== null) root.disableWhileTyping = vDwt !== "false" && vDwt !== "0"

            // If no saved device setting exists, touchpadEnabled remains true.
            let inTpBlock = false
            for (const line of lines) {
                if (line.includes("-- BEGIN touchpad-enable")) inTpBlock = true
                if (inTpBlock) {
                    const m = line.match(/enabled\s*=\s*(true|false)/)
                    if (m) root.touchpadEnabled = m[1] === "true"
                    if (line.includes("-- END touchpad-enable")) inTpBlock = false
                }
            }
            root.ready = true
        }
        onLoadFailed: root.ready = true
    }

    // The touchpad under the name Hyprland gives it, so the per-device enabled
    // setting can be updated. The last answer shows until this one lands, or if it fails.
    Process {
        id: tpNameProc
        command: ["python3", "-I", Quickshell.shellPath("scripts/hypr/touchpad_auto_disable.py"), "touchpads"]
        stdout: StdioCollector { id: tpNameOut }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0 || exitStatus !== 0) return
            let deviceName = ""
            let internal = false
            for (const data of tpNameOut.text.split("\n")) {
                const tab = data.indexOf("\t")
                if (tab < 0) continue
                const name = data.slice(tab + 1).trim()
                if (!name) continue
                if (!deviceName) deviceName = name
                if (data.slice(0, tab) === "internal") internal = true
            }
            HardwareCache.setTouchpad(deviceName, internal)
            root.touchpadDeviceName = deviceName
            root.touchpadInternal = internal
        }
    }

    property bool disableWithMouseLoaded: false
    FileView {
        id: disableWithMouseFile
        path: root.disableWithMouseFlag
        printErrors: false
        onLoaded: {
            root.disableWithMouse = disableWithMouseFile.text().trim() === "1"
            root.disableWithMouseLoaded = true
        }
        onLoadFailed: root.disableWithMouseLoaded = true
    }

    // The Lua form of a value: accel_profile is a word, the rest are switches
    // given as 0 or 1.
    function _luaLiteral(key, value) {
        if (key === "accel_profile") return '"' + value + '"'
        return value === 1 || value === "1" || value === true ? "true" : "false"
    }

    // A drag moves in small steps: the live value goes out at most every
    // 50 ms, and env.lua is written once the slider settles.
    Timer {
        id: sensitivityApplyTimer
        interval: 50
        onTriggered: root._evalInput("sensitivity", root.sensitivity.toFixed(2))
    }
    Timer {
        id: sensitivitySaveTimer
        interval: 300
        onTriggered: root._persistInput("sensitivity", root.sensitivity.toFixed(2))
    }

    function applySensitivity() {
        if (!root.ready) return
        if (!sensitivityApplyTimer.running) sensitivityApplyTimer.start()
        sensitivitySaveTimer.restart()
    }

    // Kept in env.lua's input table. The script adds the line when the table
    // has none, and takes the lock the other writers of the file take.
    function _persistInput(key, luaVal) {
        Quickshell.execDetached(["python3", root.inputScript, "set", root.envConf, "input." + key, luaVal])
    }

    function applyInput(key, value) {
        if (!root.ready) return
        const luaVal = root._luaLiteral(key, value)
        root._evalInput(key, luaVal)
        root._persistInput(key, luaVal)
    }

    // Live apply: Lua mode rejects `hyprctl keyword` ("can't work with
    // non-legacy parsers. Use eval."), so we route through hyprctl eval +
    // hl.config(). Booleans need real Lua keywords (`true`/`false`),
    // numbers stay bare, strings get quoted — _luaLiteral handles all
    // three. The leaf is just the input-table key, no nested colons.
    function _evalInput(key, luaVal) {
        Quickshell.execDetached([
            "hyprctl", "eval",
            'hl.config({ input = { ["' + key + '"] = ' + luaVal + ' } })'
        ])
    }

    // `enabled` is a per-device option, unlike the settings under
    // input.touchpad, so apply it with hl.device() and persist that statement
    // in env.lua for future Hyprland sessions.
    function applyTouchpadEnabled(value) {
        if (!root.ready || !root.touchpadDeviceName) return
        // The name came from hyprctl, but this is the last stop before it sits
        // inside a quoted Lua string — a quote or backslash in it would break
        // out of that string, so such a name is not written at all.
        if (/["\\]/.test(root.touchpadDeviceName)) return
        const stmt = 'hl.device({ name = "' + root.touchpadDeviceName + '", enabled = '
            + (value ? "true" : "false") + ' })'
        // One statement serves both: what eval applies now is byte-for-byte
        // what the block replays next session, so the two cannot drift.
        Quickshell.execDetached(["hyprctl", "eval", stmt])
        Quickshell.execDetached([
            "python3", "-I", Quickshell.shellPath("scripts/hypr/managed_block.py"),
            root.envConf, "touchpad-enable", stmt
        ])
    }

    // A boolean under input.touchpad, applied now and kept in env.lua's
    // touchpad table. The writer adds the line when the table has none, as
    // it does on installs from before the setting was offered.
    function applyTouchpadOption(key, value) {
        if (!root.ready) return
        const luaVal = value ? "true" : "false"
        Quickshell.execDetached([
            "hyprctl", "eval",
            'hl.config({ input = { touchpad = { ' + key + ' = ' + luaVal + ' } } })'
        ])
        Quickshell.execDetached(["python3", root.inputScript, "set", root.envConf, "touchpad." + key, luaVal])
    }

    function applyDisableWithMouse(value) {
        Quickshell.execDetached(["bash", "-c", 'printf "%s" "$1" > "$0"',
            root.disableWithMouseFlag, value ? "1" : "0"])
    }

    // ── General ───────────────────────────────────────────────────────────────
    ContentSection {
        icon: "mouse"
        title: Translation.tr("General")

        ConfigRow {
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Primary Button")
                font.pixelSize: Appearance.font.pixelSize.normal
                color: Appearance.colors.colOnLayer1
            }
            ConfigSelectionArray {
                Layout.fillWidth: false
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 220
                buttonWidth: 110
                spacing: 0
                currentValue: root.leftHanded ? "right" : "left"
                onSelected: val => {
                    root.leftHanded = val === "right"
                    root.applyInput("left_handed", root.leftHanded ? 1 : 0)
                }
                options: [
                    { displayName: Translation.tr("Left"),  icon: "left_click",  value: "left"  },
                    { displayName: Translation.tr("Right"), icon: "right_click", value: "right" },
                ]
            }
        }

        ConfigRow {
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: Translation.tr("Shake to Locate")
                font.pixelSize: Appearance.font.pixelSize.normal
                color: Appearance.colors.colOnLayer1
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("Disabled"),       value: "off" },
                    { displayName: Translation.tr("Magnifier Zoom"),  value: "zoom" },
                    { displayName: Translation.tr("Cursor Grows"),    value: "grow" },
                ]
                currentIndex: {
                    const idx = model.findIndex(item => item.value === Config.options.cursor.shakeMode)
                    return idx !== -1 ? idx : 0
                }
                onActivated: index => {
                    Config.options.cursor.shakeMode = model[index].value
                }
            }
        }
    }

    // ── Mouse ─────────────────────────────────────────────────────────────────
    ContentSection {
        icon: "mouse"
        title: Translation.tr("Mouse")

        ConfigSlider {
            text: Translation.tr("Pointer Speed")
            buttonIcon: "speed"
            stopIndicatorValues: [0]
            from: -1
            to: 1
            value: root.sensitivity
            onMoved: {
                const stepped = Math.round(value * 20) / 20
                if (stepped === root.sensitivity) return
                root.sensitivity = stepped
                root.applySensitivity()
            }
        }

        ConfigResetButton {
            visible: root.sensitivity !== 0
            Layout.leftMargin: 8
            Layout.topMargin: 2
            buttonText: Translation.tr("Reset to default speed")
            onClicked: {
                root.sensitivity = 0
                root.applySensitivity()
            }
        }

        ConfigRow {
            ConfigSwitch {
                Layout.fillWidth: true
                buttonIcon: "trending_flat"
                text: Translation.tr("Mouse Acceleration")
                checked: root.accelEnabled
                animateChanges: root.ready
                acceptsInput: root.ready
                onCheckedChanged: {
                    root.accelEnabled = checked
                    root.applyInput("accel_profile", checked ? "adaptive" : "flat")
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Scroll Direction")
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 16
                rowSpacing: 0
                ScrollCard {
                    selected: !root.naturalScroll
                    onClicked: { root.naturalScroll = false; root.applyInput("natural_scroll", 0) }
                    CardCaption { centered: true; selected: !root.naturalScroll; title: Translation.tr("Traditional"); subtitle: Translation.tr("Scrolling moves the view") }
                }
                ScrollCard {
                    selected: root.naturalScroll
                    natural: true
                    onClicked: { root.naturalScroll = true; root.applyInput("natural_scroll", 1) }
                    CardCaption { centered: true; selected: root.naturalScroll; title: Translation.tr("Natural"); subtitle: Translation.tr("Scrolling moves the content") }
                }
            }
        }
    }

    // ── Touchpad ──────────────────────────────────────────────────────────────
    ContentSection {
        icon: "touch_app"
        title: Translation.tr("Touchpad")

        ConfigRow {
            // A control that flips a device nothing here has is a switch wired
            // to nothing — machines without a touchpad simply do not show it.
            visible: root.forceTouchpadSettingsVisible || root.touchpadDeviceName !== ""
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: Translation.tr("Touchpad")
                font.pixelSize: Appearance.font.pixelSize.normal
                color: Appearance.colors.colOnLayer1
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("Enabled"),  value: true },
                    { displayName: Translation.tr("Disabled"), value: false },
                ]
                currentIndex: {
                    const idx = model.findIndex(item => item.value === root.touchpadEnabled)
                    return idx !== -1 ? idx : 0
                }
                onActivated: index => {
                    const enabled = model[index].value
                    root.touchpadEnabled = enabled
                    root.applyTouchpadEnabled(enabled)
                }
            }
        }

        ConfigRow {
            visible: root.forceTouchpadSettingsVisible || root.touchpadInternal
            ConfigSwitch {
                Layout.fillWidth: true
                buttonIcon: "keyboard"
                text: Translation.tr("Disable While Typing")
                tooltipText: Translation.tr("Ignores the touchpad for a moment after each key press, so a resting palm can't move the pointer")
                checked: root.disableWhileTyping
                animateChanges: root.ready
                acceptsInput: root.ready
                onCheckedChanged: {
                    if (checked === root.disableWhileTyping) return
                    root.disableWhileTyping = checked
                    root.applyTouchpadOption("disable_while_typing", checked)
                }
            }
        }

        ConfigRow {
            visible: root.forceTouchpadSettingsVisible || root.touchpadInternal
            ConfigSwitch {
                Layout.fillWidth: true
                buttonIcon: "mouse"
                text: Translation.tr("Disable While Using an External Mouse")
                tooltipText: Translation.tr("Turns the touchpad off once a USB or Bluetooth mouse is used, and back to the setting above when the mouse is disconnected")
                checked: root.disableWithMouse
                animateChanges: root.disableWithMouseLoaded
                acceptsInput: root.disableWithMouseLoaded
                onCheckedChanged: {
                    if (checked === root.disableWithMouse) return
                    root.disableWithMouse = checked
                    root.applyDisableWithMouse(checked)
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Scroll Direction")
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 16
                rowSpacing: 0
                ScrollCard {
                    selected: !root.naturalScrollTP
                    touchpad: true
                    onClicked: { root.naturalScrollTP = false; root.applyTouchpadOption("natural_scroll", false) }
                    CardCaption { centered: true; selected: !root.naturalScrollTP; title: Translation.tr("Traditional"); subtitle: Translation.tr("Scrolling moves the view") }
                }
                ScrollCard {
                    selected: root.naturalScrollTP
                    natural: true
                    touchpad: true
                    onClicked: { root.naturalScrollTP = true; root.applyTouchpadOption("natural_scroll", true) }
                    CardCaption { centered: true; selected: root.naturalScrollTP; title: Translation.tr("Natural"); subtitle: Translation.tr("Scrolling moves the content") }
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Gestures")
            Layout.topMargin: 20

            component GestureRow: ConfigComboBox {
                id: gestureRow
                property string slot
                comboEnabled: !Config.themeApplyInProgress
                currentIndex: {
                    const idx = gestureRow.model.findIndex(o => o.value === Config.options.gestures[gestureRow.slot])
                    return idx !== -1 ? idx : 0
                }
                onActivated: index => {
                    if (Config.themeApplyInProgress) return
                    Config.options.gestures[gestureRow.slot] = gestureRow.model[index].value
                    root.applyGestures(true)
                }
            }

            GestureRow {
                icon: "swipe"
                text: Translation.tr("Three-finger swipe")
                slot: "swipe3"
                model: [
                    { displayName: Translation.tr("Move window"),       value: "move" },
                    { displayName: Translation.tr("Switch workspaces"), value: "workspace" },
                    { displayName: Translation.tr("Resize window"),     value: "resize" },
                    { displayName: Translation.tr("Do Nothing"),        value: "none" }
                ]
            }
            GestureRow {
                icon: "pinch"
                text: Translation.tr("Three-finger pinch")
                slot: "pinch3"
                model: [
                    { displayName: Translation.tr("Toggle floating"), value: "float" },
                    { displayName: Translation.tr("Fullscreen"),      value: "fullscreen" },
                    { displayName: Translation.tr("Close window"),    value: "close" },
                    { displayName: Translation.tr("Do Nothing"),      value: "none" }
                ]
            }
            GestureRow {
                icon: "swipe_right"
                text: Translation.tr("Four-finger swipe sideways")
                slot: "horizontal4"
                model: [
                    { displayName: Translation.tr("Switch workspaces"), value: "workspace" },
                    { displayName: Translation.tr("Special workspace"), value: "special" },
                    { displayName: Translation.tr("Do Nothing"),        value: "none" }
                ]
            }
            GestureRow {
                icon: "swipe_up"
                text: Translation.tr("Four-finger swipe up")
                slot: "up4"
                model: [
                    { displayName: Translation.tr("Open overview"),     value: "overviewOpen" },
                    { displayName: Translation.tr("Fullscreen"),        value: "fullscreen" },
                    { displayName: Translation.tr("Special workspace"), value: "special" },
                    { displayName: Translation.tr("Do Nothing"),        value: "none" }
                ]
            }
            GestureRow {
                icon: "swipe_down"
                text: Translation.tr("Four-finger swipe down")
                slot: "down4"
                model: [
                    { displayName: Translation.tr("Close overview"), value: "overviewClose" },
                    { displayName: Translation.tr("Close window"),   value: "close" },
                    { displayName: Translation.tr("Do Nothing"),     value: "none" }
                ]
            }
        }
    }
}
