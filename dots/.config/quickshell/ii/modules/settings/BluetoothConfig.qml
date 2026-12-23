import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import "connectivity"
import qs.services.settings

ContentPage {
    id: root
    forceWidth: true

    // Holds switch animations off while BlueZ delivers the adapter on first
    // open, then enables them on the next turn so initial states snap in place.
    property bool adapterReady: !!Bluetooth.defaultAdapter
    readonly property var _adapter: Bluetooth.defaultAdapter
    on_AdapterChanged: {
        if (!_adapter) {
            adapterReady = false;
        } else if (!adapterReady) {
            Qt.callLater(() => { if (root._adapter) root.adapterReady = true; });
        }
    }

    ContentSection {
        icon: "bluetooth"
        title: Translation.tr("Bluetooth")

        headerExtra: [
            RippleButton {
                visible: BluetoothStatus.available
                enabled: BluetoothStatus.enabled
                implicitWidth: 90
                implicitHeight: 32
                buttonRadius: Appearance.rounding.full
                colBackground: Bluetooth.defaultAdapter?.discovering ? Appearance.colors.colPrimary : Appearance.colors.colLayer2
                colBackgroundHover: Bluetooth.defaultAdapter?.discovering ? Appearance.colors.colPrimaryHover : Appearance.colors.colLayer2Hover
                onClicked: {
                    if (Bluetooth.defaultAdapter) {
                        Bluetooth.defaultAdapter.discovering = !Bluetooth.defaultAdapter.discovering;
                    }
                }

                contentItem: ButtonContentRow {
                    spacing: 4
                    MaterialSymbol {
                        text: Bluetooth.defaultAdapter?.discovering ? "stop" : "bluetooth_searching"
                        iconSize: 16
                        color: Bluetooth.defaultAdapter?.discovering ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
                    }
                    StyledText {
                        text: Bluetooth.defaultAdapter?.discovering ? Translation.tr("Stop") : Translation.tr("Scan")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Bluetooth.defaultAdapter?.discovering ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
                    }
                }
            }
        ]

        // Each switch acts only on a change it doesn't match, so the adapter
        // coming up or changing elsewhere is never sent back to it.
        ConfigRow {
            ConfigSwitch {
                enabled: !!Bluetooth.defaultAdapter
                text: Translation.tr("Enable Bluetooth")
                checked: BluetoothStatus.enabled
                animateChanges: root.adapterReady
                onCheckedChanged: {
                    if (checked !== BluetoothStatus.enabled)
                        BluetoothStatus.setEnabled(checked);
                }
            }
        }

        ConfigRow {
            visible: BluetoothStatus.available
            ConfigSwitch {
                enabled: BluetoothStatus.enabled
                text: Translation.tr("Discoverable")
                checked: Bluetooth.defaultAdapter?.discoverable ?? false
                animateChanges: root.adapterReady
                onCheckedChanged: {
                    if (Bluetooth.defaultAdapter && checked !== Bluetooth.defaultAdapter.discoverable)
                        Bluetooth.defaultAdapter.discoverable = checked;
                }
            }
        }

        ConfigRow {
            visible: BluetoothStatus.available
            ConfigSwitch {
                enabled: BluetoothStatus.enabled
                text: Translation.tr("Pairable")
                checked: Bluetooth.defaultAdapter?.pairable ?? false
                animateChanges: root.adapterReady
                onCheckedChanged: {
                    if (Bluetooth.defaultAdapter && checked !== Bluetooth.defaultAdapter.pairable)
                        Bluetooth.defaultAdapter.pairable = checked;
                }
            }
        }

        StyledIndeterminateProgressBar {
            visible: Bluetooth.defaultAdapter?.discovering ?? false
            Layout.fillWidth: true
        }
    }

    // Through ScriptModel, so a list redone during a scan keeps its rows,
    // and a row opened to pair stays open.
    ContentSection {
        icon: "bluetooth_connected"
        title: Translation.tr("Connected Devices")
        visible: BluetoothStatus.enabled && BluetoothStatus.connectedDevices.length > 0

        Repeater {
            model: ScriptModel {
                values: BluetoothStatus.connectedDevices
            }

            ConnectivityBluetoothItem {
                required property var modelData
                device: modelData
                Layout.fillWidth: true
            }
        }
    }

    ContentSection {
        icon: "bluetooth"
        title: Translation.tr("Paired Devices")
        visible: BluetoothStatus.enabled && BluetoothStatus.pairedButNotConnectedDevices.length > 0

        Repeater {
            model: ScriptModel {
                values: BluetoothStatus.pairedButNotConnectedDevices
            }

            ConnectivityBluetoothItem {
                required property var modelData
                device: modelData
                Layout.fillWidth: true
            }
        }
    }

    ContentSection {
        icon: "devices"
        title: Translation.tr("Available Devices")
        visible: BluetoothStatus.enabled

        Item {
            visible: BluetoothStatus.unpairedDevices.length === 0 && !(Bluetooth.defaultAdapter?.discovering ?? false)
            Layout.fillWidth: true
            Layout.preferredHeight: 160

            ColumnLayout {
                anchors.centerIn: parent
                spacing: 12

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 72
                    implicitHeight: 72
                    radius: 36
                    color: Appearance.colors.colLayer3

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "bluetooth_searching"
                        iconSize: 36
                        color: Appearance.colors.colSubtext
                    }
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: Translation.tr("No devices found")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer2
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: Translation.tr("Click Scan to discover nearby devices")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                }
            }
        }

        Repeater {
            model: ScriptModel {
                values: BluetoothStatus.unpairedDevices
            }

            ConnectivityBluetoothItem {
                required property var modelData
                device: modelData
                Layout.fillWidth: true
            }
        }
    }
}
