import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.services.network
import qs.modules.common
import qs.modules.common.widgets
import qs.services.settings

// The sign-in for a network that asks for a user name (WPA-Enterprise, 802.1X),
// such as eduroam. The password goes to Network.signIn and is cleared here.
ColumnLayout {
    id: root

    // Null for a hidden network, which has no row of its own.
    property WifiAccessPoint network: null
    property string ssid: root.network?.ssid ?? ""
    property bool hidden: false
    property bool showCancel: true
    // WPA3-Enterprise 192-bit signs in with a certificate only, which is under More options.
    readonly property bool suiteB: root.network?.isSuiteB ?? false
    property bool showMore: (root.network?.signInMoreOptions ?? false) || root.suiteB

    property string eap: root.suiteB ? "tls" : "peap"
    property string phase2: "mschapv2"
    property string ca: "system"
    property string caFile: ""
    property string clientCert: ""
    // The picked files' own names, shown instead of their copies' names.
    property string caFileName: ""
    property string clientCertName: ""

    readonly property bool busy: Network.signInBusy && Network.signInSsid === root.ssid
    // Any public CA's certificate passes the system check, so the domain says which server it must be.
    readonly property bool needsDomain: root.ca === "system" && domainField.text.trim().length === 0
    readonly property bool canSignIn: root.ssid.length > 0 && userField.text.trim().length > 0 && passwordField.text.length > 0
        && !root.needsDomain && (root.ca !== "file" || root.caFile.length > 0) && (root.eap !== "tls" || root.clientCert.length > 0) && !Network.signInBusy

    signal submitted(string ssid)

    spacing: 10

    // Fills in what the saved profile or the last try used. The fields keep
    // anything typed before the saved details arrive.
    function applyDetails() {
        const d = root.network?.signInDetails;
        if (!d)
            return;
        root.eap = root.suiteB ? "tls" : ["ttls", "tls"].includes(d.eap) ? d.eap : "peap";
        root.phase2 = root.eap === "ttls" && d.phase2 === "pap" ? "pap" : "mschapv2";
        root.ca = ["system", "file", "none"].includes(d.ca) ? d.ca : "system";
        if ((d.caFile ?? "") !== root.caFile)
            root.caFileName = "";
        if ((d.clientCert ?? "") !== root.clientCert)
            root.clientCertName = "";
        root.caFile = d.caFile ?? "";
        root.clientCert = d.clientCert ?? "";
        if (userField.text.length === 0)
            userField.text = d.identity ?? "";
        if (anonField.text.length === 0)
            anonField.text = d.anonymousIdentity ?? "";
        if (domainField.text.length === 0)
            domainField.text = d.domain ?? "";
    }

    function submit() {
        if (!root.canSignIn)
            return;
        if (root.network)
            root.network.signInMoreOptions = root.showMore;
        Network.signIn(root.network, {
            ssid: root.ssid,
            hidden: root.hidden,
            identity: userField.text.trim(),
            password: passwordField.text,
            eap: root.eap,
            phase2: root.phase2,
            anonymousIdentity: anonField.text.trim(),
            domain: domainField.text.trim(),
            ca: root.ca,
            caFile: root.caFile,
            clientCert: root.clientCert
        });
        root.submitted(root.ssid);
        passwordField.text = "";
    }

    Component.onCompleted: {
        root.applyDetails();
        if (root.network)
            (userField.text.length > 0 ? passwordField : userField).forceActiveFocus();
    }

    Connections {
        target: root.network
        function onSignInDetailsChanged() {
            root.applyDetails();
        }
    }

    // Copied in, so cleaning up Downloads can't break the network. NetworkManager
    // can't see /tmp, and it reads the home folder. Each pick gets its own copy,
    // so the file a saved sign-in uses stays until a new one signs in.
    Process {
        id: certPicker
        // "ca" for the network's CA certificate, "client" for your own (.p12 or .pfx).
        property string kind: "ca"
        command: ["bash", "-c",
            'f=$(zenity --file-selection --filename="$HOME/" --file-filter="$3 | $4" --title="$5") || exit 0\n'
            + 'ext=${f##*.}; ext=${ext,,}; case " $4 " in *" *.$ext "*) ;; *) ext=${4%% *}; ext=${ext#*.} ;; esac\n'
            + 'd="${XDG_DATA_HOME:-$HOME/.local/share}/mainstream/wifi-certificates"\n'
            + 'umask 077; mkdir -p -- "$d" && t=$(mktemp --suffix=".$ext" -- "$d/$1-$2.XXXXXX") || exit\n'
            + 'cp -- "$f" "$t" || { rm -f -- "$t"; exit 1; }\n'
            + 'printf \'%s\\n%s\' "$t" "${f##*/}"',
            "--", Network.rawSsid(root.ssid).replace(/[^A-Za-z0-9._-]/g, "_"), certPicker.kind, Translation.tr("Certificate files"),
            certPicker.kind === "client" ? "*.p12 *.pfx" : "*.pem *.crt *.cer *.der",
            certPicker.kind === "client" ? Translation.tr("Choose your certificate") : Translation.tr("Choose the CA certificate")]
        stdout: StdioCollector {
            id: certPickerOut
        }
        onExited: code => {
            const out = certPickerOut.text;
            const path = out.split("\n")[0];
            const name = out.slice(path.length + 1);
            if (code !== 0 || path.length === 0)
                return;
            root.picks = root.picks.concat([path]);
            if (certPicker.kind === "client") {
                root.clientCert = path;
                root.clientCertName = name;
            } else {
                root.caFile = path;
                root.caFileName = name;
            }
            root.removeUnusedPicks();
        }
    }

    // Copies picked here. One that no sign-in uses and the form no longer shows
    // is removed; the script removes the ones a successful sign-in replaced.
    property var picks: []
    function removeUnusedPicks(all = false) {
        if (Network.signInBusy)
            return;
        const d = root.network?.signInDetails ?? {};
        const keep = all ? [d.caFile, d.clientCert] : [d.caFile, d.clientCert, root.caFile, root.clientCert];
        const unused = root.picks.filter(p => !keep.includes(p));
        root.picks = root.picks.filter(p => keep.includes(p));
        if (unused.length > 0)
            Quickshell.execDetached(["rm", "-f", "--"].concat(unused));
    }

    function pickCertificate(kind) {
        certPicker.kind = kind;
        certPicker.running = true;
    }

    StyledText {
        Layout.fillWidth: true
        visible: text.length > 0
        text: root.network?.connectionError ?? ""
        wrapMode: Text.Wrap
        font.pixelSize: Appearance.font.pixelSize.smaller
        color: Appearance.colors.colError
    }

    MaterialTextField {
        id: userField
        Layout.fillWidth: true
        placeholderText: Translation.tr("User name")
        inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        onAccepted: passwordField.forceActiveFocus()
    }

    MaterialTextField {
        id: passwordField
        Layout.fillWidth: true
        placeholderText: root.eap === "tls" ? Translation.tr("Certificate password") : Translation.tr("Password")
        echoMode: TextInput.Password
        inputMethodHints: Qt.ImhSensitiveData
        onAccepted: root.submit()
    }

    MaterialTextField {
        id: domainField
        Layout.fillWidth: true
        placeholderText: root.ca === "system" ? Translation.tr("Server domain") : Translation.tr("Server domain (optional)")
        inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText | Qt.ImhUrlCharactersOnly
        onAccepted: root.submit()
    }

    SubtleNoticeBox {
        Layout.fillWidth: true
        visible: root.needsDomain
        materialIcon: "warning"
        text: Translation.tr("Without a server domain, a fake network nearby could steal your password. You can find it in the Wi-Fi instructions from your school or workplace.")
    }

    ColumnLayout {
        Layout.fillWidth: true
        visible: root.showMore
        spacing: 10

        ContentSubsection {
            title: Translation.tr("Sign-in method")
            ConfigSelectionArray {
                currentValue: root.eap
                onSelected: value => {
                    root.eap = value;
                    if (value !== "ttls")
                        root.phase2 = "mschapv2";
                }
                options: [
                    { displayName: "PEAP", icon: "", value: "peap", enabled: !root.suiteB },
                    { displayName: "TTLS", icon: "", value: "ttls", enabled: !root.suiteB },
                    { displayName: "TLS", icon: "", value: "tls" }
                ]
            }
        }

        ContentSubsection {
            title: Translation.tr("Your certificate")
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                RippleButtonWithIcon {
                    enabled: root.eap === "tls" && !certPicker.running
                    colBackground: Appearance.colors.colLayer3
                    colBackgroundHover: Appearance.colors.colLayer3Hover
                    materialIcon: "upload_file"
                    mainText: Translation.tr("Choose file")
                    onClicked: root.pickCertificate("client")
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.clientCertName || root.clientCert.split("/").pop()
                    textFormat: Text.PlainText
                    elide: Text.ElideMiddle
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.eap === "tls" ? Appearance.colors.colOnLayer2 : Appearance.colors.colSubtext
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Inner authentication")
            ConfigSelectionArray {
                // Nothing selected under TLS, which has no inner method.
                currentValue: root.eap === "tls" ? "" : root.phase2
                onSelected: value => root.phase2 = value
                options: [
                    { displayName: "MSCHAPv2", icon: "", value: "mschapv2", enabled: root.eap !== "tls" },
                    { displayName: "PAP", icon: "", value: "pap", enabled: root.eap === "ttls" }
                ]
            }
        }

        MaterialTextField {
            id: anonField
            Layout.fillWidth: true
            placeholderText: Translation.tr("Anonymous identity (optional)")
            inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        }

        ContentSubsection {
            title: Translation.tr("CA certificate")
            ConfigSelectionArray {
                currentValue: root.ca
                onSelected: value => root.ca = value
                options: [
                    { displayName: Translation.tr("Use system certificates"), icon: "verified_user", value: "system" },
                    { displayName: Translation.tr("Use a certificate file"), icon: "description", value: "file" },
                    { displayName: Translation.tr("Don't verify"), icon: "remove_moderator", value: "none" }
                ]
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 6
                spacing: 10

                RippleButtonWithIcon {
                    enabled: root.ca === "file" && !certPicker.running
                    colBackground: Appearance.colors.colLayer3
                    colBackgroundHover: Appearance.colors.colLayer3Hover
                    materialIcon: "upload_file"
                    mainText: Translation.tr("Choose file")
                    onClicked: root.pickCertificate("ca")
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.caFileName || root.caFile.split("/").pop()
                    textFormat: Text.PlainText
                    elide: Text.ElideMiddle
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.ca === "file" ? Appearance.colors.colOnLayer2 : Appearance.colors.colSubtext
                }
            }

            SubtleNoticeBox {
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: root.ca === "none"
                materialIcon: "warning"
                text: Translation.tr("Without this check, a fake network nearby could steal your password. Only choose this if your school or workplace tells you to.")
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        RippleButton {
            implicitWidth: moreRow.implicitWidth + 24
            implicitHeight: 32
            buttonRadius: Appearance.rounding.full
            colBackground: Appearance.colors.colLayer3
            colBackgroundHover: Appearance.colors.colLayer3Hover
            onClicked: root.showMore = !root.showMore

            contentItem: ButtonContentRow {
                id: moreRow
                spacing: 4
                MaterialSymbol {
                    text: root.showMore ? "expand_less" : "expand_more"
                    iconSize: 16
                    color: Appearance.colors.colOnLayer3
                }
                StyledText {
                    text: root.showMore ? Translation.tr("Fewer options") : Translation.tr("More options")
                    color: Appearance.colors.colOnLayer3
                }
            }
        }

        Item {
            Layout.fillWidth: true
        }

        // A form with no Cancel of its own still gets one while it signs in.
        RippleButton {
            visible: root.showCancel || root.busy
            implicitWidth: 80
            implicitHeight: 32
            buttonRadius: Appearance.rounding.full
            colBackground: Appearance.colors.colLayer3
            colBackgroundHover: Appearance.colors.colLayer3Hover
            onClicked: {
                if (root.busy)
                    Network.stopSignIn();
                else
                    root.removeUnusedPicks(true);
                if (root.network) {
                    root.network.askingPassword = false;
                    root.network.connectionError = "";
                }
                passwordField.text = "";
            }

            contentItem: StyledText {
                horizontalAlignment: Text.AlignHCenter
                text: Translation.tr("Cancel")
                color: Appearance.colors.colOnLayer3
            }
        }

        RippleButton {
            implicitWidth: signInRow.implicitWidth + 28
            implicitHeight: 32
            buttonRadius: Appearance.rounding.full
            colBackground: Appearance.colors.colPrimary
            colBackgroundHover: Appearance.colors.colPrimaryHover
            enabled: root.canSignIn
            onClicked: root.submit()

            contentItem: ButtonContentRow {
                id: signInRow
                spacing: 4
                MaterialSymbol {
                    text: root.busy ? "hourglass_top" : "login"
                    iconSize: 16
                    color: Appearance.colors.colOnPrimary
                }
                StyledText {
                    text: root.busy ? Translation.tr("Connecting...") : Translation.tr("Sign in")
                    color: Appearance.colors.colOnPrimary
                }
            }
        }
    }
}
