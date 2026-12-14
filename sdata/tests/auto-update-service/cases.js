// The automatic updates cases. Each is a list of phases, and each phase a function that
// lays out its steps on the driver (t); a second phase is the shell started again on the
// same files, as after a reload or a restart. The schedule is the default one, twice a
// week on Monday and Thursday at 12:00, and "Mon" is Monday 7 December 2026. Times are
// shown the way the shell ships, on a 12-hour clock.

var cases = {};

var NO_RESTART = "You can keep working while it runs. Mainstream won't restart your PC on its own.";
var RESTART = "This update needs a restart afterward, but Mainstream won't restart your PC on its own.";
// What the Update page's Advanced switches stand for as shipped.
var FLAGS = ["--skip-aur", "--skip-firmware", "--auto-rebuild-quickshell"];
var MIN = 60 * 1000;

function noticePath(t) {
    return t.stateDir + "/auto-update.notice";
}

function headsUp(t, slot, time, body) {
    return [noticePath(t), String(t.time(slot)), "normal", "default", "Mainstream will update at " + time,
        body ?? NO_RESTART, "now=Update now", "later=Update in 3 hours", "skip=Skip this one"];
}

function closing(t) {
    return ["--close", noticePath(t)];
}

function launching(t, slot, flags) {
    return [t.stateDir, String(t.time(slot))].concat(flags ?? FLAGS);
}

// A result notice: what it says after the notice file ("-") and the slot.
function said(call) {
    return call.slice(2);
}

function pendingIs(t, slot, what) {
    t.eq(t.state().pendingSlot, slot === 0 ? 0 : t.time(slot), what);
}

// From a first start to the heads-up for Monday's slot, sent on time at 11:00.
function noticed(t) {
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the heads-up goes out at 11:00"));
}

// And on to the run started at noon.
function launched(t) {
    noticed(t);
    t.tick("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the update starts at noon");
        t.eq(t.fresh("notify"), [closing(t)], "and its heads-up is closed");
    });
}

// A later slot's notice and start, each at its time.
function runAt(t, slot, time) {
    t.tick(t.time(slot) - 60 * MIN);
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, slot, time ?? "12:00 PM")], `the notice for ${slot}`));
    t.tick(slot);
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, slot)], `the start for ${slot}`);
        t.eq(t.fresh("notify"), [closing(t)], "and its notice closed");
    });
}

// The run on record ends at the given time with the given result, and the service hears of it.
function ended(t, time, fields) {
    t.at(time);
    t.result(fields);
    t.endRun();
    t.tick();
}

// ---------------------------------------------------------------------------------------

cases["an on-time notice, then the start at its hour"] = [function (t) {
    t.start({ now: "Mon 10:58" });
    t.check(() => {
        t.eq([AutoUpdate.available, AutoUpdate.enabled, AutoUpdate.admin], [true, true, true], "available, on, an administrator");
        t.eq(AutoUpdate.indicator, "", "nothing shows before the notice time");
        t.eq([AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.urgent], ["", "", "", false], "and nothing is said");
        t.eq(t.state().scheduleKey, "twice|1|12:00", "the schedule is on record");
        t.eq(t.state().handledSlot, t.time("-1w Thu 12:00"), "turning it on lets go of the slot whose notice time has passed");
        t.eq(AutoUpdate.nextSlot, t.time("Mon 12:00"), "Monday noon is next");
    });
    t.tick("Mon 10:59");
    t.check(() => {
        t.quietSince("a minute early");
        pendingIs(t, 0, "nothing is pending yet");
    });
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the heads-up goes out an hour ahead");
        t.eq(t.calls("precheck").length, 1, "after one check for updates");
        const s = t.state();
        t.eq([s.pendingSlot, s.pendingSince, s.firstNoticeAt, s.noticeAt, s.startAt],
            [t.time("Mon 12:00"), t.time("Mon 11:00"), t.time("Mon 11:00"), t.time("Mon 11:00"), t.time("Mon 12:00")], "the record says so");
        const then = t.stateAt("notify");
        t.eq([then.noticeAt, then.startAt], [t.time("Mon 11:00"), t.time("Mon 12:00")], "and said so before the notice was sent");
        t.eq([AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.urgent],
            ["pending", "schedule", "Updates at 12:00 PM", "Mainstream will update at 12:00 PM", false], "the surfaces show when");
        t.eq(AutoUpdate.startAt, t.time("Mon 12:00"), "startAt");
        t.eq(AutoUpdate.nextSlot, t.time("Thu 12:00"), "the slot after this one is Thursday's");
    });
    t.ticks("Mon 11:01", "Mon 11:59", 6);
    t.check(() => {
        t.quietSince("through the hour");
        t.eq(t.calls("precheck").length, 1, "no second check");
        t.eq(AutoUpdate.indicator, "pending", "still pending");
    });
    t.tick("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the update starts at noon with the Advanced options");
        t.eq(t.fresh("notify"), [closing(t)], "the heads-up is closed");
        const s = t.state();
        t.eq([s.runSlot, s.runStartedAt, s.runBoot, s.lastLaunchAt, s.noticeAt, s.startAt],
            [t.time("Mon 12:00"), t.time("Mon 12:00"), "boot-1", t.time("Mon 12:00"), 0, 0], "the run is on record");
        const then = t.stateAt("launch");
        t.eq([then.runSlot, then.runStartedAt, then.lastLaunchAt], [t.time("Mon 12:00"), t.time("Mon 12:00"), t.time("Mon 12:00")], "and was before the launcher ran");
        t.eq([AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.urgent],
            ["running", "downloading", "Updating", "Updating Mainstream", false], "the surfaces show it running");
        t.eq([AutoUpdate.running, AutoUpdate.runAutomatic], [true, true], "running, and ours");
    });
    t.ticks("Mon 12:01", "Mon 12:19", 6);
    t.check(() => t.quietSince("while it runs"));
    ended(t, "Mon 12:20", { packages: 12 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Mainstream is up to date", "Packages updated: 12"]], "one notice says it is done");
        const s = t.state();
        t.eq([s.lastOutcome, s.lastAt, s.lastCode, s.lastPackages, s.lastRelease, s.handledSlot, s.runSlot, s.pendingSlot, s.queuedNotice],
            ["ok", t.time("Mon 12:20"), 0, 12, "", t.time("Mon 12:00"), 0, 0, ""], "the result is on record and the run is cleared");
        t.ok(!t.exists(t.resultPath), "the result file is gone");
        const then = t.stateAt("notify");
        t.eq([then.lastOutcome, then.runSlot, then.queuedNotice], ["ok", 0, ""], "the result was on record before its notice was sent");
        t.eq([AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence],
            ["done", "check_circle", "Updated", "Mainstream is up to date"], "done shows");
        t.eq(AutoUpdate.lastTitle, "Mainstream is up to date", "the title Settings shows");
    });
    t.tick("Mon 12:20:09");
    t.check(() => t.eq(AutoUpdate.indicator, "done", "for ten seconds"));
    t.tick("Mon 12:20:10");
    t.check(() => {
        t.eq(AutoUpdate.indicator, "", "and no longer");
        t.eq(t.state().lastAcknowledged, true, "acknowledged on record");
        t.eq(AutoUpdate.nextSlot, t.time("Thu 12:00"), "Thursday is next");
        t.quietSince("afterwards");
    });
    t.tick("Thu 10:59");
    t.check(() => t.quietSince("until Thursday's notice time"));
}];

cases["an always-on computer is told and updated on time behind the lock screen"] = [function (t) {
    t.start({ now: "Mon 10:58", locked: true });
    t.tick("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the notice goes out on time with nobody there"));
    t.tick("Mon 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the update starts on time"));
    ended(t, "Mon 12:30", { packages: 3 });
    t.check(() => {
        t.eq(t.notices().length, 1, "the result is said");
        t.eq(AutoUpdate.indicator, "done", "done shows");
    });
    // Nobody saw it: the ten seconds only start at the unlock.
    t.tick("Mon 14:00");
    t.check(() => t.eq(AutoUpdate.indicator, "done", "still done hours later, behind the lock screen"));
    t.at("Mon 14:01");
    t.set({ locked: false });
    t.check(() => t.eq(AutoUpdate.indicator, "done", "and at the unlock"));
    t.tick("Mon 14:01:09");
    t.check(() => t.eq(AutoUpdate.indicator, "done", "nine seconds on"));
    t.tick("Mon 14:01:10");
    t.check(() => t.eq(AutoUpdate.indicator, "", "gone after ten"));
}];

cases["a late notice after the computer was off waits for someone to be there"] = [function (t) {
    t.start({ now: "-1w Fri 09:00" });
    t.check(() => t.eq(t.state().handledSlot, t.time("-1w Thu 12:00"), "last Thursday's slot is behind us"));
}, function (t) {
    // Off since Friday, through Monday's slot. Started again on Tuesday morning.
    t.start({ now: "Tue 09:00" });
    t.check(() => {
        pendingIs(t, "Mon 12:00", "Monday's slot is pending");
        t.eq(t.state().pendingSince, t.time("Tue 09:00"), "since the start");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence],
            ["waiting", "inactive", "hourglass_top", "Waiting to update", "Waiting to update"], "it waits, and says so");
        t.eq(t.calls("precheck"), [], "nothing is checked at login");
        t.quietSince("at login");
    });
    t.ticks("Tue 09:01", "Tue 09:09", 2);
    t.check(() => t.quietSince("for the first ten minutes"));
    t.tick("Tue 09:10");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "10:10 AM")], "then the notice, with a full hour");
        t.eq(t.state().startAt, t.time("Tue 10:10"), "startAt");
        t.eq(AutoUpdate.label, "Updates at 10:10 AM", "the label");
    });
    t.awake("Tue 10:09");
    t.check(() => t.quietSince("a minute before"));
    t.tick("Tue 10:10");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the missed slot runs once"));
}];

cases["after three weeks off there is one catch-up, not six"] = [function (t) {
    t.start({ now: "-1w Fri 09:00" });
    t.check(() => t.eq(t.state().handledSlot, t.time("-1w Thu 12:00"), "last Thursday's slot is behind us"));
}, function (t) {
    t.start({ now: "3w Tue 09:00" });
    t.check(() => pendingIs(t, "3w Mon 12:00", "only the newest missed slot is pending"));
    t.awake("3w Tue 09:10");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "3w Mon 12:00", "10:10 AM")], "one notice"));
    t.awake("3w Tue 10:10");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "3w Mon 12:00")], "one run"));
    ended(t, "3w Tue 10:30", { packages: 40 });
    t.check(() => {
        t.eq(t.notices().length, 1, "one result");
        pendingIs(t, 0, "and nothing left pending");
    });
    t.awake("3w Tue 12:00");
    t.check(() => t.quietSince("afterwards"));
}];

cases["a wake behind the lock screen starts nothing and says nothing until someone is back"] = [function (t) {
    t.start({ now: "Mon 09:00" });
    t.tick("Mon 09:01");
    // Asleep from 09:01. Woken at 11:30, locked, half an hour after the notice time.
    t.at("Mon 11:30");
    t.set({ locked: true });
    t.tick();
    t.check(() => {
        pendingIs(t, "Mon 12:00", "the slot is pending");
        t.eq(AutoUpdate.waitReason, "inactive", "waiting for someone");
        t.eq(t.calls("precheck"), [], "no check");
        t.quietSince("on waking");
    });
    t.ticks("Mon 11:31", "Mon 11:45", 2);
    t.check(() => t.quietSince("while locked"));
    t.at("Mon 11:46");
    t.set({ locked: false });
    t.ticks("Mon 11:47", "Mon 11:55", 2);
    t.check(() => t.quietSince("for ten minutes after the unlock"));
    t.tick("Mon 11:56");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:56 PM")], "then the notice, an hour ahead"));
    // Asleep again from 12:10, through the start time. Woken at 14:00, locked.
    t.awake("Mon 12:10");
    t.at("Mon 14:00");
    t.set({ locked: true });
    t.tick();
    t.check(() => {
        t.eq(t.fresh("launch"), [], "an overdue start does not happen behind the lock screen");
        t.eq(t.fresh("notify"), [closing(t)], "its notice no longer stands and is closed");
        const s = t.state();
        t.eq([s.noticeAt, s.startAt, s.firstNoticeAt, s.waitReason], [0, 0, t.time("Mon 11:56"), "inactive"], "back to waiting");
        t.eq(AutoUpdate.indicator, "waiting", "waiting shows");
    });
    t.ticks("Mon 14:02", "Mon 14:04", 2);
    t.at("Mon 14:05");
    t.set({ locked: false });
    t.ticks("Mon 14:06", "Mon 14:14", 2);
    t.check(() => t.quietSince("for ten minutes after the unlock"));
    t.tick("Mon 14:15");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "2:25 PM")], "a fresh notice names a time ten minutes on");
        t.eq(t.state().startAt, t.time("Mon 14:25"), "startAt");
    });
    t.tick("Mon 14:24");
    t.check(() => t.eq(t.fresh("launch"), [], "not before it"));
    t.tick("Mon 14:25");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "then the start"));
}];

