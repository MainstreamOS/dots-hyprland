import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.widgets

ContentPage {
    id: root
    forceWidth: true

    // The advanced controls replace terminal space, keeping the page's total
    // height the same whether their options are expanded or collapsed.
    readonly property real advancedControlsHeight: advancedOptionsRow.implicitHeight + advancedOptionsRow.parent.spacing
        + (Config.options.recovery.showAdvanced ? advancedOptions.implicitHeight + advancedOptions.Layout.topMargin + advancedOptions.parent.spacing : 0)

    property string outputText: ""
    property bool isRunning: false
    property bool restoreSuccess: false
    // The restore wrapper's exit code 90: restored, but signing could not be carried over.
    property bool restoreNeedsSecureBootOff: false

    // Held in QML state from the moment the user submits the password
    // until the restore process exits. Cleared from the visible field
    // immediately on submit, and from this property in onRunningChanged
    // / onExited so it doesn't linger longer than needed.
    property string pendingPassword: ""

    property bool snapshotsAvailable: true
    Process {
        id: snapshotProbe
        running: true
        // What the page offers is the boot-menu rollback, which needs the
        // snapshot service configured for this root, not merely a Btrfs one.
        command: ["sh", "-c", "test -f /etc/limine-snapper-sync.conf && test -f /etc/snapper/configs/root"]
        onExited: (code) => root.snapshotsAvailable = (code === 0)
    }

    // Boot entries are named for their kernel package; name the one the boot menu puts first.
    // A snapshot from before the rename still carries linux-mainstream*, listed by the new name.
    property string kernelEntry: "linux"
    Process {
        id: kernelEntryProbe
        running: true
        command: ["sh", "-c",
            "for k in mainstream-performance mainstream linux; do "
            + "grep -qxF -e \"$k\" -e \"linux-$k\" /usr/lib/modules/*/pkgbase 2>/dev/null && { echo \"$k\"; exit 0; }; "
            + "done; cat /usr/lib/modules/*/pkgbase 2>/dev/null | head -n 1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const name = this.text.trim();
                if (name.length > 0)
                    root.kernelEntry = name;
            }
        }
    }

    function startRestore() {
        if (isRunning) return;
        if (passwordField.text.length === 0) {
            outputText = Translation.tr("Enter your password to start the restore.");
            return;
        }
        outputText = "";
        restoreSuccess = false;
        restoreNeedsSecureBootOff = false;
        pendingPassword = passwordField.text;
        passwordField.text = "";
        restoreProc.stdinEnabled = true;
        restoreProc.running = true;
        isRunning = true;
    }

    function startRepair() {
        if (isRunning) return;
        outputText = "";
        keyringMode = false;
        repairProc.command = ["pkexec", "/usr/bin/mainstream-repair"];
        repairProc.running = true;
        isRunning = true;
    }

    // Selects the completion wording; a keyring repair fixes pacman, not the
    // running shell, so telling the user to restart Hyprland would misdirect.
    property bool keyringMode: false

    function startKeyringRepair() {
        if (isRunning) return;
        outputText = "";
        keyringMode = true;
        repairProc.command = ["pkexec", "/usr/local/bin/mainstream-keyring-repair"];
        repairProc.running = true;
        isRunning = true;
    }

    Process {
        id: rebootProc
        command: ["systemctl", "reboot"]
    }

    // Privileged install repair: re-asserts the plugin machinery + configs
    // and rebuilds the Hyprland plugins via pkexec (its own polkit prompt),
    // streaming into the same output pane as the snapshot restore.
    Process {
        id: repairProc
        stdout: SplitParser {
            onRead: data => { root.outputText += data + "\n"; }
        }
        stderr: SplitParser {
            onRead: data => { root.outputText += data + "\n"; }
        }
        onExited: (exitCode, exitStatus) => {
            root.isRunning = false;
            root.outputText = root.outputText.replace(/\s+$/, "");
            if (exitCode === 0 && root.keyringMode) {
                root.outputText += "\n\n" + Translation.tr("Package keys repaired. Updates work again.");
            } else if (exitCode === 0) {
                root.outputText += "\n\n" + Translation.tr("Repair complete. Restart Hyprland for rebuilt components to load.");
            } else if (exitCode === 126 || exitCode === 127) {
                root.outputText += "\n\n" + Translation.tr("Repair was cancelled or not authorized.");
            } else {
                root.outputText += "\n\n" + Translation.tr("Repair finished with exit code %1.").arg(exitCode);
            }
        }
    }

    Process {
        id: restoreProc
        // sudo -S reads the password from stdin (written in
        // onRunningChanged below). Drops the SUDO_ASKPASS dance —
        // matches the Update panel's authentication pattern.
        command: ["sudo", "-S", "/usr/bin/limine-restore-auto"]
        stdout: SplitParser {
            onRead: data => { root.outputText += data + "\n"; }
        }
        stderr: SplitParser {
            onRead: data => { root.outputText += data + "\n"; }
        }
        onRunningChanged: {
            // When the process flips idle → running, push the password
            // into stdin and close the pipe so sudo's read returns
            // immediately. Same pattern as disk-mounter.qml.
            if (running && root.pendingPassword.length > 0) {
                write(root.pendingPassword + "\n");
                root.pendingPassword = "";
                stdinEnabled = false;
            }
        }
        onExited: (exitCode, exitStatus) => {
            root.isRunning = false;
            // Defensive: clear any straggler password from QML state.
            root.pendingPassword = "";
            // sudo writes a recognisable line to stderr on auth failure;
            // surface a clearer message than a bare "exit code 1".
            const authFailed = root.outputText.indexOf("incorrect password") !== -1
                || root.outputText.indexOf("Sorry, try again") !== -1;
            if (authFailed) {
                root.outputText += "\n" + Translation.tr("Authentication failed — wrong password. Try again.");
                return;
            }
            if (exitCode === 0 || exitCode === 90) {
                root.restoreNeedsSecureBootOff = (exitCode === 90);
                root.restoreSuccess = true;
            } else if (exitCode === 91) {
                root.outputText += "\n" + Translation.tr("The snapshot was restored, but the boot loader could not be prepared for it, so this computer may not start. Do not restart. Restore the snapshot again.");
            } else {
                root.outputText += "\n" + Translation.tr("Restore finished with exit code %1.").arg(exitCode);
            }
        }
    }

    ContentSection {
        id: tipsSection
        visible: !Config.options.recovery.disableTips
        icon: "healing"
        title: Translation.tr("If something breaks")

        NoticeBox {
            Layout.fillWidth: true
            visible: root.snapshotsAvailable
            materialIcon: "restore"
            text: Translation.tr("Don't panic. Your pre-update snapshot is waiting for you. Simply reboot your computer to recover.")
        }

        NoticeBox {
            Layout.fillWidth: true
            visible: !root.snapshotsAvailable
            materialIcon: "info"
            text: Translation.tr("Snapshots were never set up on this install, so there are none to roll back to. Repair Install below still puts the system's own files right.")
        }

        Rectangle {
            visible: root.snapshotsAvailable
            Layout.fillWidth: true
            implicitHeight: recoveryColumn.implicitHeight + 24
            radius: Appearance.rounding.normal
            color: Appearance.colors.colLayer1

            ColumnLayout {
                id: recoveryColumn
                anchors {
                    fill: parent
                    margins: 12
                }
                spacing: 6

                RowLayout {
                    spacing: 8
                    MaterialSymbol {
                        text: "menu_book"
                        iconSize: Appearance.font.pixelSize.large
                        color: Appearance.colors.colSubtext
                        Layout.alignment: Qt.AlignVCenter
                    }
                    StyledText {
                        text: Translation.tr("Recovering from your boot screen (Limine)")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnLayer1
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    wrapMode: Text.Wrap
                    textFormat: Text.RichText
                    text: Translation.tr(`1. Use the <b>arrow keys</b> to find <b>"Snapshots"</b> in the boot menu<br>2. Press <b>Enter</b> to expand the list of available snapshots<br>3. Choose the snapshot taken <b>before the update</b><br>4. Press <b>Enter</b> to boot into that snapshot<br>5. Test your system. If issues persist, try an earlier snapshot<br>6. When satisfied, return here and run <b>Restore Snapshot</b> to make it permanent<br>7. Reboot and choose <b>"%1"</b>, the entry right under the Mainstream OS list`).arg(root.kernelEntry)
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer1
                    lineHeight: 1.4
                }
            }
        }
    }

    ContentSection {
        icon: "system_update_alt"
        title: Translation.tr("System Restore")

        headerExtra: [
            RippleButtonWithIcon {
                materialIcon: "build"
                mainText: Translation.tr("Repair Install")
                enabled: !root.isRunning
                onClicked: root.startRepair()
            },
            RippleButtonWithIcon {
                materialIcon: "key"
                mainText: Translation.tr("Repair Package Keys")
                enabled: !root.isRunning
                onClicked: root.startKeyringRepair()
            },
            RippleButtonWithIcon {
                materialIcon: "content_copy"
                mainText: Translation.tr("Copy")
                onClicked: {
                    Quickshell.clipboardText = root.outputText;
                }
            }
        ]

        Rectangle {
            Layout.fillWidth: true
            // Recover hidden instructions' space, then allow for the new controls.
            implicitHeight: Math.max(80, 200 + (Config.options.recovery.disableTips ? tipsSection.implicitHeight + root.sectionSpacing : 0)
                - root.advancedControlsHeight)
            radius: Appearance.rounding.small
            color: Appearance.colors.colLayer0
            clip: true

            Flickable {
                id: outputFlickable
                anchors {
                    fill: parent
                    margins: 10
                }
                contentHeight: outputDisplay.implicitHeight
                clip: true
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds

                StyledText {
                    id: outputDisplay
                    width: outputFlickable.width
                    text: root.outputText || (root.snapshotsAvailable
                        ? Translation.tr("Enter your password and press \"Restore Snapshot\" to begin.")
                        : Translation.tr("Press \"Repair Install\" or \"Repair Package Keys\" to begin."))
                    font.family: Appearance.font.family.monospace
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.outputText ? Appearance.colors.colOnLayer0 : Appearance.m3colors.m3outlineVariant
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }

                onContentHeightChanged: {
                    if (root.isRunning) {
                        contentY = Math.max(0, contentHeight - height);
                    }
                }

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                }
            }

            Rectangle {
                visible: root.isRunning
                anchors {
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                height: 3
                color: Appearance.m3colors.m3primary
                radius: 2

                SequentialAnimation on opacity {
                    running: root.isRunning
                    loops: Animation.Infinite
                    NumberAnimation { from: 0.3; to: 1.0; duration: 800 }
                    NumberAnimation { from: 1.0; to: 0.3; duration: 800 }
                }
            }
        }

        ConfigRow {
            id: advancedOptionsRow
            ConfigSwitch {
                buttonIcon: "tune"
                text: Translation.tr("Show advanced options")
                checked: Config.options.recovery.showAdvanced
                onCheckedChanged: Config.options.recovery.showAdvanced = checked
            }
            Item { Layout.fillWidth: true }
        }

        ConfigRow {
            // Inline password field. Submitted via sudo -S stdin in
            // startRestore() \u2014 same UX as the Update panel. Visible
            // field clears the moment the user clicks Restore so the
            // password doesn't sit on screen during the restore.
            Rectangle {
                visible: root.snapshotsAvailable
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                radius: Appearance.rounding.small
                color: Appearance.colors.colLayer1
                border.color: passwordField.activeFocus ? Appearance.m3colors.m3primary : Appearance.m3colors.m3outlineVariant
                border.width: 1

                TextInput {
                    id: passwordField
                    anchors {
                        fill: parent
                        leftMargin: 12
                        rightMargin: 12
                    }
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: TextInput.Password
                    passwordCharacter: "\u2022"
                    color: Appearance.colors.colOnLayer1
                    font.family: Appearance.font.family.main
                    font.pixelSize: Appearance.font.pixelSize.small
                    selectByMouse: true
                    enabled: !root.isRunning
                    onAccepted: {
                        if (!root.isRunning) root.startRestore();
                    }

                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: passwordField.text.length === 0 && !passwordField.activeFocus
                        text: Translation.tr("Password")
                        color: Appearance.m3colors.m3outlineVariant
                        font: passwordField.font
                    }
                }
            }
            RippleButtonWithIcon {
                visible: root.snapshotsAvailable
                materialIcon: root.isRunning ? "hourglass_top" : "play_arrow"
                mainText: root.isRunning ? Translation.tr("Restoring\u2026") : Translation.tr("Restore Snapshot")
                enabled: !root.isRunning && passwordField.text.length > 0
                onClicked: root.startRestore()
            }
            RippleButtonWithIcon {
                materialIcon: "delete"
                mainText: Translation.tr("Clear output")
                enabled: !root.isRunning
                onClicked: root.outputText = ""
            }
        }

        ContentSubsection {
            id: advancedOptions
            title: Translation.tr("Advanced")
            visible: Config.options.recovery.showAdvanced

            ConfigSwitch {
                buttonIcon: "lightbulb"
                text: Translation.tr("Disable tips")
                checked: Config.options.recovery.disableTips
                onCheckedChanged: Config.options.recovery.disableTips = checked
            }
        }

    }

    // Success overlay — parented to Overlay.overlay (the QtQuick.Controls
    // window-level layer) so it sits on top of all content regardless of how
    // ContentPage lays out its children internally.
    // Fills the full window and uses the window background color from settings.qml.
    Rectangle {
        parent: Overlay.overlay
        visible: root.restoreSuccess
        anchors.fill: parent
        color: Appearance.m3colors.m3background

        ColumnLayout {
            id: successCol
            anchors.centerIn: parent
            width: 320
            spacing: 16

            MaterialSymbol {
                Layout.alignment: Qt.AlignHCenter
                text: "check_circle"
                iconSize: 48
                color: Appearance.m3colors.m3primary
            }

            StyledText {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: Translation.tr("Your snapshot has been successfully restored!")
                font.pixelSize: Appearance.font.pixelSize.large
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }

            StyledText {
                visible: root.restoreNeedsSecureBootOff
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: Translation.tr("Secure Boot signing could not be set up for the restored system, so it starts only with Secure Boot off. Turn Secure Boot off in UEFI setup when you restart, then set it up again in Settings > Gaming.")
                color: Appearance.colors.colOnLayer1
            }

            RippleButtonWithIcon {
                Layout.alignment: Qt.AlignHCenter
                materialIcon: "restart_alt"
                mainText: Translation.tr("Reboot Now")
                onClicked: rebootProc.running = true
            }
        }
    }
}
