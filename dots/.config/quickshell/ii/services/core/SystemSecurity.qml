pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import QtQuick
import Quickshell

/**
 * SystemSecurity: Secure Boot, and what Easy Anti-Cheat on Linux checks
 * before it lets a protected game start. Shown in Settings > Gaming.
 *
 * scripts/security/security-status.sh reads unprivileged system state and the
 * cache in /var/lib/mainstream/security-state.json. Every privileged change
 * runs through /usr/lib/mainstream/system-security via pkexec.
 */
Singleton {
    id: root

    readonly property string scriptPath: Quickshell.shellPath("scripts/security/security-status.sh")
    readonly property string helperPath: "/usr/lib/mainstream/system-security"
    readonly property string mockEnv: String(Quickshell.env("QS_SECURITY_MOCK_JSON") ?? "").trim()

    HelperStatus {
        id: core
        scriptPath: root.scriptPath
        helperPath: root.helperPath
        mockEnv: root.mockEnv
        unsupportedReason: root.unsupportedReason
        applyFields: s => root.applyFields(s)
        onHelperFinished: (action, scope, code, detail) => root.helperFinished(action, scope, code, detail)
        onHelperMissing: scope => {
            root.busyScope = "";
            root.fail(scope, Translation.tr("Update Mainstream to manage security settings."));
        }
        onWatchAdded: leaveTimer.stop()
        onWatchRemoved: {
            if (core.watchers === 0)
                leaveTimer.restart();
        }
    }

    readonly property alias loaded: core.loaded
    // The last probe gave no usable answer. What was read before stays, since
    // an empty answer would otherwise read as "Legacy BIOS".
    readonly property alias probeFailed: core.probeFailed
    property string unsupportedReason: ""
    property bool helper: false
    property bool uefi: false
    property bool secureBoot: false
    property bool setupMode: false
    property bool sbctlKeysExist: false
    property bool sbctlVerified: false
    // The keys are on their own subvolume, which a restored snapshot leaves
    // alone, so a system that lost sight of them can have signing set up again.
    property bool signingKeysKept: false
    // The firmware's db no longer holds the signing certificate, as after a BIOS
    // update put the factory keys back.
    property bool firmwareKeysReset: false
    // Reset, or cleared for enrolling: the firmware holds none of this system's keys right now.
    readonly property bool firmwareLacksKeys: root.firmwareKeysReset || root.setupMode
    // The probe counts BitLocker as Windows too.
    property bool windowsDetected: false

    // What Easy Anti-Cheat reads, as it stands in this session.
    property bool tpm2: false
    property bool measuredBoot: false
    property bool iommu: false
    property bool iommuPassthrough: false
    // On in the firmware, even where this session's kernel leaves it unused.
    property bool iommuFirmware: false
    property string lockdown: "unknown"
    property bool kexecDisabled: false
    property bool bpfLsm: false
    // The anti-cheat start: the kernel, its separate signed start, and whether this
    // session came through it.
    property bool acKernelInstalled: false
    property bool acStartReady: false
    property bool acStartedThroughIt: false
    // The last restart was meant to go through it and the firmware passed over that.
    property bool acStartSkipped: false
    readonly property bool lockedDown: root.lockdown === "integrity" || root.lockdown === "confidentiality"

    readonly property alias unsupportedText: core.unsupportedText

    readonly property alias stateKnown: core.stateKnown
    // A kernel option change rebuilds the same boot image.
    readonly property bool canChangeBoot: root.stateKnown && root.helper && !root.busy && !SystemKernels.busy
        && GamingTuning.busyKind !== "kernelopt" && root.unsupportedReason === ""
    readonly property alias pendingPill: core.pendingPill

    // Kept here so it survives the page being rebuilt on a theme change.
    readonly property alias busyAction: core.busyAction
    readonly property alias busy: core.busy
    // Off until Epic recognizes Mainstream's signing key for Easy Anti-Cheat on Linux, which is all
    // they are for. It shows the Anti-Cheat Games and Secure Boot sections, their search results and
    // the Anti-Cheat kernel in Settings.
    readonly property bool antiCheatOffered: false
    // The section the running change reports to.
    property string busyScope: ""
    property string errorScope: ""
    property string lastError: ""
    property string statusScope: ""
    property string statusMessage: ""

    // Closing Settings while the helper runs would cut a change short.
    property alias closeRefused: core.closeRefused
    // An Anti-Cheat restart is under way, so the session is about to end. The
    // probe still sees this boot as skipped, which is no longer news.
    property bool restarting: false

    function clearError() {
        root.lastError = "";
        root.errorScope = "";
    }

    function clearStatus() {
        root.statusMessage = "";
        root.statusScope = "";
    }

    function fail(scope, message) {
        root.clearStatus();
        root.errorScope = scope;
        root.lastError = message;
    }

    function succeed(scope, message) {
        root.clearError();
        root.statusScope = scope;
        root.statusMessage = message;
    }

    function watch() {
        core.watch();
    }

    function unwatch() {
        core.unwatch();
    }

    Timer {
        id: leaveTimer
        interval: 1000
        onTriggered: {
            if (core.watchers > 0)
                return;
            root.clearError();
            root.clearStatus();
        }
    }

    // Set by Settings while its window is not the active one.
    property alias paused: core.paused

    function refresh(force) {
        core.refresh(force);
    }

    function applyFields(s) {
        if (s.error !== undefined)
            return false;

        const ac = (s.antiCheat && typeof s.antiCheat === "object") ? s.antiCheat : {};

        root.unsupportedReason = typeof s.unsupportedReason === "string" ? s.unsupportedReason : "";
        root.helper = s.helper === true;
        root.uefi = s.uefi === true;
        root.secureBoot = s.secureBoot === true;
        root.setupMode = s.setupMode === true;
        root.sbctlKeysExist = s.sbctlKeysExist === true;
        root.sbctlVerified = s.sbctlVerified === true;
        root.signingKeysKept = s.signingKeysKept === true;
        root.firmwareKeysReset = s.firmwareKeysReset === true;
        root.windowsDetected = s.windowsDetected === true;
        root.tpm2 = ac.tpm2 === true;
        root.measuredBoot = ac.measuredBoot === true;
        root.iommu = ac.iommu === true;
        root.iommuPassthrough = ac.iommuPassthrough === true;
        root.iommuFirmware = ac.iommuFirmware === true;
        root.lockdown = typeof ac.lockdown === "string" ? ac.lockdown : "unknown";
        root.kexecDisabled = ac.kexecDisabled === true;
        root.bpfLsm = ac.bpfLsm === true;
        root.acKernelInstalled = ac.kernelInstalled === true;
        // Without the CA in db the firmware refuses the start, and setting it up again enrolls it.
        // The cached CA state outlives a firmware key reset, so the reset and Setup Mode count too.
        root.acStartReady = ac.startReady === true && ac.certificateEnrolled === true && !root.firmwareLacksKeys;
        root.acStartedThroughIt = ac.startedThroughIt === true;
        root.acStartSkipped = ac.startSkipped === true;
        return true;
    }

    function runHelper(action, scope) {
        if (root.busy || SystemKernels.busy || GamingTuning.busyKind === "kernelopt")
            return;
        root.clearError();
        root.clearStatus();
        root.busyScope = scope;
        core.runHelper(action, scope, [action]);
    }

    // The helper's own message is English and written for the log, so the
    // exit code picks the sentence shown.
    function failureText(action, code) {
        if (code === 7)
            return Translation.tr("Another system update is already running. Try again once it finishes.");
        if (code === 4)
            return Translation.tr("Couldn't install a required package. Check your internet connection and try again.");
        if (code === 3 && action === "sb-restore" && root.unsupportedText.length === 0)
            return root.antiCheatOffered
                ? Translation.tr("Couldn't find your system's signing keys. Turn Secure Boot off in UEFI setup, or clear the keys there and set up Secure Boot again.")
                : Translation.tr("Couldn't find your system's signing keys. Turn Secure Boot off in UEFI setup.");
        if (code === 3) {
            return root.unsupportedText.length > 0
                ? root.unsupportedText
                : Translation.tr("Your system doesn't meet the requirements for this action right now.");
        }
        switch (action) {
        case "sb-enable":
            return root.sbctlKeysExist
                ? Translation.tr("Couldn't enroll your Secure Boot keys.")
                : Translation.tr("Couldn't create and enroll Secure Boot keys.");
        case "sb-sign":
            return Translation.tr("Couldn't re-sign boot files.");
        case "sb-restore":
            return Translation.tr("Couldn't restore signing.");
        case "ac-setup":
            return code === 6
                ? Translation.tr("Not enough free space on the boot partition to set up Anti-Cheat mode.")
                : Translation.tr("Couldn't set up Anti-Cheat mode.");
        case "ac-start":
            return Translation.tr("Couldn't restart into Anti-Cheat mode.");
        case "ac-remove":
            return Translation.tr("Couldn't remove Anti-Cheat mode.");
        default:
            return Translation.tr("Couldn't apply the change.");
        }
    }

    function successSummary(action) {
        switch (action) {
        case "sb-enable":
            return Translation.tr("Secure Boot keys enrolled and boot files signed. Restart and turn on Secure Boot in UEFI setup if it isn't on already.");
        case "sb-sign":
            return Translation.tr("Boot files re-signed and verified.");
        case "sb-restore":
            return Translation.tr("Signing restored. Boot files are signed and verified.");
        case "ac-setup":
            return Translation.tr("Anti-Cheat mode is ready. Restart into it before launching a protected game.");
        case "ac-remove":
            return Translation.tr("Anti-Cheat mode removed.");
        default:
            return "";
        }
    }

    function helperFinished(action, scope, code, detail) {
        root.busyScope = "";
        if (code === 0) {
            const summary = root.successSummary(action);
            if (summary.length > 0)
                root.succeed(scope, summary);
            if (action === "ac-start")
                root.restarting = true;
        } else {
            if (detail.length > 0)
                console.warn(`[SystemSecurity] ${action} exited with ${code}: ${detail}`);
            root.fail(scope, root.failureText(action, code));
        }
    }

    function enableSecureBoot(scope) {
        root.runHelper("sb-enable", scope ?? "secureBoot");
    }

    function resignBoot(scope) {
        root.runHelper("sb-sign", scope ?? "secureBoot");
    }

    function restoreSigning(scope) {
        root.runHelper("sb-restore", scope ?? "secureBoot");
    }

    function setUpAntiCheat() {
        root.runHelper("ac-setup", "antiCheat");
    }

    function startAntiCheat() {
        root.runHelper("ac-start", "antiCheat");
    }

    function removeAntiCheat() {
        root.runHelper("ac-remove", "antiCheat");
    }
}