cases["a wake with no lock screen still waits ten minutes before a late notice"] = [function (t) {
    t.start({ now: "Mon 09:00" });
    t.tick("Mon 09:01");
    // Asleep from 09:01 to 11:30. No lock screen is set up, so the desktop is simply back.
    t.tick("Mon 11:30");
    t.check(() => {
        t.eq([t.state().pendingSlot, AutoUpdate.waitReason], [t.time("Mon 12:00"), "inactive"], "pending, and waiting for someone to settle in");
        t.quietSince("on waking");
    });
    t.ticks("Mon 11:32", "Mon 11:38", 2);
    t.tick("Mon 11:39");
    t.check(() => t.quietSince("for ten minutes"));
    t.tick("Mon 11:40");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:40 PM")], "then the notice"));
}];

cases["a wake within a quarter of an hour of the named time still starts"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:30");
    // Asleep through noon, woken at 12:10 behind the lock screen.
    t.at("Mon 12:10");
    t.set({ locked: true });
    t.tick();
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the notice named noon, and ten past is close enough"));
}];

cases["a fullscreen app holds the notice until it closes"] = [function (t) {
    t.start({ now: "Mon 10:50", fullscreen: true });
    t.awake("Mon 11:00");
    t.check(() => {
        pendingIs(t, "Mon 12:00", "the slot is pending");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason, AutoUpdate.sentence, AutoUpdate.label],
            ["waiting", "fullscreen", "Waiting for the fullscreen app to close.", "Waiting to update"], "the wait shows, with its reason");
        t.eq(t.calls("precheck"), [], "nothing is checked yet");
        t.quietSince("over the fullscreen app");
    });
    t.awake("Mon 11:30");
    t.check(() => t.quietSince("half an hour on"));
    t.set({ fullscreen: false });
    t.awake("Mon 11:31");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:31 PM")], "once it closes the notice goes out, an hour ahead");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["pending", ""], "pending now");
    });
    t.awake("Mon 12:30");
    t.check(() => t.eq(t.fresh("launch"), [], "noon passes without a start"));
    t.awake("Mon 12:31");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "it starts at the time the notice named"));
}];

cases["Game mode holds the notice for a day at most, and the start for as long as it is on"] = [function (t) {
    t.start({ now: "Mon 10:50", gameMode: true });
    t.awake("Mon 11:00");
    t.check(() => {
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason, AutoUpdate.sentence],
            ["waiting", "gameMode", "Waiting for Game mode to turn off."], "the wait shows");
        t.quietSince("with Game mode on");
    });
    for (let hour = 12; hour <= 23; hour += 3)
        t.awake(`Mon ${hour}:00`);
    for (let hour = 2; hour <= 8; hour += 3)
        t.awake(`Tue 0${hour}:00`);
    t.awake("Tue 10:59");
    t.check(() => {
        t.quietSince("for a day");
        t.eq(t.calls("precheck"), [], "no check either");
    });
    t.awake("Tue 11:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "after a day the notice goes out anyway");
        t.eq(t.state().startAt, t.time("Tue 12:00"), "naming an hour from now");
        t.eq(AutoUpdate.indicator, "pending", "pending");
    });
    t.awake("Tue 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [], "but nothing starts with Game mode on");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", "gameMode"], "waiting again");
        t.eq(t.fresh("notify"), [], "the notice still stands");
    });
    t.awake("Tue 12:15");
    t.check(() => t.eq(t.fresh("notify"), [], "for a quarter of an hour"));
    t.awake("Tue 12:16");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "then it is closed");
        const s = t.state();
        t.eq([s.noticeAt, s.startAt, s.waitReason, s.pendingSlot], [0, 0, "gameMode", t.time("Mon 12:00")], "and the slot waits on");
    });
    t.awake("Tue 13:00");
    t.check(() => t.quietSince("while Game mode stays on"));
    t.set({ gameMode: false });
    t.awake("Tue 13:01");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "1:11 PM")], "Game mode off: a notice ten minutes ahead, not a start");
        t.eq(t.fresh("launch"), [], "nothing starts the moment a game closes");
    });
    t.awake("Tue 13:10");
    t.check(() => t.eq(t.fresh("launch"), [], "not before the named time"));
    t.awake("Tue 13:11");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "then it starts"));
}];

cases["a fullscreen app at the start time holds the start, and it goes ahead when the app closes soon"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:59");
    t.set({ fullscreen: true });
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [], "nothing starts over a fullscreen app");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason, AutoUpdate.sentence],
            ["waiting", "fullscreen", "Waiting for the fullscreen app to close."], "the wait shows");
    });
    t.awake("Mon 12:09");
    t.set({ fullscreen: false });
    t.awake("Mon 12:10");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "ten minutes late is within what the notice named");
        t.eq(t.fresh("notify"), [closing(t)], "the heads-up is closed at the start");
    });
}];

cases["a notice runs out after fifteen minutes, and the next one gives ten"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:30");
    t.set({ online: false });
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no start without a connection");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason, AutoUpdate.sentence, AutoUpdate.icon],
            ["waiting", "offline", "Waiting for an internet connection.", "hourglass_top"], "the wait shows");
    });
    t.awake("Mon 12:15");
    t.check(() => {
        t.eq(t.fresh("notify"), [], "the notice stands for fifteen minutes");
        t.eq(t.state().noticeAt, t.time("Mon 11:00"), "still current");
    });
    t.awake("Mon 12:16");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "then it is closed");
        const s = t.state();
        t.eq([s.noticeAt, s.startAt, s.firstNoticeAt, s.waitReason], [0, 0, t.time("Mon 11:00"), "offline"], "expired on record");
        t.eq(AutoUpdate.indicator, "waiting", "still waiting");
    });
    t.awake("Mon 12:39");
    t.set({ online: true });
    t.awake("Mon 12:40");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:50 PM")], "back online: a new notice, ten minutes ahead");
        t.eq(t.fresh("launch"), [], "and no start yet");
        const s = t.state();
        t.eq([s.noticeAt, s.startAt, s.firstNoticeAt], [t.time("Mon 12:40"), t.time("Mon 12:50"), t.time("Mon 11:00")], "on record");
        t.eq(t.calls("precheck").length, 1, "without another check for updates");
    });
    t.awake("Mon 12:49");
    t.check(() => t.eq(t.fresh("launch"), [], "not before it"));
    t.awake("Mon 12:50");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "then the start"));
}];

cases["a notice that ran out is closed in one tick and replaced in a later one"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:59");
    t.set({ fullscreen: true });
    t.awake("Mon 12:15");
    t.check(() => t.eq([t.fresh("notify"), AutoUpdate.waitReason], [[], "fullscreen"], "held at the start time, the notice still standing"));
    // The app closes just as the notice runs out.
    t.set({ fullscreen: false });
    t.awake("Mon 12:16");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "this tick only closes the old notice");
        t.eq(t.fresh("launch"), [], "and starts nothing");
        t.eq([AutoUpdate.indicator, t.state().noticeAt], ["waiting", 0], "the slot waits");
    });
    t.awake("Mon 12:17");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:27 PM")], "the next tick sends the new one"));
    t.awake("Mon 12:27");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the start follows at its time"));
}];

cases["a low battery and another update each hold the start with their own words"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:59");
    t.set({ batteryLow: true });
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no start on a low battery");
        t.eq([AutoUpdate.waitReason, AutoUpdate.sentence], ["battery", "Waiting for your PC to be plugged in or charged past 50%."], "battery");
    });
    t.set({ batteryLow: false });
    t.sh('touch "$CTL/blocked"');
    t.awake("Mon 12:01");
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no start while something else is installing");
        t.eq([AutoUpdate.waitReason, AutoUpdate.sentence], ["busy", "Waiting for another update to finish."], "busy");
    });
    t.sh('rm "$CTL/blocked"');
    t.awake("Mon 12:02");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "it starts once both are out of the way"));
}];

cases["Update now starts at once, whatever is on the screen"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:10");
    t.set({ fullscreen: true, gameMode: true, batteryLow: true, locked: true });
    t.run(() => {
        // Pressed in two places at once.
        AutoUpdate.act("now", String(t.time("Mon 12:00")));
        AutoUpdate.updateNow();
    });
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "one start");
        t.eq(t.fresh("notify"), [closing(t)], "the heads-up is closed");
        t.eq(t.state().runStartedAt, t.time("Mon 11:10"), "started at the press");
        t.eq(AutoUpdate.indicator, "running", "running");
    });
    t.run(() => AutoUpdate.updateNow());
    t.check(() => t.eq(t.fresh("launch"), [], "a press during the run does nothing"));
}];

cases["Update now and Skip ignore a button from an older notice"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:10");
    t.run(() => {
        AutoUpdate.act("now", String(t.time("-1w Thu 12:00")));
        AutoUpdate.act("skip", String(t.time("-1w Thu 12:00")));
        AutoUpdate.act("skip", "nonsense");
        AutoUpdate.act("nonsense", String(t.time("Mon 12:00")));
    });
    t.tick();
    t.check(() => {
        t.quietSince("stale buttons");
        pendingIs(t, "Mon 12:00", "the slot is still pending");
        t.eq(AutoUpdate.indicator, "pending", "pending");
    });
    t.run(() => AutoUpdate.act("skip", String(t.time("Mon 12:00"))));
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "Skip closes the notice");
        const s = t.state();
        t.eq([s.handledSlot, s.pendingSlot, s.noticeAt], [t.time("Mon 12:00"), 0, 0], "and lets the slot go");
        t.eq(AutoUpdate.indicator, "", "nothing shows");
    });
    t.run(() => {
        AutoUpdate.updateNow();
        AutoUpdate.act("now", String(t.time("Mon 12:00")));
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("a skipped slot, even with Update now pressed after"));
    // Thursday's notice is out when a Skip for Monday's arrives late.
    t.tick("Thu 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "12:00 PM")], "Thursday's notice"));
    t.run(() => AutoUpdate.act("skip", String(t.time("Mon 12:00"))));
    t.tick();
    t.check(() => {
        pendingIs(t, "Thu 12:00", "Monday's Skip does not skip Thursday");
        t.quietSince("the late Skip");
    });
    // The bar's own button carries no slot and means the one pending now.
    t.run(() => AutoUpdate.skip());
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "Skip with no slot closes the current notice");
        t.eq(t.state().handledSlot, t.time("Thu 12:00"), "and lets Thursday's slot go");
    });
}];

cases["Update now waits for a connection, for a quarter of an hour"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:10");
    t.set({ online: false });
    t.run(() => AutoUpdate.updateNow());
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no start offline");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", "offline"], "it waits and says why");
        t.eq(t.fresh("notify"), [], "the notice stays");
    });
    t.awake("Mon 11:19");
    t.set({ online: true });
    t.awake("Mon 11:20");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "back online ten minutes later: it starts"));
}, function (t) {
    t.start({ now: "Mon 11:22" });
    t.check(() => t.eq(AutoUpdate.indicator, "running", "the run is found again after a reload"));
}];

cases["a press of Update now that could not start is forgotten after a quarter of an hour"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:10");
    t.sh('touch "$CTL/blocked"');
    t.run(() => AutoUpdate.updateNow());
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no start while another update runs");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", "busy"], "it waits and says why");
    });
    t.awake("Mon 11:25");
    t.check(() => t.eq(AutoUpdate.waitReason, "busy", "still waiting at fifteen minutes"));
    t.awake("Mon 11:26");
    t.check(() => t.eq([AutoUpdate.indicator, AutoUpdate.label], ["pending", "Updates at 12:00 PM"], "then the slot is back on its schedule"));
    t.sh('rm "$CTL/blocked"');
    t.awake("Mon 11:40");
    t.check(() => t.eq(t.fresh("launch"), [], "and does not start the moment the way is clear"));
    t.awake("Mon 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "but at noon"));
}];

cases["Update now during a hold, before any notice"] = [function (t) {
    t.start({ now: "Mon 10:50", gameMode: true });
    t.awake("Mon 11:00");
    t.check(() => t.eq(AutoUpdate.indicator, "waiting", "held by Game mode"));
    t.run(() => AutoUpdate.updateNow());
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the press starts it");
        t.eq(t.fresh("notify"), [], "there was no notice to close");
    });
}];

cases["an update by hand during the heads-up hour settles the slot"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:40");
    // Start update is pressed on the Update page.
    t.sh('touch "$CTL/live" "$CTL/blocked"; echo "777 1" > "$STATE/update.pid"');
    t.tick();
    t.check(() => {
        t.eq([AutoUpdate.indicator, AutoUpdate.running, AutoUpdate.runAutomatic], ["running", true, false], "the page's run shows as running, and not as ours");
        t.quietSince("during it");
    });
    t.at("Mon 11:52");
    t.sh('rm "$CTL/live" "$CTL/blocked" "$STATE/update.pid"; date -d "2026-12-07 11:52" +%s > "$STATE/update.success"');
    t.tick();
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the heads-up is closed, and nothing else is said");
        const s = t.state();
        t.eq([s.handledSlot, s.pendingSlot, s.lastOutcome ?? ""], [t.time("Mon 12:00"), 0, ""], "the slot is settled without a result of ours");
        t.eq(AutoUpdate.indicator, "", "nothing shows");
        t.eq(AutoUpdate.lastSuccessAt, t.time("Mon 11:52"), "the success is known");
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("at noon"));
    t.tick("Thu 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "12:00 PM")], "Thursday's slot is three days on and still gets its notice"));
}];

