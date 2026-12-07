import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common

// Runs one case of the Island's automatic update tests. auto-update-island.test.py lifts the
// closed pill's row and the open Island's title row out of DynamicIsland.qml into IslandParts.qml,
// starts this, one Quickshell per case, and reads the "TEST ..." lines it prints. A case is a
// list of steps: lay out files, wait for something, then look or act. The service runs as it
// does in Settings: it reads the record and the facts the steps write and decides nothing.
ShellRoot {
    id: t

    readonly property string caseName: Quickshell.env("AU_CASE") || ""
    readonly property string ctl: Quickshell.env("AU_CTL") || ""
    readonly property string sys: Quickshell.env("AU_SYS") || ""
    readonly property string shots: Quickshell.env("AU_SHOTS") || ""
    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/mainstream"
    readonly property var parts: loader.item
    // Monday 7 December 2026 at noon, the time a pending update names.
    readonly property real noon: new Date(2026, 11, 7, 12, 0, 0, 0).getTime()
    readonly property real hour: 60 * 60 * 1000
    readonly property var release: ({ version: "5.1.0", kind: "feature", date: "2026-12-01", summary: "" })
    readonly property real barScale: Appearance.sizes.barScale

    // What each state shows beside the clock, and the sentence a screen reader hears.
    readonly property var looks: ({
        running: { icon: "downloading", label: "Updating", sentence: "Updating Mainstream", words: true, urgent: false },
        pending: { icon: "schedule", label: "Updates at 12:00 PM", sentence: "Mainstream will update at 12:00 PM", words: true, urgent: false },
        waiting: { icon: "hourglass_top", sentence: "Waiting for the fullscreen app to close.", words: false, urgent: false },
        done: { icon: "check_circle", sentence: "Mainstream is up to date", words: false, urgent: false },
        restart: { icon: "restart_alt", sentence: "Restart to finish updating", words: false, urgent: false },
        failed: { icon: "error", sentence: "Mainstream couldn't finish updating", words: false, urgent: true },
        norestart: { icon: "warning", label: "Don't restart yet", sentence: "Don't restart your PC yet", words: true, urgent: true }
    })

    // The record as the service writes it, with nothing in it.
    readonly property var blank: ({
        scheduleKey: "", handledSlot: 0, pendingSlot: 0, pendingSince: 0, firstNoticeAt: 0, noticeAt: 0,
        startAt: 0, restartPredicted: false, finishing: false, waitReason: "", runStartedAt: 0, runSlot: 0,
        runBoot: "", runRelease: "", runSlowNoticed: false, lastLaunchAt: 0, lastAt: 0, lastOutcome: "",
        lastCode: 0, lastPackages: 0, lastRelease: "", lastAcknowledged: false, offMarkerAt: 0,
        bootBroken: false, pinNoticed: false, queuedNotice: ""
    })

    property var steps: []
    property int at: 0
    property double since: 0
    property int checks: 0
    property int failures: 0
    property bool finished: false
    // What the service asked of the main shell, as it does from Settings.
    property var forwarded: []
    property var samples: []
    property bool sampling: false
    property bool grabbed: false

    // The parts' own items, found once they are loaded.
    property var status: null
    property var statusIcon: null
    property var statusLabel: null
    property var pillDot: null
    property var clock: null
    property var titleRect: null
    property var titleIcon: null
    property var titleDot: null
    property var titleText: null
    property var stepText: null
    property var updateButton: null
    property var buttonIcon: null
    property var buttonDot: null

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

    function typeOf(item) {
        return String(item).split(/_QML|\(/)[0];
    }

    function find(item, wanted) {
        if (!item)
            return null;
        if (wanted(item))
            return item;
        let kids = [];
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

    function ofType(item, type) {
        return t.find(item, kid => t.typeOf(kid) === type);
    }

    function read(path) {
        const view = reader.createObject(t, { path: path });
        const text = view.text();
        view.destroy();
        return text;
    }

    // Each time the Update page was asked for, through the Settings launcher's stand-in.
    function pageOpens() {
        return t.read(`${t.ctl}/open-settings.log`).split("\n").filter(line => line.startsWith("UpdateConfig.qml\x1f")).length;
    }

    function powerOpens() {
        return t.forwarded.filter(call => call === "qs -c ii ipc call autoUpdate act power 0").length;
    }

    function same(a, b) {
        return Qt.colorEqual(a, b);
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

    // Shell commands with STATE, CTL and SYS set; a function is asked for them when their turn comes.
    function sh(script) {
        return { what: "commands", sh: script };
    }

    function shot(name, item) {
        if (t.shots === "")
            return [];
        return [
            then(() => {
                t.grabbed = false;
                (item ? item() : t.parts).grabToImage(result => {
                    t.check(result.saveToFile(`${t.shots}/${name}.png`), `the picture ${name} was not saved`);
                    t.grabbed = true;
                });
            }),
            wait(`the picture ${name}`, () => t.grabbed)
        ];
    }

    function start() {
        return [
            then(() => {
                Directories.autoUpdateEntry = t.sys + "/entry";
                Directories.autoUpdateMarkerDir = t.sys + "/markers";
                AutoUpdate.bootIdPath = t.sys + "/boot_id";
                AutoUpdate.detach = command => t.forwarded.push(command.join(" "));
                loader.active = true;
            }),
            wait("the parts and the service to load", () => t.parts !== null && AutoUpdate.probedOnce && AutoUpdate.stateLoaded
                && Config.ready, 30),
            // The release check the shell starts with has to be over before a test sets a release.
            then(() => ReleaseUpdates.refresh()),
            wait("the release check to end", () => !ReleaseUpdates.checking, 30),
            then(() => {
                t.check(!AutoUpdate.main && AutoUpdate.available && AutoUpdate.enabled, "automatic updates are not on as laid out");
                t.status = t.parts.pillStatus;
                t.statusIcon = t.ofType(t.status, "MaterialSymbol");
                t.statusLabel = t.ofType(t.status, "StyledText");
                t.pillDot = t.ofType(t.parts.pillRow, "UpdateDot");
                t.clock = t.ofType(t.parts.pillRow, "ClockWidget");
                const row = t.parts.titleRowItem;
                t.titleRect = row.parent;
                t.titleIcon = t.ofType(row, "MaterialSymbol");
                t.titleDot = t.ofType(row, "UpdateDot");
                let texts = [];
                for (let i = 0; i < row.children.length; i++) {
                    if (t.typeOf(row.children[i]) === "StyledText")
                        texts.push(row.children[i]);
                }
                t.titleText = texts[0] ?? null;
                t.stepText = texts[1] ?? null;
                t.updateButton = t.find(t.parts.titleBar, item => t.typeOf(item) === "RippleButton"
                    && t.ofType(item.contentItem, "UpdateDot") !== null);
                t.buttonIcon = t.updateButton ? t.ofType(t.updateButton.contentItem, "MaterialSymbol") : null;
                t.buttonDot = t.updateButton ? t.ofType(t.updateButton.contentItem, "UpdateDot") : null;
                const found = [t.statusIcon, t.statusLabel, t.pillDot, t.clock, t.titleIcon, t.titleDot, t.titleText,
                    t.stepText, t.updateButton, t.buttonIcon, t.buttonDot];
                t.check(found.every(item => item !== null), "a part of the pill or the title row was not found: "
                    + found.map(item => item === null ? "missing" : t.typeOf(item)).join(", "));
            })
        ];
    }

    // The files that put the service in a state, a look at them, and a wait until it says so.
    function go(name, options) {
        const o = options ?? {};
        return [
            sh(() => t.filesFor(name, o)),
            then(() => AutoUpdate.tick()),
            wait(`the indicator to read "${name}"`, () => AutoUpdate.indicator === name && (o.until ? o.until() : true)),
            wait("the pill to settle", () => !t.status.sliding && Math.abs(t.parts.pill.width - t.parts.island.compactWidth) < 0.5)
        ];
    }

    function filesFor(name, o) {
        let record = {};
        let lines = ['rm -f "$CTL/live" "$STATE/update.pid" "$STATE/update.reboot"'];
        const pending = { scheduleKey: "twice|1|12:00", pendingSlot: t.noon, pendingSince: t.noon - t.hour,
            firstNoticeAt: t.noon - t.hour, noticeAt: t.noon - t.hour, startAt: t.noon };
        switch (name) {
        case "running": {
            const rule = "═".repeat(59);
            lines.push(': > "$CTL/live"', 'echo "4242 1" > "$STATE/update.pid"',
                `printf '%s\\n' '@@MAINSTREAM-UPDATE-HELPER-START' '${rule}' '  ${o.step ?? "Flatpak — flatpak update (system + user)"}' '${rule}' 'working' > "$STATE/update.log"`);
            break;
        }
        case "pending": record = pending; break;
        case "waiting": record = Object.assign({}, pending, { waitReason: "fullscreen" }); break;
        case "done": record = { lastAt: t.noon, lastOutcome: "ok", lastPackages: 12 }; break;
        case "restart": lines.push('touch "$STATE/update.reboot"'); break;
        case "failed": record = { lastAt: t.noon, lastOutcome: "failed", lastCode: 1 }; break;
        case "norestart": record = { lastAt: t.noon, lastOutcome: "bootbroken", lastCode: 106, bootBroken: true }; break;
        }
        lines.push(`cat > "$STATE/auto-update.json" <<'EOF'\n${JSON.stringify(Object.assign({}, t.blank, record))}\nEOF`);
        return lines.join("\n");
    }

    function hover(item) {
        input.mouseMove(item, item.width / 2, item.height / 2);
    }

    // To the pill, away from the title row.
    function away() {
        input.mouseMove(t.parts.pill, 2, 2);
    }

    function click(item) {
        input.mouseClick(item, item.width / 2, item.height / 2);
    }

    // ---- what a state looks like ----

    function checkPill(name) {
        const look = t.looks[name];
        const tones = Appearance.barStripContent;
        const tone = look.urgent ? tones.colErrorMark : tones.colOnLayer1;
        t.check(t.status.visible && t.status.reveal, `${name}: nothing shows beside the clock`);
        t.eq([t.statusIcon.text, AutoUpdate.icon], [look.icon, look.icon], `${name}: the icon beside the clock`);
        t.eq(t.statusLabel.visible, look.words, `${name}: whether its words show`);
        if (look.words)
            t.eq([t.statusLabel.text, AutoUpdate.label], [look.label, look.label], `${name}: the words beside the clock`);
        t.check(t.same(t.statusIcon.color, tone) && t.same(t.statusLabel.color, tone),
            `${name}: the tone is ${t.statusIcon.color}, expected ${look.urgent ? "the error color" : "the strip's text color"}`);
        t.eq([t.status.Accessible.name, AutoUpdate.sentence], [look.sentence, look.sentence], `${name}: what a screen reader hears`);
        t.check(!t.pillDot.visible, `${name}: the release dot still shows beside it`);
        t.check(t.status.x > t.clock.x + t.clock.width - 1, `${name}: it is not after the clock`);
        t.check(Math.abs(t.parts.pill.width - (t.parts.pillRow.implicitWidth + 32 * t.barScale)) < 0.5,
            `${name}: the pill (${t.parts.pill.width}) does not hold the row (${t.parts.pillRow.implicitWidth})`);
    }

    function checkTitle(name) {
        const look = t.looks[name];
        const tones = Appearance.islandContent;
        t.check(t.parts.titleBar.autoBanner && t.parts.titleBar.updateBanner, `${name}: no banner in the title`);
        t.check(t.titleIcon.visible && !t.titleDot.visible, `${name}: the title shows the release dot, not the state's icon`);
        t.eq([t.titleIcon.text, t.titleText.text], [look.icon, look.sentence], `${name}: the title`);
        t.check(t.same(t.titleIcon.color, look.urgent ? tones.colErrorMark : tones.colPrimary), `${name}: the title icon's tone`);
        t.check(!t.updateButton.visible, `${name}: the small button shows beside a banner`);
        t.check(t.parts.titleRowItem.height <= t.titleRect.height && t.parts.titleBar.height === t.parts.island.navigationHeight,
            `${name}: the title row grew to ${t.parts.titleRowItem.height}`);
        t.check(t.parts.titleRowItem.width <= t.parts.titleRowItem.room + 0.5, `${name}: the title runs past its room`);
    }

    // The small button carries the state, after its banner was tapped or while it waits.
    function checkButton(name) {
        const look = t.looks[name];
        const tones = Appearance.islandContent;
        t.check(!t.parts.titleBar.autoBanner && t.parts.titleBar.autoButton, `${name}: the banner is still up`);
        const panel = IslandPanels.entry("system");
        t.eq([t.titleIcon.text, t.titleText.text, t.stepText.visible], [panel.icon, panel.name, false], `${name}: the title is the panel's again`);
        t.check(t.updateButton.visible, `${name}: the small button is missing`);
        t.check(t.buttonIcon.visible && !t.buttonDot.visible, `${name}: the small button shows the release dot`);
        t.eq(t.buttonIcon.text, look.icon, `${name}: the small button's icon`);
        t.check(t.same(t.buttonIcon.color, look.urgent ? tones.colErrorMark : tones.colOnLayer1), `${name}: the small button's tone`);
        t.eq([t.updateButton.Accessible.name, AutoUpdate.sentence], [look.sentence, look.sentence], `${name}: what a screen reader hears on the button`);
    }

    // The workspaces take the title row on hover, and give it back after the pointer leaves.
    function workspacesOnHover(name) {
        return [
            then(() => t.hover(t.titleRect)),
            wait(`${name}: the workspaces on hover`, () => t.parts.titleBar.showWorkspaces),
            then(() => t.away()),
            wait(`${name}: the title back after the pointer left`, () => !t.parts.titleBar.showWorkspaces),
            pause(250)
        ];
    }

    // A banner keeps the title on hover.
    function bannerHolds(name) {
        return [
            then(() => t.hover(t.titleRect)),
            pause(300),
            then(() => t.check(t.parts.titleBar.isHovered && !t.parts.titleBar.showWorkspaces, `${name}: hovering swapped the banner for the workspaces`)),
            then(() => t.away()),
            pause(500)
        ];
    }

    // ---- the cases ----

    function slideCheck(what) {
        const s = t.samples;
        const full = Math.max(...s.map(sample => sample.status));
        const between = s.filter(sample => sample.status > 0.5 && sample.status < full - 0.5).length;
        t.check(s.length > 10 && between >= 3, `${what}: the item did not slide (${between} frames between closed and open)`);
        let jump = 0;
        for (let i = 1; i < s.length; i++)
            jump = Math.max(jump, Math.abs(s[i].clock - s[i - 1].clock));
        const travel = Math.abs(s[s.length - 1].clock - s[0].clock);
        t.check(travel > 0 && jump <= travel / 2, `${what}: the clock jumped ${jump} px of ${travel} in one frame`);
        // While the item slides the pill keeps to the row exactly. The row's spacing goes once the item
        // has shut, and the pill takes that up with its own animation.
        const gapOf = sample => Math.abs(sample.pill - sample.row - 32 * t.barScale);
        const gap = Math.max(...s.filter(sample => sample.sliding).map(gapOf));
        t.check(gap <= 0.5, `${what}: the pill fell ${gap} px behind the row while the item slid`);
        const after = Math.max(...s.map(gapOf));
        t.check(after <= t.parts.pillRow.spacing + 0.5, `${what}: the pill fell ${after} px behind the row`);
        t.log(`${what}: ${s.length} frames, ${between} part open, clock moved ${travel.toFixed(1)} px, at most ${jump.toFixed(1)} in a frame, pill within ${gap.toFixed(2)} px`);
    }

    readonly property var cases: ({
        "pill": () => {
            let steps = t.start().concat([
                then(() => ReleaseUpdates.pending = [t.release]),
                wait("the release dot", () => t.pillDot.visible),
                then(() => {
                    t.check(!t.status.visible && t.status.width === 0, "something shows beside the clock with nothing to say");
                    t.eq(t.status.Accessible.name, "", "what a screen reader hears with nothing to say");
                })
            ]).concat(t.shot("pill-release-dot", () => t.parts.pill));
            for (const name of ["running", "pending", "waiting", "done", "restart", "failed", "norestart"])
                steps = steps.concat(t.go(name)).concat([then(() => t.checkPill(name))]).concat(t.shot(`pill-${name}`, () => t.parts.pill));
            return steps.concat(t.go("")).concat([
                wait("the item to close", () => !t.status.visible),
                then(() => {
                    t.check(t.pillDot.visible, "the release dot did not come back");
                    t.check(Math.abs(t.parts.pill.width - (t.parts.pillRow.implicitWidth + 32 * t.barScale)) < 0.5, "the pill did not close up");
                })
            ]);
        },

        "slide": () => t.start().concat([
            pause(300),
            then(() => { t.samples = []; t.sampling = true; })
        ]).concat(t.go("running")).concat([
            pause(300),
            then(() => {
                t.sampling = false;
                t.slideCheck("opening");
                t.samples = [];
                t.sampling = true;
            })
        ]).concat(t.go("")).concat([
            wait("the item to close", () => !t.status.visible),
            pause(300),
            then(() => {
                t.sampling = false;
                t.slideCheck("closing");
                t.check(t.status.width === 0, "the item kept some width");
            })
        ]),

        "title-banner": () => t.start().concat([
            then(() => t.parts.island.expanded = true)
        ]).concat(t.go("running", { step: "Summary", until: () => t.stepText.text === "Summary" })).concat([
            then(() => {
                t.checkTitle("running");
                t.check(t.stepText.visible, "the step is missing after the sentence");
                t.eq([t.stepText.text, AutoUpdate.step], ["Summary", "Summary"], "the step");
                t.check(t.same(t.stepText.color, Appearance.islandContent.colSubtext), "the step is not in the lighter color");
                t.check(t.stepText.x >= t.titleText.x + t.titleText.width && !t.stepText.truncated && !t.titleText.truncated,
                    `the step is not whole after the sentence: the sentence at ${t.titleText.x} is ${t.titleText.width} wide`
                    + ` (${t.titleText.truncated ? "cut" : "whole"}), the step at ${t.stepText.x} is ${t.stepText.width}`
                    + ` of ${t.stepText.implicitWidth} (${t.stepText.truncated ? "cut" : "whole"})`);
            })
        ]).concat(t.shot("title-running", () => t.parts.openIsland)).concat(t.bannerHolds("running")).concat([
            then(() => t.click(t.titleRect)),
            wait("the Update page to be asked for", () => t.pageOpens() === 1),
            then(() => {
                t.check(!t.parts.island.opened, "the Island stayed open");
                t.check(t.parts.titleBar.autoBanner, "a running update's banner went away when tapped");
                t.parts.island.opened = true;
            })
        ]).concat(t.go("running", { step: "System & [mainstream] packages — pacman -Syu",
            until: () => t.stepText.text.startsWith("System & [mainstream]") })).concat([
            then(() => {
                t.eq(AutoUpdate.step, "System & [mainstream] packages", "the step without the command it names");
                t.check(t.stepText.truncated && !t.titleText.truncated, "a long step did not give way to the sentence");
                t.checkTitle("running");
            })
        ]).concat(t.shot("title-running-long-step", () => t.parts.openIsland)).concat(t.go("pending")).concat([
            then(() => {
                t.checkTitle("pending");
                t.check(!t.stepText.visible, "a step shows while pending");
            })
        ]).concat(t.shot("title-pending", () => t.parts.openIsland)).concat([
            then(() => t.click(t.titleRect)),
            wait("the Update page to be asked for", () => t.pageOpens() === 2),
            then(() => {
                t.check(!t.parts.island.opened, "the Island stayed open");
                t.parts.island.opened = true;
                // Automatic updates off, and a release waiting: its banner is up as well.
                ReleaseUpdates._announceEnabled = true;
                ReleaseUpdates.pending = [t.release];
            }),
            sh('rm "$SYS/markers/1000"')
        ]).concat(t.go("running", { until: () => !AutoUpdate.enabled && ReleaseUpdates.islandBanner })).concat([
            then(() => t.checkTitle("running"))
        ]).concat(t.shot("title-running-over-release", () => t.parts.openIsland)).concat([
            then(() => t.click(t.titleRect)),
            wait("the Update page to be asked for", () => t.pageOpens() === 3),
            then(() => {
                t.check(ReleaseUpdates.islandBanner, "tapping the update's banner went to the release's");
                t.parts.island.opened = true;
            })
        ]).concat(t.go("")).concat([
            then(() => {
                t.check(!t.parts.titleBar.autoBanner && t.parts.titleBar.updateBanner, "the release's banner did not come back");
                t.check(t.titleDot.visible && !t.titleIcon.visible, "the release's banner has no dot");
                t.eq(t.titleText.text, "Update available", "the release's banner");
                t.check(!t.updateButton.visible, "the small button shows beside the release's banner");
            }),
            then(() => t.click(t.titleRect)),
            wait("the Update page to be asked for", () => t.pageOpens() === 4),
            then(() => {
                t.check(!ReleaseUpdates.islandBanner && !t.parts.titleBar.updateBanner, "the release's banner stayed after it was opened");
                t.check(t.updateButton.visible && t.buttonDot.visible && !t.buttonIcon.visible, "the small button does not carry the release");
            })
        ]),

        "title-lasting": () => {
            let steps = t.start().concat([then(() => t.parts.island.expanded = true)]);
            let pages = 0;
            let powers = 0;
            const opened = name => name === "restart" ? () => t.powerOpens() === powers : () => t.pageOpens() === pages;
            for (const name of ["restart", "failed", "norestart"]) {
                steps = steps.concat(t.go(name)).concat([
                    then(() => t.checkTitle(name))
                ]).concat(t.shot(`title-${name}`, () => t.parts.openIsland)).concat(t.bannerHolds(name)).concat([
                    then(() => {
                        if (name === "restart") powers += 1;
                        else pages += 1;
                        t.click(t.titleRect);
                    }),
                    wait(`${name}: the tap to reach ${name === "restart" ? "the power menu" : "the Update page"}`, () => opened(name)()),
                    then(() => {
                        t.check(!t.parts.island.opened, `${name}: the Island stayed open`);
                        t.eq(IslandState.updateBannerTapped, name, `${name}: the tap was not remembered`);
                        t.checkButton(name);
                        t.parts.island.opened = true;
                    })
                ]).concat(t.workspacesOnHover(name)).concat(t.shot(`title-${name}-tapped`, () => t.parts.openIsland)).concat([
                    then(() => {
                        if (name === "restart") powers += 1;
                        else pages += 1;
                        t.click(t.updateButton);
                    }),
                    wait(`${name}: the small button to reach ${name === "restart" ? "the power menu" : "the Update page"}`, () => opened(name)()),
                    then(() => {
                        t.check(!t.parts.island.opened, `${name}: the Island stayed open after the small button`);
                        t.eq([t.pageOpens(), t.powerOpens()], [pages, powers], `${name}: what was opened`);
                        t.parts.island.opened = true;
                        t.away();
                    })
                ]);
            }
            // A failure tapped away, then cleared: the next one shows again.
            return steps.concat(t.go("")).concat([
                then(() => {
                    t.eq(IslandState.updateBannerTapped, "", "the tap outlived its state");
                    t.check(!t.parts.titleBar.updateBanner && !t.updateButton.visible, "something stayed with nothing to say");
                })
            ]).concat(t.workspacesOnHover("nothing")).concat(t.go("failed")).concat([
                then(() => t.checkTitle("failed"))
            ]);
        },

        "title-quiet": () => t.start().concat([
            then(() => t.parts.island.expanded = true)
        ]).concat(t.go("waiting")).concat([
            then(() => {
                t.check(!t.parts.titleBar.updateBanner, "waiting holds the title");
                t.checkButton("waiting");
            })
        ]).concat(t.workspacesOnHover("waiting")).concat(t.shot("title-waiting", () => t.parts.openIsland)).concat([
            then(() => t.click(t.updateButton)),
            wait("the Update page to be asked for", () => t.pageOpens() === 1),
            then(() => {
                t.check(!t.parts.island.opened, "the Island stayed open");
                t.parts.island.opened = true;
                t.away();
            })
        ]).concat(t.go("done")).concat([
            then(() => {
                t.check(!t.parts.titleBar.updateBanner && !t.parts.titleBar.autoButton && !t.updateButton.visible,
                    "done shows in the title row");
                ReleaseUpdates.pending = [t.release];
            })
        ]).concat(t.workspacesOnHover("done")).concat(t.go("waiting", { until: () => ReleaseUpdates.showIndicator })).concat([
            then(() => {
                t.check(!ReleaseUpdates.islandBanner, "the release holds the title while updates install themselves");
                t.checkButton("waiting");
            })
        ]).concat(t.go("")).concat([
            then(() => {
                t.check(t.updateButton.visible && t.buttonDot.visible && !t.buttonIcon.visible, "the small button did not go back to the release");
                t.eq(t.updateButton.Accessible.name, ReleaseUpdates.availableLine("5.1.0"), "what a screen reader hears on the release's button");
                t.click(t.updateButton);
            }),
            wait("the Update page to be asked for", () => t.pageOpens() === 2)
        ])
    })

    // ---- running the steps ----

    function finish() {
        if (t.finished)
            return;
        t.finished = true;
        t.log(`DONE ${t.caseName} checks=${t.checks} failures=${t.failures}`);
        leaving.start();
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
            } else if (step.sh !== undefined) {
                if (!step.started) {
                    step.started = true;
                    shell.done = false;
                    shell.command = ["bash", "-c", "set -e\n" + (typeof step.sh === "function" ? step.sh() : step.sh)];
                    shell.running = true;
                    return;
                }
                if (!shell.done)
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
                    t.check(false, `gave up waiting for ${step.what}; the indicator reads "${AutoUpdate.indicator}"`);
                    t.finish();
                    return;
                }
            } else {
                try {
                    step.action();
                } catch (e) {
                    t.check(false, `step ${t.at} threw: ${e}${e.stack ? "\n" + e.stack : ""}`);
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
        interval: 20
        repeat: true
        running: true
        onTriggered: t.advance()
    }

    Timer {
        interval: 120000
        running: true
        onTriggered: {
            t.check(false, `the case did not finish in two minutes, at step ${t.at} (${t.steps[t.at]?.what})`);
            t.finish();
        }
    }

    // Quitting only takes once the shell has finished loading.
    Timer {
        id: leaving
        interval: 1
        onTriggered: Qt.quit()
    }

    FrameAnimation {
        running: t.sampling
        onTriggered: t.samples.push({
            status: t.status.width,
            row: t.parts.pillRow.implicitWidth,
            pill: t.parts.pill.width,
            clock: t.clock.mapToItem(t.parts, 0, 0).x,
            sliding: t.status.sliding
        })
    }

    Process {
        id: shell
        property bool done: false
        environment: ({
            "STATE": t.stateDir,
            "CTL": t.ctl,
            "SYS": t.sys
        })
        stderr: StdioCollector {
            onStreamFinished: if (text.trim() !== "") t.check(false, "a step's commands said: " + text.trim())
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                t.check(false, `a step's commands exited ${exitCode}: ${shell.command[2]}`);
            shell.done = true;
        }
    }

    Component {
        id: reader
        FileView {
            blockLoading: true
            printErrors: false
        }
    }

    // Real pointer events, for hovering and pressing.
    TestCase {
        id: input
        when: false
    }

    FloatingWindow {
        // The size the open Island's panels are laid out at, as the Island's own window says.
        property real uiScale: Appearance.sizes.islandScale
        implicitWidth: t.parts ? t.parts.implicitWidth : 600
        implicitHeight: t.parts ? t.parts.implicitHeight : 200
        color: Appearance.colors.colLayer0

        Loader {
            id: loader
            active: false
            anchors.fill: parent
            source: "IslandParts.qml"
        }
    }
}
