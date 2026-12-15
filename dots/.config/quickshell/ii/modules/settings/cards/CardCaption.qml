import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets

// A preview card's radio dot beside its title and subtitle.
RowLayout {
    id: caption
    property bool selected
    property string title
    property string subtitle
    property bool centered: false
    // Undefined resets the alignment, so uncentered text keeps its own direction.
    readonly property var textAlignment: caption.centered ? Text.AlignHCenter : undefined
    spacing: 6; Layout.fillWidth: true; Layout.alignment: caption.centered ? Qt.AlignHCenter : Qt.AlignLeft
    Rectangle {
        width: 16; height: 16; radius: 8; border.width: 2
        border.color: caption.selected ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant
        color: caption.selected ? Appearance.colors.colPrimary : "transparent"
        Rectangle { anchors.centerIn: parent; width: 6; height: 6; radius: 3; color: Appearance.colors.colOnPrimary; visible: caption.selected }
    }
    ColumnLayout {
        spacing: 1
        Layout.fillWidth: true
        StyledText { Layout.fillWidth: true; horizontalAlignment: caption.textAlignment; wrapMode: Text.Wrap; text: caption.title; font.pixelSize: Appearance.font.pixelSize.normal; color: Appearance.colors.colOnLayer1 }
        StyledText { Layout.fillWidth: true; horizontalAlignment: caption.textAlignment; wrapMode: Text.Wrap; text: caption.subtitle; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext }
    }
}