cases["an update that went through in the last twenty hours covers the slot"] = [function (t) {
    t.sh('mkdir -p "$STATE"; date -d "2026-12-06 20:00" +%s > "$STATE/update.success"');
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.calls("precheck"), [], "no check");
        t.quietSince("with a success the evening before");
        const s = t.state();
        t.eq([s.handledSlot, s.pendingSlot], [t.time("Mon 12:00"), 0], "the slot is settled silently");
    });
}];

cases["an update by hand that failed leaves the slot to run, once it is out of the way"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:55");
    t.sh('touch "$CTL/live" "$CTL/blocked"; echo "777 1" > "$STATE/update.pid"');
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no second update beside the one running");
        t.eq(AutoUpdate.indicator, "running", "running shows");
        t.eq(t.state().waitReason, "busy", "and the slot waits on it");
    });
    t.sh('rm "$CTL/live" "$CTL/blocked" "$STATE/update.pid"');
    t.awake("Mon 12:05");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "it ended without a success, so ours starts"));
}];

cases["turning it on half an hour before a slot brings no surprise"] = [function (t) {
    t.sh('rm "$MARKER"');
    t.start({ now: "Mon 09:00" });
    t.check(() => {
        t.eq([AutoUpdate.available, AutoUpdate.enabled, AutoUpdate.indicator], [true, false, ""], "installed but off");
        t.ok(!t.stateWritten(), "nothing is on record while it is off");
    });
    t.awake("Mon 11:00");
    t.check(() => t.quietSince("while off"));
    t.at("Mon 11:30");
    t.sh('echo tester > "$MARKER"');
    t.run(() => AutoUpdate.refresh());
    t.check(() => {
        t.eq(AutoUpdate.enabled, true, "on");
        const s = t.state();
        t.eq([s.scheduleKey, s.handledSlot, s.pendingSlot], ["twice|1|12:00", t.time("Mon 12:00"), 0], "today's slot, half an hour off, is let go");
        t.eq(AutoUpdate.nextSlot, t.time("Thu 12:00"), "the first update is Thursday's");
        t.quietSince("on turning it on");
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("at noon"));
    t.tick("Thu 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "12:00 PM")], "Thursday gets its full hour"));
}];

cases["a change of schedule ends what was pending and starts with a slot that gets its hour"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:20");
    t.run(() => Config.options.updates.automatic.time = "15:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the old notice is closed");
        const s = t.state();
        t.eq([s.scheduleKey, s.pendingSlot, s.handledSlot], ["twice|1|15:00", 0, t.time("-1w Thu 15:00")], "the new schedule is on record");
        t.eq(AutoUpdate.indicator, "", "nothing shows");
        t.eq(AutoUpdate.nextSlot, t.time("Mon 15:00"), "three o'clock is next");
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("at the old time"));
    t.awake("Mon 14:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 15:00", "3:00 PM")], "the new time gets its notice"));
    // Moved again, to a time whose notice hour has already begun.
    t.awake("Mon 14:10");
    t.run(() => Config.options.updates.automatic.time = "14:40");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "closed again");
        const s = t.state();
        t.eq([s.scheduleKey, s.pendingSlot, s.handledSlot], ["twice|1|14:40", 0, t.time("Mon 14:40")], "today's 14:40 is let go rather than rushed");
    });
    t.awake("Mon 14:40");
    t.check(() => t.quietSince("at 14:40"));
    t.run(() => {
        Config.options.updates.automatic.frequency = "once";
        Config.options.updates.automatic.day = 3;
    });
    t.check(() => {
        t.eq(t.state().scheduleKey, "once|3|14:40", "once a week on Wednesday");
        t.eq(AutoUpdate.nextSlot, t.time("Wed 14:40"), "Wednesday is next");
    });
    t.awake("Tue 13:40");
    t.awake("Wed 13:39");
    t.check(() => t.quietSince("until Wednesday"));
    t.awake("Wed 13:40");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Wed 14:40", "2:40 PM")], "Wednesday's notice"));
}];

cases["a schedule that is not the default survives a reload of the shell"] = [function (t) {
    t.sh('mkdir -p "$CONFIG/illogical-impulse"; printf \'{"updates":{"automatic":{"frequency":"once","day":3,"time":"09:30"}}}\' > "$CONFIG/illogical-impulse/config.json"');
    t.start({ now: "Wed 08:25" });
    t.check(() => t.eq(t.state().scheduleKey, "once|3|09:30", "the saved schedule is the one on record"));
    t.tick("Wed 08:30");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Wed 09:30", "9:30 AM")], "its notice"));
}, function (t) {
    // The reload that ends a dotfiles update. The settings file loads after the service is built.
    t.start({ now: "Wed 08:40" });
    t.check(() => {
        t.quietSince("the reload");
        const s = t.state();
        t.eq([s.scheduleKey, s.pendingSlot, s.noticeAt, s.startAt],
            ["once|3|09:30", t.time("Wed 09:30"), t.time("Wed 08:30"), t.time("Wed 09:30")], "what was pending still is");
        t.eq([AutoUpdate.indicator, AutoUpdate.label], ["pending", "Updates at 9:30 AM"], "and shows");
    });
    t.awake("Wed 09:30");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Wed 09:30")], "and starts at its time"));
}];

cases["switching it off while a notice is out"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:20");
    t.sh('rm "$MARKER"');
    t.tick();
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the notice is closed, and nothing is said about being off");
        const s = t.state();
        t.eq([s.pendingSlot, s.noticeAt, s.scheduleKey], [0, 0, ""], "nothing is pending");
        t.eq([AutoUpdate.enabled, AutoUpdate.indicator], [false, ""], "off, and nothing shows");
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("at noon"));
    t.at("Mon 12:30");
    t.sh('echo tester > "$MARKER"');
    t.run(() => AutoUpdate.refresh());
    t.check(() => {
        t.eq(t.state().handledSlot, t.time("Mon 12:00"), "on again: Monday's slot is behind us");
        t.quietSince("on turning it back on");
    });
}];

cases["switching it off during a run lets the run finish and report"] = [function (t) {
    launched(t);
    t.awake("Mon 12:05");
    t.sh('rm "$MARKER"');
    t.tick();
    t.check(() => {
        t.eq([AutoUpdate.enabled, AutoUpdate.indicator], [false, "running"], "off, with the run still showing");
        t.eq(t.state().runSlot, t.time("Mon 12:00"), "the run stays on record");
    });
    ended(t, "Mon 12:20", { packages: 2 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Mainstream is up to date", "Packages updated: 2"]], "its result is still said");
        t.eq(t.state().lastOutcome, "ok", "and recorded");
    });
    t.tick("Thu 11:00");
    t.check(() => t.quietSince("on Thursday, still off"));
}];

cases["nothing to update: no notice, and the check is on record"] = [function (t) {
    t.sh('printf "updates=0\\nrestart=0\\nleftover=none\\n" > "$CTL/precheck"');
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.calls("precheck").length, 1, "one check");
        t.quietSince("with nothing to update");
        const s = t.state();
        t.eq([s.handledSlot, s.pendingSlot, s.lastOutcome, s.lastAt], [t.time("Mon 12:00"), 0, "current", t.time("Mon 11:00")], "the slot is settled as current");
        t.eq([AutoUpdate.indicator, AutoUpdate.lastOutcome, AutoUpdate.lastTitle], ["", "current", ""], "nothing shows");
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("at noon"));
}];

cases["a check that could not answer goes ahead with the notice"] = [function (t) {
    t.sh('printf "updates=unknown\\nrestart=unknown\\nleftover=none\\n" > "$CTL/precheck"');
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "unknown is not nothing");
        t.eq(t.state().restartPredicted, false, "and predicts no restart");
    });
}];

cases["a check that printed nothing at all goes ahead too"] = [function (t) {
    t.sh(': > "$CTL/precheck"');
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the notice goes out"));
}];

cases["a restart the update will need is said in the heads-up"] = [function (t) {
    t.sh('printf "updates=5\\nrestart=1\\nleftover=none\\n" > "$CTL/precheck"');
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM", RESTART)], "the restart is named");
        t.eq(t.state().restartPredicted, true, "and on record");
    });
}];

cases["a waiting release or an unfinished update is something to do"] = [function (t) {
    t.sh('printf "updates=0\\nrestart=0\\nleftover=none\\n" > "$CTL/precheck"');
    t.start({ now: "Mon 10:58" });
    t.set({ release: { known: true, available: true } });
    t.tick("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "no packages, but a release is waiting"));
    t.run(() => AutoUpdate.skip());
    // Thursday: no packages, no release, but the last update left its system half undone.
    t.set({ release: { known: true, available: false } });
    t.sh('printf "updates=0\\nrestart=0\\nleftover=system\\n" > "$CTL/precheck"');
    t.run(() => Config.options.updates.advanced.skipDotfiles = true);
    t.tick("Thu 11:00");
    t.check(() => {
        t.eq(t.notices(), [headsUp(t, "Thu 12:00", "12:00 PM")], "an unfinished update gets its notice");
        t.eq(t.state().finishing, true, "and is on record as one to finish");
    });
    t.tick("Thu 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Thu 12:00", ["--skip-aur", "--skip-firmware", "--auto-rebuild-quickshell"])],
        "finishing it does not skip the dotfiles step, though the switch says to"));
}];

cases["the release check has not answered yet"] = [function (t) {
    t.sh('printf "updates=0\\nrestart=0\\nleftover=none\\n" > "$CTL/precheck"');
    t.start({ now: "Mon 10:58" });
    t.set({ release: { known: false, available: false } });
    t.tick("Mon 11:00");
    t.check(() => {
        t.quietSince("while the release check is out");
        pendingIs(t, "Mon 12:00", "the slot stays pending");
    });
    t.set({ release: { known: true, available: false } });
    t.tick("Mon 11:01");
    t.check(() => {
        t.quietSince("once it says there is none");
        t.eq([t.state().lastOutcome, t.state().pendingSlot], ["current", 0], "current");
        t.eq(t.calls("precheck").length, 1, "the same check served");
    });
}, function (t) {
    t.sh('rm -f "$STATE/auto-update.json"');
    t.start({ now: "Thu 10:58" });
    t.set({ release: { known: false, available: false } });
    t.tick("Thu 11:00");
    t.ticks("Thu 11:01", "Thu 11:02");
    t.check(() => t.quietSince("for three minutes"));
    t.tick("Thu 11:03");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "12:03 PM")], "then the notice goes out rather than wait for ever"));
}];

cases["a fullscreen app that opens while the check for updates runs still holds the notice"] = [function (t) {
    t.sh('echo 1 > "$CTL/precheck.sleep"');
    t.start({ now: "Mon 10:58" });
    t.at("Mon 11:00");
    t.meanwhile(() => {
        AutoUpdate.tick();
        AutoUpdate.tick();
    });
    // The check is in flight. One more tick in the same minute, then a fullscreen app opens.
    t.meanwhile(() => {
        AutoUpdate.tick();
        t.ok(AutoUpdate.busy, "the check is still running");
    });
    t.set({ fullscreen: true });
    t.check(() => {
        t.eq(t.calls("precheck").length, 1, "one check, however many ticks");
        t.quietSince("the check came back to a fullscreen app");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", "fullscreen"], "so the notice is held");
    });
    t.set({ fullscreen: false });
    t.awake("Mon 11:04");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:04 PM")], "the app closes: the notice goes out");
        t.eq(t.calls("precheck").length, 1, "on the answer the check already brought");
    });
}];

cases["a schedule that moves while the check for updates runs leaves its answer unused"] = [function (t) {
    t.sh('echo 1 > "$CTL/precheck.sleep"');
    t.start({ now: "Mon 10:58" });
    t.at("Mon 11:00");
    t.meanwhile(() => AutoUpdate.tick());
    t.meanwhile(() => {
        t.ok(AutoUpdate.busy, "the check is still running");
        Config.options.updates.automatic.time = "18:00";
    });
    t.tick();
    t.check(() => {
        t.quietSince("the check came back to another schedule");
        const s = t.state();
        t.eq([s.scheduleKey, s.pendingSlot, s.handledSlot], ["twice|1|18:00", 0, t.time("-1w Thu 18:00")], "nothing is pending under the new one");
    });
    t.sh('rm "$CTL/precheck.sleep"');
    t.awake("Mon 17:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 18:00", "6:00 PM")], "the new slot gets a notice");
        t.eq(t.calls("precheck").length, 2, "after a check of its own");
    });
}];

cases["a slot skipped while the check for updates runs gets no notice"] = [function (t) {
    t.sh('echo 1 > "$CTL/precheck.sleep"');
    t.start({ now: "Mon 10:50", gameMode: true });
    t.awake("Mon 11:00");
    t.check(() => t.eq(AutoUpdate.indicator, "waiting", "held by Game mode, so the chip offers Skip"));
    t.set({ gameMode: false });
    t.at("Mon 11:01");
    t.meanwhile(() => AutoUpdate.tick());
    t.meanwhile(() => {
        t.ok(AutoUpdate.busy, "the check is running");
        AutoUpdate.skip();
    });
    t.tick();
    t.check(() => {
        t.quietSince("the check came back to a skipped slot");
        t.eq([t.state().handledSlot, t.state().pendingSlot], [t.time("Mon 12:00"), 0], "skipped");
    });
}];

