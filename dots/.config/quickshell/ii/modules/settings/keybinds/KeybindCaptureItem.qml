pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import "capture-state.js" as CaptureState

/**
 * Focusable surface for capturing a key chord or mouse button.
 *
 * Activates the Hyprland submap hyprland.lua defines (`qs_keybind_record`) while capturing
 * so existing binds don't fire. Emits `chordCaptured(mods, key, isMouse)`
 * on a real key press; emits `cancelled()` on Escape or focus loss.
 *
 * Mouse mode swaps in a MouseArea overlay that captures clicks instead.
 */
FocusScope {
    id: root

    property bool capturing: false
    property bool mouseMode: false
    property string submapName: "qs_keybind_record"

    signal chordCaptured(var mods, string key, bool isMouse)
    signal cancelled()

    implicitWidth: 200
    implicitHeight: 80

    // The capture submap holds only a pass-through Escape, so bound keys and
    // clicks reach this item. Lua-mode hyprctl dispatch takes hl.dsp forms.
    function start() {
        if (capturing) return
        capturing = true
        CaptureState.setCapturing(true)
        forceActiveFocus()
        Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.submap("' + submapName + '")'])
    }

    function stop() {
        if (!capturing) return
        capturing = false
        CaptureState.setCapturing(false)
        Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.submap("reset")'])
    }

    onCapturingChanged: if (!capturing) focus = false
    Component.onDestruction: stop()

    // Map a Qt event into (mods[], hyprlandKeyName).
    function _qtModsToHypr(qtMods) {
        const out = []
        if (qtMods & Qt.MetaModifier)    out.push("SUPER")
        if (qtMods & Qt.ControlModifier) out.push("CTRL")
        if (qtMods & Qt.AltModifier)     out.push("ALT")
        if (qtMods & Qt.ShiftModifier)   out.push("SHIFT")
        return out
    }

    function _qtKeyToHypr(qtKey, nativeScanCode, qtMods) {
        // Modifier-only press → null (will be ignored)
        if (qtKey === Qt.Key_Shift || qtKey === Qt.Key_Control
                || qtKey === Qt.Key_Alt || qtKey === Qt.Key_Meta
                || qtKey === Qt.Key_Super_L || qtKey === Qt.Key_Super_R)
            return null

        // Letters: use uppercase from Qt enum range
        if (qtKey >= Qt.Key_A && qtKey <= Qt.Key_Z)
            return String.fromCharCode("A".charCodeAt(0) + (qtKey - Qt.Key_A))

        // Hyprland names a key by what it types with nothing held. Those of the number pad, and a
        // digit or symbol that took Shift, have another name there, so they go by keycode.
        const isSymbol = qtKey > Qt.Key_Space && qtKey < Qt.Key_Escape
        if (nativeScanCode > 0 && (((qtMods & Qt.KeypadModifier) && qtKey !== Qt.Key_Enter)
                || ((qtMods & Qt.ShiftModifier) && isSymbol)))
            return "code:" + nativeScanCode

        // Digits
        if (qtKey >= Qt.Key_0 && qtKey <= Qt.Key_9)
            return String.fromCharCode("0".charCodeAt(0) + (qtKey - Qt.Key_0))

        // Function keys
        if (qtKey >= Qt.Key_F1 && qtKey <= Qt.Key_F35)
            return "F" + (1 + qtKey - Qt.Key_F1)

        // Special keys → X11 keysym names that Hyprland accepts.
        const map = {}
        map[Qt.Key_Return]    = "Return"
        map[Qt.Key_Enter]     = "KP_Enter"
        map[Qt.Key_Tab]       = "Tab"
        map[Qt.Key_Backtab]   = "Tab"
        map[Qt.Key_Backspace] = "BackSpace"
        map[Qt.Key_Delete]    = "Delete"
        map[Qt.Key_Insert]    = "Insert"
        map[Qt.Key_Home]      = "Home"
        map[Qt.Key_End]       = "End"
        map[Qt.Key_PageUp]    = "Prior"
        map[Qt.Key_PageDown]  = "Next"
        map[Qt.Key_Up]        = "Up"
        map[Qt.Key_Down]      = "Down"
        map[Qt.Key_Left]      = "Left"
        map[Qt.Key_Right]     = "Right"
        map[Qt.Key_Space]     = "space"
        map[Qt.Key_Comma]     = "comma"
        map[Qt.Key_Period]    = "period"
        map[Qt.Key_Slash]     = "slash"
        map[Qt.Key_Backslash] = "backslash"
        map[Qt.Key_Semicolon] = "semicolon"
        map[Qt.Key_Apostrophe] = "apostrophe"
        map[Qt.Key_BracketLeft]  = "bracketleft"
        map[Qt.Key_BracketRight] = "bracketright"
        map[Qt.Key_BraceLeft]    = "braceleft"
        map[Qt.Key_BraceRight]   = "braceright"
        map[Qt.Key_Minus]     = "minus"
        map[Qt.Key_Equal]     = "equal"
        map[Qt.Key_Plus]      = "plus"
        map[Qt.Key_QuoteLeft] = "grave"
        map[Qt.Key_AsciiTilde] = "asciitilde"
        if (map[qtKey] !== undefined) return map[qtKey]

        // Anything else (shifted symbols, other layouts' letters, media keys) goes by
        // keycode: the character it types is no keysym name, so a bind on it never fires.
        return nativeScanCode > 0 ? "code:" + nativeScanCode : null
    }

    Keys.onPressed: (event) => {
        if (!capturing) return

        // Escape always cancels.
        if (event.key === Qt.Key_Escape) {
            event.accepted = true
            root.stop()
            root.cancelled()
            return
        }

        if (root.mouseMode) {
            // In mouse mode keyboard input is ignored except Escape (handled above).
            event.accepted = true
            return
        }

        const keyName = root._qtKeyToHypr(event.key, event.nativeScanCode, event.modifiers)
        if (keyName === null) {
            // Modifier-only press — wait for the actual key.
            event.accepted = true
            return
        }

        const mods = root._qtModsToHypr(event.modifiers)
        event.accepted = true
        root.stop()
        root.chordCaptured(mods, keyName, false)
    }

    Rectangle {
        anchors.fill: parent
        radius: Appearance.rounding.normal
        border.width: root.capturing ? 2 : 1
        border.color: root.capturing ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant
        color: root.capturing
            ? Qt.rgba(Appearance.colors.colPrimary.r, Appearance.colors.colPrimary.g, Appearance.colors.colPrimary.b, 0.08)
            : Appearance.colors.colLayer2

        Behavior on border.color {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 4
            MaterialSymbol {
                Layout.alignment: Qt.AlignHCenter
                text: root.capturing ? "fiber_manual_record" : (root.mouseMode ? "mouse" : "keyboard")
                iconSize: 28
                color: root.capturing ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
            }
            StyledText {
                Layout.alignment: Qt.AlignHCenter
                text: root.capturing
                    ? (root.mouseMode ? Translation.tr("Click a mouse button…") : Translation.tr("Press a key combination…"))
                    : Translation.tr("Click to record")
                color: root.capturing ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                font.pixelSize: Appearance.font.pixelSize.small
            }
            StyledText {
                Layout.alignment: Qt.AlignHCenter
                visible: root.capturing
                text: Translation.tr("Esc to cancel")
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
            }
        }
    }

    // Click-to-arm overlay (only active when not capturing).
    MouseArea {
        anchors.fill: parent
        visible: !root.capturing
        cursorShape: Qt.PointingHandCursor
        onClicked: root.start()
    }

    // Mouse capture overlay (only in mouse mode while capturing).
    MouseArea {
        anchors.fill: parent
        visible: root.capturing && root.mouseMode
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                         | Qt.BackButton | Qt.ForwardButton
        cursorShape: Qt.CrossCursor
        propagateComposedEvents: false
        preventStealing: true
        onPressed: (mouse) => {
            const map = ({})
            map[Qt.LeftButton]   = "mouse:272"
            map[Qt.RightButton]  = "mouse:273"
            map[Qt.MiddleButton] = "mouse:274"
            map[Qt.BackButton]   = "mouse:275"
            map[Qt.ForwardButton] = "mouse:276"
            const btn = map[mouse.button]
            const mods = root._qtModsToHypr(mouse.modifiers)
            mouse.accepted = true
            root.stop()
            if (btn !== undefined)
                root.chordCaptured(mods, btn, true)
            else
                root.cancelled()
        }
    }

    // Auto-cancel if focus is lost while capturing.
    onActiveFocusChanged: {
        if (capturing && !activeFocus) {
            stop()
            cancelled()
        }
    }
}
