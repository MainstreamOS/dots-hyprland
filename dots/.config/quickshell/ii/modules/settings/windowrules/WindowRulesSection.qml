import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.services.settings
import qs.modules.common
import qs.modules.common.functions as CF
import qs.modules.common.widgets
import qs.modules.common.models.hyprland

ContentSection {
    id: root
    icon: "rule"
    title: Translation.tr("Window rules")

    // The editor edits JSON and never reads Lua back: windowrules.py compiles
    // the whole list into its own generated file on every save, so rules kept
    // by hand elsewhere in the config stay invisible here and untouched.
    readonly property string rulesScript: `${CF.FileUtils.trimFileProtocol(Directories.config)}/quickshell/ii/scripts/hyprland/windowrules.py`
    readonly property string rulesJson: `${CF.FileUtils.trimFileProtocol(Directories.config)}/hypr/hyprland/userrules.json`
    readonly property string rulesLua: `${CF.FileUtils.trimFileProtocol(Directories.config)}/hypr/hyprland/userrules.lua`

    property var rules: []
    property var openWindows: []

    // -1 while the editor is closed; otherwise the index being edited, with
    // rules.length meaning a rule that doesn't exist yet.
    property int editIndex: -1
    readonly property bool editorOpen: editIndex >= 0

    // The editor's working copy, one field per widget so bindings notify.
    property string dName: ""
    property string dClass: ""
    property string dTitle: ""
    property bool dEnabled: true
    property bool dOpacityOn: false
    property real dOpacity: 0.9
    property bool dNoBlur: false
    property bool dFloat: false
    property bool dSizeOn: false
    property int dSizeW: 900
    property int dSizeH: 600
    property bool dCenter: false
    property bool dWorkspaceOn: false
    property int dWorkspaceNum: 1
    property bool dWorkspaceSilent: false
    property bool dPin: false
    property bool dFullscreen: false
    property bool dMaximize: false
    property bool dNoBorder: false
    property bool dNoShadow: false
    property bool dNoRounding: false
    property bool dNoDim: false
    property bool dNoAnim: false
    property string dTitleBar: ""
    property bool dTearing: false
    property bool dKeepAspect: false
    property string dIdleInhibit: ""
    property var dCustom: []
    // Match keys and effects a hand-edited or theme-supplied rule can hold that
    // this editor has no widget for (initialClass, xwayland, tile, …). Stashed
    // on open so saving a rule doesn't quietly drop what it didn't show.
    property var dExtraMatch: ({})
    property var dExtraEffects: ({})

    readonly property var editorMatchKeys: ["class", "title"]
    readonly property var editorEffectKeys: [
        "opacity", "noBlur", "float", "size", "center", "workspace", "pin",
        "fullscreen", "maximize", "borderSize", "noShadow", "rounding", "noDim",
        "noAnim", "titleBar", "tearing", "keepAspect", "idleInhibit"]

    readonly property var idleInhibitOptions: [
        { displayName: Translation.tr("Allow sleep"), value: "" },
        { displayName: Translation.tr("Awake while focused"), value: "focus" },
        { displayName: Translation.tr("Awake while fullscreen"), value: "fullscreen" },
        { displayName: Translation.tr("Always awake"), value: "always" },
    ]

    // What the typed pattern catches among the windows open right now — the
    // feedback that saves the user from finding out at next launch that the
    // pattern never matched anything.
    // state: "blank" (nothing typed) | "nopreview" (JS can't compile the
    // pattern) | "matches" (list is what it catches now). Hyprland matches with
    // RE2, not JS regex, so a pattern JS rejects is not necessarily invalid —
    // it only means the preview can't run, never that the rule can't be saved.
    readonly property var liveMatch: {
        if (!root.editorOpen)
            return { state: "blank", list: [] };
        let rc = null, rt = null;
        try {
            if (root.dClass.length > 0) rc = new RegExp(root.dClass);
            if (root.dTitle.length > 0) rt = new RegExp(root.dTitle);
        } catch (e) {
            return { state: "nopreview", list: [] };
        }
        if (!rc && !rt)
            return { state: "blank", list: [] };
        const list = root.openWindows.filter(w =>
            (!rc || rc.test(w.class)) && (!rt || rt.test(w.title)));
        return { state: "matches", list: list };
    }

    // Held to what the script accepts, since it turns the whole list down over one bad rule.
    // What the editor keeps aside counts too: a rule matched only by
    // initialClass, or doing only what no widget shows, is still a rule.
    readonly property bool draftSaveable: root.editorOpen && root.validateRules([root.collectDraft()]) === ""
    readonly property var customFilled: root.dCustom.filter(c => c.field.length > 0 && c.value.length > 0)

    function exactPattern(text) {
        return "^(" + text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ")$";
    }

    // One entry per app, under the name a person knows it by. The desktop
    // entry is the authority when one matches the class; otherwise the class
    // itself is tidied — reverse-DNS prefix dropped, dashes and underscores
    // opened into spaces, first letters raised — so org.gnome.Nautilus and
    // desktop-plus read as Nautilus and Desktop Plus rather than as ids.
    function friendlyAppName(cls) {
        const entry = DesktopEntries.heuristicLookup(cls);
        if (entry && entry.name.length > 0) return entry.name;
        const seg = cls.split(".").pop();
        return seg.split(/[-_]/)
            .filter(w => w.length > 0)
            .map(w => w.charAt(0).toUpperCase() + w.slice(1))
            .join(" ");
    }

    readonly property var openApps: {
        const seen = ({});
        const apps = [];
        for (const w of openWindows) {
            if (!w.class || seen[w.class]) continue;
            seen[w.class] = true;
            apps.push({ displayName: friendlyAppName(w.class), cls: w.class });
        }
        apps.sort((a, b) => a.displayName.localeCompare(b.displayName));
        return apps;
    }

    // ^(kitty)$ reads as noise on a card; show the plain name when the
    // pattern is just an anchored literal, the raw pattern otherwise.
    function prettyPattern(pattern) {
        const simple = pattern.match(/^\^\(((?:[^()\\|]|\\.)+)\)\$$/);
        return simple ? simple[1].replace(/\\(.)/g, "$1") : pattern;
    }

    function matchSummary(rule) {
        const m = rule.match || {};
        const bits = [];
        if (m.class) bits.push(prettyPattern(m.class));
        if (m.title) bits.push("“" + prettyPattern(m.title) + "”");
        return bits.join(" — ") || "?";
    }

    function effectsSummary(rule) {
        const e = rule.effects || {};
        const parts = [];
        if (e.opacity !== undefined) parts.push(Translation.tr("%1% opacity").arg(Math.round(e.opacity * 100)));
        if (e.noBlur) parts.push(Translation.tr("no frost"));
        if (e.float) parts.push(Translation.tr("floating"));
        if (e.size) parts.push(e.size[0] + "×" + e.size[1]);
        if (e.center) parts.push(Translation.tr("centered"));
        if (e.workspace !== undefined) parts.push(Translation.tr("workspace %1").arg(e.workspace));
        if (e.pin) parts.push(Translation.tr("pinned"));
        if (e.fullscreen) parts.push(Translation.tr("fullscreen"));
        if (e.maximize) parts.push(Translation.tr("maximized"));
        if (e.borderSize === 0) parts.push(Translation.tr("no border"));
        if (e.noShadow) parts.push(Translation.tr("no shadow"));
        if (e.rounding === 0) parts.push(Translation.tr("square corners"));
        if (e.noDim) parts.push(Translation.tr("never dimmed"));
        if (e.noAnim) parts.push(Translation.tr("no animation"));
        if (e.titleBar === "on") parts.push(Translation.tr("show title bar"));
        else if (e.titleBar === "off") parts.push(Translation.tr("no title bar"));
        if (e.tearing) parts.push(Translation.tr("tearing"));
        if (e.keepAspect) parts.push(Translation.tr("keeps aspect"));
        if (e.idleInhibit) parts.push(Translation.tr("keeps screen awake"));
        for (const c of rule.custom || []) parts.push(c.field);
        return parts.join(" · ");
    }

    // Closing the editor collapses several hundred pixels of content, which
    // leaves the page parked over whatever slid up into the gap. Ride back to
    // this section so what lands on screen is the rule list — with the rule
    // that was just saved on it. The section's own offset is set by the
    // sections above it, so the target holds still while the space below
    // collapses.
    onEditIndexChanged: if (editIndex < 0) Qt.callLater(root.scrollBackToSection)

    function findFlickable() {
        let flick = root.parent;
        while (flick && flick.contentY === undefined)
            flick = flick.parent;
        return flick;
    }

    function scrollBackToSection() {
        const flick = root.findFlickable();
        if (!flick) return;
        const y = flick.contentItem.mapFromItem(root, 0, 0).y - 12;
        scrollBackAnim.target = flick;
        scrollBackAnim.to = Math.max(0, Math.min(y, flick.contentHeight - flick.height));
        scrollBackAnim.restart();
    }

    NumberAnimation {
        id: scrollBackAnim
        property: "contentY"
        duration: Appearance.animation.elementMove.duration
        easing.type: Appearance.animation.elementMove.type
        easing.bezierCurve: Appearance.animation.elementMove.bezierCurve
    }

    // Bring a freshly built editor onto screen. Called from the Loader once
    // the editor exists, because before that the page's content height is
    // still the old one and a scroll target clamped against it lands above
    // the editor — opening from the bottom of the page used to shove the
    // view up while the editor grew in below it, off screen. Top-aligns the
    // editor when it is taller than the view, bottom-aligns it otherwise, so
    // the fields you fill in first are what lands in frame.
    function scrollToEditor(item) {
        const flick = root.findFlickable();
        if (!flick || !item) return;
        const top = flick.contentItem.mapFromItem(item, 0, 0).y;
        const target = item.height > flick.height
            ? top - 12
            : Math.min(top - 12, top + item.height - flick.height + 12);
        scrollBackAnim.target = flick;
        scrollBackAnim.to = Math.max(0, Math.min(target, flick.contentHeight - flick.height));
        scrollBackAnim.restart();
    }

    function openEditor(index) {
        // Dropping editIndex first deactivates the Loader, so the fresh
        // editor binds against the draft loaded below.
        if (root.editorOpen && root.editIndex !== index)
            root.editIndex = -1;
        const rule = index < root.rules.length ? root.rules[index] : null;
        const m = rule?.match ?? {};
        const e = rule?.effects ?? {};
        root.dName = rule?.name ?? "";
        root.dClass = m.class ?? "";
        root.dTitle = m.title ?? "";
        root.dEnabled = rule?.enabled ?? true;
        root.dOpacityOn = e.opacity !== undefined;
        root.dOpacity = e.opacity ?? 0.9;
        root.dNoBlur = e.noBlur === true;
        root.dFloat = e.float === true;
        root.dSizeOn = e.size !== undefined;
        root.dSizeW = e.size?.[0] ?? 900;
        root.dSizeH = e.size?.[1] ?? 600;
        root.dCenter = e.center === true;
        // Only a plain workspace number is something the spin box can hold. A
        // named or relative one (special:scratch, name:media, +1) is carried
        // through untouched below instead of being flattened to 1.
        const ws = e.workspace !== undefined ? String(e.workspace) : "";
        const plainWs = /^(\d+)( silent)?$/.exec(ws);
        root.dWorkspaceOn = plainWs !== null && parseInt(plainWs[1]) <= 10;
        root.dWorkspaceNum = root.dWorkspaceOn ? parseInt(plainWs[1]) : 1;
        root.dWorkspaceSilent = root.dWorkspaceOn && ws.includes("silent");
        root.dPin = e.pin === true;
        root.dFullscreen = e.fullscreen === true;
        root.dMaximize = e.maximize === true;
        root.dNoBorder = e.borderSize === 0;
        root.dNoShadow = e.noShadow === true;
        root.dNoRounding = e.rounding === 0;
        root.dNoDim = e.noDim === true;
        root.dNoAnim = e.noAnim === true;
        root.dTitleBar = (e.titleBar === "on" || e.titleBar === "off") ? e.titleBar : "";
        root.dTearing = e.tearing === true;
        root.dKeepAspect = e.keepAspect === true;
        root.dIdleInhibit = e.idleInhibit ?? "";
        root.dCustom = (rule?.custom ?? []).map(c => ({ field: c.field, value: c.value }));
        const extraMatch = ({}), extraEffects = ({});
        for (const k in m) if (root.editorMatchKeys.indexOf(k) < 0) extraMatch[k] = m[k];
        for (const k in e) if (root.editorEffectKeys.indexOf(k) < 0) extraEffects[k] = e[k];
        // A value the widgets can only half-express is treated the same as a
        // key with no widget at all: kept aside and written back as it was.
        if (e.workspace !== undefined && !root.dWorkspaceOn) extraEffects.workspace = e.workspace;
        if (e.rounding !== undefined && e.rounding !== 0) extraEffects.rounding = e.rounding;
        if (e.borderSize !== undefined && e.borderSize !== 0) extraEffects.borderSize = e.borderSize;
        if (e.size !== undefined && !root.dFloat) extraEffects.size = e.size;
        if (e.center === true && !root.dFloat) extraEffects.center = true;
        root.dExtraMatch = extraMatch;
        root.dExtraEffects = extraEffects;
        root.editIndex = index;
        windowsProc.running = false;
        windowsProc.running = true;
    }

    function collectDraft() {
        // Start from the fields this editor doesn't surface so an edit keeps
        // them; the widgets below overwrite only what they own.
        const effects = Object.assign({}, root.dExtraEffects);
        if (root.dOpacityOn) effects.opacity = Math.round(root.dOpacity * 100) / 100;
        if (root.dNoBlur) effects.noBlur = true;
        if (root.dFloat) {
            effects.float = true;
            if (root.dSizeOn) effects.size = [root.dSizeW, root.dSizeH];
            if (root.dCenter) effects.center = true;
        }
        if (root.dWorkspaceOn)
            effects.workspace = String(root.dWorkspaceNum) + (root.dWorkspaceSilent ? " silent" : "");
        if (root.dPin) effects.pin = true;
        if (root.dFullscreen) effects.fullscreen = true;
        if (root.dMaximize) effects.maximize = true;
        if (root.dNoBorder) effects.borderSize = 0;
        if (root.dNoShadow) effects.noShadow = true;
        if (root.dNoRounding) effects.rounding = 0;
        if (root.dNoDim) effects.noDim = true;
        if (root.dNoAnim) effects.noAnim = true;
        if (root.dTitleBar.length > 0) effects.titleBar = root.dTitleBar;
        if (root.dTearing) effects.tearing = true;
        if (root.dKeepAspect) effects.keepAspect = true;
        if (root.dIdleInhibit.length > 0) effects.idleInhibit = root.dIdleInhibit;
        const rule = { name: root.dName, enabled: root.dEnabled,
                       match: Object.assign({}, root.dExtraMatch), effects: effects };
        if (root.dClass.length > 0) rule.match.class = root.dClass;
        if (root.dTitle.length > 0) rule.match.title = root.dTitle;
        if (root.customFilled.length > 0) rule.custom = root.customFilled;
        return rule;
    }

    function saveDraft() {
        let next = root.rules.slice();
        const draft = root.collectDraft();
        // The card's own switch stays live while the editor is open, so its
        // state is the current one, not what the editor opened with.
        if (root.editIndex < root.rules.length)
            draft.enabled = root.rules[root.editIndex].enabled;
        next[root.editIndex] = draft;
        root.rules = next;
        root.editIndex = -1;
        root.writeRules();
    }

    function removeRule(index) {
        let next = root.rules.slice();
        next.splice(index, 1);
        root.rules = next;
        root.writeRules();
    }

    function moveRule(index, delta) {
        const target = index + delta;
        if (target < 0 || target >= root.rules.length) return;
        let next = root.rules.slice();
        const carried = next.splice(index, 1)[0];
        next.splice(target, 0, carried);
        root.rules = next;
        root.writeRules();
    }

    function setRuleEnabled(index, enabled) {
        let next = root.rules.slice();
        next[index] = Object.assign({}, next[index], { enabled: enabled });
        root.rules = next;
        root.writeRules();
    }

    // Set when the store could not be read. The list is empty then, but it is
    // empty because nothing was understood, not because there are no rules —
    // so writing must not go anywhere near it.
    property string loadError: ""
    readonly property bool rulesUsable: root.loadError.length === 0

    function writeRules() {
        if (!root.rulesUsable) return;
        // Killing a write in flight makes its exit look like a failure to the
        // handler below, which then reloads the pre-write file over the newer
        // list — deleted rules came back. Later saves queue instead.
        if (writerProc.running) {
            root.writePending = true;
            return;
        }
        writerProc.stdinEnabled = true;
        writerProc.running = true;
    }
    property bool writePending: false

    // Mirrors windowrules.py:validate() so reading userrules.json via FileView
    // enforces the exact same corruption guard without spawning Python.
    readonly property var _validMatches: ({
        class: true, title: true, initialClass: true, initialTitle: true, xwayland: true
    })
    readonly property var _validEffects: ({
        opacity: "number", noBlur: "bool", float: "bool", tile: "bool", center: "bool",
        size: "vec2", pin: "bool", fullscreen: "bool", maximize: "bool", workspace: "string",
        tearing: "bool", idleInhibit: "string", keepAspect: "bool", noAnim: "bool",
        borderSize: "int", noShadow: "bool", noDim: "bool", rounding: "int",
        suppressEvent: "string", titleBar: "titlebar"
    })
    readonly property var _fieldRe: /^[a-z][a-z0-9_]*$/
    readonly property var _literalRe: /^(?:(?:true|false|-?\d+(?:\.\d+)?|"[^"\\]*")|\{\s*(?:true|false|-?\d+(?:\.\d+)?|"[^"\\]*")(?:\s*,\s*(?:true|false|-?\d+(?:\.\d+)?|"[^"\\]*"))*\s*\})$/

    function _effectTypeOk(kind, value) {
        if (kind === "bool") return typeof value === "boolean";
        if (kind === "int" || kind === "number") return typeof value === "number" && isFinite(value);
        if (kind === "vec2") {
            return Array.isArray(value) && value.length === 2
                && typeof value[0] === "number" && isFinite(value[0])
                && typeof value[1] === "number" && isFinite(value[1]);
        }
        if (kind === "titlebar") return value === "on" || value === "off";
        return typeof value === "string";
    }

    function validateRules(rulesList) {
        if (!Array.isArray(rulesList)) return "rules must be a list";
        for (let i = 0; i < rulesList.length; i++) {
            const rule = rulesList[i];
            if (!rule || typeof rule !== "object" || Array.isArray(rule))
                return `rule ${i}: not an object`;
            const match = rule.match ?? ({});
            if (!match || typeof match !== "object" || Array.isArray(match))
                return `rule ${i}: match must be an object`;
            let hasMatch = false;
            for (const k in root._validMatches) {
                if (match[k] !== undefined && match[k] !== null && match[k] !== "") {
                    hasMatch = true;
                    break;
                }
            }
            if (!hasMatch) return `rule ${i}: no match`;
            for (const k in match) {
                if (!root._validMatches[k])
                    return `rule ${i}: unknown match '${k}'`;
                const v = match[k];
                if (k === "xwayland") {
                    if (typeof v !== "boolean") return `rule ${i}: match '${k}' must be true or false`;
                } else if (typeof v !== "string") {
                    return `rule ${i}: match '${k}' must be text`;
                }
            }
            const effects = rule.effects ?? ({});
            if (!effects || typeof effects !== "object" || Array.isArray(effects))
                return `rule ${i}: effects must be an object`;
            const custom = rule.custom ?? [];
            if (!Array.isArray(custom))
                return `rule ${i}: custom must be a list`;
            if (Object.keys(effects).length === 0 && custom.length === 0)
                return `rule ${i}: no effects`;
            for (const k in effects) {
                const kind = root._validEffects[k];
                if (!kind) return `rule ${i}: unknown effect '${k}'`;
                if (!root._effectTypeOk(kind, effects[k]))
                    return `rule ${i}: effect '${k}' has the wrong kind of value`;
            }
            for (const c of custom) {
                if (!c || typeof c !== "object" || Array.isArray(c))
                    return `rule ${i}: custom entry is not an object`;
                const field = String(c.field ?? "");
                const value = String(c.value ?? "");
                if (!root._fieldRe.test(field)) return `rule ${i}: bad custom field '${field}'`;
                if (!root._literalRe.test(value)) return `rule ${i}: bad custom value '${value}'`;
            }
        }
        return "";
    }

    // A theme apply may carry its own rule set; re-read once it lands.
    Connections {
        target: Config
        function onThemeApplyInProgressChanged() {
            if (Config.themeApplyInProgress) return;
            // The list is about to be replaced from outside, so an open editor
            // would save at an index into a list that no longer exists.
            root.editIndex = -1;
            root.reloadRules();
        }
    }

    function reloadRules() {
        rulesFileView.reload();
    }

    // The window list is only read while the editor is open, and openEditor
    // fetches a fresh one each time — listing them at page load was work whose
    // result was always thrown away.
    FileView {
        id: rulesFileView
        path: root.rulesJson
        printErrors: false
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (!data || typeof data !== "object" || Array.isArray(data)
                        || (data.rules !== undefined && !Array.isArray(data.rules))) {
                    root.loadError = "the rules file does not hold a rule list";
                    root.rules = [];
                    return;
                }
                const list = data.rules ?? [];
                const problem = root.validateRules(list);
                if (problem.length > 0) {
                    root.loadError = problem;
                    root.rules = [];
                } else {
                    root.loadError = "";
                    root.rules = list;
                }
            } catch (e) {
                root.loadError = `userrules.json is not valid JSON: ${e}`;
                root.rules = [];
            }
        }
        onLoadFailed: error => {
            if (error == FileViewError.FileNotFound) {
                root.loadError = "";
                root.rules = [];
            } else {
                root.loadError = Translation.tr("The rules file could not be read");
                root.rules = [];
            }
        }
    }

    Process {
        id: windowsProc
        command: ["python3", root.rulesScript, "windows"]
        stdout: StdioCollector { id: windowsOutput }
        // A run stopped for a fresh one (status 1) leaves the list to that one.
        onExited: (exitCode, exitStatus) => {
            if (exitStatus === 1) return;
            try {
                root.openWindows = JSON.parse(windowsOutput.text) ?? [];
            } catch (e) {}
        }
    }

    Process {
        id: writerProc
        command: ["python3", root.rulesScript, "write", root.rulesJson, root.rulesLua]
        stdout: StdioCollector { id: writerOutput }
        onRunningChanged: {
            if (!running) return;
            write(JSON.stringify({ rules: root.rules }) + "\n");
            stdinEnabled = false;
        }
        onExited: {
            if (root.writePending) {
                // A change arrived while this one was still going; send the
                // current list rather than re-reading over the top of it.
                root.writePending = false;
                writerProc.stdinEnabled = true;
                writerProc.running = true;
                return;
            }
            // The script refused the list (or died): its JSON on disk is
            // still the last good one, so fall back to that rather than
            // keep showing a state that never landed.
            if (!writerOutput.text.startsWith("OK"))
                root.reloadRules();
        }
    }

    component SmallIconButton: RippleButton {
        id: iconBtn
        property string glyph
        implicitWidth: 32
        implicitHeight: 32
        buttonRadius: Appearance.rounding.full
        contentItem: MaterialSymbol {
            anchors.centerIn: parent
            horizontalAlignment: Text.AlignHCenter
            text: iconBtn.glyph
            iconSize: 20
            opacity: iconBtn.enabled ? 1 : 0.35
            color: Appearance.colors.colOnLayer1
        }
    }

    StyledText {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        text: Translation.tr("Teach specific apps how to open: where they land, how they look, what they're allowed to do. Later rules win when two disagree.")
        font.pixelSize: Appearance.font.pixelSize.smaller
        color: Appearance.colors.colSubtext
        wrapMode: Text.WordWrap
    }

    // An unreadable store shows as a warning rather than as an empty list, and
    // everything that writes is held back: a save here would replace rules
    // that are still on disk with the nothing this page managed to load.
    NoticeBox {
        visible: !root.rulesUsable
        Layout.fillWidth: true
        Layout.margins: 8
        materialIcon: "warning"
        text: Translation.tr("Your window rules file couldn't be read, so it's being left alone: %1").arg(root.loadError)
    }

    StyledText {
        visible: root.rulesUsable && root.rules.length === 0 && !root.editorOpen
        Layout.fillWidth: true
        Layout.margins: 8
        text: Translation.tr("No rules yet.")
        font.pixelSize: Appearance.font.pixelSize.small
        color: Appearance.colors.colSubtext
    }

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: root.rules.length
            delegate: Rectangle {
                id: ruleCard
                required property int index
                readonly property var rule: root.rules[index]
                Layout.fillWidth: true
                color: Appearance.colors.colLayer1
                radius: Appearance.rounding.normal
                implicitHeight: cardRow.implicitHeight + 16
                opacity: rule.enabled ? 1 : 0.6

                RowLayout {
                    id: cardRow
                    anchors {
                        fill: parent
                        leftMargin: 12
                        rightMargin: 8
                        topMargin: 8
                        bottomMargin: 8
                    }
                    spacing: 8

                    StyledSwitch {
                        checked: ruleCard.rule.enabled
                        onToggled: root.setRuleEnabled(ruleCard.index, checked)
                        StyledToolTip { text: Translation.tr("Rule stays on the list but stops applying while off") }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        StyledText {
                            Layout.fillWidth: true
                            text: (ruleCard.rule.name?.length > 0)
                                ? ruleCard.rule.name
                                : root.matchSummary(ruleCard.rule)
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnLayer1
                            elide: Text.ElideRight
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: ((ruleCard.rule.name?.length > 0)
                                ? root.matchSummary(ruleCard.rule) + "  →  "
                                : "") + root.effectsSummary(ruleCard.rule)
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                            elide: Text.ElideRight
                        }
                    }

                    SmallIconButton {
                        glyph: "keyboard_arrow_up"
                        enabled: ruleCard.index > 0 && !root.editorOpen
                        onClicked: root.moveRule(ruleCard.index, -1)
                    }
                    SmallIconButton {
                        glyph: "keyboard_arrow_down"
                        enabled: ruleCard.index < root.rules.length - 1 && !root.editorOpen
                        onClicked: root.moveRule(ruleCard.index, 1)
                    }
                    SmallIconButton {
                        glyph: "edit"
                        enabled: root.editIndex !== ruleCard.index
                        onClicked: root.openEditor(ruleCard.index)
                    }
                    SmallIconButton {
                        glyph: "delete"
                        enabled: !root.editorOpen
                        onClicked: root.removeRule(ruleCard.index)
                    }
                }
            }
        }
    }

    // ── The editor ────────────────────────────────────────────────────────
    // Built fresh on every open and torn down on close, so nothing from the
    // last rule carries into the next.
    Loader {
        active: root.editorOpen
        visible: active
        Layout.fillWidth: true
        Layout.topMargin: 4
        // After onLoaded the item exists but the layout has not sized it yet;
        // one deferral lets implicitHeight land before the scroll measures it.
        onLoaded: Qt.callLater(() => root.scrollToEditor(item))

        sourceComponent: Rectangle {
            color: Appearance.colors.colLayer1
            radius: Appearance.rounding.normal
            implicitHeight: editorColumn.implicitHeight + 24

            // An "immediate" rule does nothing while Hyprland itself keeps tearing off.
            HyprlandConfigOption { id: tearingOption; key: "general:allow_tearing" }

            ColumnLayout {
                id: editorColumn
                anchors {
                    fill: parent
                    margins: 12
                }
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    ContentSubsectionLabel {
                        text: Translation.tr("Which windows")
                    }
                    Item { Layout.fillWidth: true }
                    SmallIconButton {
                        glyph: "close"
                        onClicked: root.editIndex = -1
                        StyledToolTip { text: Translation.tr("Close without saving") }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    StyledComboBox {
                        id: windowPicker
                        Layout.fillWidth: true
                        textRole: "displayName"
                        model: [{ displayName: Translation.tr("Pick an open app…"), cls: "" }]
                            .concat(root.openApps)
                        currentIndex: 0
                        onActivated: index => {
                            const cls = model[index]?.cls ?? "";
                            if (cls.length > 0)
                                root.dClass = root.exactPattern(cls);
                            currentIndex = 0;
                        }
                    }
                    SmallIconButton {
                        glyph: "refresh"
                        onClicked: {
                            windowsProc.running = false;
                            windowsProc.running = true;
                        }
                        StyledToolTip { text: Translation.tr("Re-list the apps open right now") }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    MaterialTextField {
                        Layout.fillWidth: true
                        placeholderText: Translation.tr("App class (regex)")
                        text: root.dClass
                        onTextChanged: root.dClass = text
                    }
                    MaterialTextField {
                        Layout.fillWidth: true
                        placeholderText: Translation.tr("Window title (regex, optional)")
                        text: root.dTitle
                        onTextChanged: root.dTitle = text
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 2
                    spacing: 6
                    MaterialSymbol {
                        text: root.liveMatch.state === "nopreview" ? "info"
                            : root.liveMatch.state === "blank" ? "search"
                            : root.liveMatch.list.length > 0 ? "check_circle" : "visibility_off"
                        iconSize: Appearance.font.pixelSize.normal
                        color: root.liveMatch.state === "matches" && root.liveMatch.list.length > 0
                            ? Appearance.m3colors.m3primary : Appearance.colors.colSubtext
                    }
                    StyledText {
                        Layout.fillWidth: true
                        text: root.liveMatch.state === "nopreview" ? Translation.tr("Can't preview this pattern here, but it will still be saved")
                            : root.liveMatch.state === "blank" ? Translation.tr("Pick an app or type a pattern to see what it catches")
                            : root.liveMatch.list.length === 0 ? Translation.tr("Matches none of the windows open right now")
                            : Translation.tr("Matches now: %1").arg(root.liveMatch.list.map(w => w.class).filter((c, i, a) => a.indexOf(c) === i).join(", "))
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        elide: Text.ElideRight
                    }
                }

                MaterialTextField {
                    Layout.fillWidth: true
                    placeholderText: Translation.tr("Rule name (optional)")
                    text: root.dName
                    onTextChanged: root.dName = text
                }

                ContentSubsectionLabel {
                    text: Translation.tr("Placement")
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("Open floating")
                        checked: root.dFloat
                        onCheckedChanged: root.dFloat = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("Open on a workspace")
                        checked: root.dWorkspaceOn
                        onCheckedChanged: root.dWorkspaceOn = checked
                    }
                }

                ConfigRow {
                    visible: root.dFloat
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("At a set size")
                        checked: root.dSizeOn
                        onCheckedChanged: root.dSizeOn = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("Centered")
                        checked: root.dCenter
                        onCheckedChanged: root.dCenter = checked
                    }
                }

                ConfigRow {
                    visible: root.dFloat && root.dSizeOn
                    ConfigSpinBox {
                        text: Translation.tr("Width")
                        value: root.dSizeW
                        from: 100
                        to: 10000
                        stepSize: 50
                        onValueChanged: root.dSizeW = value
                    }
                    ConfigSpinBox {
                        text: Translation.tr("Height")
                        value: root.dSizeH
                        from: 100
                        to: 10000
                        stepSize: 50
                        onValueChanged: root.dSizeH = value
                    }
                }

                ConfigRow {
                    visible: root.dWorkspaceOn
                    ConfigSpinBox {
                        text: Translation.tr("Workspace")
                        value: root.dWorkspaceNum
                        from: 1
                        to: 10
                        stepSize: 1
                        onValueChanged: root.dWorkspaceNum = value
                    }
                    ConfigSwitch {
                        text: Translation.tr("Without following it there")
                        checked: root.dWorkspaceSilent
                        onCheckedChanged: root.dWorkspaceSilent = checked
                    }
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("Pin above everything")
                        checked: root.dPin
                        onCheckedChanged: root.dPin = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("Open fullscreen")
                        checked: root.dFullscreen
                        onCheckedChanged: root.dFullscreen = checked
                    }
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("Open maximized")
                        checked: root.dMaximize
                        onCheckedChanged: root.dMaximize = checked
                    }
                    Item { Layout.fillWidth: true }
                }

                ContentSubsectionLabel {
                    text: Translation.tr("Appearance")
                }

                ConfigRow {
                    uniform: true
                    // A rule that already sets transparency can still be switched
                    // off while the Transparency switch keeps every window solid.
                    ConfigSwitch {
                        text: Translation.tr("Set transparency")
                        enabled: Appearance.transparencyOn || root.dOpacityOn
                        tooltipText: Appearance.transparencyOn ? ""
                            : Translation.tr("Transparency is off. You can turn it back on in Settings > Quick.")
                        checked: root.dOpacityOn
                        onCheckedChanged: root.dOpacityOn = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("No frost behind it")
                        checked: root.dNoBlur
                        onCheckedChanged: root.dNoBlur = checked
                    }
                }

                ConfigSlider {
                    visible: root.dOpacityOn
                    enabled: Appearance.transparencyOn
                    text: Translation.tr("Opacity")
                    from: 0.1
                    to: 1.0
                    value: root.dOpacity
                    onMoved: root.dOpacity = value
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("No border")
                        checked: root.dNoBorder
                        onCheckedChanged: root.dNoBorder = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("No shadow")
                        checked: root.dNoShadow
                        onCheckedChanged: root.dNoShadow = checked
                    }
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("Square corners")
                        checked: root.dNoRounding
                        onCheckedChanged: root.dNoRounding = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("Never dim it")
                        checked: root.dNoDim
                        onCheckedChanged: root.dNoDim = checked
                    }
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("Skip open/close animations")
                        checked: root.dNoAnim
                        onCheckedChanged: root.dNoAnim = checked
                    }
                    Item { Layout.fillWidth: true }
                }

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        text: Translation.tr("Show title bar")
                        checked: root.dTitleBar === "on"
                        onCheckedChanged: {
                            if (checked) root.dTitleBar = "on";
                            else if (root.dTitleBar === "on") root.dTitleBar = "";
                        }
                    }
                    ConfigSwitch {
                        text: Translation.tr("Hide title bar")
                        checked: root.dTitleBar === "off"
                        onCheckedChanged: {
                            if (checked) root.dTitleBar = "off";
                            else if (root.dTitleBar === "off") root.dTitleBar = "";
                        }
                    }
                }

                ContentSubsectionLabel {
                    text: Translation.tr("Behavior")
                }

                ConfigRow {
                    uniform: true
                    // A rule that already tears can still be switched off
                    // while tearing is off everywhere else.
                    ConfigSwitch {
                        text: Translation.tr("Allow tearing (games)")
                        enabled: tearingOption.value !== false || root.dTearing
                        tooltipText: tearingOption.value !== false ? ""
                            : Tearing.customOverride ? Translation.tr("Your custom/general.lua sets tearing itself, so this switch won't change it.")
                            : !Tearing.enabled ? Translation.tr("Tearing is turned off in Settings > Gaming.")
                            : Tearing.intelScreen ? Translation.tr("Mainstream keeps tearing off while a screen is connected to Intel graphics, where it can freeze fullscreen games.") : ""
                        checked: root.dTearing
                        onCheckedChanged: root.dTearing = checked
                    }
                    ConfigSwitch {
                        text: Translation.tr("Keep aspect ratio")
                        checked: root.dKeepAspect
                        onCheckedChanged: root.dKeepAspect = checked
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    StyledText {
                        text: Translation.tr("Screen sleep")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnSecondaryContainer
                    }
                    StyledComboBox {
                        Layout.preferredWidth: 240 * Appearance.font.textGrowth
                        textRole: "displayName"
                        model: root.idleInhibitOptions
                        currentIndex: Math.max(0, root.idleInhibitOptions.findIndex(o => o.value === root.dIdleInhibit))
                        onActivated: index => root.dIdleInhibit = root.idleInhibitOptions[index].value
                    }
                    Item { Layout.fillWidth: true }
                }

                ContentSubsectionLabel {
                    text: Translation.tr("Custom effects")
                }

                Repeater {
                    model: root.dCustom.length
                    delegate: RowLayout {
                        id: customRow
                        required property int index
                        Layout.fillWidth: true
                        spacing: 8
                        // Replaced rather than edited in place: changing a
                        // field inside the array notifies nothing, so the Save
                        // button never learned the rule had become saveable.
                        MaterialTextField {
                            Layout.preferredWidth: 220
                            placeholderText: Translation.tr("Effect (e.g. xray)")
                            text: root.dCustom[customRow.index].field
                            onTextChanged: root.dCustom = root.dCustom.map((c, i) =>
                                i === customRow.index ? { field: text, value: c.value } : c)
                        }
                        MaterialTextField {
                            Layout.fillWidth: true
                            placeholderText: Translation.tr("Value (e.g. true)")
                            text: root.dCustom[customRow.index].value
                            onTextChanged: root.dCustom = root.dCustom.map((c, i) =>
                                i === customRow.index ? { field: c.field, value: text } : c)
                        }
                        SmallIconButton {
                            glyph: "close"
                            onClicked: {
                                let next = root.dCustom.slice();
                                next.splice(customRow.index, 1);
                                root.dCustom = next;
                            }
                        }
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.customFilled.some(c => !root._fieldRe.test(c.field))
                        ? Translation.tr("This rule can't be saved yet. Effect names can only use lowercase letters, numbers, and underscores, like no_blur.")
                        : root.customFilled.some(c => !root._literalRe.test(c.value))
                        ? Translation.tr("This rule can't be saved yet. The value must be a number, true, false, or text in double quotes, like \"always\".")
                        : ""
                    color: Appearance.colors.colError
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    wrapMode: Text.Wrap
                }

                RippleButtonWithIcon {
                    materialIcon: "add"
                    mainText: Translation.tr("Add a custom effect")
                    onClicked: root.dCustom = root.dCustom.concat([{ field: "", value: "" }])
                    StyledToolTip { text: Translation.tr("Any effect name Hyprland knows, for the ones the switches above don't cover") }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    GroupButton {
                        buttonText: Translation.tr("Cancel")
                        onClicked: root.editIndex = -1
                    }
                    GroupButton {
                        id: saveButton
                        buttonText: Translation.tr("Save rule")
                        enabled: root.draftSaveable
                        toggled: true
                        onClicked: root.saveDraft()
                        // The default contentItem keeps the on-dark text color,
                        // which disappears against the toggled (primary) fill.
                        contentItem: StyledText {
                            text: saveButton.buttonText
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: saveButton.enabled ? Appearance.colors.colOnPrimary
                                                      : Appearance.colors.colOnLayer1
                            opacity: saveButton.enabled ? 1 : 0.4
                        }
                    }
                }
            }
        }
    }

    RowLayout {
        visible: !root.editorOpen && root.rulesUsable
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        Layout.fillWidth: true
        RippleButtonWithIcon {
            materialIcon: "add"
            mainText: Translation.tr("Add rule")
            onClicked: root.openEditor(root.rules.length)
        }
        Item { Layout.fillWidth: true }
        RippleButtonWithIcon {
            id: removeAllButton
            visible: root.rules.length > 0
            property bool armed: false
            materialIcon: "delete_sweep"
            mainText: removeAllButton.armed
                ? Translation.tr("Click again to remove them all")
                : Translation.tr("Remove all rules")
            onClicked: {
                if (!removeAllButton.armed) {
                    removeAllButton.armed = true;
                    disarmTimer.restart();
                    return;
                }
                removeAllButton.armed = false;
                root.rules = [];
                root.writeRules();
            }
            Timer {
                id: disarmTimer
                interval: 4000
                onTriggered: removeAllButton.armed = false
            }
            StyledToolTip {
                text: Translation.tr("Only the rules made here — anything in your own config files stays")
            }
        }
    }

}