cases["two ticks in the same minute do a thing once"] = [function (t) {
    t.start({ now: "Mon 10:58" });
    t.at("Mon 11:00");
    t.run(() => { AutoUpdate.tick(); AutoUpdate.tick(); AutoUpdate.tick(); });
    t.tick();
    t.tick("Mon 11:00:30");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "one heads-up");
        t.eq(t.calls("precheck").length, 1, "one check");
    });
    t.at("Mon 12:00");
    t.run(() => { AutoUpdate.tick(); AutoUpdate.tick(); AutoUpdate.tick(); });
    t.tick();
    t.tick("Mon 12:00:30");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "one start");
        t.eq(t.fresh("notify"), [closing(t)], "one close");
    });
    t.at("Mon 12:20");
    t.result({ packages: 1 });
    t.endRun();
    t.run(() => { AutoUpdate.tick(); AutoUpdate.tick(); AutoUpdate.tick(); });
    t.tick();
    t.check(() => t.eq(t.notices().length, 1, "one result notice"));
}];

// ---- the launcher's answers ----

function refusedLaunch(code, reason) {
    return [function (t) {
        noticed(t);
        t.sh(`echo ${code} > "$CTL/launch.rc"`);
        t.awake("Mon 12:00");
        t.check(() => {
            t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked");
            t.eq(t.fresh("notify"), [closing(t)], "the heads-up was closed for the start, and nothing else is said");
            const s = t.state();
            t.eq([s.runSlot, s.runStartedAt, s.runBoot, s.pendingSlot, s.noticeAt, s.waitReason, s.lastLaunchAt, s.lastOutcome ?? ""],
                [0, 0, "", t.time("Mon 12:00"), 0, reason, t.time("Mon 12:00"), ""], "the run is cleared and the slot waits");
            t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", reason], "waiting shows");
        });
        t.sh('rm "$CTL/launch.rc"');
        t.awake("Mon 12:29");
        t.check(() => t.quietSince("for half an hour after a refused start"));
        t.awake("Mon 12:30");
        t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:40 PM")], "then a notice ten minutes ahead"));
        t.awake("Mon 12:40");
        t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the start"));
    }];
}

cases["the launcher says another update is running (3)"] = refusedLaunch(3, "busy");
cases["the launcher says one started too recently (75)"] = refusedLaunch(75, "busy");
cases["the launcher says there is no active session (76)"] = refusedLaunch(76, "inactive");

// The system has a start on record for this slot already: nothing is owed until the next one.
cases["the launcher says no update is due on the system's schedule (74)"] = [function (t) {
    noticed(t);
    t.sh('echo 74 > "$CTL/launch.rc"');
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked");
        t.eq(t.fresh("notify"), [closing(t)], "the heads-up was closed, and nothing else is said");
        const s = t.state();
        t.eq([s.runSlot, s.pendingSlot, s.noticeAt, s.waitReason, s.handledSlot, s.lastOutcome ?? ""],
            [0, 0, 0, "", t.time("Mon 12:00"), ""], "the slot is handled and nothing waits");
        t.ok(AutoUpdate.indicator !== "waiting" && AutoUpdate.indicator !== "pending", "nothing shows as owed");
    });
    t.sh('rm "$CTL/launch.rc"');
    t.awake("Mon 14:00");
    t.check(() => t.quietSince("and the slot is not taken up again"));
}];

function lostPermission(code) {
    return [function (t) {
        noticed(t);
        t.sh(`echo ${code} > "$CTL/launch.rc"`);
        t.awake("Mon 12:00");
        t.check(() => {
            t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked");
            t.eq(t.notices().map(said), [["normal", "0", "Automatic updates were turned off",
                "Mainstream lost permission to update on its own. Turn automatic updates back on in Settings > Update.",
                "open=Open Settings"]], "one notice that stays, with a way to Settings");
            const s = t.state();
            t.eq([s.runSlot, s.pendingSlot, s.lastOutcome, s.lastCode, s.lastAt, s.scheduleKey],
                [0, 0, "off", code, t.time("Mon 12:00"), ""], "off on record");
            t.eq([AutoUpdate.enabled, AutoUpdate.indicator, AutoUpdate.lastTitle],
                [false, "", "Automatic updates were turned off"], "the switch reads off, whatever the marker says");
        });
        t.sh('rm "$CTL/launch.rc"');
        t.tick("Thu 11:00");
        t.tick("Thu 12:00");
        t.check(() => t.quietSince("on Thursday"));
    }, function (t) {
        t.start({ now: "Thu 13:00" });
        t.check(() => t.eq(AutoUpdate.enabled, false, "still off after a reload"));
        // Turned on again in Settings, which writes the marker anew.
        t.sh('echo tester > "$MARKER"; touch -d "2026-12-10 13:05" "$MARKER"');
        t.at("Thu 13:05");
        t.run(() => AutoUpdate.refresh());
        t.check(() => {
            t.eq(AutoUpdate.enabled, true, "on again");
            t.eq(t.state().handledSlot, t.time("Thu 12:00"), "starting from the next slot");
        });
        t.tick("1w Mon 11:00");
        t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "1w Mon 12:00", "12:00 PM")], "which gets its notice"));
    }];
}

cases["turned on again with the clock set back since the permission was lost"] = [function (t) {
    noticed(t);
    t.sh('echo 70 > "$CTL/launch.rc"');
    t.awake("Mon 12:00");
    t.check(() => t.eq([AutoUpdate.enabled, t.state().lastOutcome], [false, "off"], "off"));
    t.sh('rm "$CTL/launch.rc"');
    // The clock is put back a day, then the switch is used: the new marker is dated before the refusal.
    t.at("-1w Sun 12:30");
    t.sh('echo tester > "$MARKER"; touch -d "2026-12-06 12:30" "$MARKER"');
    t.run(() => AutoUpdate.refresh());
    t.check(() => {
        t.eq(AutoUpdate.enabled, true, "on again all the same");
        t.eq(t.state().scheduleKey, "twice|1|12:00", "and scheduling");
    });
}];

cases["the launcher finds sudo refusing (70)"] = lostPermission(70);
cases["the launcher finds the account no longer allowed (77)"] = lostPermission(77);

cases["the launcher finds the update helper missing (78)"] = [function (t) {
    noticed(t);
    t.sh('echo 78 > "$CTL/launch.rc"');
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked");
        t.eq(t.fresh("notify"), [closing(t)], "only the close for the start");
        t.eq([AutoUpdate.available, AutoUpdate.indicator], [false, ""], "automatic updates read as not installed");
        const s = t.state();
        t.eq([s.runSlot, s.pendingSlot, s.lastOutcome ?? ""], [0, 0, ""], "nothing left on record to act on");
    });
    t.awake("Mon 12:40");
    t.check(() => {
        t.quietSince("afterwards");
        t.eq([t.state().scheduleKey, t.state().handledSlot], ["twice|1|12:00", t.time("-1w Thu 12:00")], "the slot keeps its place in the schedule");
    });
    t.sh('rm "$CTL/launch.rc"');
    t.run(() => AutoUpdate.refresh());
    t.check(() => {
        t.eq(AutoUpdate.available, true, "a refresh looks again");
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "1:40 PM")], "and the slot is taken up again, with a notice an hour ahead");
    });
    t.awake("Mon 13:40");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and its start"));
}];

cases["the entry script going missing closes the notice, and the slot is taken up again when it is back"] = [function (t) {
    noticed(t);
    t.awake("Mon 11:20");
    t.sh('mv "$SYS/entry" "$SYS/entry.away"');
    t.tick();
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the notice is closed");
        const s = t.state();
        t.eq([s.pendingSlot, s.noticeAt, s.scheduleKey, s.handledSlot], [0, 0, "twice|1|12:00", t.time("-1w Thu 12:00")],
            "nothing is pending, and the schedule is as it was");
        t.eq([AutoUpdate.available, AutoUpdate.enabled, AutoUpdate.indicator], [false, true, ""], "still on, with nothing to show");
    });
    t.awake("Mon 12:00");
    t.check(() => t.quietSince("at noon"));
    t.sh('mv "$SYS/entry.away" "$SYS/entry"');
    t.awake("Mon 12:05");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "1:05 PM")], "back: the slot gets a new notice, an hour ahead");
        t.eq(t.calls("precheck").length, 2, "after a check of its own");
    });
    t.awake("Mon 13:05");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and starts at the time it names"));
}, function (t) {
    // Missing while an update runs: the run is not disturbed, and its result is read.
    t.sh('rm -f "$STATE/auto-update.json" "$CTL/live" "$STATE/update.pid"');
    t.start({ now: "Thu 10:58" });
    t.tick("Thu 11:00");
    t.tick("Thu 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Thu 12:00")], "Thursday's update starts");
        t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "12:00 PM"), closing(t)], "after its notice");
    });
    t.sh('mv "$SYS/entry" "$SYS/entry.away"');
    t.awake("Thu 12:05");
    t.check(() => t.eq([AutoUpdate.available, AutoUpdate.indicator, t.state().runSlot, t.state().pendingSlot],
        [false, "running", t.time("Thu 12:00"), t.time("Thu 12:00")], "the run stays on record, and its slot with it"));
    t.sh('mv "$SYS/entry.away" "$SYS/entry"');
    ended(t, "Thu 12:20", { packages: 2 });
    t.check(() => t.eq([t.notices().map(said), t.state().handledSlot],
        [[["normal", "default", "Mainstream is up to date", "Packages updated: 2"]], t.time("Thu 12:00")], "and its result is said"));
}];

cases["a reading that could not name the account is not acted on"] = [function (t) {
    noticed(t);
    t.sh('touch "$CTL/id.noname"');
    t.awake("Mon 11:20");
    t.check(() => {
        t.quietSince("an answer without the account");
        t.eq([AutoUpdate.enabled, AutoUpdate.indicator, t.state().scheduleKey], [true, "pending", "twice|1|12:00"],
            "it still reads as on, with its notice standing");
    });
    t.sh('rm "$CTL/id.noname"');
    t.awake("Mon 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the update starts at its time"));
}];

cases["the launcher fails in a way of its own"] = [function (t) {
    noticed(t);
    t.sh('echo 2 > "$CTL/launch.rc"');
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "0", "Mainstream couldn't finish updating",
            "The update didn't finish. Mainstream will try again at the next automatic update.", "open=See what happened"]], "it is reported as a failure");
        t.eq([t.state().lastOutcome, t.state().lastCode, t.state().handledSlot], ["failed", 2, t.time("Mon 12:00")], "on record");
        t.eq(AutoUpdate.indicator, "failed", "and shows");
    });
}];

cases["a launcher that is killed has no answer, and is not counted as a failure"] = [function (t) {
    noticed(t);
    t.sh('touch "$CTL/launch.crash" "$CTL/launch.dead"');
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked");
        t.eq(t.notices(), [], "nothing is said");
        t.eq([t.state().runSlot, t.state().lastOutcome ?? ""], [t.time("Mon 12:00"), ""],
            "the run stays on record until it is known what became of it");
    });
    t.sh('rm "$CTL/launch.crash" "$CTL/launch.dead"');
    t.awake("Mon 12:02");
    t.check(() => {
        t.eq([t.state().runSlot, t.state().pendingSlot], [0, t.time("Mon 12:00")], "nothing ran, so the slot is pending again");
        t.eq(t.notices(), [], "and no failure is said");
    });
}];

cases["a launcher that started nothing is noticed"] = [function (t) {
    noticed(t);
    t.sh('touch "$CTL/launch.dead"');
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked and said yes");
        t.eq(t.state().runSlot, t.time("Mon 12:00"), "the run is on record");
    });
    t.awake("Mon 12:01");
    t.check(() => t.eq(t.state().runSlot, t.time("Mon 12:00"), "a minute is not long enough to give up on it"));
    t.awake("Mon 12:02");
    t.check(() => {
        const s = t.state();
        t.eq([s.runSlot, s.pendingSlot, s.noticeAt], [0, t.time("Mon 12:00"), 0], "then the run is cleared and the slot waits again");
        t.eq(t.notices(), [], "without a failure notice");
    });
    t.sh('rm "$CTL/launch.dead"');
    t.awake("Mon 12:30");
    t.check(() => t.eq(t.notices(), [headsUp(t, "Mon 12:00", "12:40 PM")], "half an hour after the try, a new notice"));
    t.awake("Mon 12:40");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and a new start"));
}];

// ---- how a run can end ----

cases["a run that updated nothing, one that changed the release, and one that needs a new login"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:10", { packages: 0 });
    t.check(() => t.eq(t.notices().map(said), [["normal", "default", "Mainstream is up to date", "No system packages needed updating."]], "nothing needed updating"));
    runAt(t, "Thu 12:00");
    t.sh('echo 5.0.1 > "$SYS/clone/.updatems-applied-tag"');
    ended(t, "Thu 12:30", { packages: 31 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Mainstream updated to 5.0.1", "Packages updated: 31", "changelog=What's new"]], "the new release is named");
        t.eq([t.state().lastRelease, AutoUpdate.lastTitle], ["5.0.1", "Mainstream updated to 5.0.1"], "and on record");
    });
    runAt(t, "1w Mon 12:00");
    ended(t, "1w Mon 12:30", { packages: 4, relogin: 1 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Mainstream is up to date", "Log out and back in to finish updating."]], "a new login is asked for");
        t.eq(t.state().lastRelease, "", "the release did not change this time");
    });
}];

