import qs.modules.common
import qs.modules.common.widgets
import qs.services.core
import qs.services.network
import QtQuick
import QtQuick.Layouts
import qs.services.settings

Rectangle {
    id: root
    required property WifiAccessPoint wifiNetwork
    
    property bool isConnecting: !!root.wifiNetwork && Network.wifiConnectTarget === root.wifiNetwork && !root.wifiNetwork.active
    property bool isActive: wifiNetwork?.active ?? false
    property bool isAskingPassword: wifiNetwork?.askingPassword ?? false
    readonly property bool isEnterprise: wifiNetwork?.isEnterprise ?? false
    // Steam's link to the Steam Frame: only Steam joins it, and it cannot be shared.
    readonly property bool isFrameProfile: wifiNetwork?.frameProfile ?? false
    // Leaving the page counts as Cancel: a prompt left open would hold the
    // list still in every view that shows it.
    Component.onDestruction: {
        if (root.wifiNetwork?.askingPassword)
            root.wifiNetwork.askingPassword = false;
    }
    property bool expanded: false
    
    // Parse security type for display
    property string securityType: {
        const sec = (wifiNetwork?.security ?? "").toUpperCase();
        if (root.isEnterprise) return Translation.tr("Work or school");
        if (sec.includes("WPA3")) return "WPA3";
        if (sec.includes("WPA2")) return "WPA2";
        if (sec.includes("WPA")) return "WPA";
        if (sec.includes("WEP")) return "WEP";
        if (sec.length === 0) return "Open";
        return sec;
    }
    
    // Frequency band from nmcli's FREQ, in MHz
    property string frequencyBand: {
        const freq = wifiNetwork?.frequency ?? 0;
        if (freq >= 5925) return "6 GHz";
        if (freq >= 5000) return "5 GHz";
        if (freq >= 2400) return "2.4 GHz";
        return "";
    }
    
    Layout.fillWidth: true
    implicitHeight: contentColumn.implicitHeight + 24
    radius: Appearance.rounding.normal
    color: isActive ? Appearance.colors.colPrimaryContainer : 
           root.hovered ? Appearance.colors.colLayer2Hover : Appearance.colors.colLayer2
    
    property bool hovered: mouseArea.containsMouse

    // Made when asked for and let go of after, so a long list of networks
    // does not carry a dialog each.
    Loader {
        id: shareLoader
        active: false
        sourceComponent: WifiShareDialog {
            ssid: root.wifiNetwork?.ssid ?? ""
            // A connection in use proves its password, so that one is left to the dialog.
            signsIn: root.isEnterprise && !root.isActive
            onClosed: shareLoader.active = false
        }
        onLoaded: item.open()
    }

    Behavior on color {
        FastColorAnimation {}
    }
    
    Behavior on implicitHeight {
        FastNumberAnimation {}
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        enabled: !isConnecting && !isAskingPassword && !isFrameProfile
        
        onClicked: {
            if (isActive) {
                root.expanded = !root.expanded;
            } else {
                Network.connectToWifiNetwork(wifiNetwork);
            }
        }
    }

    ColumnLayout {
        id: contentColumn
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: 12
        }
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            // Animated signal strength icon
            Item {
                implicitWidth: 28
                implicitHeight: 28
                
                MaterialSymbol {
                    id: signalIcon
                    anchors.centerIn: parent
                    property int strength: root.wifiNetwork?.strength ?? 0
                    text: strength > 80 ? "signal_wifi_4_bar" : 
                          strength > 60 ? "network_wifi_3_bar" : 
                          strength > 40 ? "network_wifi_2_bar" : 
                          strength > 20 ? "network_wifi_1_bar" : "signal_wifi_0_bar"
                    iconSize: 26
                    color: root.isActive ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer2

                    // Pulsing animation when connecting
                    NumberAnimation on opacity {
                        running: root.isConnecting
                        from: 0.4
                        to: 1.0
                        duration: 800
                        loops: Animation.Infinite
                        easing.type: Easing.InOutSine
                        // A stop keeps the opacity it reached, which would
                        // leave a failed or canceled row faded.
                        onStopped: signalIcon.opacity = 1
                    }
                }
            }

            // Network info
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                
                StyledText {
                    textFormat: Text.PlainText
                    text: root.wifiNetwork?.ssid ?? Translation.tr("Unknown")
                    elide: Text.ElideRight
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: root.isActive ? Font.Medium : Font.Normal
                    color: root.isActive ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer2
                    Layout.fillWidth: true
                }
                
                RowLayout {
                    spacing: 6
                    
                    // Security badge - using Item wrapper to avoid opacity issues
                    Item {
                        visible: root.securityType !== "Open"
                        implicitWidth: securityBadge.width
                        implicitHeight: securityBadge.height
                        
                        Rectangle {
                            id: securityBadge
                            width: securityRow.implicitWidth + 12
                            height: 20
                            radius: 4
                            color: Appearance.colors.colPrimary
                            opacity: 0.15
                        }
                        
                        RowLayout {
                            id: securityRow
                            anchors.centerIn: securityBadge
                            spacing: 4
                            z: 1  // Ensure content is above background
                            
                            MaterialSymbol {
                                text: "lock"
                                iconSize: 12
                                color: root.isActive ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer2
                            }
                            StyledText {
                                text: root.securityType
                                font.pixelSize: Appearance.font.scaled(11)
                                font.weight: Font.Medium
                                color: root.isActive ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer2
                            }
                        }
                    }
                    
                    // Open network badge
                    Item {
                        visible: root.securityType === "Open"
                        implicitWidth: openBadge.width
                        implicitHeight: openBadge.height
                        
                        Rectangle {
                            id: openBadge
                            width: openRow.implicitWidth + 12
                            height: 20
                            radius: 4
                            color: Appearance.colors.colTertiary
                            opacity: 0.2
                        }
                        
                        RowLayout {
                            id: openRow
                            anchors.centerIn: openBadge
                            spacing: 4
                            z: 1
                            
                            MaterialSymbol {
                                text: "lock_open"
                                iconSize: 12
                                color: Appearance.colors.colTertiary
                            }
                            StyledText {
                                text: Translation.tr("Open")
                                font.pixelSize: Appearance.font.scaled(11)
                                font.weight: Font.Medium
                                color: Appearance.colors.colTertiary
                            }
                        }
                    }
                    
                    // Frequency badge
                    Item {
                        visible: root.frequencyBand.length > 0
                        implicitWidth: freqBadge.width
                        implicitHeight: freqBadge.height
                        
                        Rectangle {
                            id: freqBadge
                            width: freqText.implicitWidth + 12
                            height: 20
                            radius: 4
                            color: Appearance.colors.colOnLayer2
                            opacity: 0.1
                        }
                        
                        StyledText {
                            id: freqText
                            anchors.centerIn: freqBadge
                            text: root.frequencyBand
                            font.pixelSize: Appearance.font.scaled(11)
                            color: root.isActive ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colSubtext
                        }
                    }
                    
                    // Status text
                    StyledText {
                        visible: root.isConnecting
                        text: Translation.tr("Connecting...")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                    }
                    
                    // Error message. The sign-in form shows its own, wrapped.
                    StyledText {
                        visible: root.wifiNetwork?.connectionError?.length > 0 && !signInLoader.active
                        text: root.wifiNetwork?.connectionError ?? ""
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colError
                    }
                }
            }

            // Expand/action indicator
            MaterialSymbol {
                visible: root.isActive && !root.isAskingPassword
                text: "keyboard_arrow_down"
                iconSize: 20
                color: Appearance.colors.colOnPrimaryContainer
                rotation: root.expanded ? 180 : 0
                
                Behavior on rotation {
                    FastNumberAnimation {}
                }
            }

            // Disconnect icon for active network
            Loader {
                active: root.isActive && !root.expanded
                visible: active
                sourceComponent: CircleIconButton {
                    icon: "link_off"
                    colBackground: Appearance.colors.colError
                    colBackgroundHover: Appearance.colors.colErrorHover
                    colIcon: Appearance.colors.colOnError
                    onClicked: Network.disconnectWifiNetwork()
                }
            }

            // Cancel button (when connecting)
            Loader {
                active: root.isConnecting
                visible: active
                sourceComponent: CircleIconButton {
                    icon: "close"
                    onClicked: Network.cancelConnection()
                }
            }

            // Saved-network quick actions (not active/connecting/prompting)
            Loader {
                active: (root.wifiNetwork?.isSaved ?? false) && !root.isActive && !root.isConnecting && !root.isAskingPassword
                visible: active
                sourceComponent: RowLayout {
                    spacing: 12

                    CircleIconButton {
                        visible: root.isEnterprise
                        icon: "manage_accounts"
                        tip: Translation.tr("Edit sign-in details")
                        onClicked: Network.askSignIn(root.wifiNetwork)
                    }

                    CircleIconButton {
                        id: deleteButton
                        icon: "delete"
                        tip: Translation.tr("Forget network")
                        colBackgroundHover: Appearance.colors.colErrorHover
                        colIcon: deleteButton.hovered ? Appearance.colors.colOnError : Appearance.colors.colOnLayer3
                        onClicked: Network.forgetWifiNetwork(root.wifiNetwork)
                    }

                    CircleIconButton {
                        visible: (root.wifiNetwork?.hasConnected ?? false) && !(root.wifiNetwork?.connectionError?.length > 0) && !root.isFrameProfile
                        icon: "qr_code_2"
                        tip: Translation.tr("Share with a QR code")
                        onClicked: shareLoader.active = true
                    }
                }
            }
        }

        // Expanded details section (for connected network)
        Loader {
            id: expandedDetailsLoader
            Layout.fillWidth: true
            Layout.leftMargin: 40
            active: root.expanded && root.isActive
            visible: active
            sourceComponent: ColumnLayout {
                spacing: 8
                
                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Appearance.colors.colOutlineVariant
                    opacity: 0.5
                }
                
                RowLayout {
                    Layout.fillWidth: true
                    
                    StyledText {
                        text: Translation.tr("Signal Strength")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnPrimaryContainer
                        opacity: 0.7
                    }
                    Item { Layout.fillWidth: true }
                    StyledText {
                        text: `${root.wifiNetwork?.strength ?? 0}%`
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnPrimaryContainer
                    }
                }
                
                RowLayout {
                    Layout.fillWidth: true
                    
                    StyledText {
                        text: Translation.tr("Security")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnPrimaryContainer
                        opacity: 0.7
                    }
                    Item { Layout.fillWidth: true }
                    StyledText {
                        text: root.wifiNetwork?.security || Translation.tr("None")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnPrimaryContainer
                    }
                }
                
                RowLayout {
                    Layout.fillWidth: true
                    
                    StyledText {
                        text: Translation.tr("Frequency")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnPrimaryContainer
                        opacity: 0.7
                    }
                    Item { Layout.fillWidth: true }
                    StyledText {
                        text: `${root.wifiNetwork?.frequency ?? 0} MHz`
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnPrimaryContainer
                    }
                }
                
                // Actions Row
                RowLayout {
                    Layout.alignment: Qt.AlignRight
                    Layout.topMargin: 4
                    spacing: 12

                    CircleIconButton {
                        visible: root.isEnterprise
                        icon: "manage_accounts"
                        tip: Translation.tr("Edit sign-in details")
                        onClicked: {
                            root.expanded = false;
                            Network.askSignIn(root.wifiNetwork);
                        }
                    }

                    CircleIconButton {
                        icon: "link_off"
                        tip: Translation.tr("Disconnect")
                        colBackground: Appearance.colors.colError
                        colBackgroundHover: Appearance.colors.colErrorHover
                        colIcon: Appearance.colors.colOnError
                        onClicked: Network.disconnectWifiNetwork()
                    }

                    CircleIconButton {
                        icon: "delete"
                        tip: Translation.tr("Forget Network")
                        colBackground: Appearance.colors.colError
                        colBackgroundHover: Appearance.colors.colErrorHover
                        colIcon: Appearance.colors.colOnError
                        onClicked: Network.forgetWifiNetwork(root.wifiNetwork)
                    }

                    CircleIconButton {
                        icon: "qr_code_2"
                        tip: Translation.tr("Share with a QR code")
                        onClicked: shareLoader.active = true
                    }
                }
            }
        }

        Loader {
            id: signInLoader
            Layout.fillWidth: true
            Layout.topMargin: 4
            active: root.isAskingPassword && root.isEnterprise
            visible: active
            sourceComponent: WifiSignInForm {
                network: root.wifiNetwork
            }
        }

        // Password entry section
        Loader {
            id: passwordLoader
            Layout.fillWidth: true
            Layout.topMargin: 4
            active: root.isAskingPassword && !root.isEnterprise
            visible: active
            sourceComponent: ColumnLayout {
                spacing: 10

                MaterialTextField {
                    id: passwordField
                    Layout.fillWidth: true
                    placeholderText: Translation.tr("Enter password")
                    echoMode: TextInput.Password
                    inputMethodHints: Qt.ImhSensitiveData
                    Component.onCompleted: passwordField.forceActiveFocus()
                    
                    // An empty password would reset a saved profile's key.
                    onAccepted: {
                        if (passwordField.text.length === 0)
                            return;
                        Network.changePassword(root.wifiNetwork, passwordField.text);
                        passwordField.text = "";
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    
                    Item { Layout.fillWidth: true }
                    
                    RippleButton {
                        implicitWidth: 80
                        implicitHeight: 32
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colLayer3
                        colBackgroundHover: Appearance.colors.colLayer3Hover
                        
                        onClicked: {
                            root.wifiNetwork.askingPassword = false;
                            passwordField.text = "";
                        }
                        
                        contentItem: StyledText {
                            horizontalAlignment: Text.AlignHCenter
                            text: Translation.tr("Cancel")
                            color: Appearance.colors.colOnLayer3
                        }
                    }
                    
                    RippleButton {
                        implicitWidth: 100
                        implicitHeight: 32
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        enabled: passwordField.text.length > 0
                        
                        onClicked: {
                            Network.changePassword(root.wifiNetwork, passwordField.text);
                            passwordField.text = "";
                        }
                        
                        contentItem: ButtonContentRow {
                            spacing: 4
                            MaterialSymbol {
                                text: "wifi"
                                iconSize: 16
                                color: Appearance.colors.colOnPrimary
                            }
                            StyledText {
                                text: Translation.tr("Connect")
                                color: Appearance.colors.colOnPrimary
                            }
                        }
                    }
                }
            }
        }
    }
}
