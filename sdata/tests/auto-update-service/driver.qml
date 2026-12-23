import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import "autest-cases.js" as Cases
import "autest-schedule.js" as ScheduleCases
import "services/settings/AutoUpdateSchedule.js" as Schedule

// Runs one case of the automatic updates tests against the real service. The test sets the
// clock and what the service would read from the desktop, calls its tick, waits until
// nothing is in flight, then looks at the record on disk, what the service shows and what
// the stand-in scripts were asked to do. auto-update-service.test.py starts it, one process
// per case and phase, so every case begins with nothing in memory.
ShellRoot {
    id: t

    readonly property string caseName: Quickshell.env("AU_CASE") || ""
    readonly property int phase: parseInt(Quickshell.env("AU_PHASE") || "0", 10)
    readonly property string ctl: Quickshell.env("AU_CTL") || ""
    readonly property string sys: Quickshell.env("AU_SYS") || ""
    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/mainstream"
    readonly property string statePath: stateDir + "/auto-update.json"
    readonly property string resultPath: stateDir + "/auto-update.result"
    readonly property string markerPath: sys + "/markers/1000"
    // Monday 7 December 2026, the week every "Mon 11:00" below is in.
    readonly property var weekdays: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    property real now: 0
    // What the service is told about a waiting Mainstream release.
    property var release: ({ known: true, available: false })
    property var queue: []
    property var cursors: ({})
    property int checks: 0
    property int failures: 0
    property int detached: 0
    property bool booted: false
    property var until: null
    property int quiet: 0
    property bool finished: false

    function log(text) {
        console.log("TEST " + text);
    }

    // ---- times ----

    // "Mon 11:00", "Thu 12:00:30", "2w Mon 11:00" (two weeks on), or epoch milliseconds.
    function time(spec) {
        if (typeof spec === "number")
            return spec;
        const m = /^(?:(-?\d+)w )?(Mon|Tue|Wed|Thu|Fri|Sat|Sun) (\d\d):(\d\d)(?::(\d\d))?$/.exec(spec);
        if (!m) {
            t.fail(`bad time "${spec}"`);
            return 0;
        }
        return new Date(2026, 11, 7 + t.weekdays.indexOf(m[2]) + 7 * parseInt(m[1] || "0", 10),
            parseInt(m[3], 10), parseInt(m[4], 10), parseInt(m[5] || "0", 10), 0).getTime();
    }

    readonly property real minutes: 60 * 1000
    readonly property real hours: 60 * minutes

    // ---- what a case is built from; each call adds a step, and steps run one after another ----

    function step(fn, until) {
        t.queue.push({ fn: fn, until: until ?? null });
    }

    // Shell commands, with STATE, CTL, SYS, RESULT, MARKER and CONFIG set. Run before start()
    // to change what the service finds, or later to play the part of a script or another
    // process. A function is asked for its commands when its turn comes.
    function sh(script) {
        t.queue.push({ sh: script });
    }

    // The next step does not wait for this one to settle, so it lands while a check is in flight.
    function meanwhile(fn) {
        t.queue.push({ fn: fn, until: null, nowait: true });
    }

    // Builds the service. Nothing has touched the singleton before this.
    function start(options) {
        const o = options ?? {};
        t.step(() => {
            Directories.autoUpdateEntry = t.sys + "/entry";
            Directories.autoUpdateMarkerDir = t.sys + "/markers";
            if (o.now !== undefined)
                t.now = t.time(o.now);
            AutoUpdate.nowFn = () => t.now;
            AutoUpdate.locked = o.locked ?? false;
            AutoUpdate.fullscreen = o.fullscreen ?? false;
            AutoUpdate.gameMode = o.gameMode ?? false;
            AutoUpdate.online = o.online ?? true;
            AutoUpdate.batteryLow = o.batteryLow ?? false;
            AutoUpdate.releaseFn = () => t.release;
            AutoUpdate.bootIdPath = t.sys + "/boot_id";
            AutoUpdate.detach = command => t.spawn(command);
            AutoUpdate.main = o.main ?? true;
            t.booted = true;
        }, () => (o.main ?? true) ? AutoUpdate.ready : AutoUpdate.probedOnce);
    }

    function at(spec) {
        t.step(() => t.now = t.time(spec));
    }

    // Sets the clock when a time is given, then one tick.
    function tick(spec) {
        t.step(() => {
            if (spec !== undefined)
                t.now = t.time(spec);
            AutoUpdate.tick();
        });
    }

    // Ticks from one time to another (both included), a minute apart unless told otherwise.
    function ticks(from, to, stepMinutes) {
        const end = t.time(to);
        for (let at = t.time(from); at <= end; at += (stepMinutes ?? 1) * t.minutes)
            t.tick(at);
    }

    // Time passes with the computer awake, then one tick. The clock is only noted on the way,
    // as the shell's minute handler does, so the jump is not taken for a sleep.
    function awake(spec) {
        t.step(() => {
            const target = t.time(spec);
            while (t.now + 2 * t.minutes < target) {
                t.now += 2 * t.minutes;
                AutoUpdate.noteClock(t.now);
            }
            t.now = target;
            AutoUpdate.tick();
        });
    }

    // What auto-update-result.sh leaves when a run ends, for the run on record unless a tag is given.
    function result(fields) {
        t.sh(() => {
            const f = Object.assign({
                tag: String(t.state().runSlot ?? 0),
                rc: 0,
                started: Math.floor(t.now / 1000) - 600,
                ended: Math.floor(t.now / 1000),
                boot: "boot-1",
                entry: 1,
                helper: 1,
                reboot: "0",
                bootbroken: "",
                packages: 0,
                relogin: 0
            }, fields ?? {});
            let lines = "";
            for (const name of ["tag", "rc", "started", "ended", "boot", "entry", "helper", "reboot", "bootbroken", "packages", "relogin"])
                lines += `${name}=${f[name]}\n`;
            return `printf '${lines}' > "$RESULT.tmp" && mv "$RESULT.tmp" "$RESULT"`;
        });
    }

    // The run's own files once it is over.
    function endRun() {
        t.sh('rm -f "$CTL/live" "$STATE/update.pid"');
    }

    function set(values) {
        t.step(() => {
            for (const name in values) {
                if (name === "release")
                    t.release = values[name];
                else
                    AutoUpdate[name] = values[name];
            }
        });
    }

    function run(fn) {
        t.step(fn);
    }

    function check(fn) {
        t.step(fn);
    }

    // ---- what a check can ask ----

    function fail(message) {
        t.failures += 1;
        t.log(`FAIL ${t.caseName}: ${message}`);
    }

    function eq(actual, expected, what) {
        t.checks += 1;
        const a = JSON.stringify(actual);
        const e = JSON.stringify(expected);
        if (a !== e)
            t.fail(`${what}: got ${a}, expected ${e}`);
    }

    function ok(condition, what) {
        t.checks += 1;
        if (!condition)
            t.fail(what);
    }

    function read(path) {
        const view = reader.createObject(t, { path: path });
        const text = view.text();
        view.destroy();
        return text;
    }

    function exists(path) {
        const view = reader.createObject(t, { path: path });
        view.text();
        const there = view.loaded;
        view.destroy();
        return there;
    }

    // The record as it is on disk.
    function state() {
        const text = t.read(t.statePath);
        if (text.trim() === "")
            return {};
        try {
            return JSON.parse(text);
        } catch (e) {
            t.fail("the record on disk is not JSON: " + text);
            return {};
        }
    }

    function stateWritten() {
        return t.exists(t.statePath);
    }

    // The record as it was on disk at the moment the service last sent a notice ("notify")
    // or started the launcher ("launch"). Taken from in here, as it asks: a stand-in only
    // runs a moment later, by when a record written too late would be there as well.
    property var recordAt: ({})

    function stateAt(name) {
        if (t.recordAt[name] === undefined) {
            t.fail(`the service has not asked for ${name}`);
            return {};
        }
        return t.recordAt[name];
    }

    Connections {
        target: t.booted ? AutoUpdate : null
        function onLaunchingChanged() {
            if (AutoUpdate.launching)
                t.recordAt["launch"] = t.stateWritten() ? t.state() : {};
        }
    }

    // Every call a stand-in recorded: one list of arguments per call.
    function calls(name) {
        const lines = t.read(`${t.ctl}/${name}.log`).split("\n");
        let found = [];
        for (let i = 0; i < lines.length; i++) {
            if (lines[i] === "")
                continue;
            const fields = lines[i].split("\x1f");
            fields.pop();
            found.push(fields);
        }
        return found;
    }

    // The calls recorded since this was last asked (or since this process started).
    function fresh(name) {
        const all = t.calls(name);
        const from = t.cursors[name] ?? 0;
        t.cursors[name] = all.length;
        return all.slice(from);
    }

    // New notices, apart from requests to close one.
    function notices() {
        return t.fresh("notify").filter(call => call[0] !== "--close");
    }

    function closes() {
        return t.calls("notify").filter(call => call[0] === "--close").length;
    }

    // Nothing new was sent, closed or launched.
    function quietSince(what) {
        t.eq(t.fresh("notify"), [], `${what}: no notice sent or closed`);
        t.eq(t.fresh("launch"), [], `${what}: nothing launched`);
    }

    // ---- running the steps ----

    function spawn(command) {
        if (String(command[1]).endsWith("/auto-update-notify.sh") && command[2] !== "--close")
            t.recordAt["notify"] = t.stateWritten() ? t.state() : {};
        t.detached += 1;
        const process = detachedProcess.createObject(t, { command: command });
        process.exited.connect(() => {
            t.detached -= 1;
            process.destroy();
        });
        process.running = true;
    }

    Component {
        id: detachedProcess
        Process {}
    }

    Component {
        id: reader
        FileView {
            blockLoading: true
            printErrors: false
        }
    }

    Process {
        id: shell
        environment: ({
            "STATE": t.stateDir,
            "CTL": t.ctl,
            "SYS": t.sys,
            "RESULT": t.resultPath,
            "MARKER": t.markerPath,
            "CONFIG": Quickshell.env("XDG_CONFIG_HOME")
        })
        stderr: StdioCollector {
            onStreamFinished: if (text.trim() !== "") t.fail("a step's commands said: " + text.trim())
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                t.fail(`a step's commands exited ${exitCode}: ${shell.command[2]}`);
            t.settle();
        }
    }

    function next() {
        if (t.queue.length === 0) {
            t.finish();
            return;
        }
        const step = t.queue.shift();
        if (step.sh !== undefined) {
            shell.command = ["bash", "-c", "set -e\n" + (typeof step.sh === "function" ? step.sh() : step.sh)];
            shell.running = true;
            return;
        }
        try {
            step.fn();
        } catch (e) {
            t.fail("a step threw: " + e + (e.stack ? "\n" + e.stack : ""));
        }
        if (step.nowait) {
            hurry.start();
            return;
        }
        t.until = step.until;
        t.settle();
    }

    Timer {
        id: hurry
        interval: 150
        onTriggered: t.next()
    }

    // Still for a moment: nothing of the service's in flight, nothing it started still
    // running, and time for a file watch to have asked for one more tick.
    function settle() {
        t.quiet = 0;
        settling.start();
    }

    Timer {
        id: settling
        interval: 20
        repeat: true
        onTriggered: {
            const idle = t.detached === 0 && !shell.running && (!t.booted || !AutoUpdate.busy)
                && (t.until === null || t.until());
            t.quiet = idle ? t.quiet + 1 : 0;
            if (t.quiet < 6)
                return;
            settling.stop();
            t.until = null;
            t.next();
        }
    }

    function finish() {
        if (t.finished)
            return;
        t.finished = true;
        t.log(`DONE ${t.caseName} phase=${t.phase} checks=${t.checks} failures=${t.failures}`);
        leaving.start();
    }

    // Quitting only takes once the shell has finished loading.
    Timer {
        id: leaving
        interval: 1
        onTriggered: Qt.quit()
    }

    Timer {
        interval: 45000
        running: true
        onTriggered: {
            t.fail(`timed out with ${t.queue.length} steps left`);
            t.finish();
        }
    }

    Component.onCompleted: {
        if (t.caseName === "") {
            for (const name in Cases.cases)
                t.log(`CASE ${Cases.cases[name].length} ${name}`);
            for (const zone in ScheduleCases.groups)
                t.log(`ZONE ${zone}`);
            leaving.start();
            return;
        }
        if (t.caseName === "schedule") {
            // The slot arithmetic, in the engine the shell runs it in. The zone comes from TZ.
            const zone = Quickshell.env("TZ");
            const group = ScheduleCases.groups[zone] ?? [];
            t.ok(ScheduleCases.zoneInEffect(zone), `dates are in ${zone}`);
            for (let i = 0; i < group.length; i++) {
                try {
                    group[i].run(Schedule, (condition, what) => t.ok(condition, `${group[i].name}: ${what}`));
                } catch (e) {
                    t.fail(`${group[i].name} threw: ${e}`);
                }
            }
            t.ok(group.length > 0, `there are schedule tests for the zone ${zone}`);
            t.finish();
            return;
        }
        const phases = Cases.cases[t.caseName];
        if (phases === undefined || phases[t.phase] === undefined) {
            t.fail("no such case or phase");
            t.finish();
            return;
        }
        // Calls an earlier phase recorded are not this one's.
        for (const name of ["notify", "launch", "precheck", "qs"])
            t.cursors[name] = t.calls(name).length;
        phases[t.phase](t);
        t.next();
    }
}