cases["a run that needs a restart"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { packages: 7, reboot: "1 linux nvidia-utils" });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Restart to finish updating",
            "Some things may not work until your PC restarts.", "power=Restart"]], "the notice asks for a restart");
        t.ok(t.exists(t.stateDir + "/update.reboot"), "the Update page's restart marker is written");
        t.eq([AutoUpdate.restartNeeded, AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.urgent],
            [true, "restart", "restart_alt", "Restart to finish", "Restart to finish updating", false], "restart shows");
    });
    t.tick("Mon 12:21");
    t.tick("Mon 13:00");
    t.check(() => t.eq(AutoUpdate.indicator, "restart", "and stays"));
    // Thursday's run needs none itself, but the computer still has not restarted.
    runAt(t, "Thu 12:00");
    ended(t, "Thu 12:20", { rc: 100, packages: 2 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Restart to finish updating",
            "Some things may not work until your PC restarts.", "power=Restart"]], "a later run does not take the restart back");
        t.eq(AutoUpdate.indicator, "restart", "restart still shows");
    });
}, function (t) {
    // The same files after a reload: the marker is newer than this boot, so the restart stands.
    t.start({ now: "Thu 12:40" });
    t.tick("Thu 12:40:10");
    t.check(() => t.eq([AutoUpdate.restartNeeded, AutoUpdate.indicator], [true, "restart"], "restart shows after a reload"));
    // After a restart the marker is older than the boot.
    t.sh('touch -d "2000-01-01" "$STATE/update.reboot"');
    t.tick();
    t.check(() => t.eq([AutoUpdate.restartNeeded, AutoUpdate.indicator], [false, ""], "and not after a restart"));
}];

cases["a run where not everything updated"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: 100, packages: 9 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Mainstream updated, but not everything did",
            "Packages updated: 9", "open=See what happened"]], "the notice says so");
        const s = t.state();
        t.eq([s.lastOutcome, s.lastCode, s.handledSlot], ["partial", 100, t.time("Mon 12:00")], "on record");
        t.eq(AutoUpdate.indicator, "done", "done shows");
    });
}];

cases["system packages held for the desktop's Qt are said once per episode"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: 4 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "System package updates are waiting",
            "The matching desktop update isn't out yet. Apps still updated, and Mainstream will try the rest at the next automatic update."]], "said the first time");
        const s = t.state();
        t.eq([s.lastOutcome, s.pinNoticed, s.handledSlot], ["pinned", true, t.time("Mon 12:00")], "on record");
        t.eq(AutoUpdate.indicator, "", "nothing shows for it");
    });
    runAt(t, "Thu 12:00");
    ended(t, "Thu 12:20", { rc: 4 });
    t.check(() => {
        t.eq(t.notices(), [], "not said again on Thursday");
        t.eq(t.state().lastOutcome, "pinned", "though it is on record");
    });
    runAt(t, "1w Mon 12:00");
    ended(t, "1w Mon 12:20", { packages: 50 });
    t.check(() => {
        t.eq(t.notices().length, 1, "the update that gets through is said");
        t.eq(t.state().pinNoticed, false, "and ends the episode");
    });
    runAt(t, "1w Thu 12:00");
    ended(t, "1w Thu 12:20", { rc: 4 });
    t.check(() => t.eq(t.notices().length, 1, "a new hold is said again"));
}];

cases["a run held for space on the boot partition, and one that failed"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: 105 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "0", "Mainstream couldn't update yet",
            "Not enough free space on the boot partition. Open Settings > Update to see how to free up space.",
            "open=See what happened"]], "a notice that stays");
        t.eq([AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.urgent],
            ["failed", "error", "Update didn't finish", "Mainstream couldn't finish updating", true], "it shows as not finished");
        t.eq(t.state().handledSlot, t.time("Mon 12:00"), "the slot is not tried again");
    });
    t.tick("Mon 13:00");
    t.check(() => t.eq(AutoUpdate.indicator, "failed", "until it has been seen"));
    // The Update page was opened.
    t.run(() => AutoUpdate.acknowledge());
    t.check(() => {
        t.eq([AutoUpdate.indicator, t.state().lastAcknowledged], ["", true], "then it is cleared");
        t.eq(t.state().lastOutcome, "held", "the result stays on record");
    });
    runAt(t, "Thu 12:00");
    ended(t, "Thu 12:20", { rc: 1 });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "0", "Mainstream couldn't finish updating",
            "The update didn't finish. Mainstream will try again at the next automatic update.", "open=See what happened"]], "a failure is said");
        t.eq([AutoUpdate.indicator, AutoUpdate.lastTitle, t.state().lastCode], ["failed", "Mainstream couldn't finish updating", 1], "and shows");
    });
    // Nobody looks. Next Monday's run goes through and takes the failure's place.
    runAt(t, "1w Mon 12:00");
    t.check(() => t.eq(AutoUpdate.indicator, "running", "the next slot runs all the same"));
    ended(t, "1w Mon 12:20", { packages: 5 });
    t.check(() => t.eq(AutoUpdate.indicator, "done", "and its success takes the failure's place"));
}];

cases["a boot menu left unfinished says not to restart until a later run mends it"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: 106, bootbroken: "1", reboot: "1 linux" });
    t.check(() => {
        t.eq(t.notices().map(said), [["critical", "0", "Don't restart your PC yet",
            "The update couldn't finish setting up the boot menu. Open Settings > Update to see how to fix it.",
            "open=See what happened"]], "a critical notice that stays");
        t.eq([AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.urgent, AutoUpdate.bootBroken],
            ["norestart", "warning", "Don't restart yet", "Don't restart your PC yet", true, true], "it shows, ahead of the restart it also needs");
        t.eq([t.state().bootBroken, t.state().lastOutcome], [true, "bootbroken"], "on record");
    });
    t.run(() => AutoUpdate.acknowledge());
    t.tick("Mon 13:00");
    t.check(() => t.eq(AutoUpdate.indicator, "norestart", "opening the Update page does not clear it"));
    // Thursday's run exits 0 but still finds the menu starting a kernel that is gone.
    runAt(t, "Thu 12:00");
    ended(t, "Thu 12:20", { rc: 0, bootbroken: "3" });
    t.check(() => {
        t.eq(t.notices().map(said)[0].slice(0, 3), ["critical", "0", "Don't restart your PC yet"], "said again, whatever the exit code");
        t.eq(AutoUpdate.indicator, "norestart", "still shown");
    });
    runAt(t, "1w Mon 12:00");
    // A stop does not mend it.
    ended(t, "1w Mon 12:05", { rc: 143 });
    t.check(() => t.eq([AutoUpdate.indicator, t.state().bootBroken], ["norestart", true], "a stopped run leaves it"));
    runAt(t, "1w Thu 12:00");
    ended(t, "1w Thu 12:20", { rc: 100, packages: 3 });
    t.check(() => t.eq([t.state().bootBroken, AutoUpdate.bootBroken, AutoUpdate.urgent], [false, false, false], "a run that goes through clears it"));
}];

cases["a run stopped by hand says nothing and is not tried again"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:05", { rc: 143, packages: 2 });
    t.check(() => {
        t.eq(t.notices(), [], "no notice");
        const s = t.state();
        t.eq([s.lastOutcome, s.lastCode, s.handledSlot, s.pendingSlot, s.runSlot], ["stopped", 143, t.time("Mon 12:00"), 0, 0], "stopped on record, slot settled");
        t.eq([AutoUpdate.indicator, AutoUpdate.lastTitle], ["", ""], "nothing shows");
    });
    t.awake("Mon 13:00");
    t.check(() => t.quietSince("afterwards"));
}];

cases["a run stopped before the helper's first line, and one with Ctrl+C"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:01", { rc: 143, helper: 0 });
    t.check(() => t.eq([t.notices(), t.state().lastOutcome], [[], "stopped"], "stopped, not a failure"));
    runAt(t, "Thu 12:00");
    ended(t, "Thu 12:01", { rc: 130 });
    t.check(() => t.eq([t.notices(), t.state().lastOutcome], [[], "stopped"], "130 is a stop too"));
}];

cases["sudo refusing the run itself turns automatic updates off"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:00:05", { rc: 1, entry: 0, helper: 0 });
    t.check(() => {
        t.eq(t.notices().map(said)[0].slice(0, 3), ["normal", "0", "Automatic updates were turned off"], "the notice");
        t.eq([t.state().lastOutcome, AutoUpdate.enabled], ["off", false], "off");
    });
}];

cases["the entry script taking the permission away turns automatic updates off"] = [function (t) {
    launched(t);
    t.sh('rm "$MARKER"');
    ended(t, "Mon 12:00:05", { rc: 77, entry: 0, helper: 0 });
    t.check(() => {
        t.eq(t.notices().map(said)[0].slice(0, 3), ["normal", "0", "Automatic updates were turned off"], "the notice");
        t.eq([t.state().lastOutcome, AutoUpdate.enabled, t.state().scheduleKey], ["off", false, ""], "off");
    });
}];

function turnedAway(fields, reason) {
    return [function (t) {
        noticed(t);
        t.awake("Mon 12:00");
        t.check(() => t.eq([t.fresh("launch").length, t.fresh("notify")], [1, [closing(t)]], "started at noon"));
        ended(t, "Mon 12:00:05", fields);
        t.check(() => {
            t.eq(t.notices(), [], "no notice");
            const s = t.state();
            t.eq([s.runSlot, s.pendingSlot, s.handledSlot, s.waitReason, s.lastOutcome ?? ""],
                [0, t.time("Mon 12:00"), t.time("-1w Thu 12:00"), reason, ""], "the run is cleared and the slot still pending");
            t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", reason], "waiting shows");
            t.ok(!t.exists(t.resultPath), "the result file is gone");
        });
        t.awake("Mon 12:30");
        t.check(() => t.eq(t.notices(), [headsUp(t, "Mon 12:00", "12:40 PM")], "it is tried again after half an hour, with a notice"));
    }];
}

cases["the entry script finds another update running (3) after the launcher's own look"] = turnedAway({ rc: 3, entry: 0, helper: 0 }, "busy");
cases["the entry script finds a start too recent (75)"] = turnedAway({ rc: 75, entry: 0, helper: 0 }, "busy");
cases["the entry script finds no active session (76)"] = turnedAway({ rc: 76, entry: 0, helper: 0 }, "inactive");
cases["the helper finds another update holding its lock (3)"] = turnedAway({ rc: 3, entry: 1, helper: 1 }, "busy");

cases["the helper never starting is a failure"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:00:05", { rc: 127, entry: 1, helper: 0 });
    t.check(() => {
        t.eq(t.notices().map(said)[0].slice(0, 3), ["normal", "0", "Mainstream couldn't finish updating"], "the failure notice");
        t.eq([t.state().lastOutcome, t.state().lastCode], ["failed", 127], "on record");
    });
}];

cases["a result with no readable exit code is a failure"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: "", packages: 3 });
    t.check(() => {
        t.eq(t.notices().map(said)[0].slice(0, 3), ["normal", "0", "Mainstream couldn't finish updating"], "the failure notice");
        t.eq([t.state().lastOutcome, t.state().lastCode, t.state().runSlot], ["failed", -1, 0], "on record");
    });
}];

