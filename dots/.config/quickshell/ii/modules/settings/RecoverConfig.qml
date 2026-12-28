import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settings.terminal
import "session-cache.js" as SessionCache

ContentPage {
    id: root
    forceWidth: true

    // The advanced controls replace terminal space, keeping the page's total
    // height the same whether their options are expanded or collapsed.
    readonly property real advancedControlsHeight: advancedOptionsRow.implicitHeight + advancedOptionsRow.parent.spacing
        + (advancedOptionsLoader.active && advancedOptionsLoader.item
            ? advancedOptionsLoader.item.implicitHeight + advancedOptionsLoader.Layout.topMargin + advancedOptionsLoader.parent.spacing
            : 0)

    property alias outputText: outputBox.text
    property bool isRunning: false
    property bool restoreSuccess: false
    // The restore wrapper's exit code 90: restored, but signing could not be carried over.
    property bool restoreNeedsSecureBootOff: false
    // Unloading the page would kill a run, so the window keeps it while one is going.
    readonly property bool holdsWindow: root.isRunning
    // Set by the window when it refused to leave this page.
    property bool leaveRefused: false
    onIsRunningChanged: if (!isRunning) leaveRefused = false

    // Cleared from the field on submit and from here once sudo has read it.
    property string pendingPassword: ""
    // The wrapper's expect echoes its first spawn, which only happens once sudo let it in.
    property bool restoreStarted: false

    property bool snapshotsAvailable: true
    // Only the ISO and updatems-system install the key repair tool.
    property bool keyRepairPresent: true
    // Boot entries are named for their kernel package; name the one the boot menu puts first.
    // A snapshot from before the rename still carries linux-mainstream*, listed by the new name.
    property string kernelEntry: "linux"

    SudoAccess {
        id: sudoAccess
        running: false
    }

    Component.onCompleted: {
        const cached = SessionCache.getRecoverStatic();
        if (cached !== null)
            root.showStatic(cached);
        staticProbe.running = true;
    }

    function showStatic(found) {
        root.snapshotsAvailable = found.snapshotsAvailable;
        root.keyRepairPresent = found.keyRepairPresent;
        sudoAccess.isAdmin = found.isAdmin;
        root.kernelEntry = found.kernelEntry;
    }

    // Four local checks in one run. The last answers show until it's done, since
    // a kernel may have been installed or removed meanwhile.
    Process {
        id: staticProbe
        running: false
        command: ["sh", "-c",
            "test -f /etc/limine-snapper-sync.conf && test -f /etc/snapper/configs/root && echo snapshots=1 || echo snapshots=0; "
            + "test -x /usr/local/bin/mainstream-keyring-repair && echo keyrepair=1 || echo keyrepair=0; "
            + "g=$(id -nG 2>/dev/null); if [ -z \"$g\" ] || printf '%s\\n' $g | grep -qx wheel; then echo admin=1; else echo admin=0; fi; "
            + "kname=''; for k in mainstream-performance mainstream linux; do "
            + "grep -qxF -e \"$k\" -e \"linux-$k\" /usr/lib/modules/*/pkgbase 2>/dev/null && { kname=\"$k\"; break; }; "
            + "done; [ -z \"$kname\" ] && kname=$(cat /usr/lib/modules/*/pkgbase 2>/dev/null | head -n 1); "
            + "printf 'kernel=%s\\n' \"$kname\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = this.text;
                const flag = k => new RegExp("^" + k + "=1$", "m").test(out);
                const m = out.match(/^kernel=(.*)$/m);
                const kname = m ? m[1].trim() : "";
                const found = {
                    snapshotsAvailable: flag("snapshots"),
                    keyRepairPresent: flag("keyrepair"),
                    isAdmin: flag("admin"),
                    kernelEntry: kname.length > 0 ? kname : "linux"
                };
                SessionCache.setRecoverStatic(found);
                root.showStatic(found);
            }
        }
    }

    function startRestore() {
        if (isRunning) return;
        if (passwordBox.field.text.length === 0) {
            outputText = Translation.tr("Enter your password to start the restore.");
            return;
        }
        outputBox.clear();
        restoreSuccess = false;
        restoreNeedsSecureBootOff = false;
        restoreStarted = false;
        pendingPassword = passwordBox.field.text;
        passwordBox.field.text = "";
        restoreProc.stdinEnabled = true;
        restoreProc.running = true;
        isRunning = true;
    }

    // Selects the completion wording; a keyring repair fixes pacman, not the
    // running shell, so telling the user to restart Hyprland would misdirect.
    property bool keyringMode: false

    function startRepair(helper, keyring) {
        if (isRunning) return;
        outputBox.clear();
        keyringMode = keyring;
        repairProc.command = ["pkexec", helper];
        repairProc.running = true;
        isRunning = true;
    }

    // Re-asserts the plugin machinery and configs, or the package keys, as root
    // through pkexec's own prompt.
    Process {
        id: repairProc
        stdout: SplitParser {
            onRead: data => outputBox.queue(data + "\n")
        }
        stderr: SplitParser {
            onRead: data => outputBox.queue(data + "\n")
        }
        onExited: (exitCode, exitStatus) => {
            outputBox.flush();
            root.isRunning = false;
            root.outputText = root.outputText.replace(/\s+$/, "");
            if (exitCode === 0 && root.keyringMode) {
                root.outputText += "\n\n" + Translation.tr("Mainstream's package keys are working. Run the update again, and it will also get Arch's newest keys if needed.");
            } else if (exitCode === 0) {
                root.outputText += "\n\n" + Translation.tr("Repair complete. Restart Hyprland for rebuilt components to load.");
            } else if (exitCode === 3 && !root.keyringMode) {
                root.outputText += "\n\n" + Translation.tr("An update or another repair is already running, so this repair didn't start.");
            } else if (exitCode === 126 || exitCode === 127) {
                root.outputText += "\n\n" + Translation.tr("Repair was cancelled or not authorized.");
            } else {
                root.outputText += "\n\n" + Translation.tr("Repair finished with exit code %1.").arg(exitCode);
            }
        }
    }

    Process {
        id: restoreProc
        // sudo -S reads the password from stdin, written as the process starts.
        command: ["sudo", "-S", "/usr/bin/limine-restore-auto"]
        stdout: SplitParser {
            onRead: data => {
                if (data.indexOf("spawn ") === 0)
                    root.restoreStarted = true;
                outputBox.queue(data + "\n");
            }
        }
        stderr: SplitParser {
            onRead: data => outputBox.queue(data + "\n")
        }
        onRunningChanged: {
            // Closing stdin after the one line makes sudo's read return at once.
            if (running && root.pendingPassword.length > 0) {
                write(root.pendingPassword + "\n");
                root.pendingPassword = "";
                stdinEnabled = false;
            }
        }
        onExited: (exitCode, exitStatus) => {
            outputBox.flush();
            root.isRunning = false;
            root.pendingPassword = "";
            if (exitCode === 1 && !root.restoreStarted) {
                root.outputText += "\n" + (sudoAccess.notAllowed(root.outputText)
                    ? Translation.tr("This account can't restore snapshots. An administrator can run the restore, or make this account an administrator in Settings > Accounts.")
                    : Translation.tr("Authentication failed — wrong password. Try again."));
                return;
            }
            if (exitCode === 0 || exitCode === 90) {
                root.restoreNeedsSecureBootOff = (exitCode === 90);
                root.restoreSuccess = true;
            } else if (exitCode === 91) {
                root.outputText += "\n" + Translation.tr("The snapshot was restored, but the boot loader couldn't be updated, so your PC may fail to boot. Don't restart. Run Restore Snapshot again.");
            } else if (exitCode === 92) {
                root.outputText += "\n" + Translation.tr("You're not booted into a snapshot, so there's nothing to restore. Follow the steps above to boot into one first.");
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

                StyledText {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    wrapMode: Text.Wrap
                    text: Translation.tr("A snapshot restores system packages and settings. The desktop's own files live in the home folder, so they'll stay on the newer release.")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colSubtext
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
                onClicked: root.startRepair("/usr/bin/mainstream-repair", false)
            },
            RippleButtonWithIcon {
                materialIcon: "key"
                mainText: Translation.tr("Repair Package Keys")
                enabled: !root.isRunning && root.keyRepairPresent
                onClicked: root.startRepair("/usr/local/bin/mainstream-keyring-repair", true)
                StyledToolTip {
                    extraVisibleCondition: !root.keyRepairPresent
                    text: Translation.tr("Your PC doesn't have the key repair tool yet. Run an update once, then try again.")
                }
            },
            RippleButtonWithIcon {
                materialIcon: "content_copy"
                mainText: Translation.tr("Copy")
                onClicked: {
                    Quickshell.clipboardText = root.outputText;
                }
            }
        ]

        NoticeBox {
            id: leaveNotice
            Layout.fillWidth: true
            visible: root.leaveRefused && root.isRunning
            materialIcon: "hourglass_top"
            text: Translation.tr("Still working. Leaving this page now could cut it short, so wait until it finishes.")
        }

        TerminalOutput {
            id: outputBox
            Layout.fillWidth: true
            // Recover hidden instructions' space, then allow for the new controls.
            implicitHeight: Math.max(80, 200 + (Config.options.recovery.disableTips ? tipsSection.implicitHeight + root.sectionSpacing : 0)
                - root.advancedControlsHeight - spaceFor(leaveNotice))
            running: root.isRunning
            placeholderText: root.snapshotsAvailable
                ? Translation.tr("Enter your password and press \"Restore Snapshot\" to begin.")
                : Translation.tr("Press \"Repair Install\" or \"Repair Package Keys\" to begin.")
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
            // Dimmed rather than hidden without snapshots, which the tips explain.
            PasswordField {
                id: passwordBox
                enabled: root.snapshotsAvailable
                editable: !root.isRunning
                onAccepted: root.startRestore()
            }
            RippleButtonWithIcon {
                materialIcon: root.isRunning ? "hourglass_top" : "play_arrow"
                mainText: root.isRunning ? Translation.tr("Restoring…") : Translation.tr("Restore Snapshot")
                enabled: root.snapshotsAvailable && !root.isRunning && passwordBox.field.text.length > 0
                onClicked: root.startRestore()
            }
            RippleButtonWithIcon {
                materialIcon: "delete"
                mainText: Translation.tr("Clear output")
                enabled: !root.isRunning
                onClicked: outputBox.clear()
            }
        }

        Loader {
            id: advancedOptionsLoader
            Layout.fillWidth: true
            Layout.topMargin: 4
            active: Config.options.recovery.showAdvanced
            visible: active
            sourceComponent: ContentSubsection {
                title: Translation.tr("Advanced")
                Layout.topMargin: 0

                ConfigSwitch {
                    buttonIcon: "lightbulb"
                    text: Translation.tr("Disable tips")
                    checked: Config.options.recovery.disableTips
                    onCheckedChanged: Config.options.recovery.disableTips = checked
                }
            }
        }

    }

    // Parented to the window-level layer so it covers the whole page.
    Loader {
        visible: false
        active: root.restoreSuccess
        sourceComponent: Rectangle {
            parent: Overlay.overlay
            visible: true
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
                    text: SystemSecurity.antiCheatOffered
                        ? Translation.tr("Couldn't restore Secure Boot signing for this snapshot, so it can only boot with Secure Boot off. Disable Secure Boot in UEFI setup on restart, then set it up again in Settings > Gaming.")
                        : Translation.tr("Couldn't restore Secure Boot signing for this snapshot. It won't boot with Secure Boot on, so turn Secure Boot off in UEFI setup when restarting.")
                    color: Appearance.colors.colOnLayer1
                }

                RippleButtonWithIcon {
                    Layout.alignment: Qt.AlignHCenter
                    materialIcon: "restart_alt"
                    mainText: Translation.tr("Reboot Now")
                    onClicked: Session.reboot()
                }
            }
        }
    }
}
