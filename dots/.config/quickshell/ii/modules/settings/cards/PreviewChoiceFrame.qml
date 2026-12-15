import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.functions as CF

// The box a preview card draws its choice in, outlined in the accent while selected.
Rectangle {
    id: frame
    property bool selected
    property real previewHeight: 130 * Appearance.font.roomGrowth
    default property alias preview: previewArea.data

    Layout.fillWidth: true
    implicitHeight: frame.previewHeight
    radius: Appearance.rounding.normal
    color: frame.selected ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.1) : Appearance.colors.colLayer2
    border.width: frame.selected ? 2 : 1
    border.color: frame.selected ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant

    Item {
        id: previewArea
        anchors { fill: parent; margins: 10 }
    }
}
