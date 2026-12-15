import QtQuick
import QtQuick.Layouts
import qs.modules.common

StyledText {
    Layout.fillWidth: true
    wrapMode: Text.WordWrap
    font.pixelSize: Appearance.font.pixelSize.smaller
    color: Appearance.colors.colSubtext
}
