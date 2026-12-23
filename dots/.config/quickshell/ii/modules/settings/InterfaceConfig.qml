import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.functions as CF
import qs.modules.common.widgets
import "../common/widgets/appearance_probe_cache.js" as ProbeCache
import qs.services.settings

ContentPage {
    id: root
    forceWidth: true

    readonly property string customDir: `${CF.FileUtils.trimFileProtocol(Directories.config)}/hypr/custom`
    readonly property string customGeneralConf: `${root.customDir}/general.lua`
    // Whether scrolloverview is loaded right now, read from `hyprctl plugin list`:
    // Hyprland only reads the plugin's load line at startup, so the conf can't say.
    property bool scrollOverviewEnabled: ProbeCache.getScrollOverviewEnabled() === true
    property bool scrollOverviewStateKnown: ProbeCache.getScrollOverviewEnabled() !== null
    // Layout values for the scroll-overview, saved one value per file under
    // hypr/custom/ (scrolloverview.layout, .workspace_gap, .scale), which
    // plugins.lua applies on every reload. Defaults match the plugin's
    // compiled-in defaults.
    property int scrollOverviewWorkspaceGap: 100     // pixels between workspace previews
    property real scrollOverviewWorkspaceScale: 0.5  // 0.0–1.0 — overview shrink factor
    property string scrollOverviewLayout: "vertical" // "vertical" | "horizontal" — overview scroll axis

    // Settings one monitor keeps apart from the ones above, saved one line per
    // monitor in hypr/custom/scrolloverview.monitors ("DP-1 layout=vertical
    // scale=0.40"), which plugins.lua hands to the plugin on every reload. A
    // monitor with no line, or a value missing from its line, follows the rest.
    readonly property string scrollOverviewMonitorsFile: `${root.customDir}/scrolloverview.monitors`
    property var scrollOverviewMonitors: ({})
    // The connected monitors, plus any unplugged one that still has settings
    // saved, so those can be seen and cleared.
    readonly property var scrollOverviewMonitorNames: {
        const names = Quickshell.screens.map(s => s.name);
        for (const name in root.scrollOverviewMonitors)
            if (!names.includes(name)) names.push(name);
        return names;
    }

    function parseScrollOverviewMonitors(text) {
        const all = {};
        for (const line of text.split("\n")) {
            const parts = line.trim().split(/\s+/);
            if (parts.length < 2 || !/^[A-Za-z0-9._-]+$/.test(parts[0])) continue;
            const entry = {};
            for (const part of parts.slice(1)) {
                const m = part.match(/^([a-z_]+)=(.+)$/);
                if (!m) continue;
                if (m[1] === "layout" && (m[2] === "vertical" || m[2] === "horizontal")) entry.layout = m[2];
                else if (m[1] === "workspace_gap" && /^\d+$/.test(m[2])) entry.workspace_gap = parseInt(m[2]);
                else if (m[1] === "scale" && /^\d+(?:\.\d+)?$/.test(m[2])) entry.scale = parseFloat(m[2]);
            }
            if (Object.keys(entry).length > 0) all[parts[0]] = entry;
        }
        return all;
    }

    function writeScrollOverviewMonitors(all) {
        root.scrollOverviewMonitors = all;
        scrollOverviewMonitorsSaveTimer.restart();
    }

    // The plugin forgets its per-monitor settings on every reload and takes them
    // again from plugins.lua, so a reload is what applies the file.
    function saveScrollOverviewMonitors() {
        scrollOverviewMonitorsSaveTimer.stop();
        const all = root.scrollOverviewMonitors;
        const text = Object.keys(all).sort().map(name => [name].concat(Object.keys(all[name]).sort()
            .map(key => `${key}=${key === "scale" ? Number(all[name][key]).toFixed(2) : all[name][key]}`)).join(" ")).join("\n");
        Quickshell.execDetached(["bash", "-c", 'printf "%s" "$1" > "$0" && hyprctl reload',
            root.scrollOverviewMonitorsFile, text.length > 0 ? text + "\n" : ""]);
    }

    // Saved once the value settles: a held spin button or a typed number would
    // otherwise reload Hyprland at every step.
    Timer {
        id: scrollOverviewMonitorsSaveTimer
        interval: 500
        onTriggered: root.saveScrollOverviewMonitors()
    }
    Component.onDestruction: {
        if (scrollOverviewSaveTimer.running) root.saveScrollOverviewKeys();
        if (scrollOverviewMonitorsSaveTimer.running) root.saveScrollOverviewMonitors();
    }

    // A null value drops that one setting, so the monitor follows the rest again.
    function setScrollOverviewMonitorKey(output, key, value) {
        if (!/^[A-Za-z0-9._-]+$/.test(output)) return;
        const all = JSON.parse(JSON.stringify(root.scrollOverviewMonitors));
        const entry = all[output] ?? {};
        if (value === null) delete entry[key];
        else entry[key] = value;
        if (Object.keys(entry).length > 0) all[output] = entry;
        else delete all[output];
        root.writeScrollOverviewMonitors(all);
    }

    function clearScrollOverviewMonitor(output) {
        const all = JSON.parse(JSON.stringify(root.scrollOverviewMonitors));
        delete all[output];
        root.writeScrollOverviewMonitors(all);
    }

    // Apply a single config value live. In Hyprland 0.55 Lua mode `hyprctl
    // keyword` is hard-gated to Legacy ("keyword can't work with non-legacy
    // parsers. Use eval."), so we go through `hyprctl eval` + `hl.config()`
    // instead. The Lua config manager looks up keys in m_configValues under
    // dot-form names (luaConfigValueName converts `:` → `.`), so we split the
    // hyprlang colon-form on the FIRST colon and put everything after it
    // inside a single bracket-string key — handles `general:border_size`
    // (one segment after section) and `general:col.active_border` /
    // `decoration:blur:enabled` (dots and extra colons in the leaf) uniformly.
    //
    // Value coercion to Lua literal:
    //   "true"/"false"             → boolean
    //   integer or float string     → numeric literal
    //   everything else             → quoted string (backslashes + quotes escaped)
    function setHyprKeyword(keyword, value) {
        const firstColon = keyword.indexOf(":");
        if (firstColon < 0) {
            console.warn("setHyprKeyword: keyword has no section:", keyword);
            return;
        }
        const section = keyword.substring(0, firstColon);
        // Remaining leaf may still contain `:` (e.g. "decoration:blur:enabled"
        // → leaf "blur:enabled"); luaConfigValueName already converts `:`→`.`
        // for stored keys, so we normalize the leaf the same way before
        // bracket-string indexing.
        const leaf = keyword.substring(firstColon + 1).replace(/:/g, ".");
        let luaVal;
        const v = String(value);
        if (v === "true" || v === "false") {
            luaVal = v;
        } else if (/^-?\d+(?:\.\d+)?$/.test(v)) {
            luaVal = v;
        } else {
            luaVal = `"${v.replace(/\\/g, "\\\\").replace(/"/g, "\\\"")}"`;
        }
        const expr = `hl.config({ ${section} = { ["${leaf}"] = ${luaVal} } })`;
        Quickshell.execDetached(["hyprctl", "eval", expr]);
    }

    // ── Lock timeout ─────────────────────────────────────────────────────────
    property bool lockEnabled: true
    property int lockSecs: 300
    property bool _lockReaderFinished: false

    readonly property string idleTimeoutScript: Quickshell.shellPath("scripts/hyprland/idle_timeout.py")
    readonly property string hypridleConf: `${CF.FileUtils.trimFileProtocol(Directories.config)}/hypr/hypridle.conf`

    // Per-value files win over the legacy scrolloverview block in custom/general.lua.
    property string _soFileLayout: ""
    property string _soFileGap: ""
    property string _soFileScale: ""
    property string _soGeneralLua: ""

    function applyScrollOverviewConf() {
        const blockValue = (key, pattern) => {
            const m = root._soGeneralLua.match(new RegExp(`scrolloverview\\s*=\\s*\\{[\\s\\S]*?\\b${key}\\s*=\\s*${pattern}`));
            return m ? m[1] : null;
        };
        const gap = (root._soFileGap !== "" ? root._soFileGap : null) ?? blockValue("workspace_gap", "(\\d+)");
        if (gap !== null && /^\d+$/.test(gap)) root.scrollOverviewWorkspaceGap = parseInt(gap);
        const scale = (root._soFileScale !== "" ? root._soFileScale : null) ?? blockValue("scale", "(\\d+(?:\\.\\d+)?)");
        if (scale !== null && /^\d+(?:\.\d+)?$/.test(scale)) root.scrollOverviewWorkspaceScale = parseFloat(scale);
        const layout = (root._soFileLayout !== "" ? root._soFileLayout : null) ?? blockValue("layout", '"([a-z]+)"');
        if (layout === "vertical" || layout === "horizontal") root.scrollOverviewLayout = layout;
    }

    FileView {
        path: root.scrollOverviewMonitorsFile
        printErrors: false
        onLoaded: root.scrollOverviewMonitors = root.parseScrollOverviewMonitors(text() || "")
        onLoadFailed: root.scrollOverviewMonitors = ({})
    }

    FileView {
        path: `${root.customDir}/scrolloverview.layout`
        printErrors: false
        onLoaded: {
            root._soFileLayout = (text() || "").trim();
            root.applyScrollOverviewConf();
        }
    }

    FileView {
        path: `${root.customDir}/scrolloverview.workspace_gap`
        printErrors: false
        onLoaded: {
            root._soFileGap = (text() || "").trim();
            root.applyScrollOverviewConf();
        }
    }

    FileView {
        path: `${root.customDir}/scrolloverview.scale`
        printErrors: false
        onLoaded: {
            root._soFileScale = (text() || "").trim();
            root.applyScrollOverviewConf();
        }
    }

    FileView {
        path: root.customGeneralConf
        printErrors: false
        onLoaded: {
            root._soGeneralLua = text() || "";
            root.applyScrollOverviewConf();
        }
    }

    // Saved once the value settles to hypr/custom/scrolloverview.<key>, which plugins.lua
    // applies on every reload, and set live, which the plugin reads on its next open.
    property var scrollOverviewPending: ({})
    function setScrollOverviewKey(key, value) {
        root.scrollOverviewPending[key] = String(value);
        scrollOverviewSaveTimer.restart();
    }
    function saveScrollOverviewKeys() {
        scrollOverviewSaveTimer.stop();
        const pending = root.scrollOverviewPending;
        root.scrollOverviewPending = {};
        for (const key in pending) {
            // Hyprland reports a config error for a key no loaded plugin has.
            if (root.scrollOverviewEnabled)
                root.setHyprKeyword(`plugin:scrolloverview:${key}`, pending[key]);
            Quickshell.execDetached(["bash", "-c", 'printf "%s\\n" "$1" > "$0"',
                `${root.customDir}/scrolloverview.${key}`, pending[key]]);
        }
    }
    Timer {
        id: scrollOverviewSaveTimer
        interval: 500
        onTriggered: root.saveScrollOverviewKeys()
    }

    Process {
        id: scrollOverviewStateReader
        running: ProbeCache.getScrollOverviewEnabled() === null
        command: ["hyprctl", "plugin", "list"]
        stdout: StdioCollector { id: scrollOverviewStateText }
        onExited: exitCode => {
            const enabled = /^Plugin\s+scrolloverview\b/m.test(scrollOverviewStateText.text);
            if (exitCode === 0)
                ProbeCache.setScrollOverviewEnabled(enabled);
            root.scrollOverviewEnabled = enabled;
            root.scrollOverviewStateKnown = true;
        }
    }

    // Mirrors scripts/hyprland/idle_timeout.py:get() for the "lock" listener
    // so opening Interface settings avoids spawning Python while still
    // preserving _lockReaderFinished switch snap gating.
    FileView {
        id: lockTimeoutView
        path: root.hypridleConf
        printErrors: false
        onLoaded: {
            const lines = (text() || "").split("\n");
            let start = -1;
            for (let i = 0; i < lines.length; i++) {
                if (start < 0) {
                    if (/^\s*listener\s*\{/.test(lines[i]))
                        start = i;
                    continue;
                }
                if (/^\s*\}\s*(#.*)?$/.test(lines[i])) {
                    let isLock = false;
                    let timeoutVal = -1;
                    for (let j = start + 1; j < i; j++) {
                        const line = lines[j];
                        if (!line.trim().startsWith("#") && /on-timeout.*lock-session/.test(line))
                            isLock = true;
                        if (timeoutVal < 0) {
                            const tm = line.match(/^\s*timeout\s*=\s*(\d+)/);
                            if (tm) timeoutVal = parseInt(tm[1], 10);
                        }
                    }
                    start = -1;
                    if (isLock && timeoutVal >= 0) {
                        if (timeoutVal === 0 || timeoutVal >= 599940) {
                            root.lockEnabled = false;
                        } else {
                            root.lockEnabled = true;
                            root.lockSecs = timeoutVal;
                        }
                        break;
                    }
                }
            }
            root._lockReaderFinished = true;
        }
        onLoadFailed: root._lockReaderFinished = true
    }

    function applyLockTimeout(enabled, secs) {
        Quickshell.execDetached(["python3", "-I", root.idleTimeoutScript, "set", "lock", enabled ? String(secs) : "off"])
    }

    ContentSection {
        icon: "lock_clock"
        title: Translation.tr("Login screen")

        ConfigRow {
            ConfigSpinBox {
                id: loginClockSize
                icon: "resize"
                text: Translation.tr("Clock size (%)")
                enabled: GreeterAppearance.available
                value: GreeterAppearance.clockSize
                from: 50
                to: 200
                stepSize: 5
                onValueChanged: {
                    if (value !== GreeterAppearance.clockSize) GreeterAppearance.setClockSize(value);
                }
            }
            Item { Layout.fillWidth: true }
            RippleButtonWithIcon {
                materialIcon: "settings_backup_restore"
                mainText: Translation.tr("Reset")
                enabled: GreeterAppearance.available && GreeterAppearance.clockSize !== 100
                onClicked: GreeterAppearance.setClockSize(100)
            }
        }
        Connections {
            target: GreeterAppearance
            function onClockSizeChanged() { loginClockSize.value = GreeterAppearance.clockSize; }
        }
        StyledText {
            Layout.fillWidth: true
            visible: GreeterAppearance.themeInstalled
            wrapMode: Text.WordWrap
            color: Appearance.colors.colSubtext
            text: Translation.tr("Changes the login clock for all users. Takes effect the next time the login screen opens.")
        }
        StyledText {
            Layout.fillWidth: true
            visible: !GreeterAppearance.available || GreeterAppearance.error.length > 0
            wrapMode: Text.WordWrap
            color: GreeterAppearance.error.length ? Appearance.m3colors.m3error : Appearance.colors.colSubtext
            text: GreeterAppearance.error || (GreeterAppearance.themeInstalled ? Translation.tr("Update Mainstream to enable this setting.") : Translation.tr("Login screen settings aren't available on your PC. They need Mainstream's login screen."))
        }
    }

    // ── Left Hot Corner ──────────────────────────────────────────────────────
    ContentSection {
        icon: "ads_click"
        title: Translation.tr("Left Hot Corner")

        // Ripple Animation — top-level toggle for the corner ripple cascade.
        // Applies to both the "Scrolling Overview" and "Default Overview"
        // trigger paths (both fire the ripple before opening). Hidden only
        // when trigger is "Off" since the corner is disabled entirely there.
        // Visible regardless of whether the scroll-overview plugin is loaded
        // so the toggle can be pre-configured.
        ConfigSwitch {
            Layout.fillWidth: true
            visible: Config.options.bar.hotCorners.trigger !== "off"
            buttonIcon: "blur_circular"
            text: Translation.tr("Ripple Animation")
            checked: Config.options.bar.hotCorners.animationEnabled
            onCheckedChanged: {
                if (checked === Config.options.bar.hotCorners.animationEnabled) return;
                Config.options.bar.hotCorners.animationEnabled = checked;
            }
        }

        // Master picker for what the top-left hot corner opens.
        // "Scrolling Overview" runs the ripple-then-dispatch flow for the
        // scroll-overview plugin; "Default Overview" toggles the built-in
        // dots overview directly (no ripple — it has its own animation);
        // "Off" disables the MouseArea so left-clicks fall through to the
        // bar's left-side area like any normal part of the bar.
        ConfigComboBox {
            icon: "drag_click"
            text: Translation.tr("Action")
            model: [
                { displayName: Translation.tr("Off"),                icon: "block",     value: "off" },
                { displayName: Translation.tr("Default Overview"),   icon: "grid_view", value: "default" },
                { displayName: Translation.tr("Scrolling Overview"), icon: "view_day",  value: "scrolloverview" },
                { displayName: Translation.tr("Left sidebar"),       icon: "left_panel_open", value: "sidebar" }
            ]
            currentIndex: {
                const idx = model.findIndex(item => item.value === Config.options.bar.hotCorners.trigger);
                return idx !== -1 ? idx : 0; // default to "off"
            }
            onActivated: index => {
                Config.options.bar.hotCorners.trigger = model[index].value;
            }
        }

        Loader {
            active: Config.options.bar.hotCorners.trigger === "scrolloverview"
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Scrolling Overview")

                // Still usable while the plugin isn't loaded, as after a Hyprland
                // update: plugins.lua applies the saved files once it loads.
                StyledText {
                    visible: root.scrollOverviewStateKnown && !root.scrollOverviewEnabled
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: Appearance.colors.colSubtext
                    text: Translation.tr("The scrolling overview isn't running right now. These take effect once it is.")
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    // Match ConfigSwitch's vertical padding (implicitHeight: content + 8*2)
                    // so the selector has the same top/bottom breathing room as the
                    // Per app/Per window selector, which inherits it from its paired switch.
                    Layout.topMargin: 8
                    Layout.bottomMargin: 8
                    OptionalMaterialSymbol {
                        icon: "splitscreen"
                        Layout.alignment: Qt.AlignVCenter
                    }
                    StyledText {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        Layout.leftMargin: 6
                        text: Translation.tr("Layout")
                        color: Appearance.colors.colOnSecondaryContainer
                    }
                    ConfigSelectionArray {
                        Layout.fillWidth: false
                        Layout.alignment: Qt.AlignVCenter
                        currentValue: root.scrollOverviewLayout
                        onSelected: newValue => {
                            if (newValue === root.scrollOverviewLayout) return;
                            root.scrollOverviewLayout = newValue;
                            root.setScrollOverviewKey("layout", newValue);
                        }
                        options: [
                            { displayName: Translation.tr("Vertical"),   icon: "view_day",  value: "vertical" },
                            { displayName: Translation.tr("Horizontal"), icon: "view_week", value: "horizontal" },
                        ]
                    }
                }

                ConfigRow {
                    uniform: true
                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "space_bar"
                        text: Translation.tr("Workspace gap")
                        value: root.scrollOverviewWorkspaceGap
                        from: 0
                        to: 500
                        stepSize: 10
                        onValueChanged: {
                            if (value === root.scrollOverviewWorkspaceGap) return;
                            root.scrollOverviewWorkspaceGap = value;
                            root.setScrollOverviewKey("workspace_gap", value);
                        }
                        // A handler and a popup rather than a MouseArea, which the row would lay out.
                        HoverHandler { id: workspaceGapHover }
                        StyledToolTip {
                            extraVisibleCondition: workspaceGapHover.hovered
                            text: Translation.tr("Pixels between workspace previews in the overview. Default 100.")
                        }
                    }
                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "aspect_ratio"
                        text: Translation.tr("Workspace scale")
                        suffix: "%"
                        value: Math.round(root.scrollOverviewWorkspaceScale * 100)
                        from: 10
                        to: 100
                        stepSize: 5
                        onValueChanged: {
                            const newScale = value / 100;
                            if (Math.abs(newScale - root.scrollOverviewWorkspaceScale) < 0.001) return;
                            root.scrollOverviewWorkspaceScale = newScale;
                            // Pass with 2-decimal precision; toFixed gives "0.50" / "1.00"
                            root.setScrollOverviewKey("scale", newScale.toFixed(2));
                        }
                        HoverHandler { id: workspaceScaleHover }
                        StyledToolTip {
                            extraVisibleCondition: workspaceScaleHover.hovered
                            text: Translation.tr("How much each workspace preview shrinks in the overview. Lower = more workspaces fit on screen. Default 50%.")
                        }
                    }
                }
            }
        }

        // A monitor can keep its own layout, gap and scale. Only offered with
        // more than one monitor, or while any monitor still has settings of its own.
        Loader {
            active: Config.options.bar.hotCorners.trigger === "scrolloverview"
                && (root.scrollOverviewMonitorNames.length > 1 || Object.keys(root.scrollOverviewMonitors).length > 0)
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Each monitor")

                Repeater {
                    model: root.scrollOverviewMonitorNames
                    delegate: ColumnLayout {
                        id: monitorBlock
                        required property string modelData
                        readonly property var entry: root.scrollOverviewMonitors[modelData] ?? ({})
                        readonly property var screen: Quickshell.screens.find(s => s.name === modelData) ?? null
                        readonly property int effectiveGap: entry.workspace_gap ?? root.scrollOverviewWorkspaceGap
                        // The plugin keeps a monitor's scale between 10% and 90%, and
                        // turns down a monitor's settings outright past that.
                        readonly property int effectiveScalePercent: Math.max(10, Math.min(90,
                            Math.round((entry.scale ?? root.scrollOverviewWorkspaceScale) * 100)))
                        Layout.fillWidth: true
                        spacing: 2

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 8
                            Layout.rightMargin: 8
                            Layout.topMargin: 6
                            spacing: 8
                            OptionalMaterialSymbol {
                                icon: "monitor"
                                Layout.alignment: Qt.AlignVCenter
                            }
                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                text: monitorBlock.modelData
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                            StyledText {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                elide: Text.ElideRight
                                text: monitorBlock.screen ? (monitorBlock.screen.model ?? "") : Translation.tr("Not connected")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                            DialogButton {
                                visible: Object.keys(monitorBlock.entry).length > 0
                                buttonText: Translation.tr("Match the others")
                                onClicked: root.clearScrollOverviewMonitor(monitorBlock.modelData)
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 8
                            Layout.rightMargin: 8
                            OptionalMaterialSymbol {
                                icon: "splitscreen"
                                Layout.alignment: Qt.AlignVCenter
                            }
                            StyledText {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                Layout.leftMargin: 6
                                text: Translation.tr("Layout")
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                            ConfigSelectionArray {
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignVCenter
                                currentValue: monitorBlock.entry.layout ?? ""
                                onSelected: newValue => root.setScrollOverviewMonitorKey(monitorBlock.modelData, "layout", newValue === "" ? null : newValue)
                                options: [
                                    { displayName: Translation.tr("Same as above"), icon: "link",      value: "" },
                                    { displayName: Translation.tr("Vertical"),      icon: "view_day",  value: "vertical" },
                                    { displayName: Translation.tr("Horizontal"),    icon: "view_week", value: "horizontal" },
                                ]
                            }
                        }

                        ConfigRow {
                            uniform: true
                            ConfigSpinBox {
                                Layout.fillWidth: true
                                icon: "space_bar"
                                text: Translation.tr("Workspace gap")
                                value: monitorBlock.effectiveGap
                                from: 0
                                to: 500
                                stepSize: 10
                                onValueChanged: {
                                    if (value === monitorBlock.effectiveGap) return;
                                    root.setScrollOverviewMonitorKey(monitorBlock.modelData, "workspace_gap", value);
                                }
                            }
                            ConfigSpinBox {
                                Layout.fillWidth: true
                                icon: "aspect_ratio"
                                text: Translation.tr("Workspace scale")
                                suffix: "%"
                                value: monitorBlock.effectiveScalePercent
                                from: 10
                                to: 90
                                stepSize: 5
                                onValueChanged: {
                                    if (value === monitorBlock.effectiveScalePercent) return;
                                    root.setScrollOverviewMonitorKey(monitorBlock.modelData, "scale", value / 100);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Right Hot Corner ─────────────────────────────────────────────────────
    ContentSection {
        icon: "ads_click"
        title: Translation.tr("Right Hot Corner")

        ConfigSwitch {
            buttonIcon: "right_panel_open"
            text: Translation.tr("Open the right sidebar")
            checked: Config.options.bar.hotCorners.rightTrigger === "sidebar"
            onCheckedChanged: Config.options.bar.hotCorners.rightTrigger = checked ? "sidebar" : "off"
        }
    }

    ContentSection {
        icon: "swap_horiz"
        title: Translation.tr("Workspace navigation")
        ConfigSwitch {
            buttonIcon: "swap_horiz"
            text: Translation.tr("Show navigation arrows")
            tooltipText: Translation.tr("Show arrows for scrolling and monocle windows on the desktop and in the launcher.")
            checked: Config.options.interactions.showWorkspaceNavigationArrows
            onCheckedChanged: Config.options.interactions.showWorkspaceNavigationArrows = checked
        }
        ConfigSwitch {
            visible: Config.options.interactions.showWorkspaceNavigationArrows
            buttonIcon: "blur_medium"
            text: Translation.tr("Fade navigation arrows when not in use")
            tooltipText: Translation.tr("They stay faintly visible, and come back when the pointer reaches them.")
            checked: Config.options.interactions.fadeWorkspaceNavigationArrows
            onCheckedChanged: Config.options.interactions.fadeWorkspaceNavigationArrows = checked
        }
    }

    ContentSection {
        icon: "overview_key"
        title: Translation.tr("Launcher Overview")

        ConfigSwitch {
            buttonIcon: "check"
            text: Translation.tr("Enable")
            checked: Config.options.overview.enable
            onCheckedChanged: {
                Config.options.overview.enable = checked;
            }
        }
        ConfigSwitch {
            buttonIcon: "apps"
            text: Translation.tr("Open on all apps when off")
            tooltipText: Translation.tr("With the overview switched off there are no workspace previews, so the launcher opens on the full list of apps.\nTurn this off to open on the short list and reach the rest yourself.")
            checked: Config.options.overview.showAllAppsWhenOff
            onCheckedChanged: {
                Config.options.overview.showAllAppsWhenOff = checked;
            }
        }
        ConfigSpinBox {
            icon: "loupe"
            text: Translation.tr("Size (%)")
            value: Config.options.overview.size
            from: 25
            to: 100
            stepSize: 5
            onValueChanged: {
                Config.options.overview.size = value;
            }
        }
        ConfigRow {
            uniform: true
            ConfigSpinBox {
                icon: "splitscreen_bottom"
                text: Translation.tr("Rows")
                value: Config.options.overview.rows
                from: 1
                to: 20
                stepSize: 1
                onValueChanged: {
                    Config.options.overview.rows = value;
                }
            }
            ConfigSpinBox {
                icon: "splitscreen_right"
                text: Translation.tr("Columns")
                value: Config.options.overview.columns
                from: 1
                to: 20
                stepSize: 1
                onValueChanged: {
                    Config.options.overview.columns = value;
                }
            }
        }
        ContentSubsection {
            title: Translation.tr("Scrolling and monocle launcher")
            ConfigSwitch {
                buttonIcon: "check"
                text: Translation.tr("Enable")
                checked: Config.options.overview.useScrollingLauncher
                onCheckedChanged: Config.options.overview.useScrollingLauncher = checked
            }
            ConfigSpinBox {
                visible: Config.options.overview.useScrollingLauncher
                icon: "view_agenda"
                text: Translation.tr("Visible workspaces")
                value: Config.options.overview.scrollingWorkspaces
                from: 1
                to: 8
                stepSize: 1
                onValueChanged: Config.options.overview.scrollingWorkspaces = value
            }
            ConfigSwitch {
                buttonIcon: "history"
                visible: Config.options.overview.useScrollingLauncher
                text: Translation.tr("Show recently used apps")
                checked: Config.options.overview.scrollingShowRecentApps
                onCheckedChanged: Config.options.overview.scrollingShowRecentApps = checked
            }
            ConfigSwitch {
                buttonIcon: "swap_horiz"
                text: Translation.tr("Workspaces on the right")
                visible: Config.options.overview.useScrollingLauncher
                checked: Config.options.overview.scrollingSwapSides
                onCheckedChanged: Config.options.overview.scrollingSwapSides = checked
            }
        }
        ContentSubsection {
            title: Translation.tr("Performance")

            ConfigSwitch {
                buttonIcon: "speed"
                text: Translation.tr("Pre-load overview")
                tooltipText: Translation.tr("Opens the overview instantly. Mainstream sets it aside while a window is fullscreen, so it doesn't get in the way of games.")
                checked: Config.options.overview.keepSurfaceAlive
                onCheckedChanged: {
                    Config.options.overview.keepSurfaceAlive = checked;
                }
            }
        }
    }

    // ── Left Sidebar ──────────────────────────────────────────────────────────
    ContentSection {
        objectName: "leftSidebarSection"
        icon: "side_navigation"
        mirrorIcon: true
        title: Translation.tr("Left Sidebar")

        ConfigSwitch {
            buttonIcon: "push_pin"
            text: Translation.tr("Pinned by default")
            tooltipText: Translation.tr("Open the left sidebar pinned, reserving screen space for it")
            checked: Config.options.sidebar.pinnedOnStartup
            onCheckedChanged: {
                Config.options.sidebar.pinnedOnStartup = checked;
            }
        }

        ConfigRow {
            ColumnLayout {
                ContentSubsectionLabel {
                    text: Translation.tr("AI")
                }
                ConfigSelectionArray {
                    currentValue: Config.options.policies.ai
                    onSelected: newValue => {
                        Config.options.policies.ai = newValue;
                    }
                    options: [
                        { displayName: Translation.tr("No"),         icon: "close",              value: 0 },
                        { displayName: Translation.tr("Yes"),        icon: "check",              value: 1 },
                        { displayName: Translation.tr("Local only"), icon: "sync_saved_locally", value: 2 }
                    ]
                }
            }
            Item { Layout.fillWidth: true }
            ColumnLayout {
                Layout.alignment: Qt.AlignRight
                ContentSubsectionLabel {
                    text: Translation.tr("Translator")
                }
                ConfigSelectionArray {
                    Layout.fillWidth: false
                    Layout.preferredWidth: naturalWidth
                    currentValue: Config.options.sidebar.translator.enable ? 1 : 0
                    onSelected: newValue => {
                        Config.options.sidebar.translator.enable = (newValue === 1);
                    }
                    options: [
                        { displayName: Translation.tr("No"),  icon: "close", value: 0 },
                        { displayName: Translation.tr("Yes"), icon: "check", value: 1 }
                    ]
                }
            }
        }

        ConfigRow {
            ColumnLayout {
                ContentSubsectionLabel {
                    text: Translation.tr("Media")
                }
                ConfigSelectionArray {
                    currentValue: Config.options.sidebar.media.enable ? 1 : 0
                    onSelected: newValue => {
                        Config.options.sidebar.media.enable = (newValue === 1);
                    }
                    options: [
                        { displayName: Translation.tr("No"),  icon: "close", value: 0 },
                        { displayName: Translation.tr("Yes"), icon: "check", value: 1 }
                    ]
                }
            }
            Item { Layout.fillWidth: true }
            ColumnLayout {
                Layout.alignment: Qt.AlignRight
                ContentSubsectionLabel {
                    text: Translation.tr("Phone")
                }
                ConfigSelectionArray {
                    Layout.fillWidth: false
                    Layout.preferredWidth: naturalWidth
                    currentValue: Config.options.sidebar.phone.enable ? 1 : 0
                    onSelected: newValue => {
                        Config.options.sidebar.phone.enable = (newValue === 1);
                    }
                    options: [
                        { displayName: Translation.tr("No"),  icon: "close", value: 0 },
                        { displayName: Translation.tr("Yes"), icon: "check", value: 1 }
                    ]
                }
            }
        }

        Loader {
            active: Config.options.sidebar.phone.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                ConfigSwitch {
                    buttonIcon: "link"
                    text: Translation.tr("Link previews in messages")
                    tooltipText: Translation.tr("Shows a card for each link, which loads the linked page from the web when the message is on screen")
                    checked: Config.options.sidebar.phone.linkPreviews
                    onCheckedChanged: Config.options.sidebar.phone.linkPreviews = checked
                }

                ConfigSwitch {
                    visible: Config.options.sidebar.phone.linkPreviews
                    buttonIcon: "play_circle"
                    text: Translation.tr("Use browser sign-in for YouTube")
                    tooltipText: Translation.tr("If YouTube blocks playback, use your Zen or Firefox sign-in. Browser cookies are read only when you play a YouTube video.")
                    checked: Config.options.sidebar.phone.youtubeBrowserSignIn
                    onCheckedChanged: Config.options.sidebar.phone.youtubeBrowserSignIn = checked
                }

                ContentSubsectionLabel {
                    Layout.topMargin: 10
                    text: Translation.tr("Contact privacy")
                }

                ConfigSwitch {
                    buttonIcon: "person"
                    text: Translation.tr("Show contact name")
                    checked: Config.options.sidebar.phone.privacy.showContactName
                    onCheckedChanged: Config.options.sidebar.phone.privacy.showContactName = checked
                }
                ConfigSwitch {
                    buttonIcon: "call"
                    text: Translation.tr("Show phone number")
                    checked: Config.options.sidebar.phone.privacy.showPhoneNumber
                    onCheckedChanged: Config.options.sidebar.phone.privacy.showPhoneNumber = checked
                }
                ConfigSwitch {
                    buttonIcon: "chat"
                    text: Translation.tr("Show message contents")
                    checked: Config.options.sidebar.phone.privacy.showMessage
                    onCheckedChanged: Config.options.sidebar.phone.privacy.showMessage = checked
                }
                ConfigSwitch {
                    buttonIcon: "account_circle"
                    text: Translation.tr("Show contact picture")
                    checked: Config.options.sidebar.phone.privacy.showContactPicture
                    onCheckedChanged: Config.options.sidebar.phone.privacy.showContactPicture = checked
                }
            }
        }

        Loader {
            active: Config.options.sidebar.media.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Media")

                ConfigSwitch {
                    buttonIcon: "lyrics"
                    text: Translation.tr("Lyrics")
                    checked: Config.options.sidebar.media.showLyrics
                    onCheckedChanged: Config.options.sidebar.media.showLyrics = checked
                }
                ConfigSwitch {
                    buttonIcon: "palette"
                    text: Translation.tr("Album colors")
                    checked: Config.options.sidebar.media.artColors
                    onCheckedChanged: Config.options.sidebar.media.artColors = checked
                }
                ConfigSwitch {
                    buttonIcon: "blur_on"
                    text: Translation.tr("Blurred art")
                    checked: Config.options.sidebar.media.blurredBackground
                    onCheckedChanged: Config.options.sidebar.media.blurredBackground = checked
                }
            }
        }
    }

    // ── Right Sidebar ─────────────────────────────────────────────────────────
    ContentSection {
        icon: "side_navigation"
        title: Translation.tr("Right Sidebar")
        ContentSubsection {
            title: Translation.tr("Quick toggles")
            
            ConfigSelectionArray {
                Layout.fillWidth: false
                currentValue: Config.options.sidebar.quickToggles.style
                onSelected: newValue => {
                    Config.options.sidebar.quickToggles.style = newValue;
                }
                options: [
                    {
                        displayName: Translation.tr("Classic"),
                        icon: "password_2",
                        value: "classic"
                    },
                    {
                        displayName: Translation.tr("Android"),
                        icon: "action_key",
                        value: "android"
                    }
                ]
            }

            ConfigSpinBox {
                enabled: Config.options.sidebar.quickToggles.style === "android"
                icon: "splitscreen_left"
                text: Translation.tr("Columns")
                value: Config.options.sidebar.quickToggles.android.columns
                from: 1
                to: 8
                stepSize: 1
                onValueChanged: {
                    Config.options.sidebar.quickToggles.android.columns = value;
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Sliders")

            ConfigSwitch {
                buttonIcon: "check"
                text: Translation.tr("Enable")
                checked: Config.options.sidebar.quickSliders.enable
                onCheckedChanged: {
                    Config.options.sidebar.quickSliders.enable = checked;
                }
            }
            
            ConfigSwitch {
                buttonIcon: "brightness_6"
                text: Translation.tr("Brightness")
                enabled: Config.options.sidebar.quickSliders.enable
                checked: Config.options.sidebar.quickSliders.showBrightness
                onCheckedChanged: {
                    Config.options.sidebar.quickSliders.showBrightness = checked;
                }
            }

            ConfigSwitch {
                buttonIcon: "volume_up"
                text: Translation.tr("Volume")
                enabled: Config.options.sidebar.quickSliders.enable
                checked: Config.options.sidebar.quickSliders.showVolume
                onCheckedChanged: {
                    Config.options.sidebar.quickSliders.showVolume = checked;
                }
            }

            ConfigSwitch {
                buttonIcon: "mic"
                text: Translation.tr("Microphone")
                enabled: Config.options.sidebar.quickSliders.enable
                checked: Config.options.sidebar.quickSliders.showMic
                onCheckedChanged: {
                    Config.options.sidebar.quickSliders.showMic = checked;
                }
            }
        }
        ContentSubsection {
            title: Translation.tr("Timer")

            ConfigSpinBox {
                icon: "target"
                text: Translation.tr("Focus (min)")
                value: Config.options.time.pomodoro.focus / 60
                from: 1
                to: 120
                stepSize: 5
                onValueChanged: {
                    Config.options.time.pomodoro.focus = value * 60;
                }
            }
            ConfigSpinBox {
                icon: "coffee"
                text: Translation.tr("Break (min)")
                value: Config.options.time.pomodoro.breakTime / 60
                from: 1
                to: 60
                stepSize: 1
                onValueChanged: {
                    Config.options.time.pomodoro.breakTime = value * 60;
                }
            }
            ConfigSpinBox {
                icon: "weekend"
                text: Translation.tr("Long break (min)")
                value: Config.options.time.pomodoro.longBreak / 60
                from: 1
                to: 60
                stepSize: 5
                onValueChanged: {
                    Config.options.time.pomodoro.longBreak = value * 60;
                }
            }
            ConfigSpinBox {
                icon: "repeat"
                text: Translation.tr("Cycles before long break")
                value: Config.options.time.pomodoro.cyclesBeforeLongBreak
                from: 1
                to: 10
                stepSize: 1
                onValueChanged: {
                    Config.options.time.pomodoro.cyclesBeforeLongBreak = value;
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Alarms")

            ConfigSwitch {
                buttonIcon: "av_timer"
                text: Translation.tr("Focus")
                checked: Config.options.sounds.pomodoro
                onCheckedChanged: {
                    Config.options.sounds.pomodoro = checked;
                }
            }
            ConfigSwitch {
                buttonIcon: "timer"
                text: Translation.tr("Timer")
                checked: Config.options.sounds.timer
                onCheckedChanged: {
                    Config.options.sounds.timer = checked;
                }
            }
        }
    }

    // ── Lock screen ───────────────────────────────────────────────────────────
    ContentSection {
        icon: "lock"
        title: Translation.tr("Lock screen")
        ConfigSwitch {
            Layout.fillWidth: true
            buttonIcon: "timer"
            text: Translation.tr("Automatic Lock")
            checked: lockEnabled
            animateChanges: _lockReaderFinished
            acceptsInput: _lockReaderFinished
            onCheckedChanged: {
                lockEnabled = checked
                if (_lockReaderFinished) applyLockTimeout(checked, lockSecs)
            }
        }
        ConfigRow {
            enabled: lockEnabled
            StyledText {
                text: Translation.tr("Delay")
                font.pixelSize: Appearance.font.pixelSize.normal
                color: lockEnabled ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
            }
            StyledComboBox {
                textRole: "displayName"
                model: [
                    { displayName: Translation.tr("1 minute"),   seconds: 60   },
                    { displayName: Translation.tr("2 minutes"),  seconds: 120  },
                    { displayName: Translation.tr("5 minutes"),  seconds: 300  },
                    { displayName: Translation.tr("10 minutes"), seconds: 600  },
                    { displayName: Translation.tr("15 minutes"), seconds: 900  },
                    { displayName: Translation.tr("30 minutes"), seconds: 1800 }
                ]
                currentIndex: {
                    const idx = model.findIndex(item => item.seconds === lockSecs)
                    return idx !== -1 ? idx : 2
                }
                onActivated: index => {
                    lockSecs = model[index].seconds
                    applyLockTimeout(lockEnabled, model[index].seconds)
                }
            }
        }

        ConfigSwitch {
            buttonIcon: "account_circle"
            text: Translation.tr('Launch on startup')
            checked: Config.options.lock.launchOnStartup
            onCheckedChanged: {
                Config.options.lock.launchOnStartup = checked;
            }
        }

        ContentSubsection {
            title: Translation.tr("Security")

            ConfigSwitch {
                buttonIcon: "settings_power"
                text: Translation.tr('Require password to power off/restart')
                tooltipText: Translation.tr("Remember that on most devices one can always hold the power button to force shutdown\nThis only makes it a tiny bit harder for accidents to happen")
                checked: Config.options.lock.security.requirePasswordToPower
                onCheckedChanged: {
                    Config.options.lock.security.requirePasswordToPower = checked;
                }
            }

            ConfigSwitch {
                buttonIcon: "key_vertical"
                text: Translation.tr('Also unlock keyring')
                tooltipText: Translation.tr("This is usually safe and needed for your browser and AI sidebar anyway\nMostly useful for those who use lock on startup instead of a display manager that does it (GDM, SDDM, etc.)")
                checked: Config.options.lock.security.unlockKeyring
                onCheckedChanged: {
                    Config.options.lock.security.unlockKeyring = checked;
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Style: general")
            ConfigSwitch {
                buttonIcon: "shapes"
                text: Translation.tr('Use varying shapes for password characters')
                checked: Config.options.lock.materialShapeChars
                onCheckedChanged: {
                    Config.options.lock.materialShapeChars = checked;
                }
            }
        }
        ContentSubsection {
            title: Translation.tr("Style: Blurred")

            ConfigSwitch {
                buttonIcon: "blur_on"
                text: Translation.tr('Enable blur')
                checked: Config.options.lock.blur.enable
                onCheckedChanged: {
                    Config.options.lock.blur.enable = checked;
                }
            }
        }
    }

    ContentSection {
        id: notificationsSection
        objectName: "notificationsSection"
        icon: "notifications"
        title: Translation.tr("Notifications")

        readonly property list<var> positions: [
            { displayName: Translation.tr("Top left"), icon: "north_west", value: "top_left" },
            { displayName: Translation.tr("Top center"), icon: "north", value: "top_center" },
            { displayName: Translation.tr("Top right"), icon: "north_east", value: "top_right" },
            { displayName: Translation.tr("Bottom left"), icon: "south_west", value: "bottom_left" },
            { displayName: Translation.tr("Bottom center"), icon: "south", value: "bottom_center" },
            { displayName: Translation.tr("Bottom right"), icon: "south_east", value: "bottom_right" }
        ]

        ConfigComboBox {
            icon: "picture_in_picture"
            text: Translation.tr("Position")
            model: notificationsSection.positions
            currentIndex: Math.max(0, model.findIndex(p => p.value === Appearance.sizes.notificationPosition))
            onActivated: index => {
                Config.options.notifications.position = model[index].value;
                notificationSample.body = model[index].displayName;
                notificationSample.restart();
            }
        }

        // A sample in the new spot shows where it is, sent once the shell has
        // reloaded the position. Settings runs in its own process, where the
        // shell's notification service would start a second server, so the
        // sample goes out through notify-send like any app's, and transient so
        // it stays out of the history.
        Timer {
            id: notificationSample
            property string body: ""
            interval: 250
            onTriggered: Quickshell.execDetached(["notify-send", "--transient", "-a", Translation.tr("Settings"),
                Translation.tr("Notifications"), notificationSample.body])
        }

        // How long a popup stays up when the app sending it leaves that to
        // the desktop.
        ConfigSpinBox {
            icon: "av_timer"
            text: Translation.tr("Timeout (ms)")
            value: Config.options.notifications.timeout
            from: 1000
            to: 60000
            stepSize: 1000
            onValueChanged: {
                Config.options.notifications.timeout = value;
            }
        }
    }

    ContentSection {
        icon: "voting_chip"
        title: Translation.tr("On-screen display")

        ConfigSpinBox {
            icon: "av_timer"
            text: Translation.tr("Timeout (ms)")
            value: Config.options.osd.timeout
            from: 100
            to: 3000
            stepSize: 100
            onValueChanged: {
                Config.options.osd.timeout = value;
            }
        }
    }

    ContentSection {
        icon: "wallpaper_slideshow"
        title: Translation.tr("Wallpaper selector")

        ConfigSwitch {
            buttonIcon: "ad"
            text: Translation.tr('Use system file picker')
            checked: Config.options.wallpaperSelector.useSystemFileDialog
            onCheckedChanged: {
                Config.options.wallpaperSelector.useSystemFileDialog = checked;
            }
        }
    }

}
