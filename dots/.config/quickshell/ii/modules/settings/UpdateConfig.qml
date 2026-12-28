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
import qs.services.settings

ContentPage {
    id: root
    forceWidth: true

    property alias outputText: outputBox.text
    property string customArgs: ""
    property bool isRunning: false
    property bool userStopped: false
    // A double-click on Start would otherwise stop the run it just started.
    property double startedAt: 0

    // Opening this page counts as having seen the waiting release, as it does from the Island.
    // Settings runs in its own process and only the shell keeps that record, so it is asked to.
    function markReleaseSeen() {
        if (ReleaseUpdates.latest)
            Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "updates", "acknowledgeRelease"]);
    }
    // The same for an automatic update that did not finish: this page is where that is read.
    // Gated on an unacknowledged failed/held record so idle visits avoid spawning qs ipc.
    function hasUnacknowledgedAutoUpdate() {
        return AutoUpdate.stateLoaded && !AutoUpdate.lastAcknowledged
            && (AutoUpdate.lastOutcome === "failed" || AutoUpdate.lastOutcome === "held");
    }
    function acknowledgeAutoUpdate() {
        if (root.hasUnacknowledgedAutoUpdate())
            Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "autoUpdate", "acknowledge"]);
    }
    Component.onCompleted: {
        root.markReleaseSeen();
        root.acknowledgeAutoUpdate();
        const cached = SessionCache.getUpdateStatic();
        if (cached !== null) {
            root.snapshotsAvailable = cached.snapshotsAvailable;
            sudoAccess.isAdmin = cached.isAdmin;
            root.helperMarksStart = cached.helperMarksStart;
            root.aurHelperPresent = cached.aurHelperPresent;
            root.resolveInstalled = cached.resolveInstalled;
            root.stateDirReady = true;
            root.markChecked = true;
            probeProc.running = true;
        } else {
            staticProbe.running = true;
        }
    }
    // Shown again without being rebuilt, as when a notice's button brings this window forward.
    Window.onActiveChanged: {
        if (Window.active)
            root.acknowledgeAutoUpdate();
    }
    Connections {
        target: ReleaseUpdates
        function onLatestChanged() { root.markReleaseSeen(); }
    }
    Connections {
        target: AutoUpdate
        function onStateLoadedChanged() { root.acknowledgeAutoUpdate(); }
        function onLastOutcomeChanged() { root.acknowledgeAutoUpdate(); }
        function onLastAcknowledgedChanged() { root.acknowledgeAutoUpdate(); }
    }

    // The update runs in its own session and writes here; this page only views it.
    // A result stays on disk until it has been seen and the window closed.
    readonly property string stateDir: Directories.updateStateDir
    readonly property string logPath: stateDir + "/update.log"
    readonly property string exitPath: stateDir + "/update.exit"
    readonly property string pidPath: stateDir + "/update.pid"
    readonly property string seenPath: stateDir + "/update.seen"
    // Lets the reboot reminder outlive the record. Stale once the machine has
    // booted since it was written.
    readonly property string rebootMarkPath: stateDir + "/update.reboot"
    readonly property string launcher: Quickshell.shellPath("scripts/update/run-detached.sh")
    // The launcher ends the log with this once the helper has exited.
    readonly property string exitSentinel: "@@MAINSTREAM-UPDATE-EXIT "
    // Helper markers: what the run will replace (judged before installing) and what it did.
    readonly property string rebootPlanMarker: "@@MAINSTREAM-UPDATE-REBOOT-PLAN "
    readonly property string rebootMarker: "@@MAINSTREAM-UPDATE-REBOOT "
    readonly property string rebootCheck: Quickshell.shellPath("scripts/update/reboot-check.sh")
    // The boot menu would not start the system as updated, so no reboot is
    // offered. 3 after the marker: it starts a kernel no longer installed.
    readonly property string bootBrokenMarker: "@@MAINSTREAM-UPDATE-BOOT-BROKEN"
    property bool bootBroken: false
    readonly property string resolveNoSpaceMarker: "@@MAINSTREAM-UPDATE-RESOLVE-NOSPACE"
    property bool resolveNoSpace: false
    property bool bootOldKernel: false
    // Kept apart so a replayed record cannot silence a fresh prediction: rebootPredicted
    // is what a run started now would do; rebootVerdict is a finished run's.
    property bool rebootPredicted: false
    property bool rebootVerdict: false
    readonly property bool rebootRequired: root.rebootVerdict && !root.bootBroken
    readonly property bool awaitingReboot: !root.isRunning && root.rebootRequired
    property bool recordPredatesBoot: false
    // Set while a finished record is replayed; its plan marker predicts nothing now.
    property bool replaying: false

    // The helper's first line. A run without it was refused by sudo, which tells
    // a wrong password from a later failure in any language.
    readonly property string startMarker: "@@MAINSTREAM-UPDATE-HELPER-START"
    property bool helperStarted: false
    // The automatic update's entry prints this first; no password was typed for that run.
    readonly property string autoStartMarker: "@@MAINSTREAM-AUTO-UPDATE-START"
    property bool automaticRun: false
    // Whether the installed helper prints that line. An older one also exits 1
    // on a failed package step, so then only sudo's own words prove a wrong password.
    property bool helperMarksStart: false
    // The root half (updatems-system) installs the update tools, so a copy differing from
    // the clone's means it never ran. The relogin note marks changes that only load at login.
    property bool systemHalfPending: false
    property bool reloginNeeded: false
    readonly property string liveCheck: Quickshell.shellPath("scripts/update/update-live.sh")
    property bool snapshotsAvailable: true

    // Mainstream ships no AUR helper, so the AUR switch is dimmed unless yay or paru is installed.
    property bool aurHelperPresent: false

    SudoAccess {
        id: sudoAccess
        running: false
    }

    readonly property bool flagSkipSystem: Config.options.updates.advanced.skipSystem
    readonly property bool flagSkipAur: Config.options.updates.advanced.skipAur
    readonly property bool flagSkipFlatpak: Config.options.updates.advanced.skipFlatpak
    readonly property bool flagSkipDotfiles: Config.options.updates.advanced.skipDotfiles
    readonly property bool flagSkipExtras: Config.options.updates.advanced.skipExtras
    readonly property bool flagSkipFirmware: Config.options.updates.advanced.skipFirmware
    readonly property bool flagSkipResolve: Config.options.updates.advanced.skipResolve
    property bool resolveInstalled: false
    readonly property bool flagAutoRebuildQuickshell: Config.options.updates.advanced.autoRebuildQuickshell
    readonly property bool flagEdge: Config.options.updates.advanced.edge

    // Hidden from startup, the tips have no width to wrap at and report too little
    // height, so a floor keeps the terminal's full space on a cold reopen.
    property real cachedTipsHeight: 268

    // Notices above the terminal come out of its height, so they never push the
    // password box off-screen.
    readonly property real extraNoticesHeight: outputBox.spaceFor(pendingNoticeBox) + outputBox.spaceFor(reloginNoticeBox) + outputBox.spaceFor(outputTrimmedText)

    // Cleared as soon as it is written to the launcher's stdin.
    property string pendingPassword: ""

    function buildHelperArgs(finishing) {
        // The switches' flags are the ones an automatic update passes, from the same place.
        let args = ["sudo", "-S", "/usr/local/bin/mainstream-update-helper"].concat(AutoUpdate.helperFlags(finishing));
        const customArgs = root.customArgs.trim();
        if (customArgs.length > 0) {
            // For topgrade, after -- so the helper passes them on instead of taking them.
            let extra = customArgs.split(/\s+/);
            args.push("--");
            for (let i = 0; i < extra.length; i++) args.push(extra[i]);
        }
        return args;
    }

    function commandPreview() {
        let lines = [];
        lines.push((flagSkipSystem      ? "✗" : "✓") + "  System packages    (pacman -Syu)");
        if (aurHelperPresent)
            lines.push((flagSkipAur     ? "✗" : "✓") + "  AUR                (yay -Sua)");
        lines.push((flagSkipFlatpak     ? "✗" : "✓") + "  Flatpak            (flatpak update --system + --user)");
        lines.push((flagSkipDotfiles    ? "✗" : "✓") + "  Mainstream dots    (updatems — on remote tag bump)");
        if (resolveInstalled)
            lines.push((flagSkipResolve ? "✗" : "✓") + "  DaVinci Resolve    (install-davinci-resolve)");
        lines.push((flagSkipExtras      ? "✗" : "✓") + "  Developer extras   (topgrade — cargo, pipx, npm, nix, ...)");
        lines.push((flagAutoRebuildQuickshell ? "✓" : "✗") + "  Quickshell ABI check + rebuild if needed");
        return lines.join("\n");
    }

    function resetRunState() {
        outputBox.clear();
        helperStarted = false;
        automaticRun = false;
        rebootVerdict = false;
        rebootPredicted = false;
        bootBroken = false;
        bootOldKernel = false;
        resolveNoSpace = false;
        recordPredatesBoot = false;
        userStopped = false;
        replaying = false;
        startRefused = false;
    }

    function clearOutput() {
        resetRunState();
        clearProc.running = true;
    }

    function startUpdate(finishing) {
        if (isRunning) return;
        if (passwordBox.field.text.length === 0) {
            outputText = Translation.tr("Enter your password to start the update.");
            return;
        }
        resetRunState();
        // The last run may have installed a newer helper.
        helperMarkCheck.running = true;
        pendingPassword = passwordBox.field.text;
        passwordBox.field.text = "";
        startedAt = Date.now();
        helperProc.command = ["bash", root.launcher, root.stateDir].concat(buildHelperArgs(finishing === true));
        helperProc.stdinEnabled = true;
        helperProc.running = true;
        isRunning = true;
    }

    // Set when the launcher found an update already running. Shown above that run's
    // record once the page turns to it.
    property bool startRefused: false

    // Turns an idle page into the viewer of a run started elsewhere: an automatic
    // update, or another Settings window.
    function watchRun() {
        const note = root.startRefused ? root.outputText + "\n\n" : "";
        resetRunState();
        root.outputText = note;
        // A password typed for a run that now has no use for it does not sit in a
        // box that cannot be edited until this run ends.
        passwordBox.field.text = "";
        helperMarkCheck.running = true;
        // Start has just become Stop under the pointer, as it does for a run started here.
        startedAt = Date.now();
        isRunning = true;
        // From the first line, even if a failed Stop left the old record being followed.
        tailProc.running = false;
        tailProc.running = true;
    }

    // The notice already asks for the password, so an empty field only takes
    // focus. The output stays: it may record the run that left this undone.
    function finishPendingUpdate() {
        if (passwordBox.field.text.length === 0) {
            passwordBox.field.forceActiveFocus();
            return;
        }
        startUpdate(true);
    }

    function showStopFailed() {
        outputBox.flush();
        root.outputText += "\n" + Translation.tr("Nothing to stop: that update is no longer running.");
        root.isRunning = false;
        probeProc.running = true;
    }

    function stopUpdate() {
        if (!isRunning) return;
        // Marked stopped only once it has been asked for: the launcher forks, so
        // the pid file can appear a moment after the run seems to start.
        stopProc.running = true;
    }

    // The run lives apart from this page, so the guard asks again whether anything is installing.
    function requestReboot() {
        if (!root.awaitingReboot || rebootGuard.running)
            return;
        rebootGuard.running = true;
    }

    function bootBrokenText() {
        if (root.recordPredatesBoot)
            return Translation.tr("The last update found that the boot menu could not start the system. Run the update again to check it.");
        if (root.bootOldKernel)
            return Translation.tr("Do not restart the computer yet. The boot menu still starts a kernel that is no longer installed, so the computer would start without its drivers. The message above says how to build the boot image for the installed kernel.");
        return Translation.tr("Do not restart the computer yet. The boot menu does not match the system's boot image, so the computer would not start, and it could not be repaired, usually because the EFI partition is too full. Free some space on the EFI partition, then run the update again: it repairs the boot menu first.");
    }

    // Runs once the helper has exited, whether watched live or found in the record.
    function finish(exitCode) {
        tailProc.running = false;
        root.isRunning = false;
        root.pendingPassword = "";
        outputBox.flush();
        // So the auto-scroll lands on the summary, not the log's trailing blank lines.
        root.outputText = root.outputText.replace(/\s+$/, "");
        // Whatever the run did, it may have finished what an earlier one left,
        // and an earlier run's pending reboot stands.
        if (!root.replaying) {
            SessionCache.setUpdatePredict(null);
            SessionCache.setUpdateStatic(null);
        }
        leftoverCheck.running = true;
        rebootMarkCheck.running = true;
        if (exitCode === 106)
            root.bootBroken = true;
        // A run that ended on its own before the stop reached it says how it went.
        const stopped = exitCode === 143 || exitCode === 130 || (root.userStopped && exitCode < 0);
        if (stopped || exitCode < 0) {
            root.outputText += "\n\n" + (stopped ? Translation.tr("Update stopped by user.")
                : Translation.tr("The update did not finish. The record above stops where it stopped."));
            if (root.bootBroken)
                root.outputText += "\n" + root.bootBrokenText();
            if (root.rebootRequired)
                root.outputText += "\n" + Translation.tr("Parts of the running desktop were already replaced. Reboot, then run the update again to finish it; until then some controls may not work.");
            return;
        }
        // Refused by the automatic update's entry before the helper began.
        if (root.automaticRun && !root.helperStarted) {
            root.outputText += "\n\n" + (exitCode === 3 ? Translation.tr("Another update was already running, so this one did not start.")
                : exitCode === 77 ? Translation.tr("Mainstream lost permission to update on its own. Turn automatic updates back on in Settings > Update.")
                : Translation.tr("Update finished with exit code %1.").arg(exitCode));
            return;
        }
        // sudo refuses a standard account even with the right password, so it
        // must not be told the password was wrong.
        if (exitCode === 1 && !root.helperStarted && sudoAccess.notAllowed(root.outputText)) {
            root.outputText += "\n\n" + (ReleaseUpdates.checked && !ReleaseUpdates.updateAvailable
                ? Translation.tr("Mainstream is already on the latest release. Only administrators can install updates.")
                : Translation.tr("This account cannot install updates. An administrator can run the update, or make this account an administrator in Settings > Accounts."));
            return;
        }
        // sudo exits 1 on a wrong password before the helper's first line. Its
        // message is localized, so it only decides for a helper without that line.
        const sudoRefused = root.outputText.indexOf("incorrect password") !== -1
            || root.outputText.indexOf("Sorry, try again") !== -1;
        const authFailed = exitCode === 1 && !root.helperStarted
            && (root.helperMarksStart || sudoRefused);
        if (authFailed) {
            root.outputText += "\n\n" + Translation.tr("Authentication failed — wrong password. Try again.");
            return;
        }
        // 100: snap, extras or DaVinci Resolve failed, or [mainstream] was switched off; shown as
        // success since the summary says so. 101: dotfiles failed, never a success.
        if (exitCode === 3) {
            root.outputText += "\n\n" + Translation.tr("Another update was already running, so this one did not start.");
        } else if (exitCode === 4) {
            // The desktop's Qt pin held pacman back; the other steps still ran.
            root.outputText += "\n\n" + Translation.tr("System packages were held back: Arch moved to a newer Qt than this desktop is built for. Flatpak, Snap and the system files still updated, and the rest goes through once the matching desktop update is published.");
        } else if (exitCode === 101) {
            root.outputText += "\n\n" + Translation.tr("Update finished, but the Mainstream dotfiles did not update. See the Dotfiles line in the summary above.");
        } else if (exitCode === 102) {
            // The root half ran but failed partway. It installs the update tools first, so
            // usually no Finish update notice follows; the next update runs it again.
            root.outputText += "\n\n" + Translation.tr("Update finished, but the system part of the Mainstream update did not finish. See the System bits line in the summary above.");
        } else if (exitCode === 105) {
            root.outputText += "\n\n" + Translation.tr("System packages were held back: the EFI partition, which holds the boot menu, is too full to rebuild the boot image safely. No system package was changed. Free some space on the EFI partition, then run the update again.");
        } else if (exitCode === 107) {
            // Refused before any package step; the boot menu may still have been repaired.
            root.outputText += "\n\n" + Translation.tr("No packages were updated. The new Hyprland needs its Lua configuration in place first, and the message above says how.");
        } else if (exitCode === 0 || exitCode === 100 || exitCode === 106) {
            // 106 set bootBroken above, so its message below stands in for this one.
            if (!root.bootBroken)
                root.outputText += "\n\n" + Translation.tr("Update completed successfully.");
        } else {
            root.outputText += "\n\n" + Translation.tr("Update finished with exit code %1.").arg(exitCode);
        }
        if (root.resolveNoSpace)
            root.outputText += "\n" + Translation.tr("DaVinci Resolve wasn't updated because there isn't enough free disk space to build the new version. Free up space in your home folder, then run the update again. Your current version will keep working.");
        if (root.bootBroken)
            root.outputText += "\n\n" + root.bootBrokenText();
        if (root.rebootRequired)
            root.outputText += "\n" + Translation.tr("Parts of the running desktop were replaced. Reboot to finish the update; until then some controls may not work.");
        // Only a success is let go on close; failures, stops and a boot menu
        // that would not start stay to be reread.
        if ((exitCode === 0 || exitCode === 100) && !root.bootBroken) {
            if (root.rebootRequired)
                rebootMarkProc.running = true;
            seenProc.running = true;
        }
    }

    // "<0|1> [package ...]" from the check script or a marker line; only yes or no is used.
    function readRebootAnswer(text, kind) {
        const first = text.trim().split(/\s+/)[0];
        // Repositories unreachable: keep what was known rather than claim no reboot.
        if (first === "unknown")
            return;
        const yes = first === "1";
        if (kind === "verdict") {
            // A record from before this boot: its reboot already happened.
            root.rebootVerdict = yes && !root.recordPredatesBoot;
            // That run is over, so it predicts nothing about the next one.
            root.rebootPredicted = false;
        } else if (kind === "plan") {
            if (!root.replaying)
                root.rebootPredicted = yes;
        } else if (!root.isRunning) {
            // A run in flight knows more than the pending list does.
            root.rebootPredicted = yes;
        }
    }

    // Session TTL (5 minutes) for reboot-check.sh predict, which syncs repos via checkupdates.
    readonly property real predictTtlMs: 5 * 60 * 1000
    function runPredict() {
        const cached = SessionCache.getUpdatePredict();
        if (cached && (Date.now() - cached.at) < root.predictTtlMs) {
            root.readRebootAnswer(cached.answer, "predict");
            return;
        }
        predictProc.running = true;
    }

    // Does anything pending own a file the running desktop has loaded?
    Process {
        id: predictProc
        // Waits for the probe: it costs a repository sync, and the page is
        // rebuilt on every visit because the settings pages share a loader.
        running: false
        command: ["bash", root.rebootCheck, "predict"]
        stdout: StdioCollector {
            onStreamFinished: {
                const first = this.text.trim().split(/\s+/)[0];
                if (first === "0" || first === "1")
                    SessionCache.setUpdatePredict({ answer: this.text, at: Date.now() });
                root.readRebootAnswer(this.text, "predict");
            }
        }
    }

    // Some tools color their output even into a file; the codes would show as text.
    function plainText(text) {
        if (text.indexOf("\x1b") === -1)
            return text;
        return text.replace(/\x1b\[[0-9;?]*[ -\/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, "");
    }

    // Usually one line. The exit sentinel is looked for anywhere in it, since the
    // parser can glue it to the blank line the launcher writes before it.
    function takeLine(line) {
        line = root.plainText(line);
        const plan = line.indexOf(root.rebootPlanMarker);
        if (plan !== -1) {
            root.readRebootAnswer(line.substring(plan + root.rebootPlanMarker.length), "plan");
            return;
        }
        const verdict = line.indexOf(root.rebootMarker);
        if (verdict !== -1) {
            root.readRebootAnswer(line.substring(verdict + root.rebootMarker.length), "verdict");
            return;
        }
        if (line.indexOf(root.autoStartMarker) !== -1) {
            root.automaticRun = true;
            return;
        }
        if (line.indexOf(root.startMarker) !== -1) {
            root.helperStarted = true;
            return;
        }
        const broken = line.indexOf(root.bootBrokenMarker);
        if (broken !== -1) {
            root.bootBroken = true;
            root.bootOldKernel = line.substring(broken + root.bootBrokenMarker.length).trim() === "3";
            return;
        }
        if (line.indexOf(root.resolveNoSpaceMarker) !== -1) {
            root.resolveNoSpace = true;
            return;
        }
        // An older helper without that line still prints step banners or ">>> " refusals, which
        // sudo never does. The record decides, since this run may have replaced the helper.
        if (!root.helperStarted && (line.indexOf("═══") !== -1 || line.indexOf(">>> ") === 0))
            root.helperStarted = true;
        const at = line.indexOf(root.exitSentinel);
        if (at === -1) {
            outputBox.queue(line + "\n");
            return;
        }
        if (at > 0) outputBox.queue(line.substring(0, at));
        const code = parseInt(line.substring(at + root.exitSentinel.length), 10);
        root.finish(isNaN(code) ? -1 : code);
    }

    // Only launches the update; the helper runs detached in its own session, so
    // this exits once the password is handed on.
    Process {
        id: helperProc
        onRunningChanged: {
            // The launcher waits for exactly one stdin line, the password for sudo -S.
            if (running && root.pendingPassword.length > 0) {
                write(root.pendingPassword + "\n");
                root.pendingPassword = "";
                stdinEnabled = false;
            }
        }
        onExited: (exitCode, exitStatus) => {
            root.pendingPassword = "";
            if (exitCode === 3) {
                // Refused before anything was touched: an update this page had not
                // seen yet is running. The watch below turns the page to it.
                root.isRunning = false;
                root.outputText = Translation.tr("Another update was already running, so this one did not start.");
                root.startRefused = true;
                runWatch.restart();
                return;
            }
            if (exitCode !== 0) {
                root.isRunning = false;
                root.outputText = Translation.tr("The update could not be started (launcher exit code %1).").arg(exitCode);
                return;
            }
            tailProc.running = true;
        }
    }

    // A run started elsewhere shows up as its pid file. The folder has to exist to be
    // watched, and on a system that has never updated it does not yet.
    property bool stateDirReady: false
    FileView {
        path: root.stateDirReady ? root.pidPath : ""
        watchChanges: true
        printErrors: false
        onFileChanged: runWatch.restart()
    }
    Timer {
        id: runWatch
        interval: 200
        onTriggered: {
            // This page's own run, starting or being watched, writes that file too.
            if (root.isRunning)
                return;
            // The look at the record on open finds a live run itself; asked again after it.
            if (!root.markChecked || probeProc.running || recordProc.running || helperProc.running || runCheck.running) {
                restart();
                return;
            }
            runCheck.running = true;
        }
    }
    // As Settings decides whether to open on this page: live, and no exit code yet.
    Process {
        id: runCheck
        command: ["bash", "-c", 'bash "$0" "$1" >/dev/null 2>&1 && [ ! -f "$2" ]',
            root.liveCheck, root.pidPath, root.exitPath]
        onExited: (code) => {
            if (code === 0 && !root.isRunning && !helperProc.running)
                root.watchRun();
        }
    }

    // From the first line, so a page opened mid-run shows everything so far.
    Process {
        id: tailProc
        command: ["tail", "-n", "+1", "-F", root.logPath]
        stdout: SplitParser { onRead: data => root.takeLine(data) }
    }

    // The run is root's, which takes no signal from this account, so a stop is asked for
    // with a file that the helper looks for.
    Process {
        id: stopProc
        command: ["bash", "-c",
            'bash "$0" "$1" >/dev/null || exit 1; : > "${XDG_RUNTIME_DIR:-/run/user/$UID}/mainstream-update-stop" || exit 2',
            root.liveCheck, root.pidPath]
        onExited: (code) => {
            if (code === 1) {
                root.showStopFailed();
                return;
            }
            // Said once; pressing Stop again asks again.
            if (code === 0 && root.userStopped)
                return;
            outputBox.flush();
            root.outputText += "\n" + (code === 0
                ? Translation.tr("Stopping. AUR builds and developer extras stop right away; any other step finishes first, so nothing is left half installed.")
                : Translation.tr("The update didn't stop and is still running. Select Stop to try again."));
            if (code === 0)
                root.userStopped = true;
        }
    }

    // Exits 1 only when nothing is installing; a check that could not answer
    // does not restart the computer either.
    Process {
        id: rebootGuard
        // The script also says what it found, which nothing here reads.
        command: ["bash", "-c", 'bash "$0" "$1" "$2" >/dev/null',
            Quickshell.shellPath("scripts/update/update-blocked.sh"), root.pidPath, Directories.dotfilesClone + "/.update-lock"]
        onExited: (code) => {
            if (code !== 1) {
                outputBox.flush();
                root.outputText += "\n\n" + Translation.tr("An update or package install is still running, so the computer was not restarted. Reboot once it finishes.");
                return;
            }
            // The page may have learned more while the check ran.
            if (root.awaitingReboot)
                Session.reboot();
        }
    }

    // Runs once per session (invalidated after a live update finishes) to merge
    // the local static probes: stateDir, snapshots, wheel group, helper marker,
    // AUR helper, and DaVinci Resolve presence.
    property bool markChecked: false
    Process {
        id: staticProbe
        running: false
        command: ["bash", "-c",
            'mkdir -p "$0"; '
            + 'test -f /etc/limine-snapper-sync.conf && test -f /etc/snapper/configs/root && echo snapshots=1 || echo snapshots=0; '
            + 'g=$(id -nG 2>/dev/null); if [ -z "$g" ] || printf "%s\n" $g | grep -qx wheel; then echo admin=1; else echo admin=0; fi; '
            + 'grep -qsF -- "$1" /usr/local/bin/mainstream-update-helper && echo mark=1 || echo mark=0; '
            + '(command -v yay >/dev/null 2>&1 || command -v paru >/dev/null 2>&1) && echo aur=1 || echo aur=0; '
            + 'pacman -Qq davinci-resolve-studio davinci-resolve davinci-resolve-studio-beta davinci-resolve-beta 2>/dev/null | grep -q . && echo resolve=1 || echo resolve=0',
            root.stateDir, root.startMarker]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = this.text;
                const flag = k => new RegExp("^" + k + "=1$", "m").test(out);
                const cached = {
                    snapshotsAvailable: flag("snapshots"),
                    isAdmin: flag("admin"),
                    helperMarksStart: flag("mark"),
                    aurHelperPresent: flag("aur"),
                    resolveInstalled: flag("resolve")
                };
                SessionCache.setUpdateStatic(cached);
                root.snapshotsAvailable = cached.snapshotsAvailable;
                sudoAccess.isAdmin = cached.isAdmin;
                root.helperMarksStart = cached.helperMarksStart;
                root.aurHelperPresent = cached.aurHelperPresent;
                root.resolveInstalled = cached.resolveInstalled;
                root.stateDirReady = true;
                if (!root.markChecked) {
                    root.markChecked = true;
                    probeProc.running = true;
                }
            }
        }
    }

    // Re-checked when starting or attaching to a live run, since the last run
    // may have installed a newer helper.
    Process {
        id: helperMarkCheck
        running: false
        command: ["bash", "-c", 'grep -qsF -- "$0" /usr/local/bin/mainstream-update-helper', root.startMarker]
        onExited: (code) => {
            root.helperMarksStart = (code === 0);
            const cached = SessionCache.getUpdateStatic();
            if (cached !== null)
                cached.helperMarksStart = root.helperMarksStart;
        }
    }

    // Rechecked after each run: its dotfiles step writes the relogin note and
    // its root half settles the other.
    Process {
        id: leftoverCheck
        running: false
        // The first test is the one an automatic update makes before it announces itself.
        command: ["bash", "-c",
            'bash "$0" leftover;'
            + ' [ -e "${XDG_STATE_HOME:-$HOME/.local/state}/mainstream/relogin-needed" ] && echo relogin; exit 0',
            Quickshell.shellPath("scripts/update/auto-update-precheck.sh")]
        stdout: StdioCollector {
            onStreamFinished: {
                const found = this.text.split("\n");
                root.systemHalfPending = found.indexOf("leftover=system") !== -1;
                root.reloginNeeded = found.indexOf("relogin") !== -1;
            }
        }
    }

    // On open: is a run under way, or is there a record of the last one to show?
    // Also collects leftover/relogin state in the same invocation.
    Process {
        id: probeProc
        command: ["bash", "-c",
            // A run cut short by a shutdown leaves no exit code, and its record is
            // just as much from before this boot as a finished one.
            'bash "$4" leftover;'
            + ' [ -e "${XDG_STATE_HOME:-$HOME/.local/state}/mainstream/relogin-needed" ] && echo relogin;'
            + ' read up _ < /proc/uptime; s=""; code="";'
            + ' [ -f "$0" ] && [ "$(stat -c %Y "$0")" -lt "$(( $(date +%s) - ${up%.*} ))" ] && s=" rebooted";'
            + ' [ -s "$1" ] && read -r code < "$1" 2>/dev/null;'
            + ' if [ -n "$code" ]; then echo "status=finished $code$s";'
            // A pid file outlives a killed run, so it only counts if it names a
            // live process; otherwise the page latches into a run that never ends.
            + ' elif bash "$3" "$2" >/dev/null 2>&1; then echo status=running;'
            + ' elif [ -s "$0" ]; then rm -f "$2"; echo "status=finished -1$s";'
            + ' else rm -f "$2"; echo status=none; fi',
            root.logPath, root.exitPath, root.pidPath, root.liveCheck,
            Quickshell.shellPath("scripts/update/auto-update-precheck.sh")]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = this.text.split("\n");
                root.systemHalfPending = lines.indexOf("leftover=system") !== -1;
                root.reloginNeeded = lines.indexOf("relogin") !== -1;
                const statusLine = lines.find(l => l.indexOf("status=") === 0) ?? "";
                const answer = statusLine.substring("status=".length).trim();
                if (answer === "running") {
                    root.outputText = "";
                    root.helperStarted = false;
                    root.automaticRun = false;
                    root.isRunning = true;
                    tailProc.running = true;
                    return;
                }
                if (answer.indexOf("finished ") === 0) {
                    const rest = answer.substring("finished ".length);
                    root.recordPredatesBoot = rest.indexOf(" rebooted") !== -1;
                    const code = parseInt(rest, 10);
                    root.pendingExitCode = isNaN(code) ? -1 : code;
                    recordProc.running = true;
                    return;
                }
                // Nothing on disk, so only the pending list can predict a reboot.
                root.runPredict();
                rebootMarkCheck.running = true;
            }
        }
    }
    property int pendingExitCode: -1

    // The finished record, read whole; its sentinel goes through the same path
    // a live one does.
    Process {
        id: recordProc
        command: ["cat", root.logPath]
        stdout: StdioCollector {
            onStreamFinished: {
                root.outputText = "";
                root.replaying = true;
                // userStopped is not on disk, so it is read back from the exit code.
                root.userStopped = (root.pendingExitCode === 143 || root.pendingExitCode === 130);
                root.helperStarted = false;
                root.automaticRun = false;
                const lines = this.text.split("\n");
                let sawSentinel = false;
                for (let i = 0; i < lines.length; i++) {
                    if (lines[i].indexOf(root.exitSentinel) === 0) sawSentinel = true;
                    root.takeLine(lines[i]);
                    if (sawSentinel) break;
                }
                if (!sawSentinel) root.finish(root.pendingExitCode);
                outputBox.flush();
                root.replaying = false;
                // No reboot pending, so still predict what a run started now would do.
                if (!root.rebootRequired)
                    root.runPredict();
            }
        }
    }

    // Also removes the record, so it does not return the next time the page opens. Never
    // a live run's: one started elsewhere may not have reached this page yet.
    Process {
        id: clearProc
        command: ["bash", "-c", 'bash "$0" "$3" >/dev/null 2>&1 && exit 3; rm -f -- "$@"',
            root.liveCheck, root.logPath, root.exitPath, root.pidPath, root.seenPath, root.rebootMarkPath]
        onExited: (code) => {
            if (code === 3)
                runWatch.restart();
        }
    }

    Process {
        id: rebootMarkProc
        command: ["touch", root.rebootMarkPath]
    }

    // A marker older than this boot is stale. It can only add a reboot, never
    // overrule a run's own verdict.
    Process {
        id: rebootMarkCheck
        command: ["bash", "-c",
            '[ -f "$0" ] || { echo none; exit 0; }; read up _ < /proc/uptime;'
            + ' if [ "$(stat -c %Y "$0")" -ge "$(( $(date +%s) - ${up%.*} ))" ]; then echo pending;'
            + ' else rm -f "$0"; echo stale; fi',
            root.rebootMarkPath]
        stdout: StdioCollector {
            onStreamFinished: {
                if (this.text.trim() === "pending" && !root.isRunning)
                    root.rebootVerdict = true;
            }
        }
    }

    // Marks the result as shown; the window lets the record go when it closes.
    Process {
        id: seenProc
        command: ["touch", root.seenPath]
    }

    // Copy takes the whole record, which the text item may no longer hold.
    Process {
        id: copyProc
        command: ["cat", root.logPath]
        stdout: StdioCollector {
            onStreamFinished: {
                const whole = root.plainText(this.text).split("\n").filter(l => l.indexOf("@@MAINSTREAM-") !== 0).join("\n");
                Quickshell.clipboardText = whole.trim().length > 0 ? whole : root.outputText;
            }
        }
    }

    readonly property bool supportAskFits: !root.isRunning && root.outputText.length === 0
        && !ReleaseUpdates.pending.some(release => release.kind === "security")

    function releaseKind(kind) {
        switch (String(kind)) {
        case "security": return Translation.tr("Security release");
        case "feature": return Translation.tr("Feature release");
        case "patch": return Translation.tr("Patch release");
        default: return "";
        }
    }

    // What the waiting releases bring, in the tips' place and no taller, so the terminal stays put.
    // They are release notes, not tips, so turning the tips off leaves them; the advanced options take that place instead.
    ContentSection {
        id: whatsNewSection
        visible: ReleaseUpdates.updateAvailable && !Config.options.updates.showAdvanced
        icon: "new_releases"
        title: Translation.tr("What's new")

        headerExtra: [
            RippleButtonWithIcon {
                visible: root.supportAskFits
                materialIcon: "favorite"
                mainText: Translation.tr("Support Mainstream")
                onClicked: Qt.openUrlExternally("https://github.com/sponsors/MainstreamOS")
            },
            RippleButtonWithIcon {
                materialIcon: "open_in_new"
                mainText: Translation.tr("Full changelog")
                onClicked: ReleaseUpdates.openChangelog()
            }
        ]

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.min(releaseNotes.implicitHeight + 20, root.cachedTipsHeight - 48)
            radius: Appearance.rounding.small
            color: Appearance.colors.colLayer0
            clip: true

            Flickable {
                id: releaseNotesFlickable
                anchors {
                    fill: parent
                    margins: 10
                }
                contentHeight: releaseNotes.implicitHeight
                clip: true
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: releaseNotes
                    width: releaseNotesFlickable.width
                    spacing: 12

                    Repeater {
                        model: ReleaseUpdates.pending

                        ColumnLayout {
                            id: release
                            required property var modelData
                            readonly property var day: new Date(`${release.modelData.date}T00:00:00`)
                            Layout.fillWidth: true
                            spacing: 4

                            RowLayout {
                                spacing: 8
                                StyledText {
                                    text: String(release.modelData.version)
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnLayer0
                                }
                                StyledText {
                                    text: [root.releaseKind(release.modelData.kind),
                                        isNaN(release.day) ? "" : release.day.toLocaleDateString(Qt.locale(), Locale.ShortFormat)]
                                        .filter(part => part.length > 0).join(" · ")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colSubtext
                                }
                            }
                            StyledText {
                                visible: text.length > 0
                                Layout.fillWidth: true
                                text: String(release.modelData.summary ?? "")
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                color: Appearance.colors.colOnLayer0
                            }
                            Repeater {
                                model: release.modelData.changes ?? []
                                StyledText {
                                    required property string modelData
                                    Layout.fillWidth: true
                                    text: `• ${modelData}`
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colSubtext
                                }
                            }
                        }
                    }
                }

                // Always drawn while more is below, since the box can end cleanly mid-list.
                ScrollBar.vertical: ScrollBar {
                    policy: releaseNotesFlickable.contentHeight > releaseNotesFlickable.height ? ScrollBar.AlwaysOn : ScrollBar.AsNeeded
                }
            }
        }
    }

    ContentSection {
        id: tipsSection
        visible: !Config.options.updates.disableTips && !Config.options.updates.showAdvanced && !whatsNewSection.visible
        icon: "lightbulb"
        title: Translation.tr("Tips & Info")
        onImplicitHeightChanged: {
            if (visible && implicitHeight > root.cachedTipsHeight)
                root.cachedTipsHeight = implicitHeight;
        }

        ContentSubsection {
            title: Translation.tr("Before & after the update")

            NoticeBox {
                Layout.fillWidth: true
                materialIcon: "checklist"
                text: Translation.tr("Before you click Update, take a moment to test anything important \u2014 printers, audio, external drives, browsers, or any apps you rely on daily. After the update completes, test those same things again. Most updates go smoothly, but it's good to know right away if something needs attention.")
            }
        }

        ContentSubsection {
            title: Translation.tr("How updating works")

            NoticeBox {
                Layout.fillWidth: true
                materialIcon: "sync"
                text: root.snapshotsAvailable
                    ? Translation.tr("Before anything installs, a snapshot of your entire system is saved automatically — this is your safety net. If something ever goes wrong after updating, the Recovery page will walk you through rolling back to exactly how your system was before the update.")
                    : Translation.tr("Snapshots were never set up on this install, so updates are not snapshotted first. Test what matters to you after each update, and keep a backup of anything you cannot replace.")
            }
        }

    }

    ContentSection {
        icon: "system_update_alt"
        title: Translation.tr("System Update")

        headerExtra: [
            // Shown before a run starts when the pending list can be read. Red once
            // a finished run asks for it; then a second click restarts, so a stray one cannot.
            RippleButtonWithIcon {
                id: rebootChip
                visible: (root.rebootPredicted || root.rebootRequired) && !root.bootBroken
                readonly property bool canReboot: root.awaitingReboot
                property bool armed: false
                onCanRebootChanged: if (!canReboot) armed = false
                readonly property color colOnChip: root.rebootRequired ? Appearance.m3colors.m3onErrorContainer : Appearance.m3colors.m3onTertiaryContainer
                colBackground: root.rebootRequired ? Appearance.m3colors.m3errorContainer : Appearance.m3colors.m3tertiaryContainer
                colBackgroundHover: rebootChip.canReboot ? Appearance.colors.colErrorContainerHover : rebootChip.colBackground
                colRipple: Appearance.colors.colErrorContainerActive
                pointingHandCursor: rebootChip.canReboot
                rippleEnabled: rebootChip.canReboot
                contentItem: RowLayout {
                    spacing: 5
                    MaterialSymbol {
                        text: "restart_alt"
                        iconSize: Appearance.font.pixelSize.larger
                        fill: 1
                        color: rebootChip.colOnChip
                    }
                    StyledText {
                        text: rebootChip.armed ? Translation.tr("Click again to reboot") : Translation.tr("Reboot required")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: rebootChip.colOnChip
                    }
                }
                onClicked: {
                    if (!rebootChip.canReboot)
                        return;
                    if (!rebootChip.armed) {
                        rebootChip.armed = true;
                        chipDisarmTimer.restart();
                        return;
                    }
                    rebootChip.armed = false;
                    root.requestReboot();
                }
                Timer {
                    id: chipDisarmTimer
                    interval: 4000
                    onTriggered: rebootChip.armed = false
                }
                StyledToolTip {
                    extraVisibleCondition: rebootChip.visible
                    text: rebootChip.canReboot
                        ? Translation.tr("Reboot to finish the update. Open apps are asked to close first.")
                        : Translation.tr("This update replaces parts of the running desktop.")
                }
            },
            RippleButtonWithIcon {
                materialIcon: "content_copy"
                mainText: Translation.tr("Copy")
                onClicked: copyProc.running = true
            }
        ]

        // A normal run finishes it: the root half runs after the dotfiles step
        // even with no new release.
        NoticeBox {
            id: pendingNoticeBox
            Layout.fillWidth: true
            visible: root.systemHalfPending && !root.isRunning
            materialIcon: "update"
            text: Translation.tr("Part of the last update did not finish. Enter your password and press Finish update to complete it.")

            Item {
                Layout.fillWidth: true
            }
            RippleButtonWithIcon {
                Layout.fillWidth: false
                buttonRadius: Appearance.rounding.small
                colBackground: ColorUtils.transparentize(Appearance.colors.colPrimaryContainer)
                colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                colRipple: Appearance.colors.colPrimaryContainerActive
                materialIcon: "play_arrow"
                mainText: Translation.tr("Finish update")
                onClicked: root.finishPendingUpdate()
            }
        }

        // A reboot logs in again as well, so its reminder covers this one.
        NoticeBox {
            id: reloginNoticeBox
            Layout.fillWidth: true
            visible: root.reloginNeeded && !root.rebootRequired
            materialIcon: "logout"
            text: Translation.tr("Log out and back in to finish updating.")
        }

        StyledText {
            id: outputTrimmedText
            visible: outputBox.trimmed
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            text: Translation.tr("Showing the end of a long run. Copy takes all of it.")
        }

        TerminalOutput {
            id: outputBox
            Layout.fillWidth: true
            // The tips' space (or what the release notes leave of it) unless the advanced options use it,
            // minus the notices above, so the password row never leaves the screen.
            implicitHeight: Math.max(80, 200 - root.extraNoticesHeight + (Config.options.updates.showAdvanced ? 0
                : whatsNewSection.visible ? Math.max(0, root.cachedTipsHeight - whatsNewSection.implicitHeight)
                : Config.options.updates.disableTips ? Math.max(tipsSection.implicitHeight, root.cachedTipsHeight) + root.sectionSpacing
                : 0))
            running: root.isRunning
            placeholderText: Translation.tr("Enter your password and press \"Start update\" to begin.")
        }

        // The controls below stay as they are: a reboot the page asks for is advice,
        // and a wrong or stale verdict must never be the only thing left on the page.
        RowLayout {
            visible: root.awaitingReboot
            Layout.fillWidth: true
            Layout.topMargin: 8
            spacing: 8

            Item { Layout.fillWidth: true }

            RippleButtonWithIcon {
                materialIcon: "restart_alt"
                mainText: Translation.tr("Reboot Now")
                onClicked: root.requestReboot()
            }
        }

        ConfigRow {
            ConfigSwitch {
                id: advancedToggle
                buttonIcon: "tune"
                text: Translation.tr("Show advanced options")
                checked: Config.options.updates.showAdvanced
                onCheckedChanged: Config.options.updates.showAdvanced = checked
            }
            Item { Layout.fillWidth: true }
        }

        ConfigRow {
            id: startRow
            // Required for every run, with no polkit dialog fallback.
            PasswordField {
                id: passwordBox
                editable: !root.isRunning
                onAccepted: root.startUpdate()
            }

            RippleButtonWithIcon {
                materialIcon: root.isRunning ? "stop" : "play_arrow"
                mainText: root.isRunning ? Translation.tr("Stop") : Translation.tr("Start update")
                enabled: root.isRunning || passwordBox.field.text.length > 0
                onClicked: {
                    if (!root.isRunning)
                        root.startUpdate();
                    else if (Date.now() - root.startedAt >= 1000)
                        root.stopUpdate();
                }
            }
            RippleButtonWithIcon {
                materialIcon: "delete"
                mainText: Translation.tr("Clear output")
                enabled: !root.isRunning
                onClicked: root.clearOutput()
            }
        }

        Loader {
            id: advancedLoader
            Layout.fillWidth: true
            Layout.topMargin: 4
            active: advancedToggle.checked
            visible: active

            sourceComponent: ContentSubsection {
                title: Translation.tr("Advanced")
                Layout.topMargin: 0

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        buttonIcon: "desktop_windows"
                        text: Translation.tr("Skip system packages")
                        checked: root.flagSkipSystem
                        onCheckedChanged: Config.options.updates.advanced.skipSystem = checked
                        tooltipText: Translation.tr("Skip the pacman -Syu step.")
                    }
                    ConfigSwitch {
                        buttonIcon: "deployed_code"
                        text: Translation.tr("Skip Flatpak apps")
                        checked: root.flagSkipFlatpak
                        onCheckedChanged: Config.options.updates.advanced.skipFlatpak = checked
                    }
                }
                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        buttonIcon: "developer_mode"
                        text: Translation.tr("Skip extras (topgrade)")
                        checked: root.flagSkipExtras
                        onCheckedChanged: Config.options.updates.advanced.skipExtras = checked
                        tooltipText: Translation.tr("After the primary update, topgrade catches developer-tool ecosystems (cargo, pipx, npm, nix, JetBrains, VS Code, ...). Turn this on to skip that pass — useful if you don't use those tools or topgrade itself is failing for you.")
                    }
                    ConfigSwitch {
                        enabled: !root.flagSkipExtras
                        buttonIcon: "memory"
                        text: Translation.tr("Skip firmware updates")
                        checked: root.flagSkipFirmware
                        onCheckedChanged: Config.options.updates.advanced.skipFirmware = checked
                        tooltipText: Translation.tr("Only applies when developer extras runs. Firmware updates (fwupd) can prompt polkit and time out non-interactively.")
                    }
                }
                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        buttonIcon: "code"
                        text: Translation.tr("Skip dotfiles")
                        checked: root.flagSkipDotfiles
                        onCheckedChanged: Config.options.updates.advanced.skipDotfiles = checked
                        tooltipText: Translation.tr("Skip the Mainstream dotfiles refresh step (updatems). Dotfiles update only when a new release tag is published upstream; turn this on to manage them manually.")
                    }
                    ConfigSwitch {
                        buttonIcon: "build"
                        text: Translation.tr("Auto-rebuild Quickshell")
                        checked: root.flagAutoRebuildQuickshell
                        onCheckedChanged: Config.options.updates.advanced.autoRebuildQuickshell = checked
                        tooltipText: Translation.tr("If a Qt update breaks Quickshell's ABI, rebuild the owning package automatically after all other update steps finish.")
                    }
                }
                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        buttonIcon: "science"
                        text: Translation.tr("Edge updates")
                        checked: root.flagEdge
                        onCheckedChanged: Config.options.updates.advanced.edge = checked
                        tooltipText: Translation.tr("Follow the newest pushed work instead of the newest release. Fixes reach you before they are released, and so does anything still being worked on. Turning it off puts you back on the latest release.")
                    }
                    ConfigSwitch {
                        buttonIcon: "notifications_active"
                        text: Translation.tr("Sound when done")
                        checked: Config.options.sounds.update
                        onCheckedChanged: Config.options.sounds.update = checked
                        tooltipText: Translation.tr("Play a sound when the update finishes, so you can step away while it runs")
                    }
                }
                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        enabled: root.resolveInstalled
                        buttonIcon: "movie_edit"
                        text: Translation.tr("Skip DaVinci Resolve")
                        checked: root.flagSkipResolve
                        onCheckedChanged: Config.options.updates.advanced.skipResolve = checked
                        tooltipText: Translation.tr("Skip DaVinci Resolve during system updates. Updating it requires an ~11 GB download from Blackmagic and a long local build. Turn this on if you'd rather update it manually.")
                    }
                    ConfigSwitch {
                        buttonIcon: "lightbulb"
                        text: Translation.tr("Disable tips")
                        checked: Config.options.updates.disableTips
                        onCheckedChanged: Config.options.updates.disableTips = checked
                    }
                }
                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        enabled: root.aurHelperPresent
                        buttonIcon: "block"
                        text: Translation.tr("Disable AUR (yay/paru)")
                        checked: root.flagSkipAur
                        onCheckedChanged: Config.options.updates.advanced.skipAur = checked
                        tooltipText: Translation.tr("Skip the AUR update step. On by default — Mainstream doesn't use the AUR and ships no AUR helper. Untick only if you installed yay or paru yourself and want AUR packages updated too.")
                    }
                    Item {
                        Layout.fillWidth: true
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: customArgsField.implicitHeight + 16
                    radius: Appearance.rounding.small
                    color: Appearance.colors.colLayer1
                    border.color: Appearance.m3colors.m3outlineVariant
                    border.width: 1

                    StyledTextInput {
                        id: customArgsField
                        anchors {
                            fill: parent
                            margins: 8
                        }
                        font.family: Appearance.font.family.monospace
                        clip: true
                        Component.onCompleted: text = root.customArgs
                        onTextChanged: if (root.customArgs !== text) root.customArgs = text
                        Connections {
                            target: root
                            function onCustomArgsChanged() {
                                if (customArgsField.text !== root.customArgs)
                                    customArgsField.text = root.customArgs;
                            }
                        }

                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: customArgsField.text.length === 0 && !customArgsField.activeFocus
                            text: Translation.tr("e.g. --only cargo node")
                            color: Appearance.m3colors.m3outlineVariant
                            font: customArgsField.font
                        }
                    }
                }

                StyledText {
                    text: Translation.tr("Extra command-line arguments passed to topgrade")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.m3colors.m3outlineVariant
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: previewText.implicitHeight + 16
                    radius: Appearance.rounding.small
                    color: Appearance.colors.colLayer1

                    StyledText {
                        id: previewText
                        anchors {
                            fill: parent
                            margins: 8
                        }
                        text: root.commandPreview()
                        font.family: Appearance.font.family.monospace
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnLayer1
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                }

                StyledText {
                    text: Translation.tr("Steps that will run")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.m3colors.m3outlineVariant
                }
            }
        }
    }

    // Whether automatic updates are on is the system's to say (the marker the switch writes
    // through pkexec), so the switch shows AutoUpdate.enabled rather than a config key.
    ContentSection {
        id: autoUpdateSection
        objectName: "automaticUpdatesSection"
        icon: "event_repeat"
        title: Translation.tr("Automatic updates")

        // Shown under the switch until it is used again.
        property string problem: ""
        readonly property bool switching: autoUpdateSetup.running || autoUpdateQuickOff.running
        readonly property bool hasChoice: AutoUpdate.offersChoice

        // Indexed by the first day of each pair, 0 being Sunday.
        readonly property var dayPairs: [
            Translation.tr("Sunday and Wednesday"),
            Translation.tr("Monday and Thursday"),
            Translation.tr("Tuesday and Friday"),
            Translation.tr("Wednesday and Saturday"),
            Translation.tr("Thursday and Sunday"),
            Translation.tr("Friday and Monday"),
            Translation.tr("Saturday and Tuesday")
        ]
        // The rows show the schedule updates go by, or a change still on its way to the system.
        property var pendingPlan: null
        readonly property var plan: autoUpdateSection.pendingPlan ?? AutoUpdate.plan
        // Once the system keeps the schedule, changing it takes the password, like the switch.
        readonly property bool planNeedsPassword: AutoUpdate.schedulesKept && AutoUpdate.rootSchedule !== null

        readonly property var dayChoices: {
            const locale = Qt.locale();
            const twice = autoUpdateSection.plan.frequency !== "once";
            let choices = [];
            for (let i = 0; i < 7; i++) {
                const day = (locale.firstDayOfWeek + i) % 7;
                choices.push({
                    displayName: twice ? autoUpdateSection.dayPairs[day] : locale.standaloneDayName(day, Locale.LongFormat),
                    value: day
                });
            }
            return choices;
        }

        // A week out falls on today's weekday, which would read as today; the date says which.
        function whenText(time) {
            return time - AutoUpdate.clockNow > 6 * 24 * 3600 * 1000 ? AutoUpdate.dateText(time) : AutoUpdate.dayText(time);
        }

        function turn(on) {
            autoUpdateSection.problem = "";
            if (on)
                autoUpdateSection.setup("on");
            else
                autoUpdateQuickOff.running = true;
        }

        // Written out rather than taken from Directories: the polkit action and the sudo rule
        // name these exact paths.
        function setup(mode) {
            let command = ["pkexec", "/usr/lib/mainstream/auto-update-setup", mode];
            autoUpdateSetup.plan = autoUpdateSection.plan;
            if (mode === "schedule" || (mode === "on" && AutoUpdate.schedulesKept))
                command = command.concat(AutoUpdate.scheduleArgs(autoUpdateSetup.plan));
            autoUpdateSetup.mode = mode;
            autoUpdateSetup.command = command;
            autoUpdateSetup.running = true;
        }

        function failure(code, mode) {
            if (code === 3 && mode === "on")
                return Translation.tr("Only administrators can turn on automatic updates.");
            if (code === 3 && mode === "schedule")
                return Translation.tr("Only an administrator can change the update schedule.");
            return HelperUtils.pkexecRefusal(code) || (mode === "schedule" ? Translation.tr("Mainstream couldn't save the new schedule. The previous one is still active.")
                : mode === "on" ? Translation.tr("Couldn't turn on automatic updates. Nothing was changed.")
                : Translation.tr("Couldn't turn off automatic updates. Try again."));
        }

        function samePlan(a, b) {
            return a !== null && b !== null && a.frequency === b.frequency && a.day === b.day && a.time === b.time;
        }

        function changePlan(key, value) {
            let next = { frequency: autoUpdateSection.plan.frequency, day: autoUpdateSection.plan.day, time: autoUpdateSection.plan.time };
            next[key] = value;
            autoUpdateSection.problem = "";
            if (!autoUpdateSection.planNeedsPassword) {
                Config.options.updates.automatic[key] = value;
                return;
            }
            autoUpdateSection.pendingPlan = next;
            planDelay.restart();
        }

        // A few edits in a row, such as stepping the time, ask for the password once.
        Timer {
            id: planDelay
            interval: 1200
            onTriggered: {
                if (autoUpdateSetup.running)
                    planDelay.restart();
                else if (autoUpdateSection.pendingPlan !== null && !autoUpdateSection.samePlan(autoUpdateSection.pendingPlan, AutoUpdate.plan))
                    autoUpdateSection.setup("schedule");
                else
                    autoUpdateSection.pendingPlan = null;
            }
        }

        function planSent(code) {
            const sent = autoUpdateSetup.plan;
            const latest = autoUpdateSection.samePlan(autoUpdateSection.pendingPlan, sent);
            if (code === 0) {
                Config.options.updates.automatic.frequency = sent.frequency;
                Config.options.updates.automatic.day = sent.day;
                Config.options.updates.automatic.time = sent.time;
                if (latest)
                    planTimeout.restart();
                AutoUpdate.refresh();
            } else {
                autoUpdateSection.problem = autoUpdateSection.failure(code, "schedule");
                if (latest)
                    autoUpdateSection.pendingPlan = null;
            }
            // An edit made while the password was asked for goes next.
            if (autoUpdateSection.pendingPlan !== null && !latest)
                planDelay.restart();
        }

        // Held until the service reads the system's schedule back, so the rows do not flick back.
        Timer {
            id: planTimeout
            interval: 5000
            onTriggered: {
                if (!planDelay.running && !autoUpdateSetup.running)
                    autoUpdateSection.pendingPlan = null;
            }
        }
        Connections {
            target: AutoUpdate
            function onPlanChanged() {
                if (!planDelay.running && !autoUpdateSetup.running && autoUpdateSection.samePlan(autoUpdateSection.pendingPlan, AutoUpdate.plan))
                    autoUpdateSection.pendingPlan = null;
            }
        }

        // What a change that went through set, held until the service reads it back,
        // so the switch does not slide back for a moment.
        property var expected: null
        Connections {
            target: AutoUpdate
            function onEnabledChanged() {
                if (AutoUpdate.enabled === autoUpdateSection.expected)
                    autoUpdateSection.expected = null;
            }
        }
        Timer {
            id: expectedTimeout
            interval: 5000
            onTriggered: autoUpdateSection.expected = null
        }

        function settle(wanted) {
            autoUpdateSection.expected = wanted;
            if (wanted !== null)
                expectedTimeout.restart();
            autoUpdateSwitch.checked = Qt.binding(() => autoUpdateSection.expected !== null ? autoUpdateSection.expected : AutoUpdate.enabled);
            AutoUpdate.refresh();
        }

        Process {
            id: autoUpdateSetup
            property string mode: ""
            property var plan: null
            onExited: code => {
                if (autoUpdateSetup.mode === "schedule") {
                    autoUpdateSection.planSent(code);
                    return;
                }
                if (code !== 0)
                    autoUpdateSection.problem = autoUpdateSection.failure(code, autoUpdateSetup.mode);
                autoUpdateSection.settle(code === 0 ? autoUpdateSetup.mode === "on" : null);
            }
        }

        // Turning off needs no password while the grant is in place; without it, polkit asks.
        Process {
            id: autoUpdateQuickOff
            command: ["sudo", "-n", "/usr/lib/mainstream/auto-update", "--off"]
            onExited: code => {
                if (code === 0)
                    autoUpdateSection.settle(false);
                else
                    autoUpdateSection.setup("off");
            }
        }

        SubtleNoticeBox {
            visible: AutoUpdate.probedOnce && !AutoUpdate.available
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            materialIcon: "update"
            text: Translation.tr("Automatic updates arrive with the next update. Press Start update to get them.")
        }

        SubtleNoticeBox {
            visible: AutoUpdate.available && !AutoUpdate.admin
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            materialIcon: "admin_panel_settings"
            text: Translation.tr("Only administrators can turn on automatic updates.")
        }

        ConfigSwitch {
            id: autoUpdateSwitch
            buttonIcon: "update"
            text: Translation.tr("Update automatically")
            enabled: AutoUpdate.available && AutoUpdate.admin && !autoUpdateSection.switching
            checked: autoUpdateSection.expected !== null ? autoUpdateSection.expected : AutoUpdate.enabled
            // Settings reads the marker as it opens; the switch should not slide into place then.
            animateChanges: AutoUpdate.probedOnce
            onClicked: autoUpdateSection.turn(!(autoUpdateSection.expected !== null ? autoUpdateSection.expected : AutoUpdate.enabled))
        }

        StyledText {
            visible: autoUpdateSection.problem !== ""
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.m3colors.m3error
            text: autoUpdateSection.problem
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 4
            enabled: AutoUpdate.active
            opacity: enabled ? 1 : 0.5
            OptionalMaterialSymbol {
                icon: "repeat"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                wrapMode: Text.WordWrap
                text: Translation.tr("How often")
                color: Appearance.colors.colOnSecondaryContainer
            }
            ConfigSelectionArray {
                Layout.fillWidth: false
                Layout.alignment: Qt.AlignVCenter
                currentValue: autoUpdateSection.plan.frequency
                onSelected: newValue => autoUpdateSection.changePlan("frequency", newValue)
                options: [
                    { displayName: Translation.tr("Twice a week"), value: "twice" },
                    { displayName: Translation.tr("Once a week"), value: "once" }
                ]
            }
        }

        ConfigComboBox {
            icon: "calendar_month"
            text: Translation.tr("Update on")
            enabled: AutoUpdate.active
            opacity: enabled ? 1 : 0.5
            model: autoUpdateSection.dayChoices
            currentIndex: autoUpdateSection.dayChoices.findIndex(choice => choice.value === autoUpdateSection.plan.day)
            onActivated: index => autoUpdateSection.changePlan("day", autoUpdateSection.dayChoices[index].value)
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            enabled: AutoUpdate.active
            opacity: enabled ? 1 : 0.5
            OptionalMaterialSymbol {
                icon: "schedule"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                wrapMode: Text.WordWrap
                text: Translation.tr("Time")
                color: Appearance.colors.colOnSecondaryContainer
            }
            TimeField {
                value: autoUpdateSection.plan.time
                onEdited: next => autoUpdateSection.changePlan("time", next)
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            enabled: AutoUpdate.active
            opacity: enabled ? 1 : 0.5
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            text: Translation.tr("If your PC is off or busy at that time, Mainstream will update the next time it's free. Mainstream never restarts your PC on its own.")
        }

        StyledText {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            enabled: AutoUpdate.active
            opacity: enabled ? 1 : 0.5
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            text: Translation.tr("Automatic updates stick to official releases. Edge builds only install during manual updates.")
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 8
            spacing: 10
            enabled: AutoUpdate.active
            opacity: enabled ? 1 : 0.5
            OptionalMaterialSymbol {
                icon: AutoUpdate.icon || "event_upcoming"
                Layout.alignment: Qt.AlignVCenter
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2
                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: AutoUpdate.urgent ? Appearance.m3colors.m3error : Appearance.colors.colOnSecondaryContainer
                    text: AutoUpdate.sentence !== "" ? AutoUpdate.sentence
                        : Translation.tr("Next update: %1 at %2").arg(autoUpdateSection.whenText(AutoUpdate.nextSlot)).arg(AutoUpdate.timeText(AutoUpdate.nextSlot))
                }
                StyledText {
                    visible: AutoUpdate.showsStep
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    text: AutoUpdate.step
                }
                StyledText {
                    id: autoUpdateLast
                    visible: AutoUpdate.sentence === "" && AutoUpdate.lastAt > 0
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    text: AutoUpdate.lastOutcome === "current"
                        ? Translation.tr("Last checked: %1. No updates available.").arg(AutoUpdate.dateText(AutoUpdate.lastAt))
                        : Translation.tr("Last automatic update: %1").arg(AutoUpdate.dateText(AutoUpdate.lastAt))
                }
                StyledText {
                    visible: autoUpdateLast.visible && AutoUpdate.lastTitle !== ""
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    text: AutoUpdate.lastTitle
                }
            }
        }

        // Below the status rather than beside it, so three choices fit a narrow window.
        RowLayout {
            visible: autoUpdateSection.hasChoice
            enabled: AutoUpdate.active
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            spacing: 4
            Item {
                Layout.fillWidth: true
            }
            RippleButtonWithIcon {
                materialIcon: "play_arrow"
                mainText: Translation.tr("Update now")
                Accessible.name: mainText
                onClicked: AutoUpdate.updateNow()
            }
            RippleButtonWithIcon {
                materialIcon: "schedule"
                mainText: Translation.tr("Update in 3 hours")
                Accessible.name: mainText
                onClicked: AutoUpdate.postpone()
            }
            RippleButtonWithIcon {
                materialIcon: "skip_next"
                mainText: Translation.tr("Skip this one")
                Accessible.name: mainText
                onClicked: AutoUpdate.skip()
            }
        }
    }

}
