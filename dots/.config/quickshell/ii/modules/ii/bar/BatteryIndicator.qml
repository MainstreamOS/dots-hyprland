import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

MouseArea {
    id: root
    property real uiScale: QsWindow.window?.uiScale ?? 1
    property bool borderless: Config.options.bar.borderless
    readonly property var chargeState: Battery.chargeState
    readonly property bool isCharging: Battery.isCharging
    readonly property bool isPluggedIn: Battery.isPluggedIn
    readonly property real percentage: Battery.percentage
    readonly property bool isLow: percentage <= Config.options.battery.low / 100

    implicitWidth: batteryProgress.implicitWidth
    implicitHeight: Appearance.sizes.baseBarHeight

    hoverEnabled: !Config.options.bar.tooltips.clickToShow
    // Right-click toggles the power-mode popup (Performance / Balanced /
    // Power Saver). Left-click is intentionally a no-op — the hover popup
    // already surfaces battery info.
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: mouse => {
        // The right-click that put the popup away lands just after the
        // dismissal, and shouldn't open it straight back up.
        if (mouse.button === Qt.RightButton && Date.now() - powerModePopup.dismissedAt >= 300)
            powerModePopup.open = !powerModePopup.open
    }

    ClippedProgressBar {
        id: batteryProgress
        anchors.centerIn: parent
        value: percentage
        highlightColor: (isLow && !isCharging) ? Appearance.barContent.m3error : Appearance.barContent.colOnLayer1
        trackColor: Appearance.barContent.faded(highlightColor, 0.5)

        Item {
            anchors.centerIn: parent
            width: batteryProgress.valueBarWidth
            height: batteryProgress.valueBarHeight

            RowLayout {
                anchors {
                    horizontalCenter: parent.horizontalCenter
                    bottom: parent.bottom
                    bottomMargin: (parent.height - height) / 2
                }
                spacing: 0

                MaterialSymbol {
                    id: boltIcon
                    Layout.alignment: Qt.AlignVCenter
                    Layout.leftMargin: -2 * root.uiScale
                    Layout.rightMargin: -2 * root.uiScale
                    fill: 1
                    text: "bolt"
                    iconSize: Appearance.font.basePixelSize.smaller * root.uiScale
                    visible: isCharging && percentage < 1 // TODO: animation
                }
                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    font: batteryProgress.font
                    text: batteryProgress.text
                }
            }
        }
    }

    BatteryPopup {
        id: batteryPopup
        hoverTarget: root
        // Suppress the hover popup whenever the power-mode popup is open so
        // they don't stack on top of each other.
        showOnHover: !powerModePopup.open
    }
    PowerModePopup {
        id: powerModePopup
        hoverTarget: root
    }
}
