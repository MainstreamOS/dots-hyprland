pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.services
import QtQuick
import Quickshell

/**
 * SystemKernels: the kernels Settings installs and removes, and which kernel
 * the boot menu starts next. Shown in Settings > Gaming.
 *
 * scripts/security/kernel-status.sh reads unprivileged system state. Every
 * change runs through /usr/lib/mainstream/mainstream-kernels via pkexec.
 * Results are shown through SystemSecurity, whose messages the sections of
 * the page share.
 */
Singleton {
    id: root

    readonly property string scriptPath: Quickshell.shellPath("scripts/security/kernel-status.sh")
    readonly property string helperPath: "/usr/lib/mainstream/mainstream-kernels"
    readonly property string mockEnv: String(Quickshell.env("QS_KERNELS_MOCK_JSON") ?? "").trim()
    readonly property string messageScope: "kernel"

    readonly property string standardKernel: "linux"
    readonly property string eacKernel: "mainstream-performance-eac"

    HelperStatus {
        id: core
        scriptPath: root.scriptPath
        helperPath: root.helperPath
        mockEnv: root.mockEnv
        unsupportedReason: root.unsupportedReason
        applyFields: s => root.applyFields(s)
        onHelperFinished: (action, kernel, code, detail) => root.helperFinished(action, kernel, code, detail)
        onHelperMissing: () => SystemSecurity.fail(root.messageScope, Translation.tr("Update Mainstream to manage kernels."))
    }

    readonly property alias loaded: core.loaded
    // The last probe gave no usable answer. What was read before stays.
    readonly property alias probeFailed: core.probeFailed
    property string unsupportedReason: ""
    property bool helper: false
    // Whether the helper installs and removes the standard kernel too. Older
    // ones refuse it.
    property bool canChangeStandard: false
    // Whether the helper knows Mainstream's kernels by their package names today.
    // Older ones know only the names the packages had before.
    property bool canUseNewNames: false
    // Whether the helper knows the anti-cheat kernel.
    property bool canUseEac: false
    // -1 while not known. Only root can read most EFI partitions, so the size
    // of the boot image is often not known here and the helper checks it.
    property real espFreeBytes: -1
    property real standardImageBytes: -1
    // The kernel the boot menu starts next, when the firmware's record of it
    // can be read, and whether that record can be changed from here.
    property string nextKernel: ""
    property bool canChooseNext: false
    // One entry per kernel, as the probe prints them.
    property var kernels: []
    // The package of every kernel this system can start, linux-lts and the
    // like included, as the helper counts them before a removal.
    property var installedKernels: []

    readonly property var unknownKernel: ({
        name: "",
        package: "",
        installed: false,
        running: false,
        available: false,
        cpuSupported: true,
        downloadBytes: -1,
        driverMissing: false,
        driverUnsupported: false
    })

    function info(name) {
        for (const kernel of root.kernels) {
            if (kernel.name === name)
                return kernel;
        }
        return root.unknownKernel;
    }

    // The helper refuses to remove the last kernel.
    function othersInstalled(name) {
        return root.installedKernels.some(base => base !== name);
    }

    function label(name) {
        switch (name) {
        case "linux":
            return Translation.tr("Standard");
        case "mainstream":
            return Translation.tr("Mainstream");
        case "mainstream-performance":
            return Translation.tr("Mainstream Performance");
        case "mainstream-performance-eac":
            return Translation.tr("Mainstream Anti-Cheat");
        default:
            return name;
        }
    }

    // An older helper refuses the standard kernel, the anti-cheat kernel, and
    // Mainstream's kernels under the package names they carry today.
    function helperRefuses(name) {
        if (!root.helper)
            return false;
        if (name === root.standardKernel)
            return !root.canChangeStandard;
        if (name === root.eacKernel)
            return !root.canUseEac;
        return !root.canUseNewNames && root.info(name).package === name;
    }

    // Why this kernel cannot be installed here, or nothing.
    function installBlocked(name) {
        const kernel = root.info(name);
        if (root.helperRefuses(name))
            return Translation.tr("Update Mainstream to install or remove this kernel.");
        if (!kernel.cpuSupported)
            return Translation.tr("Your CPU doesn't support this kernel. It requires AVX2 (Intel 2013+ or AMD 2015+).");
        if (!kernel.available)
            return Translation.tr("Not available in the repositories yet.");
        if (kernel.driverUnsupported)
            return Translation.tr("The NVIDIA driver isn't supported on this kernel yet.");
        if (root.roomShort)
            return Translation.tr("Not enough free space on the boot partition for another kernel.");
        return "";
    }

    function downloadMb(name) {
        return Math.max(1, Math.round(root.info(name).downloadBytes / 1048576));
    }

    readonly property alias unsupportedText: core.unsupportedText

    // A kernel takes its boot image twice, since the snapshot tooling keeps a
    // copy, and 32 MiB stays free. The helper refuses below the same line.
    readonly property bool roomShort: root.espFreeBytes >= 0 && root.standardImageBytes > 0
        && root.espFreeBytes < root.standardImageBytes * 2 + 32 * 1048576

    readonly property alias stateKnown: core.stateKnown
    // A kernel option change rebuilds the same boot image.
    readonly property bool canChange: root.stateKnown && root.helper && !root.busy
        && !SystemSecurity.busy && GamingTuning.busyKind !== "kernelopt" && root.unsupportedReason === ""
    readonly property alias pendingPill: core.pendingPill

    // Kept here so it survives the page being rebuilt on a theme change.
    // "install" | "remove" | "next" | ""
    readonly property alias busyAction: core.busyAction
    property string busyKernel: ""
    readonly property alias busy: core.busy
    onBusyChanged: {
        if (!root.busy)
            root.busyKernel = "";
    }

    // Closing Settings while the helper runs would cut a change short.
    property alias closeRefused: core.closeRefused

    function watch() {
        core.watch();
    }

    function unwatch() {
        core.unwatch();
    }

    // Set by Settings while its window is not the active one.
    property alias paused: core.paused

    function refresh(force) {
        core.refresh(force);
    }

    function bytesOrUnknown(value) {
        return typeof value === "number" && value >= 0 ? value : -1;
    }

    function applyFields(s) {
        if (!Array.isArray(s.kernels))
            return false;

        const kernels = [];
        for (const k of s.kernels) {
            if (!k || typeof k !== "object" || typeof k.name !== "string")
                continue;
            kernels.push({
                name: k.name,
                // The package the kernel is installed or offered as, which can still
                // carry its old name.
                package: typeof k.package === "string" && k.package.length > 0 ? k.package : k.name,
                installed: k.installed === true,
                running: k.running === true,
                available: k.available === true,
                cpuSupported: k.cpuSupported === true,
                downloadBytes: root.bytesOrUnknown(k.downloadBytes),
                // On the anti-cheat kernel: its NVIDIA module package is not installed.
                driverMissing: k.driverMissing === true,
                // The NVIDIA driver in use cannot load on this kernel.
                driverUnsupported: k.driverUnsupported === true
            });
        }

        root.unsupportedReason = typeof s.unsupportedReason === "string" ? s.unsupportedReason : "";
        root.helper = s.helper === true;
        root.canChangeStandard = s.canChangeStandard === true;
        root.canUseNewNames = s.canUseNewNames === true;
        root.canUseEac = s.canUseEac === true;
        root.espFreeBytes = root.bytesOrUnknown(s.espFreeBytes);
        root.standardImageBytes = root.bytesOrUnknown(s.standardImageBytes);
        root.nextKernel = typeof s.nextKernel === "string" ? s.nextKernel : "";
        root.canChooseNext = s.canChooseNext === true;
        root.kernels = kernels;
        root.installedKernels = Array.isArray(s.installedKernels)
            ? s.installedKernels.filter(base => typeof base === "string" && base.length > 0)
            : [];
        return true;
    }

    function runHelper(action, kernel) {
        if (root.busy || SystemSecurity.busy || GamingTuning.busyKind === "kernelopt")
            return;
        SystemSecurity.clearError();
        SystemSecurity.clearStatus();
        core.runHelper(action, kernel, [action, root.info(kernel).package || kernel]);
        root.busyKernel = kernel;
    }

    // The helper's own message is English and written for the log, so the
    // exit code picks the sentence shown.
    function failureText(action, kernel, code) {
        const name = root.label(kernel);
        switch (code) {
        case 3:
            return root.unsupportedText.length > 0
                ? root.unsupportedText
                : Translation.tr("These settings can't be changed on this system.");
        case 4:
            return action === "remove"
                ? Translation.tr("Couldn't remove %1.").arg(name)
                : Translation.tr("Couldn't install %1. Check your internet connection and try again.").arg(name);
        case 5:
            return Translation.tr("Your CPU doesn't support this kernel. It requires AVX2 (Intel 2013+ or AMD 2015+).");
        case 6:
            return Translation.tr("Not enough free space on the boot partition for another kernel.");
        case 7:
            return Translation.tr("%1 is installed, but the graphics driver couldn't be built for it. Stay on your current kernel for now.").arg(name);
        case 8:
            return Translation.tr("%1 can't be removed right now.").arg(name);
        case 9:
            return Translation.tr("Couldn't save your boot choice. Pick this kernel from the boot menu when you restart.");
        case 10:
            return Translation.tr("Another system update is already running. Try again once it finishes.");
        case 11:
            return Translation.tr("Not available in the repositories yet.");
        case 12:
            return Translation.tr("The graphics driver isn't built for this kernel. Stay on your current kernel for now.");
        case 13:
            return Translation.tr("The NVIDIA driver isn't supported on this kernel yet.");
        case 14:
            return Translation.tr("Update your system first. This kernel's NVIDIA modules require a different driver version than the one currently installed.");
        case 15:
            return Translation.tr("%1 is installed, but another kernel's graphics driver was removed. Don't boot into that kernel until its driver is rebuilt.").arg(name);
        default:
            return Translation.tr("Couldn't apply the change.");
        }
    }

    function successSummary(action, kernel) {
        const name = root.label(kernel);
        switch (action) {
        case "install":
            return root.canChooseNext
                ? Translation.tr("%1 is installed. Click \"Use on next restart\" and restart to switch to it.").arg(name)
                : Translation.tr("%1 is installed. Restart and pick it from the boot menu to use it.").arg(name);
        case "remove":
            return Translation.tr("%1 was removed.").arg(name);
        case "next":
            return Translation.tr("%1 will boot on your next restart.").arg(name);
        default:
            return "";
        }
    }

    function helperFinished(action, kernel, code, detail) {
        if (code === 0) {
            const summary = root.successSummary(action, kernel);
            if (summary.length > 0)
                SystemSecurity.succeed(root.messageScope, summary);
        } else {
            if (detail.length > 0)
                console.warn(`[SystemKernels] ${action} ${kernel} exited with ${code}: ${detail}`);
            SystemSecurity.fail(root.messageScope, root.failureText(action, kernel, code));
        }
    }

    function install(kernel) {
        root.runHelper("install", kernel);
    }

    function remove(kernel) {
        root.runHelper("remove", kernel);
    }

    function useNext(kernel) {
        root.runHelper("next", kernel);
    }
}
