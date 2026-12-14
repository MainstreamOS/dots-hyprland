import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.functions

// Runs one case of the Automatic updates section's tests against the real Update page, in a
// process that is not the main shell, as Settings is. auto-update-settings.test.py starts it,
// one Quickshell per case, and lays out what each case finds on disk: the entry script, the
// marker, the service's record and the exit codes the stand-ins give. A case is a list of
// steps: wait for something, then look or act. Checks are printed as "TEST ..." lines.
ShellRoot {
    id: t

    readonly property string caseName: Quickshell.env("PAGE_CASE") || ""
    readonly property string ctl: Quickshell.env("PAGE_CTL") || ""
    readonly property string sys: Quickshell.env("PAGE_SYS") || ""
    readonly property string shots: Quickshell.env("PAGE_SHOTS") || ""
    readonly property string recordPath: Quickshell.env("HOME") + "/.local/state/mainstream/auto-update.json"
    readonly property var page: loader.item
    property var section: null
    property var toggle: null
    // What the switch showed after it was clicked, in order.
    property var shown: []
    property bool watching: false

    readonly property string adminsLine: "Only administrators can turn on automatic updates."
    readonly property string notYetLine: "Automatic updates arrive with the next update. Press Start update to get them."
    readonly property string onFailed: "Couldn't turn on automatic updates. Nothing was changed."
    readonly property string offFailed: "Couldn't turn off automatic updates. Try again."
    readonly property string consentStart: "Mainstream asks for your password once"
    readonly property string whenBusyStart: "If your PC is off or busy at that time"

    property var steps: []
    property int at: 0
    property double since: 0
    property int checks: 0
    property int failures: 0
    property bool finished: false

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

    function eq(actual, expected, what) {
        const a = JSON.stringify(actual);
        const e = JSON.stringify(expected);
        t.check(a === e, `${what}: got ${a}, expected ${e}`);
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

    function all(item, wanted, found) {
        const list = found ?? [];
        if (!item)
            return list;
        if (wanted(item))
            list.push(item);
        const kids = [];
        for (let i = 0; i < (item.children || []).length; i++)
            kids.push(item.children[i]);
        if (item.contentItem && kids.indexOf(item.contentItem) === -1)
            kids.push(item.contentItem);
        for (const kid of kids)
            t.all(kid, wanted, list);
        return list;
    }

    // ---- the section's parts ----

    function textItem(text) {
        return t.find(t.section, item => item.text === text && item.wrapMode !== undefined);
    }

    function textStarting(start) {
        return t.find(t.section, item => typeof item.text === "string" && item.text.startsWith(start) && item.wrapMode !== undefined);
    }

    function showing(text) {
        return t.all(t.section, item => item.text === text && item.wrapMode !== undefined).some(item => item.visible);
    }

    // The row a label sits in.
    function row(label) {
        return t.textItem(label)?.parent ?? null;
    }

    function button(label) {
        return t.find(t.section, item => item.mainText === label);
    }

    // The row whose first line is the service's sentence or the next update.
    function statusRow() {
        const first = t.find(t.section, item => item.visible && typeof item.text === "string" && item.wrapMode !== undefined
            && ((AutoUpdate.sentence !== "" && item.text === AutoUpdate.sentence) || item.text.startsWith("Next update:")));
        return first?.parent?.parent ?? null;
    }

    // The lines the status row shows, then the choices under it while they are there.
    function statusLines() {
        const lines = root => t.all(root, item => item.visible && typeof item.text === "string" && item.wrapMode !== undefined
            && item.font?.family !== Appearance.font.family.iconMaterial).map(item => item.text);
        const choices = t.button("Update now").parent;
        return lines(t.statusRow()).concat(choices.visible ? lines(choices) : []);
    }

    function combo() {
        return t.find(t.section, item => item.textRole === "displayName" && item.popup !== undefined);
    }

    function comboNames() {
        return t.combo().model.map(choice => choice.displayName);
    }

    function choice(label) {
        return t.find(t.section, item => item.buttonText === label);
    }

    function timeField() {
        return t.find(t.section, item => item.meridiem !== undefined && item.edited !== undefined);
    }

    function spins() {
        return t.all(t.timeField(), item => item.stepSize !== undefined && item.suffix !== undefined && item.textFromValue !== undefined
            && item.icon !== undefined);
    }

    // Rows 3 to 7: dimmed together, by hand where the widget does not dim itself.
    function scheduleRows() {
        return {
            "How often": t.row("How often"),
            "Update on": t.combo().parent,
            "Time": t.row("Time"),
            "caption": t.textStarting(t.whenBusyStart),
            "status": t.statusRow()
        };
    }

    function checkDimmed(dimmed, when) {
        const rows = t.scheduleRows();
        for (const name in rows) {
            const item = rows[name];
            t.check(item !== null, `${when}: the ${name} row was not found`);
            if (!item)
                continue;
            t.eq(item.enabled, !dimmed, `${when}: the ${name} row is enabled`);
            t.eq(item.opacity, dimmed ? 0.5 : 1, `${when}: the ${name} row's opacity`);
            t.check(item.visible, `${when}: the ${name} row is hidden`);
        }
    }

    function nextLine() {
        const next = AutoUpdate.nextSlot;
        const when = next - AutoUpdate.clockNow > 6 * 24 * 3600 * 1000 ? AutoUpdate.dateText(next) : AutoUpdate.dayText(next);
        return `Next update: ${when} at ${AutoUpdate.timeText(next)}`;
    }

    // ---- acting ----

    function click() {
        t.check(t.toggle.enabled, "the switch could not be clicked");
        t.watching = true;
        t.toggle.clicked();
        t.check(t.section.problem === "", "the last message was left under the switch after a click");
    }

    function settled() {
        return !t.section.switching && t.toggle.enabled !== false && !AutoUpdate.busy;
    }

    function writeRecord(fields) {
        Quickshell.execDetached(["bash", "-c", 'printf "%s" "$1" > "$0.tmp" && mv "$0.tmp" "$0"', t.recordPath, JSON.stringify(fields)]);
    }

    function shoot(name) {
        if (t.shots === "")
            return;
        Quickshell.execDetached(["mkdir", "-p", t.shots]);
        t.section.grabToImage(result => {
            const path = `${t.shots}/${name}.png`;
            // The section alone has no background; Settings draws it on this color.
            t.log(`NOTE shot ${path} ${result.saveToFile(path) ? "saved" : "not saved"} background ${Appearance.m3colors.m3background}`);
        });
    }

    // ---- steps ----

    function wait(what, test, seconds) {
        return { what: what, test: test, limit: (seconds || 10) * 1000 };
    }

    function pause(ms) {
        return { what: `pause ${ms}`, pause: ms };
    }

    function then(action) {
        return { what: "act", action: action };
    }

    readonly property var loaded: [
        wait("the page and the service to load", () => t.page !== null && AutoUpdate.probedOnce && Config.ready),
        pause(800),
        then(() => {
            t.section = t.find(t.page, item => item.objectName === "automaticUpdatesSection");
            t.check(t.section !== null, "the section was not found by its objectName");
            t.toggle = t.find(t.section, item => item.buttonIcon !== undefined && item.text === "Update automatically");
            t.check(t.toggle !== null, "the switch was not found");
            t.check(t.section.title === "Automatic updates", "the section's title");
            t.check(t.textStarting(t.consentStart)?.visible === true, "the consent caption is not shown");
        })
    ]

    // One click on the switch, then everything settled again.
    function clickAndSettle() {
        return [
            then(() => t.click()),
            wait("the switch to be held while its helper runs", () => !t.toggle.enabled, 2),
            wait("the switch's helper to finish", () => t.settled()),
            pause(400),
            wait("the re-read", () => t.settled())
        ];
    }

    // A failed turn-on leaves this line under a switch that is off again.
    function refusedOn(expected) {
        return t.clickAndSettle().concat([
            then(() => {
                t.eq(t.section.problem, expected, "the line under the switch");
                t.check(t.showing(expected), "the line is not shown");
                t.check(!t.toggle.checked, `the switch stayed on after "${expected}"`);
                t.check(!AutoUpdate.enabled, "automatic updates read as on");
                t.checkDimmed(true, `after "${expected}"`);
            })
        ]);
    }

    readonly property var cases: ({
        // Before the update that brings the scripts: everything dimmed, the switch too, and why.
        "unavailable": () => t.loaded.concat([
            then(() => {
                t.check(!AutoUpdate.available, "the feature reads as available");
                t.check(t.textItem(t.notYetLine) !== null && t.find(t.section, item => item.text === t.notYetLine && item.materialIcon !== undefined)?.visible === true,
                    "the line saying it arrives with the next update is not shown");
                t.check(t.find(t.section, item => item.text === t.adminsLine && item.materialIcon !== undefined)?.visible === false,
                    "the administrators line is shown on a system without the feature");
                t.check(!t.toggle.enabled, "the switch can be used without the feature");
                t.check(!t.toggle.checked, "the switch is on");
                t.eq(t.textStarting(t.consentStart).opacity, 0.5, "the consent caption's opacity");
                t.checkDimmed(true, "unavailable");
            })
        ]),

        // A standard account sees the switch dimmed and the reason above it.
        "standard": () => t.loaded.concat([
            then(() => {
                t.check(AutoUpdate.available && !AutoUpdate.admin, "expected an available feature and a standard account");
                t.check(t.find(t.section, item => item.text === t.adminsLine && item.materialIcon !== undefined)?.visible === true,
                    "the administrators line is not shown");
                t.check(t.find(t.section, item => item.text === t.notYetLine && item.materialIcon !== undefined)?.visible === false,
                    "the line saying it arrives with the next update is shown");
                t.check(!t.toggle.enabled, "a standard account can use the switch");
                t.checkDimmed(true, "standard account");
            })
        ]),

        // Off: the rows are dimmed and the switch still works. On goes through pkexec, the
        // switch stays on through it, and the rows light up.
        "turn-on": () => t.loaded.concat([
            then(() => {
                t.check(AutoUpdate.available && AutoUpdate.admin && !AutoUpdate.enabled, "expected the feature off");
                t.check(t.toggle.enabled && !t.toggle.checked, "the switch is not usable and off");
                t.check(t.find(t.section, item => item.materialIcon !== undefined && item.visible) === null, "a notice is shown above the switch");
                t.checkDimmed(true, "off");
                const chosen = t.choice("Twice a week");
                t.check(!chosen.enabled && Qt.colorEqual(chosen.color, chosen.colBackgroundToggled), "the chosen frequency is not marked while dimmed");
                t.eq(t.statusLines(), [t.nextLine()], "the status row while off");
                t.shoot("automatic-updates-off");
            }),
            pause(800),
            then(() => t.click()),
            wait("the switch to be held while its helper runs", () => !t.toggle.enabled, 2),
            wait("the switch's helper to finish", () => t.settled()),
            pause(1500),
            then(() => {
                t.check(AutoUpdate.enabled, "automatic updates do not read as on");
                t.check(t.toggle.checked, "the switch is off");
                // On from the click on, without sliding back to off while the marker is re-read.
                t.eq(t.shown, [true], "what the switch showed after the click");
                t.eq(t.section.problem, "", "a message after a good turn-on");
                t.checkDimmed(false, "on");
                t.eq(t.statusLines(), [t.nextLine()], "the status row when on");
            })
        ]),

        // Each refusal and failure has its line, the switch goes back to off, and the next click clears it.
        "turn-on-refused": () => t.loaded
            .concat(t.refusedOn("The change was not made: authentication was canceled."))
            .concat(t.refusedOn("The change was not made: authentication failed."))
            .concat(t.refusedOn(t.adminsLine))
            .concat(t.refusedOn(t.onFailed))
            .concat(t.refusedOn(t.onFailed))
            .concat(t.refusedOn(t.onFailed)),

        "turn-off": () => t.loaded.concat([
            then(() => {
                t.check(AutoUpdate.enabled && t.toggle.checked, "expected the feature on");
                t.checkDimmed(false, "on");
            })
        ]).concat(t.clickAndSettle()).concat([
            then(() => {
                t.check(!AutoUpdate.enabled && !t.toggle.checked, "still on");
                t.eq(t.section.problem, "", "a message after a good turn-off");
                t.checkDimmed(true, "turned off");
            })
        ]),

        "turn-off-fallback": () => t.loaded.concat(t.clickAndSettle()).concat([
            then(() => {
                t.check(!AutoUpdate.enabled && !t.toggle.checked, "still on");
                t.eq(t.section.problem, "", "a message after a good turn-off");
            })
        ]),

        "turn-off-fails": () => t.loaded.concat(t.clickAndSettle()).concat([
            then(() => {
                t.eq(t.section.problem, t.offFailed, "the line under the switch");
                t.check(t.showing(t.offFailed), "the line is not shown");
                t.check(AutoUpdate.enabled && t.toggle.checked, "the switch went off though nothing was turned off");
                t.checkDimmed(false, "still on");
            })
        ]).concat(t.clickAndSettle()).concat([
            then(() => t.eq(t.section.problem, "The change was not made: authentication was canceled.", "the line under the switch"))
        ]),

        // How often and the day list each other; the choices land in the config.
        "choices": () => t.loaded.concat([
            then(() => {
                const locale = Qt.locale();
                t.eq(locale.firstDayOfWeek, 1, "the test locale's first weekday");
                t.eq(t.comboNames(), ["Monday and Thursday", "Tuesday and Friday", "Wednesday and Saturday", "Thursday and Sunday",
                    "Friday and Monday", "Saturday and Tuesday", "Sunday and Wednesday"], "the pairs, twice a week");
                t.eq(t.combo().currentText, "Monday and Thursday", "the pair shown for the default");
                t.check(t.choice("Twice a week").toggled && !t.choice("Once a week").toggled, "the frequency shown for the default");
                t.choice("Once a week").clicked();
            }),
            then(() => {
                t.eq(Config.options.updates.automatic.frequency, "once", "the frequency saved");
                t.check(t.choice("Once a week").toggled, "Once a week is not shown as chosen");
                const locale = Qt.locale();
                let days = [];
                for (let i = 0; i < 7; i++)
                    days.push(locale.standaloneDayName((locale.firstDayOfWeek + i) % 7, Locale.LongFormat));
                t.eq(t.comboNames(), days, "the days, once a week");
                t.eq(days[0], "Monday", "the first day in the test locale");
                t.eq(t.combo().currentText, "Monday", "the day shown");
                t.combo().activated(4);
            }),
            then(() => {
                t.eq(Config.options.updates.automatic.day, 5, "the day saved for Friday");
                t.eq(t.combo().currentText, "Friday", "the day shown after choosing Friday");
                t.choice("Twice a week").clicked();
            }),
            then(() => {
                t.eq(Config.options.updates.automatic.frequency, "twice", "the frequency saved");
                t.eq(t.combo().currentText, "Friday and Monday", "the pair shown for Friday");
                const boxes = t.spins();
                t.eq(boxes.length, 2, "the time's hour and minute boxes");
                boxes[0].value = 7;
            }),
            then(() => {
                t.eq(Config.options.updates.automatic.time, "07:00", "the hour saved");
                t.spins()[1].value = 30;
            }),
            then(() => t.eq(Config.options.updates.automatic.time, "07:30", "the minutes saved")),
            pause(1200),
            then(() => {
                const next = new Date(AutoUpdate.nextSlot);
                t.check([5, 1].indexOf(next.getDay()) !== -1, `the next update falls on ${next}`);
                t.eq([next.getHours(), next.getMinutes()], [7, 30], "the next update's time");
                t.eq(t.statusLines(), [t.nextLine()], "the status row");
            })
        ]),

        // Once the system keeps the schedule, the rows show its copy, and a change goes through
        // auto-update-setup and its password: a few quick edits ask once, for the last value.
        "choices-root": () => t.loaded.concat([
            wait("the system's schedule to be read", () => AutoUpdate.rootSchedule !== null),
            then(() => {
                t.check(t.section.planNeedsPassword, "the rows do not ask for the password");
                t.eq([AutoUpdate.plan.frequency, AutoUpdate.plan.day, AutoUpdate.plan.time], ["twice", 2, "04:00"], "the system's schedule");
                t.eq(t.combo().currentText, "Tuesday and Friday", "the pair shown is the system's");
                t.choice("Once a week").clicked();
            }),
            then(() => {
                t.check(t.choice("Once a week").toggled, "the choice is not shown while its password is asked for");
                t.eq(Config.options.updates.automatic.frequency, "twice", "the config before the system took it");
            }),
            wait("the change to reach the system and be read back", () => t.section.pendingPlan === null && AutoUpdate.plan.frequency === "once", 8),
            then(() => {
                t.eq(Config.options.updates.automatic.frequency, "once", "the config once the system took it");
                t.eq(t.section.problem, "", "a message after a change that went through");
                t.spins()[0].value = 7;
            }),
            pause(300),
            then(() => { t.spins()[0].value = 8; }),
            wait("the hour to reach the system", () => t.section.pendingPlan === null && AutoUpdate.plan.time === "08:00", 8),
            then(() => {
                t.eq(Config.options.updates.automatic.time, "08:00", "the hour in the config");
                const next = new Date(AutoUpdate.nextSlot);
                t.eq([next.getDay(), next.getHours()], [2, 8], "the next update follows the system's schedule");
            })
        ]),

        // A change the password was not given for goes back to the system's schedule.
        "choices-root-refused": () => t.loaded.concat([
            wait("the system's schedule to be read", () => AutoUpdate.rootSchedule !== null),
            then(() => t.choice("Once a week").clicked()),
            wait("the refusal", () => t.section.problem !== "" && t.section.pendingPlan === null, 8),
            then(() => {
                t.eq(t.section.problem, "The change was not made: authentication was canceled.", "the line under the switch");
                t.check(t.choice("Twice a week").toggled && !t.choice("Once a week").toggled, "the rows went back");
                t.eq([Config.options.updates.automatic.frequency, AutoUpdate.plan.frequency], ["twice", "twice"], "nothing changed");
                t.check(t.toggle.checked, "the switch went off");
            })
        ]),

        // Idle: when the next one is, and how the last one went.
        "status-idle": () => t.loaded.concat([
            then(() => {
                t.eq(AutoUpdate.indicator, "", "the service's state");
                t.eq(t.statusLines(), [t.nextLine(), `Last checked: ${AutoUpdate.dateText(AutoUpdate.lastAt)}. No updates available.`],
                    "the status row after a check that found nothing");
                t.check(!t.button("Update now").visible && !t.button("Skip this one").visible, "buttons shown with nothing pending");
                t.writeRecord({ lastAt: 1765500000000, lastOutcome: "ok", lastAcknowledged: true });
            }),
            wait("the record to be read again", () => AutoUpdate.lastOutcome === "ok"),
            then(() => t.eq(t.statusLines(), [t.nextLine(), `Last automatic update: ${AutoUpdate.dateText(1765500000000)}`, "Mainstream is up to date"],
                "the status row after an update")),
            then(() => t.writeRecord({ lastAt: 1765500000000, lastOutcome: "stopped", lastAcknowledged: true })),
            wait("the record to be read again", () => AutoUpdate.lastOutcome === "stopped"),
            then(() => t.eq(t.statusLines(), [t.nextLine(), `Last automatic update: ${AutoUpdate.dateText(1765500000000)}`],
                "the status row after an update that was stopped"))
        ]),

        // Pending: the service's sentence and the two buttons, which ask the main shell.
        "status-pending": () => t.loaded.concat([
            then(() => {
                t.eq(AutoUpdate.indicator, "pending", "the service's state");
                const sentence = `Mainstream will update at ${AutoUpdate.timeText(AutoUpdate.startAt)}`;
                t.eq(AutoUpdate.sentence, sentence, "the service's sentence");
                t.eq(t.statusLines(), [sentence, "Update now", "Update in 3 hours", "Skip this one"], "the status row");
                t.checkDimmed(false, "pending");
                t.shoot("automatic-updates-pending");
            }),
            pause(800),
            then(() => t.button("Update now").clicked()),
            then(() => t.button("Skip this one").clicked()),
            then(() => t.button("Update in 3 hours").clicked()),
            then(() => t.writeRecord({ scheduleKey: "twice|1|12:00", pendingSlot: AutoUpdate.pendingSlot, pendingSince: AutoUpdate.pendingSlot - 3600000,
                firstNoticeAt: AutoUpdate.pendingSlot - 3600000, noticeAt: 0, startAt: AutoUpdate.pendingSlot, waitReason: "battery" })),
            wait("the record to be read again", () => AutoUpdate.indicator === "waiting"),
            then(() => t.eq(t.statusLines(), ["Waiting for your PC to be plugged in or charged past 50%.", "Update now", "Update in 3 hours", "Skip this one"],
                "the status row while waiting")),
            // As the main shell writes it: every field, so none is left over from the last read.
            then(() => t.writeRecord({ scheduleKey: "twice|1|12:00", handledSlot: AutoUpdate.pendingSlot, pendingSlot: 0, pendingSince: 0,
                firstNoticeAt: 0, noticeAt: 0, startAt: 0, waitReason: "" })),
            wait("the record to be read again", () => AutoUpdate.indicator === ""),
            then(() => {
                t.eq(t.statusLines(), [t.nextLine()], "the status row once the slot was let go");
                t.check(!t.button("Update now").visible, "Update now is shown with nothing pending");
            }),
            pause(1500)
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
                    t.check(false, `gave up waiting for ${step.what}; the service says indicator="${AutoUpdate.indicator}" `
                        + `waitReason="${AutoUpdate.waitReason}" pendingSlot=${AutoUpdate.pendingSlot} lastOutcome="${AutoUpdate.lastOutcome}" `
                        + `enabled=${AutoUpdate.enabled} busy=${AutoUpdate.busy}`);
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
                // One action per pass, so what it set off is seen by the next step.
                t.at += 1;
                t.since = 0;
                return;
            }
            t.at += 1;
            t.since = 0;
        }
        t.finish();
    }

    Component.onCompleted: {
        // Before anything builds the service: the entry script and the marker live under the case's own folder.
        Directories.autoUpdateEntry = t.sys + "/entry";
        Directories.autoUpdateMarkerDir = t.sys + "/markers";
        const make = t.cases[t.caseName];
        if (!make) {
            t.log(`FAIL: no case named "${t.caseName}"`);
            t.finish();
            return;
        }
        t.steps = make();
        loader.active = true;
    }

    Connections {
        target: t.toggle
        enabled: t.watching
        function onCheckedChanged() {
            t.shown = t.shown.concat([t.toggle.checked]);
        }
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

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 1400
        Loader {
            id: loader
            active: false
            anchors.fill: parent
            source: "modules/settings/UpdateConfig.qml"
        }
    }
}
