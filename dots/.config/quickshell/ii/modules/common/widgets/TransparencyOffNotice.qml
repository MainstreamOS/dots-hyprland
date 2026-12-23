import QtQuick
import QtQuick.Layouts
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets

// Shown above transparency controls that are dimmed while the Transparency switch is off.
SubtleNoticeBox {
    visible: !Appearance.transparencyOn
    Layout.fillWidth: true
    Layout.leftMargin: 8
    Layout.rightMargin: 8
    Layout.topMargin: 4
    Layout.bottomMargin: 4
    materialIcon: "opacity"
    text: Translation.tr("Transparency is off. You can turn it back on in Settings > Quick.")
}