cases["a result left by some other run is cleared away unread"] = [function (t) {
    noticed(t);
    t.result({ tag: "12345", rc: 1 });
    t.tick("Mon 11:05");
    t.tick("Mon 11:06");
    t.check(() => {
        t.ok(!t.exists(t.resultPath), "it is removed");
        t.eq(t.notices(), [], "and nothing is said");
        t.eq(t.state().lastOutcome ?? "", "", "nothing recorded");
        t.eq(AutoUpdate.indicator, "pending", "the pending slot is untouched");
    });
    t.tick("Mon 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "which starts as planned"));
    t.result({ tag: "12345", rc: 0 });
    t.tick("Mon 12:01");
    t.check(() => {
        t.eq(t.state().runSlot, t.time("Mon 12:00"), "a stray result does not end the run on record");
        t.eq(t.notices(), [], "nor say anything");
    });
}];

cases["a result notice waits for a fullscreen app to close"] = [function (t) {
    launched(t);
    t.set({ fullscreen: true });
    ended(t, "Mon 12:20", { rc: 1 });
    t.check(() => {
        t.eq(t.notices(), [], "nothing is put over the fullscreen app");
        const s = t.state();
        t.eq([s.lastOutcome, s.queuedNotice, s.runSlot], ["failed", "failed", 0], "the result is taken in and its notice kept");
        t.eq(AutoUpdate.indicator, "failed", "the chip already shows it");
    });
    t.awake("Mon 12:40");
    t.check(() => t.eq(t.notices(), [], "still waiting"));
}, function (t) {
    // A reload while it waits, still fullscreen.
    t.start({ now: "Mon 12:41", fullscreen: true });
    t.check(() => {
        t.eq(t.notices(), [], "still held after a reload");
        t.eq(t.state().queuedNotice, "failed", "and still on record");
    });
    t.set({ fullscreen: false });
    t.awake("Mon 12:42");
    t.check(() => {
        t.eq(t.notices().map(said)[0].slice(0, 3), ["normal", "0", "Mainstream couldn't finish updating"], "sent once the app closes");
        t.eq(t.state().queuedNotice, "", "and no longer kept");
    });
    t.awake("Mon 12:43");
    t.check(() => t.eq(t.notices(), [], "once"));
}];

cases["a result notice waits for Game mode to turn off"] = [function (t) {
    launched(t);
    t.set({ gameMode: true });
    ended(t, "Mon 12:20", { packages: 3 });
    t.check(() => t.eq([t.notices(), t.state().queuedNotice], [[], "ok"], "held"));
    t.set({ gameMode: false });
    t.awake("Mon 12:25");
    t.check(() => t.eq(t.notices().map(said), [["normal", "default", "Mainstream is up to date", "Packages updated: 3"]], "then sent as it would have been"));
}];

cases["an update still running after three hours is mentioned once"] = [function (t) {
    launched(t);
    t.awake("Mon 13:00");
    t.awake("Mon 14:00");
    t.awake("Mon 15:00");
    t.check(() => t.eq(t.notices(), [], "three hours exactly is not yet longer"));
    t.awake("Mon 15:01");
    t.check(() => {
        t.eq(t.notices(), [["-", String(t.time("Mon 12:00")), "normal", "default", "The update is taking longer than usual", "", "open=See what happened"]], "the notice");
        t.eq(t.state().runSlowNoticed, true, "on record");
        t.eq(AutoUpdate.indicator, "running", "still running");
    });
    t.awake("Mon 16:00");
    t.awake("Mon 19:00");
    t.check(() => t.eq(t.notices(), [], "once only"));
}, function (t) {
    t.start({ now: "Mon 19:05" });
    t.awake("Mon 19:10");
    t.check(() => t.eq(t.notices(), [], "nor again after a reload"));
    // Thursday's slot comes due behind it and does not start a second run.
    t.tick("Thu 11:00");
    t.tick("Thu 12:00");
    t.check(() => {
        t.quietSince("with the run still going on Thursday");
        t.eq(t.state().runSlot, t.time("Mon 12:00"), "the run on record is still Monday's");
    });
}];

// ---- reloads and restarts in the middle of things ----

cases["a reload between the notice and the start"] = [function (t) {
    noticed(t);
}, function (t) {
    t.start({ now: "Mon 11:30" });
    t.check(() => {
        t.quietSince("the reload");
        t.eq(t.calls("precheck").length, 1, "no second check");
        t.eq([AutoUpdate.indicator, AutoUpdate.label], ["pending", "Updates at 12:00 PM"], "the notice still stands");
    });
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the start comes at its time");
        t.eq(t.fresh("notify"), [closing(t)], "closing the notice from before the reload");
    });
}];

cases["a reload during the run, and the result arriving while the shell is away"] = [function (t) {
    launched(t);
}, function (t) {
    // The reload at the end of the dotfiles step.
    t.start({ now: "Mon 12:10" });
    t.check(() => {
        t.quietSince("the reload");
        t.eq([AutoUpdate.indicator, AutoUpdate.runAutomatic], ["running", true], "the run is found again");
    });
    t.awake("Mon 12:15");
    t.check(() => t.quietSince("while it runs"));
}, function (t) {
    // The shell was away when the run ended.
    t.at("Mon 12:20");
    t.result({ packages: 6, reboot: "1 linux" });
    t.endRun();
    t.start({ now: "Mon 12:45" });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Restart to finish updating",
            "Some things may not work until your PC restarts.", "power=Restart"]], "the result is read on the way back in");
        const s = t.state();
        t.eq([s.lastOutcome, s.lastAt, s.lastPackages, s.runSlot], ["ok", t.time("Mon 12:20"), 6, 0], "with the time it ended");
        t.ok(t.exists(t.stateDir + "/update.reboot"), "and its restart marker written");
    });
}, function (t) {
    t.start({ now: "Mon 12:50" });
    t.check(() => {
        t.eq(t.notices(), [], "and not read twice");
        t.eq(AutoUpdate.indicator, "restart", "restart shows");
    });
}];

cases["a reload that cut the launcher off before it started anything"] = [function (t) {
    noticed(t);
    t.sh('touch "$CTL/launch.dead"');
    t.awake("Mon 12:00");
    t.check(() => t.eq(t.state().runSlot, t.time("Mon 12:00"), "the run is on record, and nothing is running"));
}, function (t) {
    t.sh('rm "$CTL/launch.dead"');
    t.start({ now: "Mon 12:00:30" });
    t.check(() => {
        t.eq(t.fresh("launch"), [], "no second start on the spot");
        t.eq(t.state().runSlot, t.time("Mon 12:00"), "the record is kept for a moment, in case the result is on its way");
    });
    t.awake("Mon 12:02");
    t.check(() => {
        const s = t.state();
        t.eq([s.runSlot, s.pendingSlot], [0, t.time("Mon 12:00")], "then it is cleared and the slot is pending again");
        t.eq(t.notices(), [], "with no failure said");
    });
    t.awake("Mon 12:30");
    t.check(() => t.eq(t.notices(), [headsUp(t, "Mon 12:00", "12:40 PM")], "a new notice half an hour after the try"));
    t.awake("Mon 12:40");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the start"));
}];

cases["a run cut short by a shutdown comes back as a late notice, not a failure"] = [function (t) {
    launched(t);
}, function (t) {
    // Shut down at 12:03. Nothing wrote a result. Started again on Tuesday.
    t.sh('rm -f "$CTL/live" "$STATE/update.pid"; echo boot-2 > "$SYS/boot_id"');
    t.start({ now: "Tue 08:00" });
    t.check(() => {
        t.eq(t.notices(), [], "nobody is told it failed");
        const s = t.state();
        t.eq([s.runSlot, s.lastOutcome, s.pendingSlot, s.handledSlot, s.firstNoticeAt, s.noticeAt, s.pendingSince],
            [0, "interrupted", t.time("Mon 12:00"), t.time("-1w Thu 12:00"), 0, 0, t.time("Tue 08:00")],
            "the run is cleared and the slot left to do, waiting afresh");
        t.eq([AutoUpdate.indicator, AutoUpdate.waitReason], ["waiting", "inactive"], "it waits for someone to be there");
    });
    t.awake("Tue 08:09");
    t.check(() => t.quietSince("for ten minutes"));
    t.awake("Tue 08:10");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "9:10 AM")], "then a notice with a full hour"));
    t.awake("Tue 09:10");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the run"));
    t.check(() => t.eq(t.state().runBoot, "boot-2", "recorded under this boot"));
}];

cases["a shutdown that stopped the run, read after the restart"] = [function (t) {
    launched(t);
}, function (t) {
    // The helper heard the shutdown and exited 143; its result is from the boot before.
    t.sh('rm -f "$CTL/live" "$STATE/update.pid"; echo boot-2 > "$SYS/boot_id"');
    t.at("Mon 12:03");
    t.result({ rc: 143, reboot: "1 linux", packages: 4 });
    t.start({ now: "Mon 12:30" });
    t.check(() => {
        t.eq(t.notices(), [], "no notice");
        const s = t.state();
        t.eq([s.runSlot, s.lastOutcome, s.lastCode, s.pendingSlot, s.handledSlot],
            [0, "interrupted", 143, t.time("Mon 12:00"), t.time("-1w Thu 12:00")], "interrupted, not stopped: the slot is left to do");
        t.ok(!t.exists(t.stateDir + "/update.reboot"), "the restart it asked for has happened");
        t.ok(!t.exists(t.resultPath), "the result file is gone");
    });
}];

cases["a run that finished before a restart is reported after it, without asking for the restart again"] = [function (t) {
    launched(t);
}, function (t) {
    // It ended with the shell away (in Gaming Mode, say), and the computer was restarted since.
    t.at("Mon 12:20");
    t.result({ packages: 8, reboot: "1 linux" });
    t.endRun();
    t.sh('echo boot-2 > "$SYS/boot_id"');
    t.start({ now: "Mon 13:00" });
    t.check(() => {
        t.eq(t.notices().map(said), [["normal", "default", "Mainstream is up to date", "Packages updated: 8"]], "said as done");
        t.eq([t.state().lastOutcome, t.state().handledSlot], ["ok", t.time("Mon 12:00")], "on record");
        t.ok(!t.exists(t.stateDir + "/update.reboot"), "no restart marker for a restart already had");
    });
}];

// ---- the clock ----

cases["a clock that jumps weeks ahead and comes back"] = [function (t) {
    t.start({ now: "Mon 10:00" });
    // The clock is wrong by five weeks for a while. A notice goes out and a run goes through.
    t.tick("5w Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "5w Mon 12:00", "12:00 PM")], "a notice under the wrong clock"));
    t.tick("5w Mon 12:00");
    t.check(() => t.eq(t.fresh("launch").length, 1, "and a start"));
    t.sh('date -d "2027-01-11 12:20" +%s > "$STATE/update.success"');
    ended(t, "5w Mon 12:20", { packages: 1 });
    t.check(() => t.eq(t.state().handledSlot, t.time("5w Mon 12:00"), "and a slot weeks ahead is on record as done"));
    t.tick("5w Thu 11:00");
    t.check(() => t.eq(t.notices().length, 2, "its result, and the next notice under the wrong clock"));
    // The clock is put right.
    t.tick("Mon 10:30");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the notice for a time that will not come is closed");
        const s = t.state();
        t.eq([s.pendingSlot, s.handledSlot, s.lastAt, s.lastLaunchAt], [0, t.time("-1w Thu 12:00"), 0, 0],
            "times more than a week ahead are dropped, and the schedule starts over from here");
    });
    t.tick("Mon 10:59");
    t.check(() => t.quietSince("before Monday's real notice time"));
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the real slot gets its notice, the success dated ahead notwithstanding");
        pendingIs(t, "Mon 12:00", "pending");
    });
}];

cases["a clock that runs a few days ahead and comes back"] = [function (t) {
    t.start({ now: "Mon 10:00" });
    t.tick("Thu 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "12:00 PM")], "a notice for a slot that is not due yet"));
    t.tick("Mon 10:30");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "it is closed when the clock comes back");
        const s = t.state();
        t.eq([s.pendingSlot, s.handledSlot], [0, t.time("-1w Thu 12:00")], "and nothing real was lost");
    });
    t.tick("Mon 10:40");
    t.tick("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "Monday's slot gets its notice"));
}];

cases["a clock set back after the notice went out"] = [function (t) {
    noticed(t);
    t.tick("Mon 11:02");
    // Set back twenty-two minutes: the notice now names a time it was not sent for.
    t.tick("Mon 10:40");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the notice is closed");
        pendingIs(t, 0, "and the slot is not pending before its time");
    });
    t.awake("Mon 10:59");
    t.check(() => t.quietSince("until the notice time comes again"));
    t.awake("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "then it is sent again"));
    t.awake("Mon 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and the start follows"));
}];

cases["a clock set back after a late notice, and during a hold"] = [function (t) {
    t.start({ now: "-1w Fri 09:00" });
    t.check(() => t.eq(t.state().handledSlot, t.time("-1w Thu 12:00"), "last Thursday's slot is behind us"));
}, function (t) {
    t.start({ now: "Tue 09:00" });
    t.awake("Tue 09:10");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "10:10 AM")], "the late notice"));
    // Set back forty minutes: the notice names a time that is now an hour and forty away.
    t.tick("Tue 08:30");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "it is closed");
        const s = t.state();
        t.eq([s.pendingSlot, s.pendingSince, s.noticeAt, s.firstNoticeAt], [t.time("Mon 12:00"), t.time("Tue 08:30"), 0, 0], "and the slot starts waiting afresh");
    });
    t.awake("Tue 08:39");
    t.check(() => t.quietSince("for ten minutes"));
    t.awake("Tue 08:40");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "9:40 AM")], "then the notice again, an hour ahead by the new clock"));
    t.run(() => AutoUpdate.skip());
    t.check(() => t.eq(t.fresh("notify"), [closing(t)], "skipped"));
    // Thursday's slot is held by Game mode when the clock is set back an hour.
    t.set({ gameMode: true });
    t.tick("Thu 15:00");
    t.check(() => t.eq([t.state().pendingSlot, t.state().pendingSince, AutoUpdate.waitReason], [t.time("Thu 12:00"), t.time("Thu 15:00"), "inactive"], "pending, late"));
    t.tick("Thu 14:00");
    t.check(() => {
        t.eq(t.state().pendingSince, t.time("Thu 14:00"), "the wait is counted from the new clock");
        t.quietSince("the hold");
    });
    // Game mode goes off two hours on and the notice goes out. Then the clock is set back
    // to a time after the wait began but well before the notice.
    t.awake("Thu 16:00");
    t.set({ gameMode: false });
    t.awake("Thu 16:01");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Thu 12:00", "5:01 PM")], "the notice after the hold"));
    t.tick("Thu 15:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "a notice dated ahead of the clock is closed");
        t.eq([t.state().noticeAt, t.state().pendingSince], [0, t.time("Thu 15:00")], "and the slot starts waiting afresh");
    });
}];

