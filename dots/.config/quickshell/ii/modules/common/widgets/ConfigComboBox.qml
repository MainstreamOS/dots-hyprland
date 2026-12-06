import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets

// A settings row with an icon, a label and a drop-down on the right.
ConfigRow {
    id: root
    property string icon
    property string text
    property alias model: comboWidget.model
    property alias currentIndex: comboWidget.currentIndex
    property alias comboEnabled: comboWidget.enabled
    readonly property alias popup: comboWidget.popup
    // Children, such as a tooltip, go on the drop-down.
    default property alias comboData: comboWidget.data
    signal activated(int index)

    // Lines the icon and label up with the switches', which sit inside a Button's padding.
    Layout.leftMargin: 8
    Layout.rightMargin: 8

    OptionalMaterialSymbol {
        icon: root.icon
        Layout.alignment: Qt.AlignVCenter
    }
    StyledText {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        Layout.alignment: Qt.AlignVCenter
        Layout.leftMargin: 6
        text: root.text
        color: Appearance.colors.colOnSecondaryContainer
    }
    StyledComboBox {
        id: comboWidget
        textRole: "displayName"
        Layout.fillWidth: false
        Layout.preferredWidth: 220 * Appearance.font.textGrowth
        onActivated: index => root.activated(index)
    }
}
