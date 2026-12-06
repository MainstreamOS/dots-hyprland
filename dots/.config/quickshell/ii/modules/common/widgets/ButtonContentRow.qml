import QtQuick
import QtQuick.Layouts

/**
 * A row for a button's contentItem that stays centered. A button stretches its
 * contentItem to its full width, so a RowLayout used directly packs to the left.
 */
Item {
    id: root
    default property alias content: row.data
    property alias spacing: row.spacing

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight

    RowLayout {
        id: row
        anchors.centerIn: parent
        // Never wider than the button, so a long label still elides.
        width: Math.min(implicitWidth, root.width)
        height: root.height
    }
}
