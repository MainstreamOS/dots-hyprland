import QtQuick
import Quickshell
import Quickshell.Io
import qs.services.settings

// Runs one case of the Update page's process-side tests against the real page.
// auto-update-page.test.py starts it, one Quickshell per case, and lays out what
// each case finds on disk. A case is a list of steps: wait for something, then
// look or act. Checks are printed as "TEST ..." lines for the test to read.
ShellRoot {
    id: t

    readonly property string caseName: Quickshell.env("PAGE_CASE") || ""
    readonly property string ctl: Quickshell.env("PAGE_CTL") || ""
    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/mainstream"
    readonly property string refusal: "Another update was already running, so this one did not start."
    readonly property string done: "Update completed successfully."
    readonly property var page: loader.item
    property var passwordBox: null

    property var steps: []
    property int at: 0
    property double since: 0
    property int checks: 0
    property int failures: 0
    property bool finished: false
    // Whether the shell's record of the last automatic update was there when the page was built.
    property bool recordAtLoad: false
    // The start a case makes the moment a run's pid file shows up, ahead of the page's own look.
    property bool startOnPid: false

    function log(text) {
        console.log("TEST " + text);
    }

    function check(ok, what) {
        t.checks += 1;
        if (!ok) {
            t.failures += 1;
            t.log(`FAIL: ${t.caseName}: ${what}`);
        }
    }

    function count(text, part) {
        return text.split(part).length - 1;
    }

    function find(item, wanted) {
        if (!item)
            return null;
        if (wanted(item))
            return item;
        const kids = [];
        for (let i = 0; i < (item.children || []).length; i++)
            kids.push(item.children[i]);
        if (item.contentItem && kids.indexOf(item.contentItem) === -1)
            kids.push(item.contentItem);
        for (const kid of kids) {
            const found = t.find(kid, wanted);
            if (found)
                return found;
        }
        return null;
    }

    function touch(name) {
        Quickshell.execDetached(["touch", `${t.ctl}/${name}`]);
    }

    function remove(name) {
        Quickshell.execDetached(["rm", "-f", `${t.ctl}/${name}`]);
    }

    // A run started by something other than this page, through the same launcher, printing
    // the line the automatic update's entry prints first.
    function startElsewhere() {
        Quickshell.execDetached(["bash", "-c", 'echo | bash "$0" "$1" bash "$2" auto >/dev/null 2>&1',
            Quickshell.shellPath("scripts/update/run-detached.sh"), t.stateDir, `${t.ctl}/fake-run.sh`]);
    }

    function startHere(password) {
        t.passwordBox.field.text = password;
        t.page.startUpdate();
    }

    function wait(what, test, seconds) {
        return { what: what, test: test, limit: (seconds || 10) * 1000 };
    }

    function pause(ms) {
        return { what: `pause ${ms}`, pause: ms };
    }

    function then(action) {
        return { what: "act", action: action };
    }

    readonly property var idle: [
        wait("the page to load", () => t.page !== null && t.page.markChecked),
        pause(1200),
        then(() => {
            t.passwordBox = t.find(t.page, item => item.field !== undefined && item.editable !== undefined);
            t.check(t.passwordBox !== null, "the password box was not found");
        })
    ]

    readonly property var cases: ({
        // The record is read after the page is up, so what it says still has to reach the page.
        "opened": () => t.idle.concat([
            then(() => {
                t.check(!t.recordAtLoad, "the record was there before the page");
                t.check(AutoUpdate.stateLoaded, "the record was never read");
            })
        ]),
        // Built anew with the record already read, and the shell yet to note the first telling.
        "opened-again": () => t.idle.concat([
            then(() => {
                t.remove("qs.log");
                loader.active = false;
            }),
            pause(500),
            then(() => loader.active = true),
            wait("the page to load again", () => t.page !== null && t.page.markChecked),
            pause(500),
            then(() => t.check(t.recordAtLoad, "the record was not there before the page"))
        ]),
        // The window coming forward again, with the page left as it was.
        "fronted": () => t.idle.concat([
            then(() => {
                t.remove("qs.log");
                other.visible = true;
                other.requestActivate();
            }),
            wait("the window to go behind", () => !loader.Window.active),
            pause(300),
            then(() => loader.Window.window.requestActivate()),
            wait("the window to come back", () => loader.Window.active),
            pause(500)
        ]),
        // The page is up and has nothing to tell when an automatic update fails.
        "failed-later": () => t.idle.concat([
            then(() => {
                t.check(AutoUpdate.stateLoaded && AutoUpdate.lastOutcome === "", "a failure was there already");
                // Anything told before now can't be about this failure.
                Quickshell.execDetached(["sh", "-c", 'grep -qs "autoUpdate acknowledge" "$1/qs.log" && touch "$1/told-early"; echo \'{"lastOutcome": "failed"}\' > "$0/auto-update.json"', t.stateDir, t.ctl]);
            }),
            wait("the page to see the failure", () => AutoUpdate.lastOutcome === "failed"),
            pause(500)
        ]),

        // Clear output asked for while a run is live, as it can be in the moment before the
        // page has turned to a run started elsewhere: the run's record stays.
        "clear-live": () => t.idle.concat([
            then(() => t.startElsewhere()),
            pause(600),
            then(() => t.page.clearOutput()),
            pause(500),
            then(() => t.touch("release")),
            wait("the run to end", () => !t.page.isRunning),
            then(() => t.check(t.count(t.page.outputText, t.done) === 1, "the result is missing: " + t.page.outputText))
        ]),
        // The page's own run: the password goes to sudo, the run is followed to its
        // end, and the watch on the pid file stays out of it.
        "start": () => t.idle.concat([
            then(() => {
                t.check(!t.page.isRunning && t.page.outputText === "", "an idle page was expected");
                t.check(!t.page.systemHalfPending && !t.page.reloginNeeded, "nothing was left over, yet the page says so");
                t.startHere("pw-123");
                // Lost if the page takes its own run for one started elsewhere and starts over.
                t.page.outputText = "the page's own run\n";
                t.check(t.page.isRunning, "Start did not start");
                t.check(t.passwordBox.field.text === "", "the password stayed in its box");
                t.check(!t.passwordBox.editable, "the password box stayed open during the run");
            }),
            wait("the run's first line", () => t.page.outputText.includes("fake update is running")),
            pause(1500),
            then(() => {
                t.check(t.page.isRunning, "the run was dropped");
                t.check(t.page.outputText.indexOf("the page's own run") === 0, "the page started over on its own run: " + t.page.outputText);
                t.check(t.count(t.page.outputText, "fake update is running") === 1, "the run's output was cleared or repeated: " + t.page.outputText);
                t.check(!t.page.outputText.includes(t.refusal), "the page's own run was taken for another");
                t.touch("release");
            }),
            wait("the run to end", () => !t.page.isRunning),
            pause(4000),
            then(() => {
                t.check(!t.page.isRunning, "the finished run came back");
                t.check(t.page.outputText.includes("fake update is over"), "the end of the run is missing");
                t.check(t.count(t.page.outputText, t.done) === 1, "the result is missing or repeated: " + t.page.outputText);
                t.check(t.count(t.page.outputText, "fake update is running") === 1, "the record was read twice");
                t.check(t.passwordBox.editable && t.passwordBox.field.text === "", "the password box did not reopen empty");
            })
        ]),

        // A run started elsewhere turns an idle page into its viewer, and again
        // for the next one.
        "flip": () => t.idle.concat([
            then(() => {
                t.check(!t.page.isRunning, "an idle page was expected");
                t.passwordBox.field.text = "half-typed";
                t.startElsewhere();
            }),
            wait("the page to turn to the run", () => t.page.isRunning),
            wait("the run's first line", () => t.page.outputText.includes("fake update is running")),
            then(() => {
                t.check(!t.page.outputText.includes("@@MAINSTREAM"), "a marker line was shown: " + t.page.outputText);
                t.check(!t.passwordBox.editable, "the password box stayed open during the run");
                t.check(t.passwordBox.field.text === "", "a typed password was left in the closed box");
                t.touch("release");
            }),
            wait("the run to end", () => !t.page.isRunning),
            pause(2000),
            then(() => {
                t.check(!t.page.isRunning, "the finished run came back");
                t.check(t.count(t.page.outputText, t.done) === 1, "the result is missing or repeated: " + t.page.outputText);
                t.remove("release");
            }),
            pause(300),
            then(() => t.startElsewhere()),
            wait("the page to turn to the second run", () => t.page.isRunning),
            wait("the second run's first line", () => t.page.outputText.includes("fake update is running")),
            then(() => {
                t.check(!t.page.outputText.includes(t.done), "the first run's result was left above the second run");
                t.touch("release");
            }),
            wait("the second run to end", () => !t.page.isRunning),
            pause(500),
            then(() => t.check(t.count(t.page.outputText, t.done) === 1, "the second result is missing or repeated"))
        ]),

        // A page that lost track of a run while still following its record, as
        // after a Stop that found nothing to stop, reads the run from the top again.
        "follow-again": () => t.idle.concat([
            then(() => t.startElsewhere()),
            wait("the page to turn to the run", () => t.page.isRunning),
            wait("the run's first line", () => t.page.outputText.includes("fake update is running")),
            then(() => {
                t.page.isRunning = false;
                t.page.watchRun();
            }),
            pause(1500),
            then(() => {
                t.check(t.page.isRunning, "the page did not turn back to the run");
                t.check(t.count(t.page.outputText, "fake update is running") === 1, "the run's record was not read again from the top: " + t.page.outputText);
                t.touch("release");
            }),
            wait("the run to end", () => !t.page.isRunning),
            pause(500),
            then(() => t.check(t.count(t.page.outputText, t.done) === 1, "the result is missing or repeated: " + t.page.outputText))
        ]),

        // The same from a page that shows a finished run asking for a restart:
        // the new run starts from a clean slate.
        "flip-record": () => t.idle.concat([
            then(() => {
                t.check(!t.page.isRunning && t.page.outputText.includes("an older run"), "the old record was not shown");
                t.check(t.page.awaitingReboot, "the old record's restart was not asked for");
                t.startElsewhere();
            }),
            wait("the page to turn to the run", () => t.page.isRunning),
            wait("the run's first line", () => t.page.outputText.includes("fake update is running")),
            then(() => {
                t.check(!t.page.outputText.includes("an older run"), "the old record was left above the run");
                t.check(!t.page.rebootRequired, "the old record's restart was carried into the run");
                t.touch("release");
            }),
            wait("the run to end", () => !t.page.isRunning),
            pause(500),
            then(() => t.check(t.count(t.page.outputText, t.done) === 1, "the result is missing or repeated"))
        ]),

        // The launcher finds the launch lock taken and nothing live to show.
        "refused": () => t.idle.concat([
            then(() => t.startHere("pw-456")),
            wait("the launcher's answer", () => !t.page.isRunning && t.page.outputText !== ""),
            pause(1200),
            then(() => {
                t.check(t.page.outputText === t.refusal, "the page says: " + t.page.outputText);
                t.check(!t.page.isRunning, "the page is running nothing, yet says it is");
                t.check(t.passwordBox.editable && t.passwordBox.field.text === "", "the password box did not reopen empty");
            })
        ]),

        // Start pressed in the moment between a run starting elsewhere and the
        // page noticing: the sentence, then that run under it.
        "refused-live": () => t.idle.concat([
            then(() => {
                t.startOnPid = true;
                t.startElsewhere();
            }),
            wait("the launcher's answer", () => t.page.outputText.includes(t.refusal)),
            wait("the page to turn to the run", () => t.page.isRunning && t.page.outputText.includes("fake update is running")),
            then(() => {
                t.check(!t.startOnPid, "Start was never pressed");
                t.check(t.page.outputText.indexOf(t.refusal) === 0, "the sentence is not above the run: " + t.page.outputText);
                t.check(!t.passwordBox.editable && t.passwordBox.field.text === "", "the password box is not as during a run");
                t.touch("release");
            }),
            wait("the run to end", () => !t.page.isRunning),
            pause(500),
            then(() => {
                t.check(t.count(t.page.outputText, t.refusal) === 1, "the sentence is gone or repeated");
                t.check(t.count(t.page.outputText, t.done) === 1, "the result is missing or repeated: " + t.page.outputText);
            })
        ]),

        // Restart is refused while the update helper runs under anyone, and
        // goes through once nothing is installing.
        "guard": () => t.idle.concat([
            then(() => {
                t.check(t.page.awaitingReboot, "the record's restart was not asked for");
                t.page.requestReboot();
            }),
            wait("the guard's refusal", () => t.page.outputText.includes("An update or package install is still running")),
            then(() => t.touch("unlock")),
            pause(1000),
            then(() => t.page.requestReboot()),
            pause(1500)
        ]),

        // What the last update left undone, from the shared check.
        "leftover": () => t.idle.concat([
            then(() => {
                t.check(t.page.systemHalfPending, "the unfinished system part was not found");
                t.check(t.page.reloginNeeded, "the note to log in again was not found");
            })
        ]),
        "leftover-none": () => t.idle.concat([
            then(() => {
                t.check(!t.page.systemHalfPending, "a finished update was taken for an unfinished one");
                t.check(!t.page.reloginNeeded, "a note to log in again was made up");
            })
        ])
    })

    function finish() {
        if (t.finished)
            return;
        t.finished = true;
        t.log(`DONE ${t.caseName} checks=${t.checks} failures=${t.failures}`);
        Qt.quit();
    }

    function advance() {
        if (t.finished)
            return;
        while (t.at < t.steps.length) {
            const step = t.steps[t.at];
            if (t.since === 0)
                t.since = Date.now();
            const waited = Date.now() - t.since;
            if (step.pause !== undefined) {
                if (waited < step.pause)
                    return;
            } else if (step.test !== undefined) {
                let ok = false;
                try {
                    ok = step.test();
                } catch (e) {
                    ok = false;
                }
                if (!ok) {
                    if (waited < step.limit)
                        return;
                    t.check(false, `gave up waiting for ${step.what}; the page says: ${t.page ? t.page.outputText : "(no page)"}`);
                    t.finish();
                    return;
                }
            } else {
                try {
                    step.action();
                } catch (e) {
                    t.check(false, `step ${t.at} threw: ${e}`);
                    t.finish();
                    return;
                }
            }
            t.at += 1;
            t.since = 0;
        }
        t.finish();
    }

    Component.onCompleted: {
        const make = t.cases[t.caseName];
        if (!make) {
            t.log(`FAIL: no case named "${t.caseName}"`);
            t.finish();
            return;
        }
        t.steps = make();
    }

    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: t.advance()
    }

    Timer {
        interval: 60000
        running: true
        onTriggered: {
            t.check(false, "the case did not finish in a minute");
            t.finish();
        }
    }

    FileView {
        path: t.stateDir + "/update.pid"
        watchChanges: true
        printErrors: false
        onFileChanged: {
            if (!t.startOnPid || !t.passwordBox)
                return;
            t.startOnPid = false;
            t.startHere("pw-789");
        }
    }

    Window {
        id: other
    }

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 900
        Loader {
            id: loader
            anchors.fill: parent
            source: "modules/settings/UpdateConfig.qml"
            onLoaded: t.recordAtLoad = AutoUpdate.stateLoaded
        }
    }
}