cases["a check for updates that hangs is given up on, and the notice goes out"] = [function (t) {
    t.sh('touch "$CTL/precheck.hang"');
    t.start({ now: "Mon 10:58" });
    t.run(() => AutoUpdate.precheckLimit = 400);
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "as after a check that could not tell");
        t.eq(t.calls("precheck").length, 1, "one check");
    });
}];

cases["a launcher that hangs is given up on"] = [function (t) {
    noticed(t);
    t.sh('touch "$CTL/launch.hang" "$CTL/launch.dead"');
    t.run(() => AutoUpdate.launchLimit = 400);
    t.awake("Mon 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "the launcher was asked");
        t.eq(t.notices(), [], "nothing is said yet");
        t.eq([t.state().runSlot, AutoUpdate.indicator], [t.time("Mon 12:00"), ""], "the run stays on record while it is not known what became of it");
    });
    t.sh('rm "$CTL/launch.hang" "$CTL/launch.dead"');
    t.awake("Mon 12:02");
    t.check(() => {
        t.eq([t.state().runSlot, t.state().pendingSlot], [0, t.time("Mon 12:00")], "nothing ran, so the slot is pending again");
        t.eq(t.notices(), [], "and no failure is said");
    });
    t.awake("Mon 12:30");
    t.check(() => t.eq(t.notices(), [headsUp(t, "Mon 12:00", "12:40 PM")], "it is tried again with a notice"));
}, function (t) {
    // The same, but the update was under way before the launcher hung.
    t.sh('rm -f "$STATE/auto-update.json" "$CTL/live" "$STATE/update.pid"; touch "$CTL/launch.hang"');
    t.start({ now: "Thu 10:58" });
    t.run(() => AutoUpdate.launchLimit = 400);
    t.tick("Thu 11:00");
    t.awake("Thu 12:00");
    t.check(() => {
        t.eq(t.fresh("launch"), [launching(t, "Thu 12:00")], "the launcher was asked");
        t.eq([t.state().runSlot, AutoUpdate.indicator, AutoUpdate.runAutomatic], [t.time("Thu 12:00"), "running", true], "the run is found running");
    });
    t.sh('rm "$CTL/launch.hang"');
    ended(t, "Thu 12:20", { packages: 2 });
    t.check(() => t.eq(t.notices().map(said), [headsUp(t, "Thu 12:00", "12:00 PM").slice(2), ["normal", "default", "Mainstream is up to date", "Packages updated: 2"]], "and its result is read as usual"));
}];

cases["a check or a launcher that could not be started does not hold things up for good"] = [function (t) {
    t.start({ now: "Mon 10:58" });
    // As after a start that failed outright: asked for, with nothing running to answer.
    t.run(() => {
        AutoUpdate.precheckLimit = 300;
        AutoUpdate.launchLimit = 300;
        AutoUpdate.prechecking = true;
        AutoUpdate.launching = true;
    });
    t.check(() => t.eq([AutoUpdate.prechecking, AutoUpdate.launching, AutoUpdate.busy], [false, false, false], "both are given up on"));
    t.tick("Mon 11:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "and the slot gets its notice"));
    t.tick("Mon 12:00");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "and its start"));
}];

function daylightSaving(day, time, from, to, noticeAt, title) {
    return [function (t) {
        t.sh(`mkdir -p "$CONFIG/illogical-impulse"; printf '{"updates":{"automatic":{"frequency":"once","day":${day},"time":"${time}"}}}' > "$CONFIG/illogical-impulse/config.json"`);
        t.start({ now: from - 10 * MIN });
        t.check(() => t.eq(t.state().scheduleKey, `once|${day}|${time}`, "the schedule"));
        let slot = 0;
        for (let at = from; at <= to; at += 5 * MIN) {
            t.tick(at);
            t.check(() => {
                const s = t.state();
                if (s.runSlot > 0 && slot === 0)
                    slot = s.runSlot;
            });
            if (at === noticeAt) {
                t.check(() => {
                    const sent = t.notices();
                    t.eq(sent.length, 1, "the notice goes out at this tick");
                    t.eq(sent[0][4], title, "naming the time");
                });
            }
        }
        t.check(() => {
            t.eq(t.notices(), [], "one notice in all");
            t.eq(t.calls("launch").length, 1, "one start");
            t.ok(slot > 0, "the run was seen on record");
        });
        t.run(() => t.now = to);
        t.result({ packages: 1 });
        t.endRun();
        t.tick();
        for (let at = to + 5 * MIN; at <= to + 3 * 60 * MIN; at += 15 * MIN)
            t.tick(at);
        t.check(() => {
            t.eq(t.notices().length, 1, "its result, and nothing more");
            t.eq(t.calls("launch").length, 1, "still one start");
        });
    }];
}

// America/Chicago, Sunday 1 November 2026: 02:00 CDT is followed by 01:00 CST, so 01:30
// comes twice. Ticks run from 23:00 on Saturday (04:00 UTC) to 03:00 CST (09:00 UTC).
cases["daylight saving: a time the clock repeats has one notice and one run"] = daylightSaving(0, "01:30",
    Date.UTC(2026, 10, 1, 4, 0), Date.UTC(2026, 10, 1, 9, 0), Date.UTC(2026, 10, 1, 6, 30), "Mainstream will update at 1:30 AM");

// Sunday 8 March 2026: 02:00 CST is followed by 03:00 CDT, so 02:30 never comes. The slot
// is read as 01:30 CST. Ticks run from 23:00 on Saturday (05:00 UTC) to 04:00 CDT (09:00 UTC).
cases["daylight saving: a time the clock skips has one notice and one run"] = daylightSaving(0, "02:30",
    Date.UTC(2026, 2, 8, 5, 0), Date.UTC(2026, 2, 8, 9, 0), Date.UTC(2026, 2, 8, 6, 30), "Mainstream will update at 1:30 AM");

// ---- Settings, which loads the same singleton in its own process ----

cases["in Settings the service reads and shows, and passes on what is asked of it"] = [function (t) {
    noticed(t);
}, function (t) {
    t.sh('stat -c "%Y %s %i" "$STATE/auto-update.json" > "$CTL/record.before"');
    t.start({ now: "Mon 11:10", main: false });
    t.check(() => {
        t.eq([AutoUpdate.available, AutoUpdate.enabled, AutoUpdate.admin], [true, true, true], "the same facts");
        t.eq([AutoUpdate.indicator, AutoUpdate.icon, AutoUpdate.label, AutoUpdate.sentence, AutoUpdate.startAt, AutoUpdate.pendingSlot],
            ["pending", "schedule", "Updates at 12:00 PM", "Mainstream will update at 12:00 PM", t.time("Mon 12:00"), t.time("Mon 12:00")], "the same words as the bar");
    });
    t.run(() => AutoUpdate.tick());
    t.run(() => AutoUpdate.updateNow());
    t.run(() => AutoUpdate.skip());
    t.run(() => AutoUpdate.acknowledge());
    t.run(() => AutoUpdate.openPower());
    t.run(() => AutoUpdate.refresh());
    t.check(() => {
        const call = ["-c", "ii", "ipc", "call", "autoUpdate"];
        const slot = String(t.time("Mon 12:00"));
        t.eq(t.fresh("qs"), [call.concat(["act", "now", slot]), call.concat(["act", "skip", slot]), call.concat(["acknowledge"]),
            call.concat(["act", "power", "0"]), call.concat(["refresh"])], "each request goes to the main shell, with the slot it was made for");
        t.eq(AutoUpdate.indicator, "pending", "and changes nothing here");
    });
    // Noon comes with Settings open.
    t.awake("Mon 12:00");
    t.awake("Mon 12:20");
    t.check(() => {
        t.eq([t.fresh("notify"), t.fresh("launch"), t.calls("precheck").length], [[], [], 1], "Settings sends, closes, checks and starts nothing");
        t.eq([AutoUpdate.indicator, AutoUpdate.startAt], ["pending", t.time("Mon 12:00")], "and goes on showing what the record says");
    });
    t.sh('test "$(stat -c "%Y %s %i" "$STATE/auto-update.json")" = "$(cat "$CTL/record.before")"');
    // The main shell skips the slot; Settings follows the record.
    t.sh('sed -i \'s/"pendingSlot": [0-9]*/"pendingSlot": 0/\' "$STATE/auto-update.json"');
    t.check(() => t.eq([AutoUpdate.indicator, AutoUpdate.pendingSlot], ["", 0], "a change to the record shows here too"));
    // An update started from the page shows as running here as well.
    t.sh('touch "$CTL/live"; echo "777 1" > "$STATE/update.pid"');
    t.check(() => t.eq([AutoUpdate.indicator, AutoUpdate.running], ["running", true], "running"));
}];

cases["in Settings, with nothing ever recorded, nothing is written"] = [function (t) {
    t.start({ now: "Mon 11:00", main: false });
    t.run(() => {
        AutoUpdate.tick();
        AutoUpdate.skip();
        AutoUpdate.acknowledge();
    });
    t.tick("Mon 12:00");
    t.check(() => {
        t.eq([AutoUpdate.available, AutoUpdate.enabled, AutoUpdate.indicator], [true, true, ""], "the facts are read");
        t.eq(AutoUpdate.nextSlot, t.time("Thu 12:00"), "and the next slot worked out");
        t.ok(!t.stateWritten(), "no record is written");
        t.eq([t.fresh("notify"), t.fresh("launch"), t.calls("precheck")], [[], [], []], "and nothing is sent, started or checked");
    });
}];

cases["an account that is not an administrator, and a system the update has not reached"] = [function (t) {
    t.sh('echo "tester audio video" > "$CTL/id.groups"; rm "$MARKER" "$SYS/entry"');
    t.start({ now: "Mon 10:58" });
    t.check(() => t.eq([AutoUpdate.available, AutoUpdate.enabled, AutoUpdate.admin, AutoUpdate.indicator], [false, false, false, ""], "not installed, off, a standard account"));
    t.awake("Mon 11:00");
    t.awake("Mon 12:00");
    t.check(() => {
        t.quietSince("with nothing to do it with");
        t.ok(!t.stateWritten(), "nothing recorded");
    });
    // The marker alone, without the entry script, turns nothing on.
    t.sh('echo tester > "$MARKER"');
    t.run(() => AutoUpdate.refresh());
    t.tick("Thu 11:00");
    t.check(() => {
        t.eq([AutoUpdate.available, AutoUpdate.enabled], [false, true], "marked on, but not installed");
        t.quietSince("still");
    });
}];

// ---- the pieces beside the service ----

cases["the Advanced switches become the same flags for the page and for an automatic run"] = [function (t) {
    t.start({ now: "Mon 10:00" });
    t.check(() => {
        t.eq(AutoUpdate.helperFlags(false), FLAGS, "as shipped");
        t.eq(AutoUpdate.helperFlags(true), FLAGS, "as shipped, finishing");
        const advanced = Config.options.updates.advanced;
        advanced.skipSystem = true;
        advanced.skipFlatpak = true;
        advanced.skipDotfiles = true;
        advanced.skipExtras = true;
        advanced.skipResolve = true;
        advanced.edge = true;
        t.eq(AutoUpdate.helperFlags(false), ["--skip-system", "--skip-aur", "--skip-flatpak", "--skip-dotfiles", "--skip-extras",
            "--skip-firmware", "--skip-resolve", "--auto-rebuild-quickshell", "--edge"], "everything on, in the page's order");
        t.eq(AutoUpdate.helperFlags(true), ["--skip-system", "--skip-aur", "--skip-flatpak", "--skip-extras",
            "--skip-firmware", "--skip-resolve", "--auto-rebuild-quickshell", "--edge"], "finishing never skips the dotfiles step");
        advanced.skipAur = false;
        advanced.skipFirmware = false;
        advanced.autoRebuildQuickshell = false;
        advanced.skipSystem = false;
        advanced.skipFlatpak = false;
        advanced.skipDotfiles = false;
        advanced.skipExtras = false;
        advanced.skipResolve = false;
        advanced.edge = false;
        t.eq(AutoUpdate.helperFlags(false), [], "everything off");
    });
}];

cases["times follow the clock format the shell is set to"] = [function (t) {
    t.sh('mkdir -p "$CONFIG/illogical-impulse"; printf \'{"time":{"format":"hh:mm"},"updates":{"automatic":{"time":"12:00"}}}\' > "$CONFIG/illogical-impulse/config.json"');
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00");
    t.check(() => {
        t.eq(t.fresh("notify")[0][4], "Mainstream will update at 12:00", "the notice, on a 24-hour clock");
        t.eq([AutoUpdate.label, AutoUpdate.sentence], ["Updates at 12:00", "Mainstream will update at 12:00"], "the label and the sentence");
        t.eq([AutoUpdate.timeText(t.time("Mon 09:05")), AutoUpdate.timeText(t.time("Mon 21:30"))], ["09:05", "21:30"], "other times");
        t.eq(AutoUpdate.dayText(t.time("Thu 12:00")), "Thursday", "a day");
        t.ok(/10/.test(AutoUpdate.dateText(t.time("Thu 12:00"))), "a date: " + AutoUpdate.dateText(t.time("Thu 12:00")));
    });
}];

