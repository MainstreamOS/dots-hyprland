import QtQuick
import QtQuick.Layouts
import qs.services.core
import qs.modules.common.widgets

// Why a helper service's settings can't be read or changed right now.
ColumnLayout {
    id: root
    required property QtObject service
    property string probeFailedText: ""
    property bool lockVisible: root.service.closeRefused

    Layout.fillWidth: true
    visible: root.lockVisible || root.service.probeFailed || root.service.unsupportedText.length > 0
    spacing: 4

    NoticeBox {
        Layout.fillWidth: true
        visible: root.lockVisible
        materialIcon: "lock"
        text: Translation.tr("Settings will stay open until this finishes.")
    }

    NoticeBox {
        Layout.fillWidth: true
        visible: root.service.probeFailed
        materialIcon: "sync_problem"
        text: root.probeFailedText

        Item {
            Layout.fillWidth: true
        }
        ActionButton {
            materialIcon: "refresh"
            caption: Translation.tr("Refresh")
            onClicked: root.service.refresh(true)
        }
    }

    NoticeBox {
        Layout.fillWidth: true
        visible: root.service.unsupportedText.length > 0
        materialIcon: "block"
        text: root.service.unsupportedText
    }
}
