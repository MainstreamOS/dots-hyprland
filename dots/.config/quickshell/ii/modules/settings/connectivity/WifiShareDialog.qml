import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets

// A QR code another device can scan to join a saved network. The password
// is read from the saved connection, never shown, and never put on a command
// line: it goes to the encoder on stdin, and the image lives in the user's
// runtime directory until this closes.
Popup {
    id: root

    required property string ssid
    // The network as it is on the air now. A saved home profile can outlive its
    // network's move to a sign-in, and its old password must not go in a code.
    property bool signsIn: false

    property string keyMgmt: ""
    property string psk: ""
    property bool hidden: false
    property string error: ""
    property bool ready: false
    // The file is made under a 077 umask, so even the fallback stays private.
    readonly property string imageDir: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell"
    readonly property string imagePath: imageDir + "/wifi-share.png"
    property int imageRevision: 0
    readonly property string signInError: Translation.tr("Networks that sign in with a user name can't be shared with a QR code.")

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    dim: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 24

    Overlay.modal: Rectangle { color: Appearance.colors.colScrim }

    background: Item {
        StyledRectangularShadow { target: bg }
        Rectangle { id: bg; anchors.fill: parent; radius: Appearance.rounding.large; color: Appearance.m3colors.m3surfaceContainerHigh }
    }

    onOpened: {
        root.error = "";
        root.ready = false;
        root.psk = "";
        if (root.signsIn) root.error = root.signInError;
        else secretsProc.running = true;
    }
    // Detached and on destruction: the popup can go without closing when its
    // row is rebuilt, and a child Process is killed along with it.
    Component.onDestruction: Quickshell.execDetached(["rm", "-f", root.imagePath])

    // The characters the format gives meaning to are escaped in both fields.
    function esc(s) {
        return String(s).replace(/([\\;,:"])/g, "\\$1");
    }

    function payload() {
        const mgmt = root.keyMgmt.toLowerCase();
        let type = "nopass";
        if (mgmt.indexOf("psk") !== -1 || mgmt.indexOf("sae") !== -1) type = "WPA";
        else if (mgmt === "none") type = "WEP";
        let out = "WIFI:T:" + type + ";S:" + root.esc(root.ssid) + ";";
        if (type !== "nopass") out += "P:" + root.esc(root.psk) + ";";
        if (root.hidden) out += "H:true;";
        return out + ";";
    }

    // Profiles are usually named after the network, but not always, so the
    // one whose stored network name matches is the one read. Each is looked
    // up by UUID, which needs no unescaping and can't match two profiles.
    // With two for one network, the active one wins, then the one that
    // connected last.
    Process {
        id: secretsProc
        command: ["sh", "-c",
            'target="$0";'
            + ' nmcli -t -f UUID,TYPE,ACTIVE,TIMESTAMP connection show 2>/dev/null | {'
            + ' best=""; last=-1;'
            + ' while IFS=: read -r uuid type active ts; do'
            + '   [ "$type" = 802-11-wireless ] || continue;'
            // Read unescaped: -g escapes ':' and '\\' by default, and the QR
            // code has its own escaping on top, so a password with either
            // character would reach the phone wrong.
            + '   ssid="$(nmcli -e no -g 802-11-wireless.ssid connection show uuid "$uuid" 2>/dev/null)";'
            + '   [ "$ssid" = "$target" ] || continue;'
            + '   if [ "$active" = yes ]; then best="$uuid"; break; fi;'
            + '   [ "${ts:-0}" -gt "$last" ] 2>/dev/null && { best="$uuid"; last="${ts:-0}"; };'
            + ' done;'
            + ' [ -n "$best" ] || exit 0; uuid="$best";'
            + ' km="$(nmcli -e no -s -g 802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2>/dev/null)";'
            + ' printf "keymgmt=%s\\n" "$km";'
            + ' printf "psk=%s\\n" "$(nmcli -e no -s -g 802-11-wireless-security.psk connection show uuid "$uuid" 2>/dev/null)";'
            // Static WEP is key-mgmt "none", with the key in the slot it sends with.
            + ' if [ "$km" = none ]; then'
            + '   idx="$(nmcli -e no -g 802-11-wireless-security.wep-tx-keyidx connection show uuid "$uuid" 2>/dev/null)";'
            + '   printf "wepkey=%s\\n" "$(nmcli -e no -s -g "802-11-wireless-security.wep-key${idx:-0}" connection show uuid "$uuid" 2>/dev/null)";'
            + ' fi;'
            + ' printf "hidden=%s\\n" "$(nmcli -e no -g 802-11-wireless.hidden connection show uuid "$uuid" 2>/dev/null)";'
            + ' echo found=1;'
            + ' }',
            root.ssid]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = this.text;
                const val = k => { const m = out.match(new RegExp("^" + k + "=(.*)$", "m")); return m ? m[1] : ""; };
                if (!/^found=1$/m.test(out)) {
                    root.error = Translation.tr("This network's saved details could not be read.");
                    return;
                }
                root.keyMgmt = val("keymgmt");
                root.psk = root.keyMgmt === "none" ? val("wepkey") : val("psk");
                root.hidden = val("hidden") === "yes";
                // An enterprise network signs each person in, which a QR code
                // can't carry. OWE has no password and encodes as nopass.
                if (/^wpa-eap|^ieee8021x$/.test(root.keyMgmt)) {
                    root.error = root.signInError;
                    return;
                }
                if ((root.keyMgmt === "none" || /psk|sae/.test(root.keyMgmt)) && root.psk.length === 0) {
                    root.error = Translation.tr("The password for this network is not stored where it can be read.");
                    return;
                }
                encodeProc.running = true;
            }
        }
    }

    Process {
        id: encodeProc
        command: ["sh", "-c", 'umask 077; mkdir -p "$0" && qrencode -o "$0/wifi-share.png" -s 10 -m 2 -l M', root.imageDir]
        stdinEnabled: true
        onRunningChanged: {
            if (running) {
                write(root.payload() + "\n");
                stdinEnabled = false;
            }
        }
        onExited: (code) => {
            if (code === 127) {
                root.error = Translation.tr("The QR code tool (qrencode) is not installed.");
            } else if (code !== 0) {
                root.error = Translation.tr("The QR code could not be made.");
            } else {
                root.imageRevision += 1;
                root.ready = true;
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 14

        StyledText {
            Layout.fillWidth: true
            Layout.maximumWidth: 300
            textFormat: Text.PlainText
            text: root.ssid
            font.pixelSize: Appearance.font.pixelSize.larger
            font.weight: Font.Medium
            color: Appearance.colors.colOnLayer3
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
        }

        // White only behind the code, so the messages stay in the theme's colors on the dialog itself.
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            visible: root.error.length === 0
            implicitWidth: 260
            implicitHeight: 260
            radius: Appearance.rounding.normal
            color: root.ready ? "white" : "transparent"

            Image {
                anchors.fill: parent
                anchors.margins: 10
                visible: root.ready
                cache: false
                fillMode: Image.PreserveAspectFit
                smooth: false
                source: root.ready ? ("file://" + root.imagePath + "?" + root.imageRevision) : ""
            }

            StyledText {
                anchors.centerIn: parent
                width: parent.width - 32
                visible: !root.ready
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
                text: Translation.tr("Preparing...")
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.maximumWidth: 300
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            visible: root.error.length > 0
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.m3colors.m3error
            text: root.error
        }

        StyledText {
            Layout.fillWidth: true
            Layout.maximumWidth: 300
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            visible: root.ready
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colSubtext
            text: Translation.tr("Point a phone's camera at this to join the network. The password stays inside the code.")
        }

        DialogButton {
            Layout.alignment: Qt.AlignHCenter
            buttonText: Translation.tr("Close")
            onClicked: root.close()
        }
    }
}
