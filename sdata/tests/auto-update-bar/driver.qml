import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.ii.bar as Bar
import qs.modules.ii.verticalBar as VBar

// Runs one case of the bar's automatic update tests against the real release indicator,
// the real service and, for the status icons, the real bar contents. The service runs as
// Settings runs it, so it only reads: each state comes from its record file and the facts
// script's stand-ins, and what it would ask of the main shell is written down here.
// auto-update-bar.test.py starts it, one Quickshell per case. Checks are printed as
// "TEST ..." lines for the test to read.
ShellRoot {
    id: t

    readonly property string caseName: Quickshell.env("AU_CASE") || ""
    readonly property string ctl: Quickshell.env("AU_CTL") || ""
    readonly property string sys: Quickshell.env("AU_SYS") || ""
    readonly property string shots: Quickshell.env("AU_SHOTS") || ""
    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/mainstream"

    // Monday 7 December 2026, 12:00: the slot every pending state is for.
    readonly property real slot: new Date(2026, 11, 7, 12, 0, 0, 0).getTime()
    readonly property string step: "Updating system packages"
    readonly property var release: [{ version: "5.0.0", date: "2026-12-01", kind: "feature", summary: "" }]

    readonly property var blank: ({
        scheduleKey: "", handledSlot: 0, pendingSlot: 0, pendingSince: 0, firstNoticeAt: 0, noticeAt: 0,
        startAt: 0, restartPredicted: false, finishing: false, waitReason: "", runStartedAt: 0, runSlot: 0,
        runBoot: "", runRelease: "", runSlowNoticed: false, lastLaunchAt: 0, lastAt: 0, lastOutcome: "",
        lastCode: 0, lastPackages: 0, lastRelease: "", lastAcknowledged: false, offMarkerAt: 0,
        bootBroken: false, pinNoticed: false, queuedNotice: ""
    })

    // What lays out each state, and what the bar should say for it.
    readonly property var states: ({
        "": { record: {} },
        "pending": {
            record: { pendingSlot: t.slot, pendingSince: t.slot - 3600000, firstNoticeAt: t.slot - 3600000,
                noticeAt: t.slot - 3600000, startAt: t.slot },
            icon: "schedule", label: () => "Updates at " + AutoUpdate.timeText(t.slot),
            sentence: () => "Mainstream will update at " + AutoUpdate.timeText(t.slot)
        },
        "waiting": {
            record: { pendingSlot: t.slot, pendingSince: t.slot - 3600000, firstNoticeAt: t.slot - 3600000,
                waitReason: "fullscreen" },
            icon: "hourglass_top", label: () => "Waiting to update",
            sentence: () => "Waiting for the fullscreen app to close."
        },
        "running": {
            record: {}, live: true,
            icon: "downloading", label: () => "Updating", sentence: () => "Updating Mainstream"
        },
        "done": {
            record: { lastOutcome: "ok", lastAt: t.slot },
            icon: "check_circle", label: () => "Updated", sentence: () => "Mainstream is up to date"
        },
        "restart": {
            record: {}, reboot: true,
            icon: "restart_alt", label: () => "Restart to finish", sentence: () => "Restart to finish updating"
        },
        "failed": {
            record: { lastOutcome: "failed", lastAt: t.slot },
            icon: "error", label: () => "Update didn't finish", sentence: () => "Mainstream couldn't finish updating"
        },
        "norestart": {
            record: { bootBroken: true },
            icon: "warning", label: () => "Don't restart yet", sentence: () => "Don't restart your PC yet"
        }
    })
    readonly property var order: ["pending", "waiting", "running", "done", "restart", "failed", "norestart"]

    property var steps: []
    property int at: 0
    property double since: 0
    property int checks: 0
    property int failures: 0
    property bool finished: false
    property bool booted: false
    // What the service passed on to the main shell, one argument list per call.
    property var forwarded: []
    property int grabsPending: 0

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

    // ---- finding things ----

    function kids(item) {
        let found = [];
        for (let i = 0; i < (item?.children?.length ?? 0); i++)
            found.push(item.children[i]);
        if (item?.contentItem && found.indexOf(item.contentItem) === -1)
            found.push(item.contentItem);
        return found;
    }

    function find(item, wanted) {
        if (!item)
            return null;
        if (wanted(item))
            return item;
        for (const kid of t.kids(item)) {
            const found = t.find(kid, wanted);
            if (found)
                return found;
        }
        return null;
    }

    function findAll(item, wanted, into) {
        let found = into ?? [];
        if (!item)
            return found;
        if (wanted(item))
            found.push(item);
        for (const kid of t.kids(item))
            t.findAll(kid, wanted, found);
        return found;
    }

    function typeOf(object) {
        return String(object).replace(/_QML.*$/, "").replace(/\(.*$/, "");
    }

    // The popups are loaders, not items, so they are among the indicator's resources.
    function popup(type) {
        const data = t.indicator?.data ?? [];
        for (let i = 0; i < data.length; i++)
            if (t.typeOf(data[i]) === type)
                return data[i];
        return null;
    }

    readonly property var indicator: indicatorLoader.item
    function chip() { return t.kids(t.indicator).find(item => item.clip === true) ?? null; }
    function mark() { return t.find(t.indicator, item => String(item.source ?? "").endsWith("mainstream-symbolic.svg")); }
    function chipIcon() { return t.find(t.chip(), item => item.iconSize !== undefined); }
    function chipText() { return t.find(t.chip(), item => item.iconSize === undefined && item.font?.features !== undefined && item.text !== undefined); }
    function buttons(popupType) {
        return t.findAll(t.popup(popupType)?.contentItem, item => item.mainText !== undefined);
    }
    function button(popupType, text) {
        return t.buttons(popupType).find(b => b.mainText === text) ?? null;
    }
    function shown(popupType) {
        return t.buttons(popupType).filter(b => b.visible).map(b => b.mainText);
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

    function sh(script) {
        return { what: "commands", sh: script };
    }

    // The record and the stand-ins' files for a state, then the service's look at them.
    function become(name, extra) {
        const s = t.states[name];
        const record = Object.assign({}, t.blank, s.record, extra ?? {});
        let script = `printf '%s' '${JSON.stringify(record)}' > "$STATE/auto-update.json.tmp"\n`
            + `mv "$STATE/auto-update.json.tmp" "$STATE/auto-update.json"\n`;
        script += s.live
            ? `printf '%s\\n' '═══════' '  ${t.step}' '═══════' 'working' > "$STATE/update.log"\n: > "$CTL/live"\necho "4242 1" > "$STATE/update.pid"\n`
            : `rm -f "$CTL/live" "$STATE/update.pid"\n`;
        script += s.reboot ? `touch "$STATE/update.reboot"\n` : `rm -f "$STATE/update.reboot"\n`;
        return [
            t.sh(script),
            t.then(() => AutoUpdate.tick()),
            t.wait(`the "${name}" state`, () => AutoUpdate.indicator === name && (!s.live || AutoUpdate.step === t.step)),
            // The width animation.
            t.pause(450)
        ];
    }

    // The pill with the indicator in it, unless told which item.
    function grab(name, item) {
        if (t.shots === "")
            return t.then(() => {});
        return t.then(() => {
            const target = item ? item() : pill;
            t.grabsPending += 1;
            const ok = target.grabToImage(result => {
                result.saveToFile(`${t.shots}/${name}.png`);
                t.grabsPending -= 1;
                t.log(`SHOT ${t.shots}/${name}.png`);
            });
            if (!ok) {
                t.grabsPending -= 1;
                t.check(false, `${name}: the image could not be taken`);
            }
        });
    }

    function lines(name) {
        const text = reader.createObject(t, { path: `${t.ctl}/${name}` });
        const out = text.text();
        text.destroy();
        return out.split("\n").filter(l => l !== "");
    }

    readonly property var ipc: ["qs", "-c", "ii", "ipc", "call", "autoUpdate"]

    // ---- the cases ----

    // Each state on the chip: icon, label, color, the narrow form, the hover text and what is read aloud.
    function statesCase() {
        let steps = t.become("").concat([
            t.then(() => {
                t.check(!t.chip().visible, "a chip is shown with nothing to say");
                t.check(t.mark().visible, "the release mark is hidden with nothing else to show");
            })
        ]);
        for (const name of t.order) {
            const s = t.states[name];
            let wide = 0;
            steps = steps.concat(t.become(name)).concat([
                t.then(() => {
                    t.check(t.chip().visible, `${name}: the chip is hidden`);
                    t.check(!t.mark().visible, `${name}: the release mark shows beside the chip`);
                    t.eq(AutoUpdate.icon, s.icon, `${name}: the service's icon`);
                    t.eq(t.chipIcon().text, s.icon, `${name}: the chip's icon`);
                    t.eq(t.chipText().text, s.label(), `${name}: the chip's label`);
                    t.check(t.chipText().visible, `${name}: the label is hidden on a wide screen`);
                    t.eq(t.chipText().font.features, { "tnum": 1 }, `${name}: the label's figures`);
                    t.eq(AutoUpdate.sentence, s.sentence(), `${name}: the sentence`);
                    t.eq(t.chip().Accessible.name, s.sentence(), `${name}: what the chip is called`);
                    t.eq(t.chip().Accessible.role, Accessible.Button, `${name}: what the chip is`);
                    const urgent = name === "failed" || name === "norestart";
                    const color = urgent ? t.indicator.tones.colErrorMark : t.indicator.tones.colOnLayer1;
                    t.check(Qt.colorEqual(t.chipIcon().color, color) && Qt.colorEqual(t.chipText().color, color),
                        `${name}: the chip is in ${t.chipIcon().color}, expected ${color}`);
                    t.check(Math.abs(t.indicator.width - t.indicator.implicitWidth) < 0.5
                        && t.indicator.width >= t.find(t.chip(), item => item.spacing !== undefined).implicitWidth,
                        `${name}: the chip is cut off (${t.indicator.width})`);
                    t.check(t.popup("AutoUpdateHoverPopup")?.showOnHover === true, `${name}: the hover popup is off`);
                    t.check(t.popup("ReleaseUpdatesHoverPopup")?.showOnHover === false, `${name}: the release hover popup is on as well`);
                    wide = t.indicator.width;
                }),
                t.grab(`chip-${name}`),
                // Held up as the pointer would hold it.
                t.then(() => t.popup("AutoUpdateHoverPopup").forceShow = true),
                t.wait(`${name}: the hover popup`, () => t.popup("AutoUpdateHoverPopup").item !== null),
                t.pause(300),
                t.then(() => {
                    const hover = t.popup("AutoUpdateHoverPopup");
                    const header = t.find(hover.contentItem, item => item.label !== undefined && item.icon !== undefined && item.value === undefined);
                    t.eq(header?.label, s.sentence(), `${name}: the hover popup's sentence`);
                    t.eq(header?.icon, s.icon, `${name}: the hover popup's icon`);
                    const stepRow = t.find(hover.contentItem, item => item.value !== undefined);
                    t.eq(stepRow?.visible, name === "running", `${name}: the step line shows`);
                    if (name === "running")
                        t.eq(stepRow?.label, t.step, "running: the step line");
                }),
                t.grab(`hover-${name}`, () => t.popup("AutoUpdateHoverPopup").item.contentItem.children[0]),
                t.then(() => t.popup("AutoUpdateHoverPopup").forceShow = false),
                t.then(() => t.indicator.narrow = true),
                t.pause(450),
                t.then(() => {
                    const keeps = name === "norestart";
                    t.eq(t.chipText().visible, keeps, `${name}: the label on a narrow screen`);
                    t.check(t.chipIcon().visible, `${name}: the icon is hidden on a narrow screen`);
                    t.check(keeps ? Math.abs(t.indicator.width - wide) < 0.5 : t.indicator.width < wide - 10,
                        `${name}: the narrow chip is ${t.indicator.width} wide, the wide one ${wide}`);
                }),
                t.grab(`chip-${name}-narrow`),
                t.then(() => t.indicator.narrow = false)
            ]);
        }
        return steps.concat(t.become("")).concat([
            t.then(() => {
                t.check(!t.chip().visible, "the chip stays after the state ended");
                t.check(t.mark().visible, "the release mark did not come back");
            })
        ]);
    }

    function pressed(button) {
        return t.then(() => t.indicator.press(button));
    }

    // What a press on the chip does in each state, and the buttons its popup offers.
    function clicksCase() {
        const slotText = String(t.slot);
        let steps = [];
        for (const name of ["running", "failed", "norestart"]) {
            for (const button of [Qt.LeftButton, Qt.RightButton]) {
                const before = { n: 0 };
                steps = steps.concat(t.become(name)).concat([
                    t.then(() => before.n = t.lines("open-settings.log").length),
                    t.pressed(button),
                    t.wait(`${name}: the Update page to be asked for`, () => t.lines("open-settings.log").length > before.n),
                    t.then(() => {
                        t.eq(t.lines("open-settings.log").slice(-1), ["UpdateConfig.qml"], `${name}: the page asked for`);
                        t.check(!t.popup("AutoUpdatePopup").open, `${name}: a popup opened as well`);
                    })
                ]);
            }
        }
        for (const name of ["pending", "waiting"]) {
            steps = steps.concat(t.become(name)).concat([
                t.pressed(Qt.LeftButton),
                t.pause(300),
                t.grab(`popup-${name}`, () => t.popup("AutoUpdatePopup").item.contentItem.children[0]),
                t.then(() => {
                    const popup = t.popup("AutoUpdatePopup");
                    t.check(popup.open, `${name}: the popup did not open`);
                    t.eq(t.shown("AutoUpdatePopup"), ["Update now", "Update in 3 hours", "Skip this one"], `${name}: the popup's buttons`);
                    for (const b of t.buttons("AutoUpdatePopup"))
                        t.eq(b.Accessible.name, b.mainText, `${name}: what the "${b.mainText}" button is called`);
                    const header = t.find(popup.contentItem, item => item.label !== undefined && item.icon !== undefined);
                    t.eq(header?.label, t.states[name].sentence(), `${name}: the popup's sentence`);
                    t.button("AutoUpdatePopup", "Update now").clicked();
                    t.check(!popup.open, `${name}: the popup stayed open after Update now`);
                    t.eq(t.forwarded.splice(0), [t.ipc.concat(["act", "now", slotText])], `${name}: what Update now asked for`);
                }),
                // The right button does the same while no release is waiting.
                t.pressed(Qt.RightButton),
                t.then(() => {
                    t.check(t.popup("AutoUpdatePopup").open, `${name}: the right button did not open the popup`);
                    t.check(!t.popup("ReleaseUpdatesPopup").open, `${name}: the release options opened with no release waiting`);
                    t.button("AutoUpdatePopup", "Skip this one").clicked();
                    t.check(!t.popup("AutoUpdatePopup").open, `${name}: the popup stayed open after Skip this one`);
                    t.eq(t.forwarded.splice(0), [t.ipc.concat(["act", "skip", slotText])], `${name}: what Skip this one asked for`);
                }),
                t.pressed(Qt.LeftButton),
                t.then(() => {
                    t.button("AutoUpdatePopup", "Update in 3 hours").clicked();
                    t.check(!t.popup("AutoUpdatePopup").open, `${name}: the popup stayed open after Update in 3 hours`);
                    t.eq(t.forwarded.splice(0), [t.ipc.concat(["act", "later", slotText])], `${name}: what Update in 3 hours asked for`);
                })
            ]);
        }
        steps = steps.concat(t.become("restart")).concat([
            t.pressed(Qt.LeftButton),
            t.pause(300),
            t.grab("popup-restart", () => t.popup("AutoUpdatePopup").item.contentItem.children[0]),
            t.then(() => {
                const popup = t.popup("AutoUpdatePopup");
                t.check(popup.open, "restart: the popup did not open");
                t.eq(t.shown("AutoUpdatePopup"), ["Restart"], "restart: the popup's buttons");
                t.eq(t.button("AutoUpdatePopup", "Restart").Accessible.name, "Restart", "restart: what the button is called");
                t.button("AutoUpdatePopup", "Restart").clicked();
                t.check(!popup.open, "restart: the popup stayed open after Restart");
                t.eq(t.forwarded.splice(0), [t.ipc.concat(["act", "power", "0"])], "restart: what Restart asked for");
            }),
            // A popup left open goes away once what it offered is over.
            t.pressed(Qt.LeftButton),
            t.then(() => t.check(t.popup("AutoUpdatePopup").open, "restart: the popup did not open again"))
        ]).concat(t.become("done")).concat([
            t.then(() => t.check(!t.popup("AutoUpdatePopup").open, "the popup stayed open after the restart was no longer needed")),
            t.pressed(Qt.LeftButton),
            t.pressed(Qt.RightButton),
            t.pause(1500),
            t.then(() => {
                t.check(!t.popup("AutoUpdatePopup").open, "done: a press opened the popup");
                t.eq(t.forwarded, [], "done: a press asked for something");
                t.eq(t.lines("open-settings.log").length, 6, "done: a press opened the Update page");
            })
        ]);
        return steps;
    }

    // The release mark while no automatic update has anything to say, and the right button
    // keeping the release's own choices while a release waits under the chip.
    function releaseCase() {
        return t.become("").concat([
            t.then(() => ReleaseUpdates.pending = t.release),
            t.wait("the release mark", () => t.indicator.visible && t.mark().visible),
            t.pause(450),
            t.then(() => {
                t.check(!t.chip().visible, "a chip shows beside the release mark");
                t.check(t.popup("ReleaseUpdatesHoverPopup").showOnHover, "the release hover popup is off");
                t.check(!t.popup("AutoUpdateHoverPopup").showOnHover, "the automatic update hover popup is on");
                t.check(Math.abs(t.indicator.implicitWidth - 47) < 0.5, `the release mark is ${t.indicator.implicitWidth} wide, as before 47`);
            }),
            t.grab("release-mark"),
            t.pressed(Qt.LeftButton),
            t.wait("the Update page to be asked for", () => t.lines("open-settings.log").length === 1),
            t.pressed(Qt.RightButton),
            t.then(() => {
                t.check(t.popup("ReleaseUpdatesPopup").open, "the right button did not open the release options");
                t.check(!t.popup("AutoUpdatePopup").open, "the right button opened the automatic update popup");
                t.popup("ReleaseUpdatesPopup").open = false;
            })
        ]).concat(t.become("pending")).concat([
            t.then(() => {
                t.check(t.chip().visible && !t.mark().visible, "the chip did not take the release mark's place");
                t.indicator.press(Qt.RightButton);
                t.check(t.popup("ReleaseUpdatesPopup").open, "the release options are gone from the right button");
                t.check(!t.popup("AutoUpdatePopup").open, "the right button opened the automatic update popup with a release waiting");
                t.popup("ReleaseUpdatesPopup").open = false;
                t.indicator.press(Qt.LeftButton);
                t.check(t.popup("AutoUpdatePopup").open, "the left button did not open the automatic update popup");
                t.popup("AutoUpdatePopup").open = false;
                t.eq(t.lines("open-settings.log").length, 1, "the Update page was asked for again");
            })
        ]).concat(t.become("")).concat([
            t.then(() => t.check(t.mark().visible && !t.chip().visible, "the release mark did not come back"))
        ]);
    }

    // The bars themselves: the slot shows for an automatic update alone, and the status icons
    // carry the update's icon only where the slot is not in the layout.
    function barCase() {
        const fallback = bar => t.find(bar, item => item.reveal !== undefined
            && t.find(item, kid => kid.iconSize !== undefined && kid.Accessible.name === AutoUpdate.sentence && kid.text === AutoUpdate.icon) !== null);
        const slots = bar => t.findAll(bar, item => item.moduleName === "releaseUpdates");
        const saved = { center: [] };
        const without = [{ widgets: [{ id: "clock", enabled: true }] }];
        const off = [{ widgets: [{ id: "clock", enabled: true }, { id: "releaseUpdates", enabled: false }] }];
        return t.become("").concat([
            t.then(() => barLoader.active = true),
            t.wait("the horizontal bar", () => barLoader.item !== null
                && t.findAll(barLoader.item, item => item.moduleName === "indicators").length === 1),
            t.pause(500),
            t.then(() => t.check(slots(barLoader.item).every(slot => !slot.visible), "the slot shows with nothing to say"))
        ]).concat(t.become("pending")).concat([
            t.wait("the slot", () => slots(barLoader.item).some(slot => slot.visible)),
            t.then(() => {
                const bar = barLoader.item;
                t.eq(slots(bar).length, 1, "release indicators in the bar");
                t.eq(slots(bar)[0].item?.narrow, bar.useShortenedForm >= 1, "the slot's narrow form");
                const icon = fallback(bar);
                t.check(icon !== null, "the status icons have no automatic update icon");
                t.check(icon && !icon.reveal, "the status icons show the update beside the slot");
                saved.center = JSON.parse(JSON.stringify(Config.options.bar.layout.center));
                Config.options.bar.layout.center = without;
            }),
            t.wait("the icon among the status icons", () => fallback(barLoader.item)?.reveal === true),
            t.then(() => Config.options.bar.layout.center = off),
            t.pause(300),
            t.then(() => t.check(fallback(barLoader.item)?.reveal === true, "a slot that is switched off hides the status icon")),
            t.grab("status-icons", () => fallback(barLoader.item).parent.parent),
            t.then(() => Config.options.bar.layout.center = saved.center),
            t.wait("the icon to leave the status icons", () => fallback(barLoader.item)?.reveal === false),
            t.then(() => {
                barLoader.active = false;
                verticalLoader.active = true;
            }),
            t.wait("the vertical bar", () => verticalLoader.item !== null && fallback(verticalLoader.item) !== null),
            t.then(() => t.check(fallback(verticalLoader.item).reveal, "the vertical bar hides the automatic update"))
        ]).concat(t.become("")).concat([
            t.then(() => {
                const icon = t.find(verticalLoader.item, item => item.reveal !== undefined && item.vertical === true
                    && t.find(item, kid => kid.iconSize !== undefined && kid.text === "") !== null);
                t.check(icon !== null && !icon.reveal, "the vertical bar shows an empty update icon");
            })
        ]);
    }

    // ---- running the steps ----

    function finish() {
        if (t.finished)
            return;
        t.finished = true;
        t.log(`DONE ${t.caseName} checks=${t.checks} failures=${t.failures}`);
        Qt.quit();
    }

    function advance() {
        if (t.finished || shell.running || t.grabsPending > 0)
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
                    t.check(false, `gave up waiting for ${step.what}; the service says "${AutoUpdate.indicator}"`);
                    t.finish();
                    return;
                }
            } else if (step.sh !== undefined) {
                shell.command = ["bash", "-c", "set -e\n" + step.sh];
                shell.running = true;
                t.at += 1;
                t.since = 0;
                return;
            } else {
                try {
                    step.action();
                } catch (e) {
                    t.check(false, `step ${t.at} threw: ${e}${e.stack ? "\n" + e.stack : ""}`);
                    t.finish();
                    return;
                }
                if (t.grabsPending > 0) {
                    t.at += 1;
                    t.since = 0;
                    return;
                }
            }
            t.at += 1;
            t.since = 0;
        }
        t.finish();
    }

    Component.onCompleted: {
        const make = ({ "states": t.statesCase, "clicks": t.clicksCase, "release": t.releaseCase, "bar": t.barCase })[t.caseName];
        if (!make) {
            t.log(`FAIL: no case named "${t.caseName}"`);
            t.finish();
            return;
        }
        Directories.autoUpdateEntry = t.sys + "/entry";
        Directories.autoUpdateMarkerDir = t.sys + "/markers";
        AutoUpdate.bootIdPath = t.sys + "/boot_id";
        AutoUpdate.detach = command => t.forwarded.push(command);
        t.steps = [
            t.wait("the service's first look", () => AutoUpdate.probedOnce && AutoUpdate.active),
            t.then(() => t.booted = true),
            t.wait("the indicator", () => t.indicator !== null)
        ].concat(make());
    }

    Process {
        id: shell
        environment: ({
            "STATE": t.stateDir,
            "CTL": t.ctl
        })
        stderr: StdioCollector {
            onStreamFinished: if (text.trim() !== "") t.check(false, "a step's commands said: " + text.trim())
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                t.check(false, `a step's commands exited ${exitCode}`);
        }
    }

    Component {
        id: reader
        FileView {
            blockLoading: true
            printErrors: false
        }
    }

    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: t.advance()
    }

    Timer {
        interval: 90000
        running: true
        onTriggered: {
            t.check(false, `the case did not finish in 90 seconds, at step ${t.at} of ${t.steps.length}`);
            t.finish();
        }
    }

    FloatingWindow {
        implicitWidth: 1920
        implicitHeight: 200
        color: Appearance.colors.colLayer0

        Rectangle {
            id: strip
            x: 20
            y: 20
            width: pill.width + 20
            height: pill.height + 12
            color: Appearance.colors.colBarBackground

            Bar.BarGroup {
                id: pill
                anchors.centerIn: parent
                Loader {
                    id: indicatorLoader
                    active: t.booted
                    sourceComponent: Bar.ReleaseUpdatesIndicator {}
                }
            }
        }

        Loader {
            id: barLoader
            y: 80
            width: 1920
            height: 60
            active: false
            sourceComponent: Bar.BarContent {}
        }
    }

    FloatingWindow {
        implicitWidth: 60
        implicitHeight: 1080
        Loader {
            id: verticalLoader
            anchors.fill: parent
            active: false
            sourceComponent: VBar.VerticalBarContent {}
        }
    }
}
