import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common

// Under the section the change belongs to, where the page is already scrolled.
ColumnLayout {
    id: root
    property string forScope
    readonly property bool hasError: SystemSecurity.errorScope === root.forScope && SystemSecurity.lastError.length > 0
    readonly property bool hasStatus: SystemSecurity.statusScope === root.forScope && SystemSecurity.statusMessage.length > 0

    Layout.fillWidth: true
    spacing: 2
    visible: root.hasError || root.hasStatus

    Caption {
        visible: root.hasError
        color: Appearance.m3colors.m3error
        text: SystemSecurity.lastError
    }
    Caption {
        visible: root.hasStatus
        color: Appearance.colors.colPrimary
        text: SystemSecurity.statusMessage
    }
}
