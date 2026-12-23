import QtQuick
import QtQuick.Layouts
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets

// Setting up a PC for games that use Easy Anti-Cheat on Linux, as steps that
// tick themselves off from what the PC reports. The step to do now holds the
// button, and an undone step comes back when something regresses.
ContentSection {
    id: root
    objectName: "antiCheat"
    icon: "sports_esports"
    title: Translation.tr("Anti-Cheat Games")

    readonly property string eacKernel: SystemKernels.eacKernel
    readonly property var kernelInfo: SystemKernels.info(root.eacKernel)
    readonly property bool driverMissing: SystemKernels.loaded && root.kernelInfo.driverMissing
    readonly property bool driverUnsupported: SystemKernels.loaded && root.kernelInfo.driverUnsupported

    // Why no step can be acted on, or nothing.
    readonly property string blocked: {
        if (!SystemSecurity.loaded)
            return "loading";
        if (!SystemSecurity.uefi)
            return "legacy";
        if (!SystemSecurity.helper)
            return "update";
        if (SystemSecurity.unsupportedReason === "snapshot")
            return "snapshot";
        return "";
    }

    // Mainstream's keys are in the firmware and on this system.
    readonly property bool keysEnrolled: SystemSecurity.sbctlKeysExist && !SystemSecurity.firmwareLacksKeys
    // Intel kernels leave the IOMMU unused outside Anti-Cheat mode, so the firmware's table says it's on.
    readonly property bool iommuOn: SystemSecurity.iommuFirmware || SystemSecurity.iommu

    readonly property var done: [
        (root.kernelInfo.installed || SystemSecurity.acKernelInstalled) && !root.driverMissing,
        SystemSecurity.setupMode
            || ((SystemSecurity.sbctlKeysExist || SystemSecurity.signingKeysKept) && !SystemSecurity.firmwareLacksKeys),
        root.keysEnrolled && SystemSecurity.sbctlVerified,
        root.keysEnrolled && SystemSecurity.secureBoot && SystemSecurity.tpm2 && root.iommuOn,
        SystemSecurity.acStartReady,
        SystemSecurity.acStartedThroughIt
    ]
    readonly property int doneCount: root.done.filter(d => d).length
    readonly property bool setupDone: root.done.slice(0, root.done.length - 1).every(d => d)
    // The one step to do now, or -1.
    readonly property int currentStep: root.blocked.length > 0 ? -1 : root.done.indexOf(false)

    // Only true while running in Anti-Cheat mode, whose kernel options set them.
    readonly property bool iommuActive: SystemSecurity.iommu && !SystemSecurity.iommuPassthrough
    readonly property bool sessionPassed: root.iommuActive && SystemSecurity.measuredBoot && SystemSecurity.bpfLsm
        && SystemSecurity.lockedDown && SystemSecurity.kexecDisabled
    readonly property bool allPassed: root.doneCount === root.done.length && root.sessionPassed

    readonly property bool showRemove: SystemSecurity.loaded && SystemSecurity.acStartReady
    readonly property int rowCount: 7 + (root.showRemove ? 1 : 0)

    readonly property bool canRestartToFirmware: !SystemSecurity.busy && !SystemSecurity.restarting
        && !SystemKernels.busy && !GamingTuning.busy

    // Why Anti-Cheat mode can't be set up yet, or nothing.
    readonly property string startBlocked: {
        if (!SystemSecurity.uefi)
            return Translation.tr("Anti-Cheat mode requires UEFI firmware.");
        if (!SystemSecurity.sbctlKeysExist)
            return Translation.tr("Set up Secure Boot in the Secure Boot section first.");
        if (SystemSecurity.firmwareLacksKeys)
            return Translation.tr("Enroll your Secure Boot keys again in the Secure Boot section first.");
        if (!SystemSecurity.acKernelInstalled)
            return Translation.tr("Install the Mainstream Anti-Cheat kernel in the Kernel section first.");
        return "";
    }

    // Why the Anti-Cheat kernel can't be installed here, or nothing.
    readonly property string installBlocked: {
        if (!SystemKernels.loaded)
            return "";
        const reason = SystemKernels.installBlocked(root.eacKernel);
        if (reason.length > 0)
            return reason;
        if (SystemKernels.busy && SystemKernels.busyKernel !== root.eacKernel)
            return Translation.tr("Wait for the other kernel change to finish.");
        return "";
    }

    // One confirmation is open at a time.
    PanelState {
        id: panels
        watchSecurity: true
        watchKernels: true
    }

    Component.onCompleted: {
        SystemSecurity.watch();
        SystemKernels.watch();
    }
    Component.onDestruction: {
        SystemSecurity.unwatch();
        SystemKernels.unwatch();
    }

    // The step's button that restarts into UEFI setup, and its confirmation.
    component FirmwareRestart: ColumnLayout {
        id: firmwareRestart
        required property string panel

        Layout.fillWidth: true
        spacing: 0

        ActionButton {
            visible: panels.openPanel !== firmwareRestart.panel
            variant: "primary"
            materialIcon: "restart_alt"
            caption: Translation.tr("Restart to UEFI setup")
            enabled: root.canRestartToFirmware
            onClicked: panels.toggle(firmwareRestart.panel)
        }

        Loader {
            Layout.fillWidth: true
            active: panels.openPanel === firmwareRestart.panel
            visible: active
            sourceComponent: ConfirmRow {
                prompt: Translation.tr("Restart into UEFI setup now? Save any open work first.")
                actionVariant: "primary"
                actionIcon: "restart_alt"
                actionText: Translation.tr("Restart now")
                actionEnabled: root.canRestartToFirmware
                onCanceled: panels.close()
                onConfirmed: {
                    panels.close();
                    Session.rebootToFirmware();
                }
            }
        }
    }

    // One step of the setup, joined to the rows around it. Its body shows while it's the step to do now.
    component StepRow: GroupedRowBackground {
        id: stepRow
        required property int step
        property string title: ""
        // What has to happen first, shown while the step waits its turn.
        property string waitsFor: ""
        property Component bodyComponent: null
        readonly property bool isDone: root.done[stepRow.step] === true
        readonly property bool isCurrent: root.currentStep === stepRow.step

        index: stepRow.step + 1
        count: root.rowCount
        outerRadius: Appearance.rounding.normal
        innerRadius: Appearance.rounding.unsharpenmore
        Layout.fillWidth: true
        implicitHeight: stepLayout.implicitHeight + Appearance.rounding.small * 2
        color: Appearance.colors.colLayer1

        RowLayout {
            id: stepLayout
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: Appearance.rounding.small
            }
            spacing: 10

            MaterialSymbol {
                Layout.alignment: Qt.AlignTop
                text: stepRow.isDone ? "check_circle" : `counter_${stepRow.step + 1}`
                iconSize: Appearance.font.pixelSize.larger
                color: stepRow.isDone ? Appearance.m3colors.m3success
                    : stepRow.isCurrent ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: stepRow.isCurrent ? Font.Medium : Font.Normal
                    color: stepRow.isDone || stepRow.isCurrent ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                    text: stepRow.title
                }

                Caption {
                    visible: !stepRow.isDone && !stepRow.isCurrent && root.currentStep >= 0 && stepRow.waitsFor.length > 0
                    text: stepRow.waitsFor
                }

                Loader {
                    Layout.fillWidth: true
                    active: stepRow.isCurrent && stepRow.bodyComponent !== null
                    visible: active
                    sourceComponent: stepRow.bodyComponent
                }
            }
        }
    }

    Caption {
        Layout.bottomMargin: 4
        text: Translation.tr("Prepare your PC for Easy Anti-Cheat on Linux. Each game still runs its own check at launch.")
    }

    NoticeBox {
        Layout.fillWidth: true
        materialIcon: "schedule"
        text: Translation.tr("Mainstream's signing key is awaiting approval from Epic Games. Protected games won't accept Anti-Cheat mode yet, though setting up now prepares your PC.")
    }

    NoticeBox {
        Layout.fillWidth: true
        visible: SystemSecurity.closeRefused && SystemSecurity.busyScope === "antiCheat"
        materialIcon: "lock"
        text: Translation.tr("Settings will stay open until this finishes.")
    }

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 2

        // The header: what this is and how far along the PC is.
        GroupedRowBackground {
            index: 0
            count: root.rowCount
            outerRadius: Appearance.rounding.normal
            innerRadius: Appearance.rounding.unsharpenmore
            Layout.fillWidth: true
            implicitHeight: headerColumn.implicitHeight + Appearance.rounding.small * 2
            color: Appearance.colors.colLayer1

            ColumnLayout {
                id: headerColumn
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: Appearance.rounding.small
                }
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    MaterialSymbol {
                        text: "shield"
                        iconSize: Appearance.font.pixelSize.hugeass
                        color: SystemSecurity.acStartedThroughIt && root.sessionPassed ? Appearance.m3colors.m3success
                            : root.setupDone ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            StyledText {
                                text: Translation.tr("Anti-Cheat setup")
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.normal
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnLayer1
                            }

                            StatusPill {
                                caption: {
                                    if (!SystemSecurity.loaded)
                                        return SystemSecurity.pendingPill;
                                    if (!SystemSecurity.uefi)
                                        return Translation.tr("Legacy BIOS");
                                    if (!SystemSecurity.helper)
                                        return Translation.tr("Update needed");
                                    if (SystemSecurity.unsupportedReason === "snapshot")
                                        return Translation.tr("Snapshot");
                                    if (!root.done[0] && SystemKernels.loaded && !root.kernelInfo.cpuSupported)
                                        return Translation.tr("Unavailable");
                                    if (SystemSecurity.acStartedThroughIt)
                                        return root.allPassed ? Translation.tr("In use") : Translation.tr("Attention needed");
                                    if (root.setupDone)
                                        return root.driverUnsupported ? Translation.tr("Attention needed") : Translation.tr("Ready");
                                    return Translation.tr("%1 of %2 done").arg(root.doneCount).arg(root.done.length);
                                }
                                tone: {
                                    if (root.blocked.length > 0)
                                        return "neutral";
                                    if (SystemSecurity.acStartedThroughIt)
                                        return root.allPassed ? "success" : "neutral";
                                    return root.setupDone && !root.driverUnsupported ? "accent" : "neutral";
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                            }
                        }

                        Caption {
                            text: Translation.tr("Follow these steps to set up Anti-Cheat mode. Normal startup stays untouched, and restarting returns to normal mode.")
                        }
                    }
                }

                NoticeBox {
                    Layout.fillWidth: true
                    visible: SystemSecurity.probeFailed
                    materialIcon: "error"
                    text: Translation.tr("Couldn't read security status. Try refreshing.")
                }

                NoticeBox {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    materialIcon: SystemSecurity.acStartedThroughIt && root.allPassed ? "verified_user" : "info"
                    text: {
                        switch (root.blocked) {
                        case "legacy":
                            return Translation.tr("Anti-Cheat mode requires UEFI firmware and isn't available in Legacy BIOS mode.");
                        case "update":
                            return Translation.tr("Update Mainstream to set up Anti-Cheat mode.");
                        case "snapshot":
                            return Translation.tr("Boot and security setup can't change while running from a snapshot. Restart into the main system first.");
                        case "loading":
                            return "";
                        }
                        if (SystemSecurity.acStartedThroughIt) {
                            if (root.doneCount < root.done.length)
                                return Translation.tr("Anti-Cheat mode is running, but some setup steps still need attention.");
                            return root.sessionPassed
                                ? Translation.tr("Anti-Cheat mode is active and all local checks passed. Restarting your PC returns to normal mode automatically.")
                                : Translation.tr("Anti-Cheat mode is running, but some session protections didn't activate. See Easy Anti-Cheat checks below.");
                        }
                        // The step that carries this notice is not the one to do now.
                        if (SystemSecurity.acStartSkipped && !SystemSecurity.restarting && root.currentStep !== 5)
                            return Translation.tr("Your PC booted normally instead. Turn off Fast Boot in UEFI setup, or pick \"Mainstream OS (Anti-Cheat)\" in the boot menu (F12 Gigabyte, F8 ASUS, F11 MSI/ASRock).");
                        return "";
                    }
                }
            }
        }

        StepRow {
            step: 0
            title: Translation.tr("Install Anti-Cheat kernel")

            bodyComponent: Component {
                ColumnLayout {
                    spacing: 8

                    Caption {
                        text: {
                            if (SystemKernels.busyKernel === root.eacKernel && SystemKernels.busy)
                                return Translation.tr("Downloading and installing. This can take several minutes.");
                            if (root.driverMissing)
                                return Translation.tr("The Anti-Cheat kernel is missing its NVIDIA modules. Remove and reinstall it in the Kernel section above.");
                            return Translation.tr("Mainstream installs a locked-down kernel alongside current kernels. Normal startup stays untouched.");
                        }
                    }

                    Caption {
                        visible: !root.kernelInfo.installed && root.installBlocked.length > 0
                        text: root.installBlocked
                    }

                    ActionButton {
                        visible: !root.kernelInfo.installed && panels.openPanel !== "ac-install"
                        variant: "primary"
                        materialIcon: "download"
                        caption: Translation.tr("Install")
                        busyCaption: Translation.tr("Installing…")
                        busy: SystemKernels.busy && SystemKernels.busyKernel === root.eacKernel
                        enabled: SystemKernels.loaded && SystemKernels.canChange && !SystemSecurity.busy && !SystemSecurity.restarting
                            && root.installBlocked.length === 0
                        onClicked: panels.toggle("ac-install")
                    }

                    Loader {
                        Layout.fillWidth: true
                        active: panels.openPanel === "ac-install"
                        visible: active
                        sourceComponent: ConfirmRow {
                            prompt: root.kernelInfo.downloadBytes > 0
                                ? Translation.tr("Install the Anti-Cheat kernel (~%1 MB download)? Normal startup won't change.")
                                    .arg(SystemKernels.downloadMb(root.eacKernel))
                                : Translation.tr("Install the Anti-Cheat kernel? Normal startup won't change.")
                            actionVariant: "primary"
                            actionIcon: "download"
                            actionText: Translation.tr("Install")
                            actionEnabled: SystemKernels.canChange && root.installBlocked.length === 0
                            onCanceled: panels.close()
                            onConfirmed: {
                                panels.close();
                                SystemKernels.install(root.eacKernel);
                            }
                        }
                    }

                    ScopeMessage {
                        forScope: SystemKernels.messageScope
                    }
                }
            }
        }

        StepRow {
            step: 1
            title: Translation.tr("Prepare UEFI for signing keys")
            waitsFor: Translation.tr("Install the Anti-Cheat kernel first.")

            bodyComponent: Component {
                ColumnLayout {
                    spacing: 8

                    Caption {
                        text: {
                            if (SystemSecurity.firmwareKeysReset)
                                return Translation.tr("A BIOS update reset your PC's Secure Boot keys. Open Secure Boot settings in UEFI setup and clear the keys to enter Setup Mode.");
                            if (SystemSecurity.secureBoot && !SystemSecurity.sbctlKeysExist && !SystemSecurity.signingKeysKept)
                                return Translation.tr("Secure Boot is on, but Mainstream has no signing keys for your PC. Clear the Secure Boot keys in UEFI setup to enter Setup Mode.");
                            return Translation.tr("Open Secure Boot settings in UEFI setup, then clear or delete the Secure Boot keys to enter Setup Mode.");
                        }
                    }

                    Caption {
                        visible: SystemSecurity.windowsDetected
                        text: Translation.tr("Windows or BitLocker was found on your PC. Pause BitLocker in Windows or keep the 48-digit recovery key ready before clearing Secure Boot keys.")
                    }

                    FirmwareRestart {
                        panel: "ac-clear"
                    }
                }
            }
        }

        StepRow {
            id: keysStep
            // Keys are made, or the saved ones go back in.
            readonly property bool enrolling: SystemSecurity.setupMode
            readonly property bool restoring: !SystemSecurity.setupMode && !SystemSecurity.sbctlKeysExist
                && SystemSecurity.signingKeysKept && !SystemSecurity.firmwareLacksKeys
            readonly property bool resigning: !SystemSecurity.setupMode && root.keysEnrolled && !SystemSecurity.sbctlVerified

            step: 2
            title: Translation.tr("Enroll signing keys")
            waitsFor: Translation.tr("Prepare UEFI for signing keys first.")

            bodyComponent: Component {
                ColumnLayout {
                    spacing: 8

                    Caption {
                        text: {
                            if (keysStep.enrolling)
                                return SystemSecurity.sbctlKeysExist
                                    ? Translation.tr("Setup Mode is ready. Mainstream enrolls saved signing keys with Microsoft's keys and signs boot files.")
                                    : Translation.tr("Setup Mode is ready. Mainstream creates signing keys, enrolls them with Microsoft's keys, and signs boot files.");
                            if (keysStep.restoring)
                                return Translation.tr("Your PC was restored from an older snapshot, and saved signing keys are still on disk. Restore signing to continue.");
                            if (keysStep.resigning)
                                return SystemSecurity.secureBoot
                                    ? Translation.tr("Signing keys are enrolled, but boot files aren't verified. Re-sign them before restarting your PC.")
                                    : Translation.tr("Signing keys are enrolled, but boot files aren't verified. Re-sign them before turning on Secure Boot.");
                            return "";
                        }
                    }

                    NoticeBox {
                        Layout.fillWidth: true
                        visible: keysStep.enrolling && SystemSecurity.windowsDetected
                        materialIcon: "warning"
                        text: Translation.tr("Windows or BitLocker was found on this computer. Enrolling Secure Boot keys changes what BitLocker checks at startup (PCR 7) once: pause BitLocker in Windows or have your 48-digit BitLocker recovery key ready first. Microsoft's certificates stay enrolled, so Windows 11 and anti-cheat games on Windows keep working.")
                    }

                    Caption {
                        visible: keysStep.enrolling
                        text: Translation.tr("Snapshots taken before Secure Boot was enabled can't boot while Secure Boot is turned on.")
                    }

                    ActionButton {
                        visible: keysStep.enrolling && panels.openPanel !== "ac-enroll"
                        variant: "primary"
                        materialIcon: "key"
                        caption: SystemSecurity.sbctlKeysExist ? Translation.tr("Enroll keys") : Translation.tr("Create and enroll keys")
                        busyCaption: SystemSecurity.sbctlKeysExist ? Translation.tr("Enrolling keys…") : Translation.tr("Creating and enrolling keys…")
                        busy: SystemSecurity.busyAction === "sb-enable"
                        enabled: SystemSecurity.canChangeBoot
                        onClicked: panels.toggle("ac-enroll")
                    }

                    Loader {
                        Layout.fillWidth: true
                        active: keysStep.enrolling && panels.openPanel === "ac-enroll"
                        visible: active
                        sourceComponent: ConfirmRow {
                            prompt: {
                                if (SystemSecurity.sbctlKeysExist) {
                                    return SystemSecurity.windowsDetected
                                        ? Translation.tr("Enroll your signing keys in UEFI firmware? Your boot files will be signed and verified first. BitLocker will ask for its recovery key on the next Windows boot unless it's paused. Pause BitLocker in Windows or have your 48-digit recovery key ready.")
                                        : Translation.tr("Enroll your signing keys in UEFI firmware? Your boot files will be signed and verified first.");
                                }
                                return SystemSecurity.windowsDetected
                                    ? Translation.tr("Create and enroll signing keys in UEFI firmware? Your boot files will be signed and verified first. BitLocker will ask for its recovery key on the next Windows boot unless it's paused. Pause BitLocker in Windows or have your 48-digit recovery key ready.")
                                    : Translation.tr("Create and enroll signing keys in UEFI firmware? Your boot files will be signed and verified first.");
                            }
                            actionVariant: "primary"
                            actionIcon: "key"
                            actionText: SystemSecurity.sbctlKeysExist ? Translation.tr("Enroll") : Translation.tr("Create and enroll")
                            actionEnabled: SystemSecurity.canChangeBoot
                            onCanceled: panels.close()
                            onConfirmed: {
                                panels.close();
                                SystemSecurity.enableSecureBoot("antiCheat");
                            }
                        }
                    }

                    ActionButton {
                        visible: keysStep.restoring
                        variant: "primary"
                        materialIcon: "key"
                        caption: Translation.tr("Restore signing")
                        busyCaption: Translation.tr("Restoring signing…")
                        busy: SystemSecurity.busyAction === "sb-restore"
                        enabled: SystemSecurity.canChangeBoot
                        onClicked: SystemSecurity.restoreSigning("antiCheat")
                    }

                    ActionButton {
                        visible: keysStep.resigning
                        variant: "primary"
                        materialIcon: "verified"
                        caption: Translation.tr("Re-sign boot files")
                        busyCaption: Translation.tr("Re-signing…")
                        busy: SystemSecurity.busyAction === "sb-sign"
                        enabled: SystemSecurity.canChangeBoot
                        onClicked: SystemSecurity.resignBoot("antiCheat")
                    }
                }
            }
        }

        StepRow {
            id: firmwareStep
            readonly property var missing: [
                !SystemSecurity.secureBoot ? Translation.tr("Secure Boot") : "",
                !SystemSecurity.tpm2 ? Translation.tr("Security chip (TPM 2.0, also called fTPM, PTT, or Security Device)") : "",
                !root.iommuOn ? Translation.tr("Memory protection (IOMMU, also called AMD-Vi, VT-d, or DMA protection)") : ""
            ].filter(item => item.length > 0)

            step: 3
            title: Translation.tr("Turn on UEFI security features")
            waitsFor: Translation.tr("Enroll signing keys first.")

            bodyComponent: Component {
                ColumnLayout {
                    spacing: 8

                    Caption {
                        text: {
                            if (firmwareStep.missing.length > 1)
                                return Translation.tr("Restart into UEFI setup and turn on these features:");
                            if (!SystemSecurity.secureBoot)
                                return Translation.tr("Restart into UEFI setup, open Secure Boot settings, and turn on Secure Boot.");
                            if (!SystemSecurity.tpm2)
                                return Translation.tr("Restart into UEFI setup and turn on the security chip (TPM 2.0). It may be called fTPM, PTT, or Security Device.");
                            return Translation.tr("Restart into UEFI setup and turn on memory protection (IOMMU). It may be called AMD-Vi, VT-d, or DMA protection.");
                        }
                    }

                    Repeater {
                        model: firmwareStep.missing.length > 1 ? firmwareStep.missing : []

                        RowLayout {
                            id: missingRow
                            required property string modelData
                            Layout.fillWidth: true
                            spacing: 8

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignTop
                                text: "toggle_off"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colSubtext
                            }
                            Caption {
                                color: Appearance.colors.colOnLayer1
                                text: missingRow.modelData
                            }
                        }
                    }

                    FirmwareRestart {
                        panel: "ac-uefi"
                    }
                }
            }
        }

        StepRow {
            step: 4
            title: Translation.tr("Set up Anti-Cheat mode")
            waitsFor: Translation.tr("Turn on UEFI security features first.")

            bodyComponent: Component {
                ColumnLayout {
                    spacing: 8

                    Caption {
                        text: Translation.tr("Mainstream adds a separate Anti-Cheat boot entry using the Anti-Cheat kernel. Normal startup stays untouched.")
                    }

                    Caption {
                        visible: root.startBlocked.length > 0
                        text: root.startBlocked
                    }

                    ActionButton {
                        variant: "primary"
                        materialIcon: "rocket_launch"
                        caption: Translation.tr("Set up")
                        busyCaption: Translation.tr("Setting up…")
                        busy: SystemSecurity.busyAction === "ac-setup"
                        enabled: SystemSecurity.canChangeBoot && root.startBlocked.length === 0
                        onClicked: SystemSecurity.setUpAntiCheat()
                    }
                }
            }
        }

        StepRow {
            // Why the Anti-Cheat kernel can't start with this graphics driver, or nothing.
            readonly property string driverBlocked: {
                if (root.driverUnsupported)
                    return Translation.tr("The NVIDIA driver isn't supported on this kernel yet.");
                if (root.driverMissing)
                    return Translation.tr("NVIDIA modules for this kernel aren't installed. Remove and reinstall this kernel to add them.");
                return "";
            }
            readonly property bool skipped: SystemSecurity.acStartSkipped && !SystemSecurity.restarting

            id: startStep
            step: 5
            title: Translation.tr("Restart into Anti-Cheat mode")
            waitsFor: Translation.tr("Set up Anti-Cheat mode first.")

            bodyComponent: Component {
                ColumnLayout {
                    spacing: 8

                    Caption {
                        text: Translation.tr("Starts your PC once in Anti-Cheat mode with session protections on. The next restart returns to normal mode.")
                    }

                    NoticeBox {
                        Layout.fillWidth: true
                        visible: startStep.skipped
                        materialIcon: "info"
                        text: Translation.tr("Your PC booted normally instead. Turn off Fast Boot in UEFI setup, or pick \"Mainstream OS (Anti-Cheat)\" in the boot menu (F12 Gigabyte, F8 ASUS, F11 MSI/ASRock).")
                    }

                    Caption {
                        visible: startStep.driverBlocked.length > 0
                        text: startStep.driverBlocked
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 8
                        visible: panels.openPanel !== "ac-start" && panels.openPanel !== "ac-fastboot"

                        ActionButton {
                            variant: "primary"
                            materialIcon: "restart_alt"
                            caption: Translation.tr("Restart into Anti-Cheat")
                            enabled: SystemSecurity.canChangeBoot && startStep.driverBlocked.length === 0
                            onClicked: panels.toggle("ac-start")
                        }

                        ActionButton {
                            visible: startStep.skipped
                            materialIcon: "settings_power"
                            caption: Translation.tr("Restart to UEFI setup")
                            enabled: root.canRestartToFirmware
                            onClicked: panels.toggle("ac-fastboot")
                        }
                    }

                    Loader {
                        Layout.fillWidth: true
                        active: panels.openPanel === "ac-start"
                        visible: active
                        sourceComponent: ConfirmRow {
                            prompt: Translation.tr("Restart into Anti-Cheat mode now? Save any open work first.")
                            actionVariant: "primary"
                            actionIcon: "restart_alt"
                            actionText: Translation.tr("Restart now")
                            actionEnabled: SystemSecurity.canChangeBoot
                            onCanceled: panels.close()
                            onConfirmed: {
                                panels.close();
                                SystemSecurity.startAntiCheat();
                            }
                        }
                    }

                    Loader {
                        Layout.fillWidth: true
                        active: panels.openPanel === "ac-fastboot"
                        visible: active
                        sourceComponent: ConfirmRow {
                            prompt: Translation.tr("Restart into UEFI setup now? Save any open work first.")
                            actionVariant: "primary"
                            actionIcon: "restart_alt"
                            actionText: Translation.tr("Restart now")
                            actionEnabled: root.canRestartToFirmware
                            onCanceled: panels.close()
                            onConfirmed: {
                                panels.close();
                                Session.rebootToFirmware();
                            }
                        }
                    }
                }
            }
        }

        // Kept within reach even when an earlier step has come undone.
        Loader {
            Layout.fillWidth: true
            active: root.showRemove
            visible: active
            sourceComponent: GroupedRowBackground {
                index: 7
                count: root.rowCount
                outerRadius: Appearance.rounding.normal
                innerRadius: Appearance.rounding.unsharpenmore
                Layout.fillWidth: true
                implicitHeight: removeColumn.implicitHeight + Appearance.rounding.small * 2
                color: Appearance.colors.colLayer1

                RowLayout {
                    id: removeColumn
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: Appearance.rounding.small
                    }
                    spacing: 10

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignTop
                        text: "delete"
                        iconSize: Appearance.font.pixelSize.larger
                        color: Appearance.colors.colSubtext
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        StyledText {
                            Layout.fillWidth: true
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnLayer1
                            text: Translation.tr("Remove Anti-Cheat mode")
                        }

                        Caption {
                            text: SystemSecurity.acStartedThroughIt
                                ? Translation.tr("Restart into normal mode to remove Anti-Cheat mode.")
                                : Translation.tr("Removes the Anti-Cheat boot entry. Keeps the Anti-Cheat kernel and leaves normal startup untouched.")
                        }

                        ActionButton {
                            visible: panels.openPanel !== "ac-remove"
                            materialIcon: "delete"
                            caption: Translation.tr("Remove")
                            busyCaption: Translation.tr("Removing…")
                            busy: SystemSecurity.busyAction === "ac-remove"
                            enabled: SystemSecurity.canChangeBoot && !SystemSecurity.acStartedThroughIt
                            onClicked: panels.toggle("ac-remove")
                        }

                        Loader {
                            Layout.fillWidth: true
                            active: panels.openPanel === "ac-remove"
                            visible: active
                            sourceComponent: ConfirmRow {
                                prompt: Translation.tr("Remove Anti-Cheat mode? The Anti-Cheat kernel will stay installed, and your normal boot setup won't change.")
                                actionIcon: "delete"
                                actionText: Translation.tr("Remove")
                                actionEnabled: SystemSecurity.canChangeBoot
                                onCanceled: panels.close()
                                onConfirmed: {
                                    panels.close();
                                    SystemSecurity.removeAntiCheat();
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    ScopeMessage {
        forScope: "antiCheat"
    }

    // What Easy Anti-Cheat itself checks at launch, for troubleshooting.
    SecurityCard {
        id: checksCard
        // "met" | "unmet" | "later" (checked in Anti-Cheat mode) | "pending" (waits on Epic)
        readonly property bool inMode: SystemSecurity.acStartedThroughIt
        readonly property string iommuNote: {
            if (SystemSecurity.iommu && SystemSecurity.iommuPassthrough)
                return Translation.tr("IOMMU is currently in passthrough mode.");
            if (!root.iommuOn)
                return Translation.tr("Turn on IOMMU in UEFI setup. It may be called AMD-Vi, VT-d, or DMA protection.");
            return checksCard.inMode
                ? Translation.tr("Didn't activate during this boot.")
                : Translation.tr("Turned on in UEFI setup. Checked in Anti-Cheat mode.");
        }
        readonly property var checks: [
            {
                state: SystemSecurity.secureBoot ? "met" : "unmet",
                what: Translation.tr("Secure Boot is on"),
                note: Translation.tr("Turn on Secure Boot in UEFI setup.")
            },
            {
                state: SystemSecurity.tpm2 ? "met" : "unmet",
                what: Translation.tr("Security chip is on (TPM 2.0)"),
                note: Translation.tr("Turn on the TPM in UEFI setup. It may be called fTPM, PTT or Security Device.")
            },
            {
                state: checksCard.inMode ? (root.iommuActive ? "met" : "unmet") : (root.iommuOn ? "later" : "unmet"),
                what: Translation.tr("Devices cannot read game memory (IOMMU)"),
                note: checksCard.iommuNote
            },
            {
                state: checksCard.inMode ? (SystemSecurity.measuredBoot ? "met" : "unmet") : "later",
                what: Translation.tr("Startup is recorded by the security chip (measured boot)")
            },
            {
                state: checksCard.inMode ? (SystemSecurity.bpfLsm ? "met" : "unmet") : "later",
                what: Translation.tr("Games can guard their own memory (BPF)")
            },
            {
                state: checksCard.inMode ? (SystemSecurity.lockedDown ? "met" : "unmet") : "later",
                what: Translation.tr("Kernel is locked against changes (lockdown)")
            },
            {
                state: checksCard.inMode ? (SystemSecurity.kexecDisabled ? "met" : "unmet") : "later",
                what: Translation.tr("Kernel cannot be swapped while running (kexec off)")
            },
            {
                state: "pending",
                what: Translation.tr("Kernel is signed by a trusted publisher"),
                note: checksCard.inMode
                    ? Translation.tr("This session is signed by Mainstream. Protected games will accept it once Epic approves Mainstream's signing key.")
                    : Translation.tr("Anti-Cheat mode uses a Mainstream-signed kernel. Protected games will accept it once Epic approves Mainstream's signing key.")
            }
        ]
        // The ones a PC can pass by itself, all but the publisher's signature.
        readonly property int localCount: checksCard.checks.length - 1
        readonly property int localMet: checksCard.checks.filter(check => check.state === "met").length
        property bool open: checksCard.inMode && checksCard.localMet < checksCard.localCount

        available: SystemSecurity.loaded
        icon: "fact_check"
        title: Translation.tr("Easy Anti-Cheat checks")
        pillText: {
            if (!SystemSecurity.loaded)
                return SystemSecurity.pendingPill;
            return checksCard.inMode ? Translation.tr("%1 of %2 passing").arg(checksCard.localMet).arg(checksCard.localCount) : Translation.tr("Normal mode");
        }
        pillTone: checksCard.inMode && checksCard.localMet === checksCard.localCount ? "success" : "neutral"
        description: Translation.tr("Technical checks Easy Anti-Cheat runs at game launch. Five of them only activate in Anti-Cheat mode.")
        detailVisible: checksCard.open && SystemSecurity.loaded

        ActionButton {
            materialIcon: checksCard.open ? "expand_less" : "expand_more"
            caption: checksCard.open ? Translation.tr("Hide checks") : Translation.tr("Show checks")
            onClicked: checksCard.open = !checksCard.open
        }

        detailComponent: Component {
            ColumnLayout {
                spacing: 10

                Repeater {
                    model: checksCard.checks

                    RowLayout {
                        id: checkRow
                        required property var modelData
                        readonly property string note: checkRow.modelData.note
                            ?? (checkRow.modelData.state === "later" ? Translation.tr("Checked in Anti-Cheat mode.") : Translation.tr("Didn't activate during this boot."))
                        Layout.fillWidth: true
                        spacing: 10

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignTop
                            text: {
                                switch (checkRow.modelData.state) {
                                case "met":
                                    return "check_circle";
                                case "unmet":
                                    return "radio_button_unchecked";
                                default:
                                    return "schedule";
                                }
                            }
                            iconSize: Appearance.font.pixelSize.larger
                            color: checkRow.modelData.state === "met" ? Appearance.m3colors.m3success : Appearance.colors.colSubtext
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colOnLayer1
                                text: checkRow.modelData.what
                            }
                            Caption {
                                visible: checkRow.modelData.state !== "met"
                                text: checkRow.note
                            }
                        }
                    }
                }
            }
        }
    }
}
