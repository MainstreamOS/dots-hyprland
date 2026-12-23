import QtQuick
import QtQuick.Layouts
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets

// The password box beside Start update and Restore Snapshot. The page hands
// what is typed to sudo -S and clears it on submit.
Rectangle {
    id: root

    property alias field: input
    property bool editable: true
    signal accepted()

    Layout.fillWidth: true
    Layout.preferredHeight: 38
    radius: Appearance.rounding.small
    color: Appearance.colors.colLayer1
    border.color: input.activeFocus ? Appearance.m3colors.m3primary : Appearance.m3colors.m3outlineVariant
    border.width: 1
    opacity: enabled ? 1 : 0.4

    StyledTextInput {
        id: input
        anchors {
            fill: parent
            leftMargin: 12
            rightMargin: 12
        }
        verticalAlignment: TextInput.AlignVCenter
        echoMode: TextInput.Password
        passwordCharacter: "•"
        selectByMouse: true
        enabled: root.editable
        onAccepted: root.accepted()

        StyledText {
            anchors.verticalCenter: parent.verticalCenter
            visible: input.text.length === 0 && !input.activeFocus
            text: Translation.tr("Password")
            color: Appearance.m3colors.m3outlineVariant
            font: input.font
        }
    }
}