cases["the desktop's own readings, the power menu and the release notice"] = [function (t) {
    t.sh('mkdir -p "$CONFIG/hypr/hyprland/shellOverrides"; echo "-- nothing set" > "$CONFIG/hypr/hyprland/shellOverrides/main.lua"; touch "$CTL/allow-notify-send"');
    // Nothing is put in place of what the service reads from the desktop this time.
    t.step(() => {
        Directories.autoUpdateEntry = t.sys + "/entry";
        Directories.autoUpdateMarkerDir = t.sys + "/markers";
        t.now = t.time("Mon 10:00");
        AutoUpdate.nowFn = () => t.now;
        AutoUpdate.bootIdPath = t.sys + "/boot_id";
        AutoUpdate.detach = command => t.spawn(command);
        AutoUpdate.main = true;
        t.booted = true;
    }, () => AutoUpdate.ready);
    // The release check the shell makes as it starts has to be over before one is made up below.
    t.step(() => ReleaseUpdates.refresh(), () => !ReleaseUpdates.checking);
    t.check(() => {
        t.eq([AutoUpdate.locked, AutoUpdate.fullscreen, AutoUpdate.gameMode, AutoUpdate.batteryLow],
            [false, false, false, false], "nothing locked, fullscreen, in Game mode or low on battery");
        t.eq([typeof Battery.onBattery, typeof Network.online, typeof HyprlandConfig.gameMode], ["boolean", "boolean", "boolean"], "the readings exist");
        t.eq(AutoUpdate.online, Network.online, "online follows the network");
        t.eq([SessionWarnings.updateRunning, SessionWarnings.bootBroken], [false, false], "the power menu has nothing to warn of");
    });
    // Game mode is switched on: its line appears in the overrides file.
    t.sh('printf "%s\\n" "hl.config({animations={enabled=0}})" >> "$CONFIG/hypr/hyprland/shellOverrides/main.lua"');
    t.check(() => t.eq([HyprlandConfig.gameMode, AutoUpdate.gameMode], [true, true], "Game mode is read from the overrides file"));
    t.sh('echo "-- nothing set" > "$CONFIG/hypr/hyprland/shellOverrides/main.lua"');
    t.check(() => t.eq([HyprlandConfig.gameMode, AutoUpdate.gameMode], [false, false], "and read again when it is switched off"));
    // An update by hand is running when the power menu opens.
    t.sh('touch "$CTL/live"; echo "777 1" > "$STATE/update.pid"');
    t.run(() => SessionWarnings.refresh());
    t.check(() => t.eq(SessionWarnings.updateRunning, true, "the power menu warns while an update runs"));
    t.sh('rm "$CTL/live" "$STATE/update.pid"');
    t.tick();
    t.check(() => t.eq(SessionWarnings.updateRunning, false, "and stops when it ends"));
    // A release is announced while automatic updates are on.
    t.run(() => {
        ReleaseUpdates._announceEnabled = true;
        Updates.repoReady = true;
        ReleaseUpdates.installedVersion = "5.0.0";
        ReleaseUpdates.settle({ latest: "5.1.0", releases: [{ version: "5.1.0", kind: "feature", date: "2026-12-01", summary: "A new look.", changes: ["One", "Two"] }] }, true);
    });
    t.check(() => {
        const sent = t.fresh("notify-send");
        t.eq(sent.length, 1, "the release is announced");
        const body = sent[0][sent[0].length - 1];
        t.eq(body, "A new look.\\n• One\\n• Two\\n\\nMainstream will install it at the next automatic update.", "and says it will install itself");
        t.eq([ReleaseUpdates.checked, ReleaseUpdates.updateAvailable, ReleaseUpdates.islandBanner], [true, true, false], "the Island's title is not held for it");
    });
    // With automatic updates off, the announcement and the Island are as before.
    t.sh('rm "$MARKER"');
    t.tick();
    t.run(() => ReleaseUpdates.settle({ latest: "5.2.0", releases: [{ version: "5.2.0", kind: "patch", date: "2026-12-05", summary: "Fixes.", changes: [] }] }, true));
    t.check(() => {
        const sent = t.fresh("notify-send");
        t.eq(sent.length, 1, "the next release is announced");
        t.eq(sent[0][sent[0].length - 1], "Fixes.", "without that line");
        t.eq([AutoUpdate.enabled, ReleaseUpdates.islandBanner], [false, true], "and the Island's title is held as it always was");
    });
}];

cases["the Game mode toggle follows the same reading"] = [function (t) {
    t.sh('mkdir -p "$CONFIG/hypr/hyprland/shellOverrides"; echo "-- nothing set" > "$CONFIG/hypr/hyprland/shellOverrides/main.lua"');
    let toggle = null;
    t.step(() => {
        const component = Qt.createComponent("file://" + Quickshell.shellPath("modules/common/models/quickToggles/GameModeToggle.qml"));
        t.ok(component.status === Component.Ready, "the toggle loads: " + component.errorString());
        toggle = component.createObject(t);
    });
    t.check(() => t.eq([toggle.applied, toggle.toggled, toggle.pending], [false, false, false], "off"));
    // The click shows at once, before the file agrees.
    t.run(() => toggle.mainAction());
    t.check(() => t.eq([toggle.applied, toggle.toggled, toggle.pending], [false, true, true], "clicked: shown on, still pending"));
    t.sh('printf "%s\\n" "hl.config({animations={enabled=0}})" >> "$CONFIG/hypr/hyprland/shellOverrides/main.lua"');
    t.check(() => t.eq([HyprlandConfig.gameMode, toggle.applied, toggle.toggled, toggle.pending], [true, true, true, false], "the file agrees: on, no longer pending"));
    t.run(() => toggle.mainAction());
    t.check(() => t.eq([toggle.toggled, toggle.pending], [false, true], "clicked off: shown off, pending"));
    t.sh('echo "-- nothing set" > "$CONFIG/hypr/hyprland/shellOverrides/main.lua"');
    t.check(() => t.eq([HyprlandConfig.gameMode, toggle.applied, toggle.toggled, toggle.pending], [false, false, false, false], "the file agrees again"));
}];

cases["a notice sent between minutes still gives its whole lead"] = [function (t) {
    t.start({ now: "-1w Fri 09:00" });
    t.check(() => t.ok(true, "set up a week before"));
}, function (t) {
    t.start({ now: "Tue 09:00" });
    t.ticks("Tue 09:01", "Tue 09:09", 2);
    t.tick("Tue 09:10:59");
    t.check(() => {
        const lead = t.state().startAt - t.now;
        t.eq(t.notices().length, 1, "the late notice goes out");
        t.ok(lead >= 60 * MIN && lead < 61 * MIN, `an hour or a little more of warning, not ${lead / 1000} s`);
    });
}];

cases["a result whose last line has no newline is still read"] = [function (t) {
    launched(t);
    t.at("Mon 12:20");
    t.sh(() => `printf 'tag=${t.state().runSlot}\\nrc=0\\nstarted=1\\nended=2\\nboot=boot-1\\nentry=1\\nhelper=1\\nreboot=0\\nbootbroken=\\npackages=3\\nrelogin=0' > "$RESULT"`);
    t.endRun();
    t.tick();
    t.tick("Mon 12:21");
    t.check(() => {
        const s = t.state();
        t.eq([s.runSlot, s.lastOutcome, s.lastPackages, t.exists(t.resultPath)], [0, "ok", 3, false], "the run is settled from it");
        t.eq(t.notices().length, 1, "and its notice goes out");
    });
}];

cases["held packages are told again after a check that found nothing"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: 4 });
    t.check(() => t.eq(t.notices().length, 1, "the first hold is told"));
    t.sh('printf "updates=0\\nrestart=0\\nleftover=none\\n" > "$CTL/precheck"');
    t.tick(t.time("Thu 12:00") - 60 * MIN);
    t.check(() => t.eq([t.state().lastOutcome, t.state().pinNoticed], ["current", false], "nothing to do clears it"));
    t.sh('rm -f "$CTL/precheck"');
    runAt(t, "1w Mon 12:00");
    ended(t, "1w Mon 12:20", { rc: 4 });
    t.check(() => t.eq([t.notices().length, t.state().lastOutcome], [1, "pinned"], "a new hold is told once more"));
}];

cases["a notice on time but a second past the minute names the time that was set"] = [function (t) {
    t.start({ now: "Mon 10:58" });
    t.tick("Mon 11:00:01");
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the heads-up names noon");
        t.eq(t.state().startAt, t.time("Mon 12:00"), "and the update starts at noon");
    });
}];

cases["an update by hand that sets the boot menu right ends the warning"] = [function (t) {
    launched(t);
    ended(t, "Mon 12:20", { rc: 106, bootbroken: "1" });
    t.check(() => t.eq(AutoUpdate.indicator, "norestart", "the warning shows"));
    // Run again by hand from the Update page, whose record still has the line: not yet.
    t.sh('printf "@@MAINSTREAM-UPDATE-BOOT-BROKEN 1\\n@@MAINSTREAM-UPDATE-EXIT 0\\n" > "$STATE/update.log"; date -d "2026-12-07 13:00" +%s > "$STATE/update.success"');
    t.tick("Mon 13:01");
    t.check(() => t.eq([AutoUpdate.indicator, t.state().bootBroken], ["norestart", true], "a good exit whose record still says so keeps it"));
    t.sh('printf "@@MAINSTREAM-UPDATE-EXIT 0\\n" > "$STATE/update.log"; date -d "2026-12-07 14:00" +%s > "$STATE/update.success"');
    t.tick("Mon 14:01");
    t.check(() => t.eq([t.state().bootBroken, AutoUpdate.bootBroken], [false, false], "a clean one clears it"));
}];

cases["out of the box it updates at 3 AM on Monday and Thursday"] = [function (t) {
    t.sh('rm -f "$CONFIG/illogical-impulse/config.json"');
    t.start({ now: "Mon 01:58" });
    t.check(() => t.eq([t.state().scheduleKey, AutoUpdate.nextSlot], ["twice|1|03:00", t.time("Mon 03:00")], "Monday at 3 AM is next"));
    t.tick("Mon 02:00");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 03:00", "3:00 AM")], "the heads-up goes out at 2 AM"));
}];

cases["Update in 3 hours moves the update, with a new notice an hour before"] = [function (t) {
    noticed(t);
    t.tick("Mon 11:10");
    t.run(() => AutoUpdate.act("later", String(t.time("Mon 12:00"))));
    t.check(() => {
        t.eq(t.fresh("notify"), [closing(t)], "the heads-up is closed");
        const s = t.state();
        t.eq([s.postponedTo, s.startAt, s.noticeAt, s.pendingSlot], [t.time("Mon 14:10"), t.time("Mon 14:10"), 0, t.time("Mon 12:00")], "moved three hours on");
        t.eq([AutoUpdate.indicator, AutoUpdate.label], ["pending", "Updates at 2:10 PM"], "and the new time shows");
    });
    t.ticks("Mon 11:11", "Mon 13:09", 1);
    t.check(() => {
        t.eq(t.fresh("launch"), [], "nothing starts at noon");
        t.eq(t.notices(), [], "and no notice before its hour");
    });
    t.tick("Mon 13:10");
    t.check(() => t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "2:10 PM")], "a new heads-up an hour before"));
    t.ticks("Mon 13:11", "Mon 14:09", 2);
    t.check(() => t.eq(t.fresh("launch"), [], "not before its time"));
    t.tick("Mon 14:10");
    t.check(() => t.eq(t.fresh("launch"), [launching(t, "Mon 12:00")], "then it starts"));
}];

cases["Update in 3 hours, then the PC sleeps through the new notice"] = [function (t) {
    noticed(t);
    t.run(() => AutoUpdate.postpone());
    t.check(() => t.eq(t.state().postponedTo, t.time("Mon 14:00"), "moved to 2 PM"));
    // Asleep until the evening: the moved notice was missed, so it waits for someone to be back.
    t.tick("Mon 19:00");
    t.check(() => {
        t.eq([t.state().postponedTo, t.state().noticeAt], [0, 0], "the missed time is let go");
        t.eq(t.notices(), [], "and nothing pops up on waking");
    });
}];

cases["Restart opens the power menu on Restart"] = [function (t) {
    t.start({ now: "Mon 10:58" });
    t.run(() => AutoUpdate.act("power", "0"));
    t.check(() => t.eq([GlobalStates.sessionOpen, GlobalStates.sessionRestartFirst], [true, true], "the menu opens, starting on Restart"));
}];

cases["a check for updates that takes two minutes still names the time that was set"] = [function (t) {
    t.sh('echo 1 > "$CTL/precheck.sleep"');
    t.start({ now: "Mon 10:58" });
    t.at("Mon 11:00");
    t.meanwhile(() => AutoUpdate.tick());
    // The check is still running when the clock passes 11:02.
    t.meanwhile(() => t.now = t.time("Mon 11:02:10"));
    t.step(() => {}, () => !AutoUpdate.busy);
    t.check(() => {
        t.eq(t.fresh("notify"), [headsUp(t, "Mon 12:00", "12:00 PM")], "the notice names noon");
        t.eq(t.state().startAt, t.time("Mon 12:00"), "and the update starts at noon");
    });
}];
