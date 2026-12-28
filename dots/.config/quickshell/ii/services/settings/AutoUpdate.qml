pragma Singleton

import qs
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "AutoUpdateSchedule.js" as Schedule
import qs.services.core

/*
 * Automatic updates: when the next one is due, the notice an hour ahead, the
 * start through the Update page's own launcher and state files, and the result.
 * Every tick decides afresh from the record, those files and the wall clock, so
 * a suspend, a reload of the shell (one ends every dotfiles update) or a restart
 * neither loses a step nor repeats one.
 */
Singleton {
    id: root

    // Settings loads this singleton too, as a process of its own. Only the main shell,
    // which shell.qml marks here, ticks, writes the record, launches and notifies.
    property bool main: false

    function load() {}

    // ---- what a tick reads besides the files; tests put their own in ----

    property var nowFn: () => Date.now()
    property bool locked: root.main && GlobalStates.screenLocked
    property bool fullscreen: root.main && HyprlandData.activeWorkspaceHasFullscreen(Hyprland.focusedMonitor?.name ?? "")
    property bool gameMode: root.main && HyprlandConfig.gameMode
    property bool online: !root.main || Network.online
    property bool internetDoubtful: root.main && Network.internetDoubtful
    property bool metered: root.main && Network.metered
    property bool batteryLow: root.main && Battery.available && !Battery.testMode && Battery.onBattery && Battery.percentage < 0.5
    // Read when needed rather than bound: ReleaseUpdates reads this singleton back.
    property var releaseFn: () => ({
        known: ReleaseUpdates.checked && !ReleaseUpdates.checking,
        available: ReleaseUpdates.updateAvailable
    })
    property string bootIdPath: "/proc/sys/kernel/random/boot_id"
    // Everything started and left to itself goes through here.
    property var detach: command => Quickshell.execDetached(command)
    property int clockMinute: DateTime.clock.minutes

    // ---- timings, in milliseconds ----

    readonly property real minute: 60 * 1000
    readonly property real noticeLead: Schedule.leadMs
    // A first notice this close to its time is on time, and goes out with nobody there.
    readonly property real onTimeWindow: 5 * root.minute
    readonly property real presenceWait: 10 * root.minute
    // A longer gap between ticks than this means the computer slept.
    readonly property real resumeGap: 150 * 1000
    readonly property real holdCap: 24 * 60 * root.minute
    readonly property real laterLead: 10 * root.minute
    readonly property real startGrace: 15 * root.minute
    readonly property real recentSuccess: 20 * 60 * root.minute
    readonly property real launchBackoff: 30 * root.minute
    readonly property real slowAfter: 3 * 60 * root.minute
    readonly property real precheckFresh: 10 * root.minute
    readonly property real reachFresh: 2 * root.minute
    readonly property real releaseWait: 3 * root.minute
    readonly property real lostRunGrace: 90 * 1000
    readonly property real doneFor: 10 * 1000
    readonly property real farAhead: 7 * 24 * 60 * root.minute
    readonly property real postponeBy: 3 * 60 * root.minute
    // How long each script gets. None should take long, and one that hangs is ended
    // rather than left to hold up every tick after it.
    property int probeLimit: 30 * 1000
    property int precheckLimit: 5 * 60 * 1000
    property int launchLimit: 2 * 60 * 1000

    // ---- facts, from scripts/update/auto-update-facts.sh ----

    // The entry script is installed; false on a system the update has not reached yet.
    readonly property bool available: root.entryPresent && !root.entryRefused
    property bool entryPresent: false
    // The entry script said the update helper is missing. Holds until the next refresh.
    property bool entryRefused: false
    // Mainstream's administrators are the wheel group. True until id answers, as on the Update page.
    property bool admin: true
    property bool markerPresent: false
    property real markerAt: 0
    // A run that found the permission gone says so until the switch is used again, which writes the
    // marker anew. Told by the marker itself, not by which came later: the clock can be set back.
    readonly property bool turnedOff: record.lastOutcome === "off" && root.markerAt === record.offMarkerAt
    readonly property bool enabled: root.markerPresent && !root.turnedOff
    readonly property bool active: root.available && root.enabled
    // Any update, the Update page's included.
    property bool running: false
    readonly property bool runAutomatic: root.running && record.runSlot > 0
    property string step: ""
    property bool restartNeeded: false
    property bool reloginNeeded: false
    property real lastSuccessAt: 0
    property string bootId: ""
    property string uid: ""
    // The schedule the system starts updates on, kept by auto-update-setup, or null before
    // it has one; and whether the installed auto-update-setup keeps one at all.
    property var rootSchedule: null
    property bool schedulesKept: false

    // ---- what the surfaces read ----

    readonly property bool bootBroken: record.bootBroken
    readonly property real pendingSlot: record.pendingSlot
    readonly property real startAt: record.startAt
    readonly property string waitReason: record.waitReason
    readonly property real lastAt: record.lastAt
    readonly property string lastOutcome: record.lastOutcome
    readonly property int lastCode: record.lastCode
    readonly property int lastPackages: record.lastPackages
    readonly property string lastRelease: record.lastRelease
    readonly property bool lastAcknowledged: record.lastAcknowledged
    // The title the last result was announced under; empty for one that had nothing to announce.
    readonly property string lastTitle: root.resultTitle(record.lastOutcome, record.lastRelease, false)
    // What updates go by: the system's schedule once it keeps one, Settings' own until then.
    readonly property var plan: root.rootSchedule ?? Config.options.updates.automatic
    readonly property string scheduleKey: Schedule.key(root.plan.frequency, root.plan.day, root.plan.time)
    // The next slot nothing has been said about yet.
    readonly property real nextSlot: Schedule.nextSlot(root.clockNow, root.plan.frequency, root.plan.day, root.plan.time)
    property real clockNow: Date.now()

    readonly property bool doneDue: (record.lastOutcome === "ok" || record.lastOutcome === "partial") && !record.lastAcknowledged

    readonly property string indicator: {
        if (root.running || root.launching)
            return "running";
        if (record.bootBroken)
            return "norestart";
        if ((record.lastOutcome === "failed" || record.lastOutcome === "held") && !record.lastAcknowledged)
            return "failed";
        if (root.restartNeeded)
            return "restart";
        if (root.doneDue)
            return "done";
        if (!root.active || record.pendingSlot <= 0 || record.runSlot > 0)
            return "";
        if (record.waitReason !== "")
            return "waiting";
        return record.noticeAt > 0 || record.postponedTo > 0 ? "pending" : "";
    }

    readonly property string icon: ({
        "pending": "schedule",
        "waiting": "hourglass_top",
        "running": "downloading",
        "done": "check_circle",
        "restart": "restart_alt",
        "failed": "error",
        "norestart": "warning"
    })[root.indicator] ?? ""

    // The short text beside the icon.
    readonly property string label: {
        switch (root.indicator) {
        case "pending": return Translation.tr("Updates at %1").arg(root.timeText(record.startAt));
        case "waiting": return Translation.tr("Waiting to update");
        case "running": return Translation.tr("Updating");
        case "done": return Translation.tr("Updated");
        case "restart": return Translation.tr("Restart to finish");
        case "failed": return Translation.tr("Update didn't finish");
        case "norestart": return Translation.tr("Don't restart yet");
        default: return "";
        }
    }

    // One whole line: hover text, the Island's title, Settings' status and what a screen reader says.
    readonly property string sentence: {
        switch (root.indicator) {
        case "pending": return Translation.tr("Mainstream will update at %1").arg(root.timeText(record.startAt));
        case "waiting": return root.waitSentence(record.waitReason);
        case "running": return Translation.tr("Updating Mainstream");
        case "done": return Translation.tr("Mainstream is up to date");
        case "restart": return Translation.tr("Restart to finish updating");
        case "failed": return Translation.tr("Mainstream couldn't finish updating");
        case "norestart": return Translation.tr("Don't restart your PC yet");
        default: return "";
        }
    }

    // The error color is a second cue on these two, never the only one.
    readonly property bool urgent: root.indicator === "failed" || root.indicator === "norestart"
    // A waiting update offers update now, later or skip.
    readonly property bool offersChoice: root.indicator === "pending" || root.indicator === "waiting"
    readonly property bool showsStep: root.indicator === "running" && root.step !== ""

    // The helper's step titles name the command after a dash or in brackets; the first part says enough.
    function stepName(title) {
        return String(title).split(" — ")[0].split(" (")[0].trim();
    }

    function waitSentence(reason) {
        switch (reason) {
        case "fullscreen": return Translation.tr("Waiting for the fullscreen app to close.");
        case "gameMode": return Translation.tr("Waiting for Game mode to turn off.");
        case "offline": return Translation.tr("Waiting for an internet connection.");
        case "metered": return Translation.tr("Waiting for an unmetered connection. Select Update now to use this connection anyway.");
        case "battery": return Translation.tr("Waiting for your PC to be plugged in or charged past 50%.");
        case "busy": return Translation.tr("Waiting for another update to finish.");
        // Waiting for someone to be at the computer has no more to say than the label does.
        default: return Translation.tr("Waiting to update");
        }
    }

    // Times and days read the way the rest of the shell writes them.
    function timeText(time) {
        const date = new Date(time);
        return DateTime.formatTimeOfDay(DateTime.timeOfDayString(date.getHours(), date.getMinutes()));
    }

    function dayText(time) {
        return new Date(time).toLocaleDateString(Qt.locale(), "dddd");
    }

    function dateText(time) {
        return new Date(time).toLocaleDateString(Qt.locale(), Locale.ShortFormat);
    }

    // The helper flags the Update page's Advanced switches stand for. The page starts its
    // own runs with these too, so an automatic update is the run Start update would start.
    function helperFlags(finishing) {
        const advanced = Config.options.updates.advanced;
        let flags = [];
        if (advanced.skipSystem) flags.push("--skip-system");
        if (advanced.skipAur) flags.push("--skip-aur");
        if (advanced.skipFlatpak) flags.push("--skip-flatpak");
        // The root half runs after the dotfiles step, so finishing it cannot skip that step.
        if (advanced.skipDotfiles && !finishing) flags.push("--skip-dotfiles");
        if (advanced.skipExtras) flags.push("--skip-extras");
        if (advanced.skipFirmware) flags.push("--skip-firmware");
        if (advanced.skipResolve) flags.push("--skip-resolve");
        if (advanced.autoRebuildQuickshell) flags.push("--auto-rebuild-quickshell");
        if (advanced.edge) flags.push("--edge");
        return flags;
    }

    // ---- what can be asked of it ----

    // The slot a button was offered for, so one pressed late cannot act on the next slot.
    function offeredSlot(slot) {
        return (slot === undefined || slot === null || slot === "") ? String(record.pendingSlot) : String(slot);
    }

    function forward(call) {
        root.detach(["qs", "-c", "ii", "ipc", "call", "autoUpdate"].concat(call));
    }

    function pendingMatches(offered) {
        return record.pendingSlot > 0 && record.runSlot <= 0 && !root.launching
            && offered === String(record.pendingSlot);
    }

    // Starts the pending update without the usual waits, such as its time, a fullscreen app or the battery.
    // It still waits for a connection and for another update.
    function updateNow(slot) {
        const offered = root.offeredSlot(slot);
        if (!root.main) {
            root.forward(["act", "now", offered]);
            return;
        }
        if (!root.ready || !root.active || !root.pendingMatches(offered))
            return;
        root.nowRequested = record.pendingSlot;
        root.nowRequestedAt = root.nowFn();
        root.tick();
    }

    // Moves the pending update three hours on; its notice comes again an hour before.
    function postpone(slot) {
        const offered = root.offeredSlot(slot);
        if (!root.main) {
            root.forward(["act", "later", offered]);
            return;
        }
        if (!root.ready || !root.active || !root.pendingMatches(offered))
            return;
        if (record.noticeAt > 0)
            root.later(root.closeNotice);
        record.postponedTo = root.nextWholeMinute(root.nowFn()) + root.postponeBy;
        record.startAt = record.postponedTo;
        record.noticeAt = 0;
        record.waitReason = "";
        root.nowRequested = 0;
        root.save();
    }

    function skip(slot) {
        const offered = root.offeredSlot(slot);
        if (!root.main) {
            root.forward(["act", "skip", offered]);
            return;
        }
        if (!root.ready || !root.pendingMatches(offered))
            return;
        record.handledSlot = Math.max(record.handledSlot, record.pendingSlot);
        root.endPending();
        root.save();
    }

    // The Update page shows what went wrong, so having opened it is having seen it.
    function acknowledge() {
        if (!root.main) {
            root.forward(["acknowledge"]);
            return;
        }
        if (!root.stateLoaded || record.lastAcknowledged)
            return;
        if (record.lastOutcome !== "failed" && record.lastOutcome !== "held")
            return;
        record.lastAcknowledged = true;
        root.save();
    }

    // Reads everything again, after the switch in Settings was used.
    function refresh() {
        if (!root.main)
            root.forward(["refresh"]);
        root.entryRefused = false;
        // A watch set up before the marker's folder existed sees nothing; this sets it up again.
        markerWatch.reload();
        root.tick();
    }

    function openPage() {
        Session.openSettings("UpdateConfig.qml");
    }

    // A restart goes through the power menu, never straight from a notice or a chip.
    function openPower() {
        if (!root.main) {
            root.forward(["act", "power", "0"]);
            return;
        }
        GlobalStates.sessionRestartFirst = true;
        GlobalStates.sessionOpen = true;
    }

    function act(key, slot) {
        switch (key) {
        case "now": root.updateNow(slot); break;
        case "skip": root.skip(slot); break;
        case "later": root.postpone(slot); break;
        case "open": root.openPage(); break;
        case "power": root.openPower(); break;
        case "changelog": ReleaseUpdates.openChangelog(); break;
        }
    }

    IpcHandler {
        target: "autoUpdate"
        // Not before the record is read: a call that fails is sent again, one dropped is not.
        enabled: root.main && root.ready

        // What a notice's button was pressed for, with the slot the notice was sent for.
        function act(key: string, slot: string): void { root.act(key, slot); }
        function now(): void { root.updateNow(); }
        function skip(): void { root.skip(); }
        function later(): void { root.postpone(); }
        function acknowledge(): void { root.acknowledge(); }
        function refresh(): void { root.refresh(); }
    }

    // ---- the record ----

    property bool started: false
    property bool stateDirMade: false
    readonly property bool stateDirReady: root.started && (!root.main || root.stateDirMade)
    property bool stateLoaded: false
    property bool probedOnce: false
    readonly property bool ready: root.stateLoaded && root.probedOnce && Config.ready
    // True while a check or a launch is in flight.
    readonly property bool busy: probe.running || root.tickAgain || root.prechecking || root.launching || stateDirMaker.running

    property real _lastProbeAt: 0

    // Outside notice/run/wait windows the FileView watches cover external state
    // changes; avoid spawning auto-update-facts.sh every minute while idle.
    function needsMinuteTick(now, resumed) {
        if (!root.ready)
            return true;
        if (root.running || root.launching || root.prechecking)
            return true;
        if (record.runSlot > 0 || record.pendingSlot > 0 || record.queuedNotice !== "" || root.doneDue || record.bootBroken)
            return true;
        if (!root.active)
            return record.scheduleKey !== "";
        if (resumed || record.scheduleKey !== root.scheduleKey)
            return true;
        if (Math.max(record.handledSlot, record.lastLaunchAt, record.lastAt) > now + root.farAhead)
            return true;
        if (Schedule.dueSlot(now, root.plan.frequency, root.plan.day, root.plan.time) > record.handledSlot)
            return true;
        return root._lastProbeAt <= 0 || Math.abs(now - root._lastProbeAt) >= 30 * root.minute;
    }

    // The config file arrives after this singleton is built, so nothing is decided before it has.
    onReadyChanged: if (root.ready) root.tick()
    onScheduleKeyChanged: root.tick()
    onClockMinuteChanged: {
        const now = root.nowFn();
        root.clockNow = now;
        if (!root.main)
            return;
        const resumed = root.lastSeenAt > 0 && Math.abs(now - root.lastSeenAt) > root.resumeGap;
        root.noteClock(now);
        // With automatic updates off or idle outside notice/run windows, the file watches below cover the rest.
        if (root.needsMinuteTick(now, resumed))
            root.tick();
    }
    onLockedChanged: {
        if (root.locked)
            return;
        root.presentSince = root.nowFn();
        // "Updated" starts counting from here.
        if (root.main && root.doneDue)
            root.tick();
    }
    onMainChanged: if (root.started) root.prepare()

    Component.onCompleted: Qt.callLater(root.start)

    // Later than construction, so shell.qml has said whether this is the main shell.
    function start() {
        if (root.started)
            return;
        root.started = true;
        root.presentSince = root.nowFn();
        root.prepare();
    }

    function prepare() {
        if (root.main && !root.stateDirMade)
            stateDirMaker.running = true;
        else
            root.tick();
    }

    // A watch on a file only works once its folder exists.
    Process {
        id: stateDirMaker
        command: ["mkdir", "-p", Directories.updateStateDir]
        onExited: {
            root.stateDirMade = true;
            root.tick();
        }
    }

    FileView {
        id: recordFile
        path: root.stateDirReady ? Directories.autoUpdateStatePath : ""
        // On disk before the notice or launch it describes goes out.
        blockWrites: true
        watchChanges: !root.main
        printErrors: false
        onFileChanged: if (!root.main) reload()
        onLoaded: root.stateLoaded = true
        onLoadFailed: error => {
            // Nothing recorded yet. The main shell writes the file when there is something to record.
            if (error === FileViewError.FileNotFound)
                root.stateLoaded = true;
        }
        onSaveFailed: error => {
            root.saveFailed = true;
            console.log(`[AutoUpdate] the record could not be written: ${FileViewError.toString(error)}`);
        }

        JsonAdapter {
            id: record
            // Times are epoch milliseconds, which overflow an int; 0 and "" mean none.
            property string scheduleKey: ""
            property real handledSlot: 0
            property real pendingSlot: 0
            property real pendingSince: 0
            property real firstNoticeAt: 0
            property real noticeAt: 0
            property real startAt: 0
            // Where Update in 3 hours moved the pending update to, until its notice goes out.
            property real postponedTo: 0
            property bool restartPredicted: false
            property bool finishing: false
            property string waitReason: ""
            property real runStartedAt: 0
            property real runSlot: 0
            property string runBoot: ""
            property string runRelease: ""
            property bool runSlowNoticed: false
            property real lastLaunchAt: 0
            property real lastAt: 0
            property string lastOutcome: ""
            property int lastCode: 0
            property int lastPackages: 0
            property string lastRelease: ""
            property bool lastAcknowledged: false
            // The marker that was in place when a run found the permission gone.
            property real offMarkerAt: 0
            property bool bootBroken: false
            property bool pinNoticed: false
            property string queuedNotice: ""
        }
    }

    // What has to happen once the record is on disk.
    readonly property var afterSave: []

    function later(effect) {
        root.afterSave.push(effect);
    }

    property bool saveFailed: false

    // A notice or a start with nothing on disk would happen again after a reload, so they
    // wait for a write that worked; the next tick tries again.
    function save() {
        if (!root.main)
            return;
        root.saveFailed = false;
        recordFile.writeAdapter();
        const effects = root.afterSave.splice(0, root.afterSave.length);
        if (root.saveFailed)
            return;
        for (let i = 0; i < effects.length; i++)
            effects[i]();
    }

    // ---- the tick ----

    property bool tickAgain: false
    // Since when someone could have been at the computer: the shell's start, a wake, or the last unlock.
    property real presentSince: 0
    property real lastSeenAt: 0
    // Update now was pressed for this slot, and when.
    property real nowRequested: 0
    property real nowRequestedAt: 0
    // Why the last launch was turned away, for the wait it leaves behind.
    property string refusal: ""
    property bool launching: false
    property bool prechecking: false
    property var precheck: null
    property real lostRunSince: 0
    property real doneSince: 0
    // The slot whose first notice was held back, which then gives its whole hour.
    property real heldSlot: 0

    // Reads the facts, then decides. Asked for again while it runs, it runs once more after.
    function tick() {
        if (!root.stateDirReady)
            return;
        if (probe.running) {
            root.tickAgain = true;
            return;
        }
        probe.running = true;
    }

    Process {
        id: probe
        command: ["bash", Quickshell.shellPath("scripts/update/auto-update-facts.sh"),
            Directories.updateStateDir, Directories.dotfilesClone + "/.update-lock",
            Directories.autoUpdateEntry, Directories.autoUpdateMarkerDir, Directories.appliedTagPath,
            root.bootIdPath, root.main ? "1" : "0"]
        stdout: StdioCollector {
            onStreamFinished: root.probed(text)
        }
    }

    Timer {
        interval: root.probeLimit
        running: probe.running
        onTriggered: probe.running = false
    }

    function readLines(text) {
        let found = {};
        const lines = String(text).split("\n");
        for (let i = 0; i < lines.length; i++) {
            const at = lines[i].indexOf("=");
            if (at > 0)
                found[lines[i].substring(0, at)] = lines[i].substring(at + 1).trim();
        }
        return found;
    }

    function probed(text) {
        const out = root.readLines(text);
        // Without its last line the answer was cut short, and acting on half of it could switch things off.
        if (out.done === "1") {
            let facts = {
                live: out.live === "1",
                blocked: out.blocked !== "0",
                successAt: (parseInt(out.success, 10) || 0) * 1000,
                logBroken: out.logbroken === "1",
                bootId: out.boot ?? "",
                tag: out.tag ?? "",
                result: null
            };
            if (out["result.tag"] !== undefined) {
                const code = parseInt(out["result.rc"], 10);
                facts.result = {
                    tag: out["result.tag"],
                    // A result with no readable code is a failure of some kind, never a success.
                    rc: isNaN(code) ? -1 : code,
                    ended: (parseInt(out["result.ended"], 10) || 0) * 1000,
                    boot: out["result.boot"] ?? "",
                    entry: out["result.entry"] === "1",
                    helper: out["result.helper"] === "1",
                    reboot: out["result.reboot"] ?? "",
                    bootBroken: out["result.bootbroken"] ?? "",
                    packages: parseInt(out["result.packages"], 10) || 0,
                    relogin: out["result.relogin"] === "1"
                };
            }
            root.running = facts.live;
            root.step = facts.live ? (root.stepName(out.step ?? "") || root.step) : "";
            root.restartNeeded = out.reboot === "1";
            root.reloginNeeded = out.relogin === "1";
            root.lastSuccessAt = facts.successAt;
            root.bootId = facts.bootId;
            root.uid = out.uid ?? "";
            if (out.admin !== undefined)
                root.admin = out.admin === "1";
            // The marker's folder arrives with the entry script, and only then can it be watched.
            if (root.entryPresent !== (out.available === "1"))
                markerWatch.reload();
            root.entryPresent = out.available === "1";
            root.markerPresent = out.marker === "1";
            root.markerAt = root.markerPresent ? (parseInt(out.markerAt, 10) || 0) * 1000 : 0;
            root.schedulesKept = out.schedules === "1";
            root.rootSchedule = root.markerPresent
                ? Schedule.parse(out["schedule.frequency"], out["schedule.day"], out["schedule.time"]) : null;
            root.probedOnce = true;
            root.clockNow = root.nowFn();
            root._lastProbeAt = root.clockNow;
            if (root.main && root.ready)
                root.decide(facts);
        }
        if (root.tickAgain) {
            root.tickAgain = false;
            root.tick();
        }
    }

    // A long gap, or a clock set back, is a computer that was asleep or away.
    function noteClock(now) {
        if (root.lastSeenAt > 0 && Math.abs(now - root.lastSeenAt) > root.resumeGap)
            root.presentSince = now;
        if (root.presentSince > now)
            root.presentSince = now;
        root.lastSeenAt = now;
    }

    function present(now) {
        return !root.locked && now - root.presentSince >= root.presenceWait;
    }

    // Up, so a notice never gives less warning than it says.
    function nextWholeMinute(time) {
        return Math.ceil(time / root.minute) * root.minute;
    }

    function decide(facts) {
        const now = root.nowFn();
        root.clockNow = now;
        root.noteClock(now);

        root.dropFarAhead(now);
        // A run that ended is settled whether or not automatic updates are still on.
        root.settleRun(now, facts);
        // An update since, by hand or not, that set the boot menu right ends the warning.
        if (record.bootBroken && facts.successAt > record.lastAt && !facts.logBroken && !facts.live) {
            record.bootBroken = false;
            root.save();
        }
        root.noteSlowRun(now, facts);
        root.flushNotice();
        root.fadeDone(now);

        if (root.active) {
            root.schedule(now, facts);
        } else if (!root.enabled) {
            // Turned off: what was waiting is let go, and turning it on again starts from a clean slate.
            if (record.scheduleKey !== "" || record.pendingSlot > 0) {
                root.endPending();
                record.scheduleKey = "";
                root.save();
            }
        } else if (record.pendingSlot > 0 && record.runSlot <= 0) {
            // Still on, but nothing to start an update with. The slot keeps its place in the
            // schedule and is taken up again, with a new notice, once there is.
            root.endPending();
            root.save();
        }
        if (root.afterSave.length > 0)
            root.save();
    }

    function scheduleArgs(p) {
        return Schedule.args(p.frequency, p.day, p.time);
    }

    function schedule(now, facts) {
        const automatic = root.plan;
        const due = Schedule.dueSlot(now, automatic.frequency, automatic.day, automatic.time);
        // A new schedule, or the switch turned on: slots whose notice time has already passed are
        // let go, so the first automatic update is the first one that gets its full hour.
        if (record.scheduleKey !== root.scheduleKey) {
            root.endPending();
            record.handledSlot = due;
            record.scheduleKey = root.scheduleKey;
            root.save();
        }
        // Nothing else moves while a run is on record.
        if (record.runSlot > 0)
            return;

        // A clock set back can leave the pending slot, or its notice, ahead of now.
        if (record.pendingSlot > 0 && (record.pendingSlot <= record.handledSlot
                || record.pendingSlot - root.noticeLead > now + root.onTimeWindow
                || record.pendingSince > now + root.onTimeWindow
                || record.noticeAt > now + root.onTimeWindow)) {
            root.endPending();
            root.save();
        }

        const successAt = facts.successAt <= now + root.onTimeWindow ? facts.successAt : 0;
        if (due > record.handledSlot && due !== record.pendingSlot) {
            root.endPending();
            // An update that went through in the last day covers this slot too.
            if (successAt > 0 && now - successAt < root.recentSuccess) {
                record.handledSlot = due;
            } else {
                record.pendingSlot = due;
                record.pendingSince = now;
            }
            root.save();
        }
        if (record.pendingSlot <= 0)
            return;

        // So does one that went through, by hand or not, while this slot was waiting.
        if (successAt > 0 && successAt > record.pendingSince - root.recentSuccess) {
            record.handledSlot = Math.max(record.handledSlot, record.pendingSlot);
            root.endPending();
            root.save();
            return;
        }

        if (root.nowRequested > 0) {
            // The press stands for as long as a notice's own time does, then the slot is back on its schedule.
            const stands = root.nowRequested === record.pendingSlot && now >= root.nowRequestedAt
                && now - root.nowRequestedAt <= root.startGrace;
            if (stands) {
                const reason = facts.blocked ? "busy" : !root.online ? "offline" : root.reachBlock(now);
                if (reason === "")
                    root.launch(now, facts);
                else
                    root.setWaitReason(reason);
                return;
            }
            root.nowRequested = 0;
        }

        if (record.noticeAt > 0)
            root.startStep(now, facts);
        else
            root.noticeStep(now, facts);
    }

    // A clock that jumped ahead and came back leaves times no tick would ever reach.
    function dropFarAhead(now) {
        const limit = now + root.farAhead;
        let changed = false;
        if (Math.max(record.pendingSlot, record.pendingSince, record.firstNoticeAt, record.noticeAt, record.startAt, record.postponedTo) > limit) {
            root.endPending();
            changed = true;
        }
        // With the last handled slot gone there is no telling which ones are still owed,
        // so the schedule starts over from the next slot that gets its full hour.
        if (record.handledSlot > limit) {
            record.handledSlot = 0;
            record.scheduleKey = "";
            changed = true;
        }
        if (record.lastLaunchAt > limit) {
            record.lastLaunchAt = 0;
            changed = true;
        }
        if (record.lastAt > limit) {
            record.lastAt = 0;
            changed = true;
        }
        // The run itself may be real, so only its start time is put right.
        if (record.runStartedAt > limit) {
            record.runStartedAt = now;
            changed = true;
        }
        if (changed)
            root.save();
    }

    function setWaitReason(reason) {
        if (record.waitReason === reason)
            return;
        record.waitReason = reason;
        root.save();
    }

    // Every way a pending slot ends comes through here, so its notice never outlives it.
    // The caller saves.
    function endPending() {
        if (record.noticeAt > 0)
            root.later(root.closeNotice);
        record.pendingSlot = 0;
        record.pendingSince = 0;
        record.firstNoticeAt = 0;
        record.noticeAt = 0;
        record.startAt = 0;
        record.postponedTo = 0;
        record.restartPredicted = false;
        record.finishing = false;
        record.waitReason = "";
        root.nowRequested = 0;
        root.refusal = "";
        root.precheck = null;
    }

    // Why an update cannot start now, or "".
    function startBlock(now, facts) {
        if (facts.blocked)
            return "busy";
        if (!root.online)
            return "offline";
        if (root.fullscreen)
            return "fullscreen";
        if (root.gameMode)
            return "gameMode";
        if (root.batteryLow)
            return "battery";
        if (root.metered)
            return "metered";
        // A launch that was turned away is not tried again for a while.
        if (now >= record.lastLaunchAt && now - record.lastLaunchAt < root.launchBackoff)
            return root.refusal !== "" ? root.refusal : "busy";
        return root.reachBlock(now);
    }

    // NetworkManager can be wrong about there being no internet, so the repositories are asked
    // again, and only without an answer from them does the update wait as if offline.
    function reachBlock(now) {
        if (!root.internetDoubtful)
            return "";
        const check = root.precheck;
        if (check !== null && check.slot === record.pendingSlot && now >= check.at && now - check.at <= root.reachFresh)
            return check.updates === "unknown" ? "offline" : "";
        root.startPrecheck(record.pendingSlot);
        return "offline";
    }

    // What a notice after the first waits for: someone to be there, and everything a start
    // needs, so the update never starts the moment a game closes.
    function laterBlock(now, facts) {
        return root.present(now) ? root.startBlock(now, facts) : "inactive";
    }

    // Pending, with no notice out.
    function noticeStep(now, facts) {
        if (record.postponedTo > 0) {
            const due = record.postponedTo - root.noticeLead;
            if (now < due) {
                root.setWaitReason("");
                return;
            }
            if (now - due <= root.onTimeWindow) {
                const held = root.fullscreen ? "fullscreen" : root.gameMode ? "gameMode" : "";
                if (held !== "") {
                    root.setWaitReason(held);
                    return;
                }
                record.noticeAt = now;
                record.startAt = record.postponedTo;
                record.postponedTo = 0;
                record.waitReason = "";
                root.later(root.sendHeadsUp);
                root.save();
                return;
            }
            // Missed while asleep or held back: from here it is an ordinary later notice.
            record.postponedTo = 0;
            record.startAt = 0;
            root.save();
        }
        if (record.firstNoticeAt > 0) {
            const reason = root.laterBlock(now, facts);
            if (reason !== "") {
                root.setWaitReason(reason);
                return;
            }
            record.noticeAt = now;
            record.startAt = root.nextWholeMinute(now) + root.laterLead;
            record.waitReason = "";
            root.later(root.sendHeadsUp);
            root.save();
            return;
        }

        const late = now - (record.pendingSlot - root.noticeLead) > root.onTimeWindow;
        if (late && !root.present(now)) {
            root.heldSlot = record.pendingSlot;
            root.setWaitReason("inactive");
            return;
        }
        const held = root.fullscreen ? "fullscreen" : root.gameMode ? "gameMode" : "";
        // Game mode can stay on for weeks. After a day the notice goes out anyway, so the wait shows.
        if (held !== "" && now - record.pendingSince < root.holdCap) {
            root.heldSlot = record.pendingSlot;
            root.setWaitReason(held);
            return;
        }
        root.setWaitReason("");

        const check = root.precheck;
        if (check === null || check.slot !== record.pendingSlot || now < check.at || now - check.at > root.precheckFresh) {
            root.startPrecheck(record.pendingSlot);
            return;
        }
        // Only a check that answered can say there is nothing to do; an unknown goes ahead.
        if (check.updates === "0" && check.leftover === "none") {
            const release = root.releaseFn();
            if (!release.known && now - check.at < root.releaseWait) {
                root.heldSlot = record.pendingSlot;
                return;
            }
            if (release.known && !release.available) {
                root.nothingToDo(now);
                return;
            }
        }
        record.restartPredicted = check.restart === "1";
        record.finishing = check.leftover === "system";
        record.firstNoticeAt = now;
        record.noticeAt = now;
        // Sent on time, the notice names the time that was set, even when the check for updates
        // took a minute; held back or late, it gives its whole hour from now.
        const prompt = !late && root.heldSlot !== record.pendingSlot;
        record.startAt = prompt ? record.pendingSlot : root.nextWholeMinute(now) + root.noticeLead;
        root.later(root.sendHeadsUp);
        root.save();
    }

    function nothingToDo(now) {
        record.handledSlot = Math.max(record.handledSlot, record.pendingSlot);
        // A result nobody has been told yet is not written over by a check that found nothing.
        if (record.queuedNotice === "") {
            record.lastOutcome = "current";
            record.lastAt = now;
            record.lastCode = 0;
            record.lastPackages = 0;
            record.lastRelease = "";
            record.lastAcknowledged = false;
        }
        // Nothing left to install means the held packages went through too.
        if (record.queuedNotice !== "pinned")
            record.pinNoticed = false;
        root.endPending();
        root.save();
    }

    // A notice is out.
    function startStep(now, facts) {
        if (now < record.startAt) {
            root.setWaitReason("");
            return;
        }
        // A quarter of an hour past the time it named, a notice no longer stands. The next
        // one is left to a later tick, so closing this one cannot catch it.
        if (now > record.startAt + root.startGrace) {
            record.noticeAt = 0;
            record.startAt = 0;
            record.waitReason = root.laterBlock(now, facts) || "inactive";
            root.later(root.closeNotice);
            root.save();
            return;
        }
        const reason = root.startBlock(now, facts);
        if (reason === "")
            root.launch(now, facts);
        else
            root.setWaitReason(reason);
    }

    function startPrecheck(slot) {
        if (root.prechecking)
            return;
        root.prechecking = true;
        prechecker.slot = slot;
        prechecker.running = true;
    }

    Process {
        id: prechecker
        property real slot: 0
        command: ["bash", Quickshell.shellPath("scripts/update/auto-update-precheck.sh")]
        stdout: StdioCollector {
            onStreamFinished: root.prechecked(prechecker.slot, text)
        }
    }

    // Ended without an answer, it reads as a check that could not tell, and the notice goes
    // ahead. So does one that could not be started at all.
    Timer {
        interval: root.precheckLimit
        running: root.prechecking
        onTriggered: {
            if (prechecker.running)
                prechecker.running = false;
            else
                root.prechecked(prechecker.slot, "");
        }
    }

    // Kept for the slot it was asked for; the tick decides, so a hold that began meanwhile still counts.
    function prechecked(slot, text) {
        const out = root.readLines(text);
        root.precheck = {
            slot: slot,
            at: root.nowFn(),
            updates: out.updates ?? "unknown",
            restart: out.restart ?? "unknown",
            leftover: out.leftover ?? "none"
        };
        root.prechecking = false;
        root.tick();
    }

    // ---- launch and result ----

    // The charge at which this PC suspends on battery, in percent; 0 when it never does.
    function suspendLevel() {
        return root.main && Battery.available && !Battery.testMode && Battery.allowAutomaticSuspend
            ? Config.options.battery.suspend : 0;
    }

    function launch(now, facts) {
        if (root.launching || record.runSlot > 0 || record.pendingSlot <= 0)
            return;
        const slot = record.pendingSlot;
        const finishing = record.finishing || (root.precheck !== null && root.precheck.slot === slot
            && root.precheck.leftover === "system");
        record.runStartedAt = now;
        record.runSlot = slot;
        record.runBoot = facts.bootId;
        record.runRelease = facts.tag;
        record.runSlowNoticed = false;
        record.lastLaunchAt = now;
        if (record.firstNoticeAt <= 0)
            record.firstNoticeAt = now;
        if (record.noticeAt > 0)
            root.later(root.closeNotice);
        record.noticeAt = 0;
        record.startAt = 0;
        record.waitReason = "";
        root.nowRequested = 0;
        root.refusal = "";
        root.lostRunSince = 0;
        root.later(() => {
            // In flight from here, with the run already on record.
            root.launching = true;
            launcher.slot = slot;
            launcher.gaveUp = false;
            launcher.command = ["bash", Quickshell.shellPath("scripts/update/auto-update-launch.sh"),
                Directories.updateStateDir, String(slot)].concat(root.helperFlags(finishing));
            launcher.environment = { MAINSTREAM_SUSPEND_LEVEL: String(root.suspendLevel()) };
            launcher.running = true;
        });
        root.save();
    }

    Process {
        id: launcher
        property real slot: 0
        property bool gaveUp: false
        // Killed rather than finished, it has no answer either.
        onExited: (exitCode, exitStatus) => root.launched(launcher.slot, exitCode, launcher.gaveUp || exitStatus !== 0)
    }

    // One that could not be started at all has no answer either.
    Timer {
        interval: root.launchLimit
        running: root.launching
        onTriggered: {
            launcher.gaveUp = true;
            if (launcher.running)
                launcher.running = false;
            else
                root.launched(launcher.slot, -1, true);
        }
    }

    function launched(slot, code, unanswered) {
        root.launching = false;
        // The record moved on while the launcher ran. And one that was ended says nothing
        // about the update: the next ticks see whether it is running, or never began.
        if (record.runSlot !== slot || unanswered) {
            root.tick();
            return;
        }
        const now = root.nowFn();
        if (code === 0) {
            // Shown as running until the next reading of the facts says so itself.
            root.running = true;
        } else if (code === 3 || code === 75) {
            root.notStarted("busy");
        } else if (code === 74) {
            // The system has this slot as started already: nothing is owed until the next one.
            record.handledSlot = Math.max(record.handledSlot, slot);
            root.clearRun();
            root.endPending();
            root.save();
        } else if (code === 76) {
            root.notStarted("inactive");
        } else if (code === 78) {
            root.entryRefused = true;
            root.notStarted("");
        } else {
            root.recordOutcome(code === 70 || code === 77 ? "off" : "failed", now, code, 0, "");
            root.flushNotice();
        }
        root.tick();
    }

    function clearRun() {
        record.runStartedAt = 0;
        record.runSlot = 0;
        record.runBoot = "";
        record.runRelease = "";
        record.runSlowNoticed = false;
        root.lostRunSince = 0;
    }

    // The run never began. The slot stays pending, and its next notice waits out the reason.
    function notStarted(reason) {
        root.clearRun();
        record.noticeAt = 0;
        record.startAt = 0;
        record.waitReason = record.pendingSlot > 0 ? reason : "";
        root.refusal = reason;
        root.nowRequested = 0;
        root.save();
    }

    function settleRun(now, facts) {
        const result = facts.result;
        if (result !== null) {
            if (record.runSlot > 0 && result.tag === String(record.runSlot)) {
                root.consume(result, now, facts);
                return;
            }
            // Left by a run this record no longer describes.
            root.removeResult(result.tag);
        }
        if (record.runSlot <= 0 || root.launching)
            return;
        if (record.runBoot !== "" && facts.bootId !== "" && record.runBoot !== facts.bootId) {
            root.interrupted(now, -1);
            return;
        }
        if (facts.live) {
            root.lostRunSince = 0;
            return;
        }
        // Nothing running and no result: the launcher was cut off before it started anything, or
        // the result is a moment away. Seen twice, well apart, it is the first.
        if (root.lostRunSince <= 0 || now < root.lostRunSince)
            root.lostRunSince = now;
        else if (now - root.lostRunSince >= root.lostRunGrace)
            root.notStarted("");
    }

    // Cut short by a shutdown or a power cut. Nobody is told it failed, and the slot comes
    // back as a late first notice once someone is there.
    function interrupted(now, code) {
        root.clearRun();
        // Waiting afresh, so a game is given its day again before the notice goes over it.
        record.pendingSince = record.pendingSlot > 0 ? now : 0;
        record.firstNoticeAt = 0;
        record.noticeAt = 0;
        record.startAt = 0;
        record.waitReason = "";
        if (record.queuedNotice === "") {
            record.lastOutcome = "interrupted";
            record.lastAt = now;
            record.lastCode = code;
            record.lastPackages = 0;
            record.lastRelease = "";
            record.lastAcknowledged = false;
        }
        root.refusal = "";
        root.nowRequested = 0;
        root.save();
    }

    function outcomeOf(result, earlierBoot) {
        const code = result.rc;
        const stopped = code === 130 || code === 143;
        if (stopped && earlierBoot)
            return "interrupted";
        // The entry script answers these before it prints its own line, so they hold with or without it.
        if (!result.helper && !stopped) {
            if (code === 3 || code === 74 || code === 75 || code === 76)
                return "notStarted";
            if (code === 77)
                return "off";
            if (code === 78)
                return "unavailable";
            return result.entry ? "failed" : "off";
        }
        // Read before the code: the boot menu can be left wrong by a run that otherwise succeeded.
        if (code === 106 || result.bootBroken !== "")
            return "bootbroken";
        if (stopped)
            return "stopped";
        switch (code) {
        case 0: return "ok";
        case 100: return "partial";
        case 4: return "pinned";
        case 105: return "held";
        case 3: return "notStarted";
        default: return "failed";
        }
    }

    // One write takes the result in: what it was, the run cleared, the notice it owes.
    function consume(result, now, facts) {
        const earlierBoot = result.boot !== "" && facts.bootId !== "" && result.boot !== facts.bootId;
        const outcome = root.outcomeOf(result, earlierBoot);
        root.later(() => root.removeResult(result.tag));
        if (outcome === "interrupted") {
            root.interrupted(now, result.rc);
            return;
        }
        if (outcome === "notStarted" || outcome === "unavailable") {
            if (outcome === "unavailable")
                root.entryRefused = true;
            root.notStarted(result.rc === 76 ? "inactive" : outcome === "unavailable" ? "" : "busy");
            return;
        }
        const release = record.runRelease !== "" && facts.tag !== "" && facts.tag !== record.runRelease ? facts.tag : "";
        // A restart the computer has had since is no longer owed.
        if (!earlierBoot && result.reboot.split(/\s+/)[0] === "1") {
            root.restartNeeded = true;
            root.later(() => root.detach(["touch", Directories.updateStateDir + "/update.reboot"]));
        }
        if (!earlierBoot && result.relogin)
            root.reloginNeeded = true;
        root.recordOutcome(outcome, result.ended > 0 && result.ended <= now ? result.ended : now,
            result.rc, result.packages, release);
        root.flushNotice();
    }

    function recordOutcome(outcome, at, code, packages, release) {
        const slot = record.runSlot;
        root.clearRun();
        record.lastOutcome = outcome;
        record.lastAt = at;
        record.lastCode = code;
        record.lastPackages = packages;
        record.lastRelease = release;
        record.lastAcknowledged = false;
        root.doneSince = 0;
        record.handledSlot = Math.max(record.handledSlot, slot);
        if (record.pendingSlot > 0 && record.pendingSlot <= record.handledSlot)
            root.endPending();
        if (outcome === "off")
            record.offMarkerAt = root.markerAt;
        if (outcome === "bootbroken")
            record.bootBroken = true;
        else if (outcome === "ok" || outcome === "partial")
            record.bootBroken = false;
        // A stop was the person's own doing. A pin is said once, however many runs it lasts,
        // and still owed if the first time is waiting to be said.
        let owed = outcome !== "stopped";
        if (outcome === "pinned") {
            owed = !record.pinNoticed || record.queuedNotice === "pinned";
            record.pinNoticed = true;
        } else {
            record.pinNoticed = false;
        }
        record.queuedNotice = owed ? outcome : "";
        root.save();
    }

    // Only the result that was read is removed, never one that took its place meanwhile.
    function removeResult(tag) {
        root.detach(["bash", "-c", 'grep -qxF -- "tag=$1" "$0" 2>/dev/null && rm -f -- "$0"',
            Directories.autoUpdateResultPath, tag]);
    }

    // A result is not put over a game: its notice waits until the fullscreen app or Game mode is gone.
    function flushNotice() {
        if (record.queuedNotice === "" || root.fullscreen || root.gameMode)
            return;
        const outcome = record.queuedNotice;
        record.queuedNotice = "";
        root.later(() => root.sendResult(outcome));
        root.save();
    }

    function noteSlowRun(now, facts) {
        if (record.runSlot <= 0 || !facts.live || record.runSlowNoticed || record.runStartedAt <= 0)
            return;
        if (now - record.runStartedAt <= root.slowAfter || root.fullscreen || root.gameMode)
            return;
        record.runSlowNoticed = true;
        const slot = record.runSlot;
        root.later(() => root.notify("-", slot, "normal", "default",
            Translation.tr("The update is taking longer than usual"), "",
            [`open=${Translation.tr("See what happened")}`]));
        root.save();
    }

    // "Updated" shows for ten seconds, counted from when someone could first see it.
    function fadeDone(now) {
        if (!root.doneDue) {
            root.doneSince = 0;
            return;
        }
        if (root.locked)
            return;
        if (root.doneSince <= 0 || now < root.doneSince)
            root.doneSince = now;
        if (now - root.doneSince >= root.doneFor) {
            record.lastAcknowledged = true;
            root.doneSince = 0;
            root.save();
            return;
        }
        doneTimer.interval = Math.max(50, root.doneFor - (now - root.doneSince));
        doneTimer.restart();
    }

    Timer {
        id: doneTimer
        onTriggered: root.tick()
    }

    // ---- notices ----

    // auto-update-notify.sh keeps the notice's buttons alive and calls act() back with the slot.
    function notify(file, slot, urgency, expire, title, body, actions) {
        root.detach(["bash", Quickshell.shellPath("scripts/update/auto-update-notify.sh"),
            file, String(slot), urgency, expire, title, body].concat(actions));
    }

    function closeNotice() {
        root.detach(["bash", Quickshell.shellPath("scripts/update/auto-update-notify.sh"),
            "--close", Directories.autoUpdateNoticePath]);
    }

    function sendHeadsUp() {
        root.notify(Directories.autoUpdateNoticePath, record.pendingSlot, "normal", "default",
            Translation.tr("Mainstream will update at %1").arg(root.timeText(record.startAt)),
            record.restartPredicted
                ? Translation.tr("This update needs a restart afterward, but Mainstream won't restart your PC on its own.")
                : Translation.tr("You can keep working while it runs. Mainstream won't restart your PC on its own."),
            [`now=${Translation.tr("Update now")}`, `later=${Translation.tr("Update in 3 hours")}`, `skip=${Translation.tr("Skip this one")}`]);
    }

    function packagesLine(count) {
        return count > 0 ? Translation.tr("Packages updated: %1").arg(count)
            : Translation.tr("No system packages needed updating.");
    }

    // The title a result is announced under, which Settings shows beside the date as well.
    function resultTitle(outcome, release, restart) {
        switch (outcome) {
        case "ok":
            if (restart)
                return Translation.tr("Restart to finish updating");
            return release !== "" ? Translation.tr("Mainstream updated to %1").arg(release)
                : Translation.tr("Mainstream is up to date");
        case "partial":
            return restart ? Translation.tr("Restart to finish updating")
                : Translation.tr("Mainstream updated, but not everything did");
        case "pinned": return Translation.tr("System package updates are waiting");
        case "held": return Translation.tr("Mainstream couldn't update yet");
        case "failed": return Translation.tr("Mainstream couldn't finish updating");
        case "bootbroken": return Translation.tr("Don't restart your PC yet");
        case "off": return Translation.tr("Automatic updates were turned off");
        default: return "";
        }
    }

    // Built from the record, so a notice held over a reload reads the same as one sent at once.
    function sendResult(outcome) {
        const slot = record.handledSlot;
        const restart = root.restartNeeded && (outcome === "ok" || outcome === "partial");
        const title = root.resultTitle(outcome, record.lastRelease, restart);
        const seeWhat = [`open=${Translation.tr("See what happened")}`];
        if (restart) {
            root.notify("-", slot, "normal", "default", title,
                Translation.tr("Some things may not work until your PC restarts."),
                [`power=${Translation.tr("Restart")}`]);
            return;
        }
        switch (outcome) {
        case "ok":
            root.notify("-", slot, "normal", "default", title,
                root.reloginNeeded ? Translation.tr("Log out and back in to finish updating.")
                    : root.packagesLine(record.lastPackages),
                record.lastRelease !== "" ? [`changelog=${Translation.tr("What's new")}`] : []);
            break;
        case "partial":
            root.notify("-", slot, "normal", "default", title, root.packagesLine(record.lastPackages), seeWhat);
            break;
        case "pinned":
            root.notify("-", slot, "normal", "default", title,
                Translation.tr("The matching desktop update isn't out yet. Apps still updated, and Mainstream will try the rest at the next automatic update."), []);
            break;
        case "held":
            root.notify("-", slot, "normal", "0", title,
                Translation.tr("Not enough free space on the boot partition. Open Settings > Update to see how to free up space."), seeWhat);
            break;
        case "failed":
            root.notify("-", slot, "normal", "0", title,
                Translation.tr("The update didn't finish. Mainstream will try again at the next automatic update."), seeWhat);
            break;
        case "bootbroken":
            root.notify("-", slot, "critical", "0", title,
                Translation.tr("The update couldn't finish setting up the boot menu. Open Settings > Update to see how to fix it."), seeWhat);
            break;
        case "off":
            root.notify("-", slot, "normal", "0", title,
                Translation.tr("Mainstream lost permission to update on its own. Turn automatic updates back on in Settings > Update."),
                [`open=${Translation.tr("Open Settings")}`]);
            break;
        }
    }

    // ---- watches: each only asks for a tick ----

    component TickWatch: FileView {
        watchChanges: true
        preload: false
        printErrors: false
        onFileChanged: root.tick()
    }

    TickWatch { path: root.stateDirReady ? Directories.updateStateDir + "/update.pid" : "" }
    TickWatch { path: root.stateDirReady ? Directories.updateStateDir + "/update.reboot" : "" }
    TickWatch { path: root.stateDirReady ? Directories.updateStateDir + "/update.success" : "" }
    TickWatch { path: root.stateDirReady ? Directories.autoUpdateResultPath : "" }
    TickWatch {
        id: markerWatch
        path: root.uid !== "" ? `${Directories.autoUpdateMarkerDir}/${root.uid}` : ""
    }

    // The run's own files say nothing while it works, so its liveness and step are asked for.
    Timer {
        interval: 3000
        repeat: true
        running: root.running && root.stateDirReady
        onTriggered: root.tick()
    }
}
