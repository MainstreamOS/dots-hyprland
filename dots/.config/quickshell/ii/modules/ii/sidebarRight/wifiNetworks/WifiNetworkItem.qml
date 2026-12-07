import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import qs.services.network
import QtQuick
import QtQuick.Layouts

DialogListItem {
    id: root
    required property WifiAccessPoint wifiNetwork
    enabled: !(Network.wifiConnectTarget === root.wifiNetwork && !wifiNetwork?.active)

    active: (wifiNetwork?.askingPassword || wifiNetwork?.active) ?? false
    readonly property bool isEnterprise: wifiNetwork?.isEnterprise ?? false
    // A user name and password only sign in to a network with a sign-in saved. A
    // new one needs its server domain or a certificate, which Settings asks for.
    readonly property bool needsSetup: root.isEnterprise && !(wifiNetwork?.signInSaved ?? false)
    readonly property bool canSignIn: userField.text.trim().length > 0 && passwordField.text.length > 0 && !Network.signInBusy

    // A saved network keeps its method and certificate settings; More options
    // opens the full form in Settings.
    function signIn() {
        if (!root.canSignIn)
            return;
        Network.signIn(root.wifiNetwork, {
            identity: userField.text.trim(),
            password: passwordField.text,
            mode: "credentials"
        });
        passwordField.text = "";
    }

    function openSignInForm() {
        Session.openSettings("WifiConfig.qml", "wifiSignIn:" + root.wifiNetwork.ssid);
        GlobalStates.sidebarRightOpen = false;
    }

    function prefillUser() {
        if (userField.text.length === 0)
            userField.text = root.wifiNetwork?.signInDetails?.identity ?? "";
    }

    // A prompt left open holds the list still in every view that shows it,
    // so closing the sidebar or losing this row counts as Cancel.
    function dropPrompt() {
        if (root.wifiNetwork?.askingPassword)
            root.wifiNetwork.askingPassword = false;
    }
    Component.onDestruction: dropPrompt()
    Connections {
        target: root.wifiNetwork
        function onSignInDetailsChanged() {
            root.prefillUser();
        }
        // A failed try or a stale saved password asks again with an empty field.
        function onAskingPasswordChanged() {
            root.prefillUser();
            if (!root.wifiNetwork.askingPassword)
                passwordField.text = "";
        }
    }
    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged() {
            if (!GlobalStates.sidebarRightOpen)
                root.dropPrompt();
        }
    }
    onClicked: {
        Network.connectToWifiNetwork(wifiNetwork);
    }

    contentItem: ColumnLayout {
        anchors {
            fill: parent
            topMargin: root.verticalPadding
            bottomMargin: root.verticalPadding
            leftMargin: root.horizontalPadding
            rightMargin: root.horizontalPadding
        }
        spacing: 0

        RowLayout {
            // Name
            spacing: 10
            MaterialSymbol {
                iconSize: Appearance.font.pixelSize.larger
                property int strength: root.wifiNetwork?.strength ?? 0
                text: strength > 80 ? "signal_wifi_4_bar" : strength > 60 ? "network_wifi_3_bar" : strength > 40 ? "network_wifi_2_bar" : strength > 20 ? "network_wifi_1_bar" : "signal_wifi_0_bar"
                color: Appearance.colors.colOnSurfaceVariant
            }
            StyledText {
                Layout.fillWidth: true
                color: Appearance.colors.colOnSurfaceVariant
                elide: Text.ElideRight
                text: root.wifiNetwork?.ssid ?? Translation.tr("Unknown")
                textFormat: Text.PlainText
            }
            MaterialSymbol {
                visible: (root.wifiNetwork?.isSecure || root.wifiNetwork?.active) ?? false
                text: root.wifiNetwork?.active ? "check" : Network.wifiConnectTarget === root.wifiNetwork ? "settings_ethernet" : "lock"
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colOnSurfaceVariant
            }
        }

        ColumnLayout { // Password
            id: passwordPrompt
            Layout.topMargin: 8
            visible: root.wifiNetwork?.askingPassword ?? false

            // Error message
            StyledText {
                visible: (root.wifiNetwork?.connectionError ?? "").length > 0
                text: root.wifiNetwork?.connectionError ?? ""
                wrapMode: Text.Wrap
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colError
                Layout.fillWidth: true
            }

            StyledText {
                visible: root.needsSetup
                text: Translation.tr("This network needs a few more details, like the server domain, before you sign in for the first time.")
                wrapMode: Text.Wrap
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colOnSurfaceVariant
                Layout.fillWidth: true
            }

            MaterialTextField {
                id: userField
                visible: root.isEnterprise && !root.needsSetup
                Layout.fillWidth: true
                placeholderText: Translation.tr("User name")
                inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                onAccepted: passwordField.forceActiveFocus()
            }

            MaterialTextField {
                id: passwordField
                visible: !root.needsSetup
                Layout.fillWidth: true
                placeholderText: Translation.tr("Password")

                // Password
                echoMode: TextInput.Password
                inputMethodHints: Qt.ImhSensitiveData

                onAccepted: {
                    if (root.isEnterprise)
                        root.signIn();
                    else
                        Network.changePassword(root.wifiNetwork, passwordField.text);
                }
            }

            GridLayout {
                id: promptButtons
                Layout.fillWidth: true
                columnSpacing: 5
                rowSpacing: 0
                // More options takes a line of its own when the three don't fit in the row.
                readonly property bool stacked: moreButton.visible
                    && moreButton.implicitWidth + cancelButton.implicitWidth + confirmButton.implicitWidth + columnSpacing * 2 > root.width - root.horizontalPadding * 2

                DialogButton {
                    id: moreButton
                    Layout.row: 0
                    Layout.column: 0
                    Layout.columnSpan: promptButtons.stacked ? 4 : 1
                    visible: root.isEnterprise && !root.needsSetup
                    buttonText: Translation.tr("More options")
                    onClicked: root.openSignInForm()
                }

                Item {
                    Layout.row: promptButtons.stacked ? 1 : 0
                    Layout.column: promptButtons.stacked ? 0 : 1
                    Layout.columnSpan: promptButtons.stacked ? 2 : 1
                    Layout.fillWidth: true
                }

                DialogButton {
                    id: cancelButton
                    Layout.row: promptButtons.stacked ? 1 : 0
                    Layout.column: 2
                    buttonText: Translation.tr("Cancel")
                    onClicked: {
                        root.wifiNetwork.askingPassword = false;
                        root.wifiNetwork.connectionError = "";
                        passwordField.text = "";
                    }
                }

                DialogButton {
                    id: confirmButton
                    Layout.row: promptButtons.stacked ? 1 : 0
                    Layout.column: 3
                    buttonText: root.needsSetup ? Translation.tr("Set up") : root.isEnterprise ? Translation.tr("Sign in") : Translation.tr("Connect")
                    enabled: !root.isEnterprise || root.needsSetup || root.canSignIn
                    onClicked: {
                        if (root.needsSetup)
                            root.openSignInForm();
                        else if (root.isEnterprise)
                            root.signIn();
                        else
                            Network.changePassword(root.wifiNetwork, passwordField.text);
                    }
                }
            }
        }

        ColumnLayout { // Public wifi login page
            id: publicWifiPortal
            Layout.topMargin: 8
            visible: (root.wifiNetwork?.active && (root.wifiNetwork?.security ?? "").trim().length === 0) ?? false

            RowLayout {
                DialogButton {
                    Layout.fillWidth: true
                    buttonText: Translation.tr("Open network portal")
                    colBackground: Appearance.colors.colLayer4
                    colBackgroundHover: Appearance.colors.colLayer4Hover
                    colRipple: Appearance.colors.colLayer4Active
                    onClicked: {
                        Network.openPublicWifiPortal()
                        GlobalStates.sidebarRightOpen = false
                    }
                }
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
