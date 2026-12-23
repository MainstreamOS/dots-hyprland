import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.settings.cards
import qs.modules.common.functions as CF
import qs.services.settings

ContentPage {
    id: root
    forceWidth: true

    // A layout choice: a preview box above its caption, the whole card one
    // click target. What the card declares goes inside the preview's margin.
    component LayoutCard: MouseArea {
        id: card
        property string layout
        property string title
        property string subtitle
        property real previewHeight: 130 * Appearance.font.roomGrowth
        property bool clipPreview: false
        default property alias preview: previewFrame.preview
        readonly property bool sel: root.currentLayout === card.layout

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        // Lined up at the top, as a caption a line longer would otherwise shift the other card.
        Layout.alignment: Qt.AlignTop
        cursorShape: Qt.PointingHandCursor
        implicitHeight: cardCol.implicitHeight
        onClicked: root.applyLayout(card.layout)

        ColumnLayout {
            id: cardCol
            width: parent.width
            spacing: 6

            PreviewChoiceFrame {
                id: previewFrame
                selected: card.sel
                previewHeight: card.previewHeight
                clip: card.clipPreview
            }

            CardCaption { selected: card.sel; title: card.title; subtitle: card.subtitle }
        }
    }

    // A window in the title bars preview, its bar tinted while title bars are on.
    component TitledMiniWindow: Rectangle {
        id: miniWindow
        property real titleWidth
        radius: 3; color: Appearance.colors.colLayer3
        border.width: 1; border.color: Appearance.colors.colOutlineVariant
        Rectangle {
            width: parent.width; height: 14; radius: 2
            color: TitleBars.enabled ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18) : Appearance.colors.colLayer2
            border.width: TitleBars.enabled ? 1 : 0
            border.color: CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.3)
            Row {
                anchors { verticalCenter: parent.verticalCenter; left: parent.left; leftMargin: 4 }
                spacing: 2
                Rectangle { width: 3; height: 3; radius: 1.5; color: Appearance.colors.colSubtext; opacity: 0.5 }
                Rectangle { width: miniWindow.titleWidth; height: 3; radius: 1.5; color: Appearance.colors.colSubtext; opacity: 0.35 }
            }
            Row {
                visible: TitleBars.buttonsEnabled
                anchors { verticalCenter: parent.verticalCenter; right: parent.right; rightMargin: 4 }
                spacing: 3
                Repeater { model: 3
                    Rectangle { width: 5; height: 5; radius: 2.5; color: Appearance.colors.colSubtext; opacity: 0.4 }
                }
            }
        }
    }

    component MiniWs: Item {
        id: mw
        property int wsNum: 1
        property string wsLayout: "dwindle"
        property bool wsFloat: false
        property bool selected: false
        readonly property string mode: mw.wsFloat ? "float" : mw.wsLayout

        Rectangle {
            anchors.fill: parent; radius: 3
            color: Appearance.colors.colLayer3
            border.width: 1; border.color: Appearance.colors.colOutlineVariant

            Rectangle { id: mwTb; width: parent.width; height: 6; radius: 2; color: Appearance.colors.colLayer2 }

            // Only the active layout's rectangles exist (3 total; monocle hides the 3rd).
            Item {
                id: previewArea
                readonly property string m: mw.mode
                readonly property real w: width
                readonly property real h: height
                visible: m === "dwindle" || m === "master" || m === "scrolling" || m === "monocle" || m === "float"
                anchors { fill: parent; topMargin: mwTb.height + 2; margins: 2 }

                Rectangle {
                    x: previewArea.m === "monocle" ? 2 : 0
                    y: previewArea.m === "monocle" ? 2 : (previewArea.m === "float" ? previewArea.h * 0.3 : 0)
                    width: previewArea.m === "dwindle" ? previewArea.w * 0.54
                        : previewArea.m === "master" ? previewArea.w * 0.57
                        : previewArea.m === "scrolling" ? (previewArea.w - 2) / 3
                        : previewArea.m === "monocle" ? previewArea.w - 4
                        : previewArea.w * 0.4
                    height: previewArea.m === "monocle" ? previewArea.h - 4
                        : previewArea.m === "float" ? previewArea.h * 0.6
                        : previewArea.h
                    opacity: previewArea.m === "monocle" ? 0.45 : 1
                    radius: 2; color: Appearance.colors.colLayer2
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
                Rectangle {
                    x: previewArea.m === "dwindle" ? previewArea.w * 0.54 + 1
                        : previewArea.m === "master" ? previewArea.w * 0.57 + 1
                        : previewArea.m === "scrolling" ? (previewArea.w + 1) / 3
                        : previewArea.m === "monocle" ? 0
                        : previewArea.w * 0.25
                    y: 0
                    width: previewArea.m === "dwindle" ? previewArea.w * 0.46 - 1
                        : previewArea.m === "master" ? previewArea.w * 0.43 - 1
                        : previewArea.m === "scrolling" ? (previewArea.w - 2) / 3
                        : previewArea.m === "monocle" ? previewArea.w
                        : previewArea.w * 0.45
                    height: (previewArea.m === "dwindle" || previewArea.m === "master") ? previewArea.h * 0.5 - 1
                        : previewArea.m === "float" ? previewArea.h * 0.55
                        : previewArea.h
                    radius: 2; color: Appearance.colors.colLayer2
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
                Rectangle {
                    visible: previewArea.m !== "monocle"
                    x: previewArea.m === "dwindle" ? previewArea.w * 0.54 + 1
                        : previewArea.m === "master" ? previewArea.w * 0.57 + 1
                        : previewArea.m === "scrolling" ? 2 * ((previewArea.w + 1) / 3)
                        : previewArea.w * 0.55
                    y: (previewArea.m === "dwindle" || previewArea.m === "master") ? previewArea.h * 0.5 + 1
                        : previewArea.m === "float" ? previewArea.h * 0.35
                        : 0
                    width: previewArea.m === "dwindle" ? previewArea.w * 0.46 - 1
                        : previewArea.m === "master" ? previewArea.w * 0.43 - 1
                        : previewArea.m === "scrolling" ? (previewArea.w - 2) / 3
                        : previewArea.w * 0.4
                    height: (previewArea.m === "dwindle" || previewArea.m === "master") ? previewArea.h * 0.5 - 1
                        : previewArea.m === "float" ? previewArea.h * 0.55
                        : previewArea.h
                    radius: 2; color: Appearance.colors.colLayer2
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
            }
        }

        // Workspace number badge (top-right corner)
        Rectangle {
            anchors { right: parent.right; top: parent.top; margins: 2 }
            width: Appearance.font.scaled(13); height: width; radius: width / 2
            color: mw.selected ? Appearance.colors.colPrimary : Appearance.colors.colLayer1
            border.width: 1; border.color: mw.selected ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant
            StyledText {
                anchors.centerIn: parent
                text: String(mw.wsNum); font.pixelSize: Appearance.font.scaled(7)
                color: mw.selected ? Appearance.colors.colOnPrimary : Appearance.colors.colSubtext
            }
        }
    }

    property string currentLayout: "dwindle"
    // Both arrays grow and shrink together in blocks of ten via the +/-
    // controls under the matrix; length is always a multiple of ten.
    property var workspaceLayouts: ["dwindle","dwindle","dwindle","dwindle","dwindle",
                                    "dwindle","dwindle","dwindle","dwindle","dwindle"]
    property var workspaceFloats: [false,false,false,false,false,false,false,false,false,false]

    function resizeWorkspaceArrays(count) {
        const layouts = workspaceLayouts.slice(0, count)
        const floats = workspaceFloats.slice(0, count)
        while (layouts.length < count) layouts.push("dwindle")
        while (floats.length < count) floats.push(false)
        workspaceLayouts = layouts
        workspaceFloats = floats
    }

    readonly property bool perWorkspace: currentLayout === "per_workspace"
    // Targets the Lua-config tree introduced in Hyprland 0.55.
    readonly property string hyprlandConf: Quickshell.env("HOME") + "/.config/hypr/hyprland.lua"
    readonly property string workspacesConf: Quickshell.env("HOME") + "/.config/hypr/workspaces.lua"
    readonly property string scrollingDir: Quickshell.env("HOME") + "/.config/hypr/custom"

    // How many windows fit across in the scrolling layout, kept in one-value files
    // that hyprland/scrolling.lua reads on every reload.
    property real scrollingColumns: 2
    property bool scrollingCenter: false
    property bool scrollingCenterLoaded: false
    FileView {
        path: root.scrollingDir + "/scrolling.columns"
        printErrors: false
        onLoaded: root.scrollingColumns = parseFloat(text()) || 2
    }
    FileView {
        path: root.scrollingDir + "/scrolling.center"
        printErrors: false
        onLoaded: {
            root.scrollingCenter = text().trim() === "1"
            root.scrollingCenterLoaded = true
        }
        onLoadFailed: root.scrollingCenterLoaded = true
    }
    function setScrollingColumns(columns) {
        root.scrollingColumns = columns
        Quickshell.execDetached(["sh", "-c",
            'printf "%s\\n" "$1" > "$2" && hyprctl reload && hyprctl eval "MainstreamScrollingRefit()"',
            "sh", String(columns), root.scrollingDir + "/scrolling.columns"])
    }
    function setScrollingCenter(center) {
        root.scrollingCenter = center
        Quickshell.execDetached(["sh", "-c",
            'printf "%s\\n" "$1" > "$2" && hyprctl eval "hl.config({ scrolling = { focus_fit_method = $3 } })"',
            "sh", center ? "1" : "0", root.scrollingDir + "/scrolling.center", center ? "0" : "1"])
    }
    readonly property string rulesConf: Quickshell.env("HOME") + "/.config/hypr/custom/rules.lua"
    // The global layout (dwindle/master/etc) lives in hyprland/general.lua's
    // general = { layout = "..." } slot.
    readonly property string hyprGeneralConf: Quickshell.env("HOME") + "/.config/hypr/hyprland/general.lua"

    // Read general:layout, hyprland.lua, workspaces.lua, and custom/rules.lua
    // in parallel and reconcile once all four settle so the UI never jumps
    // through intermediate layouts (dwindle -> per_workspace -> float).
    property string _baseLayout: "dwindle"
    property bool _perWsActive: false
    property var _wsParsedLayouts: []
    property var _wsParsedFloatIdxs: []
    property bool _layoutProcDone: false
    property bool _hyprlandLuaDone: false
    property bool _workspacesLuaDone: false
    property bool _rulesLuaDone: false
    property bool _initialLayoutApplied: false

    function reconcileInitialLayout() {
        if (root._initialLayoutApplied) return
        if (!root._layoutProcDone || !root._hyprlandLuaDone
                || !root._workspacesLuaDone || !root._rulesLuaDone)
            return
        root._initialLayoutApplied = true

        const maxWsLen = root._wsParsedLayouts.length
        const maxFloatIdx = root._wsParsedFloatIdxs.length > 0 ? Math.max(...root._wsParsedFloatIdxs) : -1
        const needed = Math.max(10, Math.ceil(Math.max(maxWsLen, maxFloatIdx + 1) / 10) * 10)
        const layouts = new Array(needed).fill("dwindle")
        for (let i = 0; i < root._wsParsedLayouts.length; i++) {
            if (root._wsParsedLayouts[i]) layouts[i] = root._wsParsedLayouts[i]
        }
        const floats = new Array(needed).fill(false)
        for (const idx of root._wsParsedFloatIdxs) {
            if (idx >= 0 && idx < needed) floats[idx] = true
        }
        root.workspaceLayouts = layouts
        root.workspaceFloats = floats

        // If every controlled workspace is float, set the global float indicator
        if (floats.every(f => f))
            root.currentLayout = "float"
        else if (root._perWsActive)
            root.currentLayout = "per_workspace"
        else
            root.currentLayout = root._baseLayout
    }

    Process {
        id: layoutProc
        running: true
        command: ["hyprctl", "getoption", "general:layout"]
        stdout: StdioCollector { id: layoutProcOut }
        onExited: {
            const m = (layoutProcOut.text || "").match(/str:\s*(\S+)/)
            if (m) root._baseLayout = m[1].toLowerCase()
            root._layoutProcDone = true
            root.reconcileInitialLayout()
        }
    }

    // Check if tryRequire("workspaces") is uncommented in hyprland.lua
    // (per-workspace mode active).
    FileView {
        id: hyprlandLuaView
        path: root.hyprlandConf
        printErrors: false
        onLoaded: {
            root._perWsActive = /^\s*tryRequire\("workspaces"\)/m.test(text() || "")
            root._hyprlandLuaDone = true
            root.reconcileInitialLayout()
        }
        onLoadFailed: {
            root._perWsActive = false
            root._hyprlandLuaDone = true
            root.reconcileInitialLayout()
        }
    }

    // Parse workspace layouts from workspaces.lua. Each line is:
    //   hl.workspace_rule({ workspace = "N", layout = "NAME" })
    FileView {
        id: workspacesLuaView
        path: root.workspacesConf
        printErrors: false
        onLoaded: {
            const parsed = []
            for (const line of (text() || "").split("\n")) {
                const m = line.match(/workspace\s*=\s*"(\d+)"\s*,\s*layout\s*=\s*"([^"]+)"/)
                if (m) {
                    const idx = parseInt(m[1]) - 1
                    if (idx >= 0) parsed[idx] = m[2]
                }
            }
            root._wsParsedLayouts = parsed
            root._workspacesLuaDone = true
            root.reconcileInitialLayout()
        }
        onLoadFailed: {
            root._wsParsedLayouts = []
            root._workspacesLuaDone = true
            root.reconcileInitialLayout()
        }
    }

    // Parse float rules from custom/rules.lua. Each line is:
    //   hl.window_rule({ match = { workspace = "N" }, float = true })  -- ii-float-rule
    FileView {
        id: rulesLuaView
        path: root.rulesConf
        printErrors: false
        onLoaded: {
            const idxs = []
            const re = /hl\.window_rule\(\{\s*match\s*=\s*\{\s*workspace\s*=\s*"(\d+)"\s*\}\s*,\s*float\s*=\s*true\s*\}\)\s*--\s*ii-float-rule/g
            const content = text() || ""
            let m
            while ((m = re.exec(content)) !== null) {
                const idx = parseInt(m[1]) - 1
                if (idx >= 0) idxs.push(idx)
            }
            root._wsParsedFloatIdxs = idxs
            root._rulesLuaDone = true
            root.reconcileInitialLayout()
        }
        onLoadFailed: {
            root._wsParsedFloatIdxs = []
            root._rulesLuaDone = true
            root.reconcileInitialLayout()
        }
    }

    // ── Writing workspaces.lua ────────────────────────────────────────────────
    // One writer for both callers: workspaces.lua from the live list, and with
    // hyprland.lua passed too, its tryRequire("workspaces") line switched on.
    readonly property string workspacesWriterPy: `
import json, re, sys
ws_lua, layouts = sys.argv[1], json.loads(sys.argv[2])
def lua_str(s):
    return '"' + s.replace(chr(92), chr(92) * 2).replace('"', chr(92) + '"') + '"'
open(ws_lua, 'w').write(''.join('hl.workspace_rule({ workspace = "%d", layout = %s })\\n' % (i + 1, lua_str(l)) for i, l in enumerate(layouts)))
if len(sys.argv) > 3:
    hy_lua = sys.argv[3]
    text = open(hy_lua).read()
    text = re.sub(r'(?m)^(\\s*)--\\s*(tryRequire\\("workspaces"\\))', r'\\1\\2', text)
    open(hy_lua, 'w').write(text)
`

    // Both write first and reload only once the files are in place.
    Process {
        id: enablePerWsProc
        onExited: Quickshell.execDetached(["hyprctl", "reload"])
    }

    function enablePerWorkspace() {
        enablePerWsProc.command = ["python3", "-c", root.workspacesWriterPy, root.workspacesConf, JSON.stringify(root.workspaceLayouts), root.hyprlandConf]
        enablePerWsProc.running = false
        enablePerWsProc.running = true
    }

    // ── Switching to one global layout ────────────────────────────────────────
    // general.lua holds the layout, so the reload after the edit applies it.
    Process {
        id: editConfProc
        onExited: Quickshell.execDetached(["hyprctl", "reload"])
    }

    function applyLayout(name) {
        root._initialLayoutApplied = true
        if (name === root.currentLayout)
            return
        root.currentLayout = name
        if (name === "float") {
            // Float is an overlay — just add float rules, don't touch the tiling layout
            root.setFloatRules(new Array(root.workspaceLayouts.length).fill(true))
            return
        }
        // Clear float rules when switching to a non-float layout
        root.setFloatRules(new Array(root.workspaceLayouts.length).fill(false))
        if (name === "per_workspace") {
            enablePerWorkspace()
        } else {
            // Two-file edit in one Python: (a) comment out tryRequire("workspaces")
            // in hyprland.lua so we leave per-workspace mode; (b) update
            // `layout = "..."` inside the `general = { ... }` table of
            // hyprland/general.lua.
            const py =
                "import sys, re\n" +
                "hy_lua, gen_lua, layout = sys.argv[1], sys.argv[2], sys.argv[3]\n" +
                "# (a) hyprland.lua: comment out the workspaces require if active\n" +
                "text = open(hy_lua).read()\n" +
                "text = re.sub(r'(?m)^(\\s*)(?!--)(tryRequire\\(\"workspaces\"\\))', r'\\1-- \\2', text)\n" +
                "open(hy_lua, 'w').write(text)\n" +
                "# (b) hyprland/general.lua: rewrite layout = \"...\" inside general = { ... }\n" +
                "# Block-opener anchored at line start (re.M) so a doc comment\n" +
                "# mentioning `general = {` doesn't shadow the real config block.\n" +
                "text = open(gen_lua).read()\n" +
                "new_text, count = re.subn(r'(^[ \\t]*general\\s*=\\s*\\{[^}]*?layout\\s*=\\s*\")[^\"]+(\")', r'\\g<1>' + layout + r'\\g<2>', text, count=1, flags=re.S|re.M)\n" +
                "if count == 0:\n" +
                "    # No existing layout key — insert one right after `general = {`\n" +
                "    new_text = re.sub(r'(?m)^([ \\t]*)general(\\s*=\\s*\\{)', r'\\1general\\2\\n        layout = \"' + layout + r'\",', text, count=1)\n" +
                "open(gen_lua, 'w').write(new_text)\n"
            editConfProc.command = ["python3", "-c", py, root.hyprlandConf, root.hyprGeneralConf, name]
            editConfProc.running = false
            editConfProc.running = true
        }
    }

    // ── Float rule management ──────────────────────────────────────────────────
    Process { id: floatRulesProc }

    function setFloatRules(floatArr) {
        root.workspaceFloats = floatArr
        // Manage float rules in custom/rules.lua. We tag each generated line
        // with the trailing `-- ii-float-rule` marker so we can reliably remove
        // ours without touching hand-written window rules in the same file.
        const py =
            "import re, sys, json\n" +
            "conf = sys.argv[1]\n" +
            "floats = json.loads(sys.argv[2])\n" +
            "text = open(conf).read()\n" +
            "# Strip our previously-written rules (marker-tagged)\n" +
            "text = re.sub(r'(?m)^hl\\.window_rule\\(\\{.*?\\}\\)\\s*--\\s*ii-float-rule\\n?', '', text)\n" +
            "rules = []\n" +
            "for i, f in enumerate(floats):\n" +
            "    if f:\n" +
            "        rules.append('hl.window_rule({ match = { workspace = \"' + str(i + 1) + '\" }, float = true })  -- ii-float-rule')\n" +
            "if rules:\n" +
            "    text = text.rstrip() + '\\n' + '\\n'.join(rules) + '\\n'\n" +
            "else:\n" +
            "    text = text.rstrip() + '\\n'\n" +
            "open(conf, 'w').write(text)\n"
        floatRulesProc.command = ["python3", "-c", py, root.rulesConf, JSON.stringify(floatArr)]
        floatRulesProc.running = false
        floatRulesProc.running = true
    }

    // ── Process chain: update a single workspace layout ───────────────────────
    // Write workspaces.conf first, reload only after write completes.
    Process {
        id: writeWsConfProc
        onExited: Quickshell.execDetached(["hyprctl", "reload"])
    }

    function applyWorkspaceLayout(wsIndex, layout) {
        if (layout === "float") {
            // Float is an overlay — toggle the float rule, keep the tiling layout
            const floats = root.workspaceFloats.slice()
            floats[wsIndex] = true
            root.setFloatRules(floats)
            return
        }

        // Switching to a tiling layout — update workspaceLayouts and remove float rule
        const updated = root.workspaceLayouts.slice()
        updated[wsIndex] = layout
        root.workspaceLayouts = updated

        const floats = root.workspaceFloats.slice()
        floats[wsIndex] = false
        root.setFloatRules(floats)

        // Write workspaces.lua
        writeWorkspacesLua()
    }

    function writeWorkspacesLua() {
        writeWsConfProc.command = ["python3", "-c", root.workspacesWriterPy, root.workspacesConf, JSON.stringify(root.workspaceLayouts)]
        writeWsConfProc.running = false
        writeWsConfProc.running = true
    }

    function addWorkspaceGroup() {
        resizeWorkspaceArrays(workspaceLayouts.length + 10)
        setFloatRules(workspaceFloats.slice())
        writeWorkspacesLua()
    }

    function removeWorkspaceGroup() {
        if (workspaceLayouts.length <= 10) return
        resizeWorkspaceArrays(workspaceLayouts.length - 10)
        setFloatRules(workspaceFloats.slice())
        writeWorkspacesLua()
    }

    ContentSection {
        icon: "view_quilt"
        title: Translation.tr("Layout")

        ContentSubsection {
            title: Translation.tr("Window Layout")

            // ── 2×2 grid: Dwindle, Master, Scrolling, Monocle ────────────────
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                rowSpacing: 16
                columnSpacing: 16

                // ── Dwindle ───────────────────────────────────────────────────
                LayoutCard {
                    id: dwindleCard
                    layout: "dwindle"
                    title: "Dwindle (default)"
                    subtitle: Translation.tr("Each new window splits the last in half")
                    Rectangle {
                        x: 0; y: 0; width: parent.width * 0.54; height: parent.height
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        Column { x: 7; y: 15; spacing: 4
                            Repeater { model: [38, 28, 40, 24]
                                Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                            }
                        }
                        StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 5 }
                            text: "1"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                    }
                    Rectangle {
                        x: parent.width * 0.54 + 3; y: 0
                        width: parent.width * 0.46 - 3; height: parent.height * 0.5 - 2
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                        StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                            text: "2"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                    }
                    Rectangle {
                        x: parent.width * 0.54 + 3; y: parent.height * 0.5 + 2
                        width: (parent.width * 0.46 - 3) * 0.54; height: parent.height * 0.5 - 2
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                        StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                            text: "3"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                    }
                    Rectangle {
                        x: parent.width * 0.54 + 3 + (parent.width * 0.46 - 3) * 0.54 + 2
                        y: parent.height * 0.5 + 2
                        width: (parent.width * 0.46 - 3) * 0.46 - 2; height: parent.height * 0.5 - 2
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                        StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                            text: "4"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                    }
                }

                // ── Master ────────────────────────────────────────────────────
                LayoutCard {
                    id: masterCard
                    layout: "master"
                    title: "Master"
                    subtitle: Translation.tr("One main window with a side stack")
                    Rectangle {
                        x: 0; y: 0; width: parent.width * 0.57; height: parent.height
                        radius: 3
                        color: masterCard.sel ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.08) : Appearance.colors.colLayer3
                        border.width: 1
                        border.color: masterCard.sel ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.5) : Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        Column { x: 7; y: 15; spacing: 4
                            Repeater { model: [38, 26, 42, 20, 36]
                                Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                            }
                        }
                        StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 5 }
                            text: "M"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.45 }
                    }
                    Rectangle {
                        x: parent.width * 0.57 + 3; y: 0
                        width: parent.width * 0.43 - 3; height: parent.height / 3 - 2
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                    }
                    Rectangle {
                        x: parent.width * 0.57 + 3; y: parent.height / 3 + 1
                        width: parent.width * 0.43 - 3; height: parent.height / 3 - 2
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                    }
                    Rectangle {
                        x: parent.width * 0.57 + 3; y: parent.height * 2 / 3 + 2
                        width: parent.width * 0.43 - 3; height: parent.height / 3 - 2
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                    }
                }

                // ── Scrolling ─────────────────────────────────────────────────
                LayoutCard {
                    id: scrollingCard
                    layout: "scrolling"
                    title: "Scrolling"
                    subtitle: Translation.tr("Horizontally scrollable window columns")
                    clipPreview: true
                    Rectangle {
                        x: -18; y: 4; width: 24; height: parent.height - 8
                        radius: 3; opacity: 0.45; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    }
                    Row {
                        x: 10; y: 0; width: parent.width - 14; height: parent.height; spacing: 4
                        Repeater {
                            model: 3
                            Rectangle {
                                width: (parent.width - 8) / 3; height: parent.height
                                radius: 3; color: Appearance.colors.colLayer3
                                border.width: 1; border.color: Appearance.colors.colOutlineVariant
                                Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                                    Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.3 }
                                }
                                Column { x: 5; y: 14; spacing: 3
                                    Repeater { model: [20, 14, 22, 12]
                                        Rectangle { width: modelData; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                                    }
                                }
                            }
                        }
                    }
                    Rectangle {
                        x: parent.width - 6; y: 4; width: 20; height: parent.height - 8
                        radius: 3; opacity: 0.5; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    }
                    MaterialSymbol {
                        x: -2; anchors.verticalCenter: parent.verticalCenter
                        text: "chevron_left"; iconSize: 16; z: 3
                        color: scrollingCard.sel ? Appearance.colors.colPrimary : Appearance.colors.colSubtext; opacity: 0.75
                    }
                    MaterialSymbol {
                        anchors.right: parent.right; anchors.rightMargin: -2
                        anchors.verticalCenter: parent.verticalCenter
                        text: "chevron_right"; iconSize: 16; z: 3
                        color: scrollingCard.sel ? Appearance.colors.colPrimary : Appearance.colors.colSubtext; opacity: 0.75
                    }
                }

                // ── Monocle ───────────────────────────────────────────────────
                LayoutCard {
                    id: monocleCard
                    layout: "monocle"
                    title: "Monocle"
                    subtitle: Translation.tr("One fullscreen window at a time")
                    Rectangle {
                        x: 10; y: 8; width: parent.width - 20; height: parent.height - 18
                        radius: 3; opacity: 0.38; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    }
                    Rectangle {
                        x: 5; y: 4; width: parent.width - 10; height: parent.height - 10
                        radius: 3; opacity: 0.65; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    }
                    Rectangle {
                        x: 0; y: 0; width: parent.width; height: parent.height
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        Column { x: 8; y: 15; spacing: 4
                            Repeater { model: [55, 38, 60, 28, 50]
                                Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                            }
                        }
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom; anchors.bottomMargin: 6
                            spacing: 5
                            Repeater {
                                model: 4
                                Rectangle {
                                    width: index === 0 ? 16 : 6; height: 4; radius: 2
                                    color: index === 0 ? (monocleCard.sel ? Appearance.colors.colPrimary : Appearance.colors.colSubtext) : Appearance.colors.colSubtext
                                    opacity: index === 0 ? 0.85 : 0.3
                                }
                            }
                        }
                    }
                }

                // ── Scrolling options ─────────────────────────────────────────────
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.columnSpan: 2
                    spacing: 4
                    visible: root.currentLayout === "scrolling"
                        || (root.perWorkspace && root.workspaceLayouts.includes("scrolling"))

                    ConfigComboBox {
                        icon: "view_column"
                        text: Translation.tr("Window width")
                        model: [
                            { displayName: Translation.tr("Halves (default)"), value: 2 },
                            { displayName: Translation.tr("Two-thirds"), value: 1.5 },
                            { displayName: Translation.tr("Thirds"), value: 3 }
                        ]
                        currentIndex: Math.max(0, model.findIndex(item => item.value === root.scrollingColumns))
                        onActivated: index => root.setScrollingColumns(model[index].value)
                    }
                    StyledText {
                        Layout.fillWidth: true
                        Layout.topMargin: 6
                        Layout.bottomMargin: 6
                        Layout.leftMargin: 8
                        Layout.rightMargin: 8
                        wrapMode: Text.Wrap
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        text: root.scrollingColumns === 3
                            ? Translation.tr("One window fills the screen, two take half each, and three or more take a third each")
                            : root.scrollingColumns === 1.5
                            ? Translation.tr("One window fills the screen, and two or more take two-thirds each, with the next one showing beside it")
                            : Translation.tr("One window fills the screen, and two or more take half each")
                    }
                    ConfigSwitch {
                        buttonIcon: "center_focus_strong"
                        text: Translation.tr("Keep the focused window centered")
                        checked: root.scrollingCenter
                        animateChanges: root.scrollingCenterLoaded
                        acceptsInput: root.scrollingCenterLoaded
                        onCheckedChanged: if (root.scrollingCenterLoaded && checked !== root.scrollingCenter) root.setScrollingCenter(checked)
                    }
                }

                // ── Float ─────────────────────────────────────────────────
                LayoutCard {
                    id: floatCard
                    layout: "float"
                    title: "Float"
                    subtitle: Translation.tr("All windows float freely on the desktop")
                    // Scattered floating windows at various sizes and positions
                    Rectangle {
                        x: parent.width * 0.05; y: parent.height * 0.35
                        width: parent.width * 0.35; height: parent.height * 0.55
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        Column { x: 5; y: 14; spacing: 3
                            Repeater { model: [20, 14, 18]
                                Rectangle { width: modelData; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                            }
                        }
                    }
                    Rectangle {
                        x: parent.width * 0.25; y: parent.height * 0.05
                        width: parent.width * 0.42; height: parent.height * 0.52
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        Column { x: 7; y: 15; spacing: 4
                            Repeater { model: [28, 20, 30, 16]
                                Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                            }
                        }
                    }
                    Rectangle {
                        x: parent.width * 0.55; y: parent.height * 0.38
                        width: parent.width * 0.38; height: parent.height * 0.55
                        radius: 3; color: Appearance.colors.colLayer3
                        border.width: 1; border.color: Appearance.colors.colOutlineVariant
                        Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        Column { x: 5; y: 14; spacing: 3
                            Repeater { model: [22, 16, 20]
                                Rectangle { width: modelData; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                            }
                        }
                    }
                }

                // ── Title Bars ────────────────────────────────────────────
                Item {
                    id: titleBarCard
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: titleBarCol.implicitHeight

                    ColumnLayout {
                        id: titleBarCol
                        width: parent.width
                        spacing: 6

                        PreviewChoiceFrame {
                            selected: TitleBars.enabled

                            // Dwindle-style layout but with prominent title bars
                            TitledMiniWindow {
                                x: 0; y: 0; width: parent.width * 0.54; height: parent.height
                                titleWidth: 20
                                Column { x: 7; y: 20; spacing: 4
                                    Repeater { model: [38, 28, 40, 24]
                                        Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                                    }
                                }
                            }
                            TitledMiniWindow {
                                x: parent.width * 0.54 + 3; y: 0
                                width: parent.width * 0.46 - 3; height: parent.height * 0.5 - 2
                                titleWidth: 14
                            }
                            TitledMiniWindow {
                                x: parent.width * 0.54 + 3; y: parent.height * 0.5 + 2
                                width: parent.width * 0.46 - 3; height: parent.height * 0.5 - 2
                                titleWidth: 14
                            }
                        }

                        // Toggle centered below the card. All the file-edit and
                        // plugin load/unload mechanics live in the TitleBars
                        // service so this page and Settings → Interface can't
                        // drift out of sync (they used to — see TitleBars.qml
                        // for the full story).
                        ConfigSwitch {
                            Layout.alignment: Qt.AlignHCenter
                            buttonIcon: "title"
                            text: Translation.tr("Title Bars")
                            checked: TitleBars.enabled
                            animateChanges: TitleBars.enabledLoaded
                            acceptsInput: TitleBars.enabledLoaded
                            onCheckedChanged: if (TitleBars.enabledLoaded) TitleBars.setEnabled(checked)
                            tooltipText: Translation.tr("Show title bars on windows")
                        }
                    }
                }

            } // GridLayout

            // ── Per Workspace — centered in its own row ───────────────────────
            Item {
                Layout.fillWidth: true
                Layout.topMargin: 16
                implicitHeight: perWsCard.implicitHeight

                LayoutCard {
                    id: perWsCard
                    width: parent.width
                    anchors.horizontalCenter: parent.horizontalCenter
                    layout: "per_workspace"
                    title: Translation.tr("Per Workspace")
                    subtitle: Translation.tr("Choose a different layout for each workspace")
                    previewHeight: wsDiagGrid.implicitHeight + 20

                    // 2 rows × 5 columns = workspaces 1–10
                    GridLayout {
                        id: wsDiagGrid
                        anchors { top: parent.top; left: parent.left; right: parent.right }
                        columns: 5; rows: 2; columnSpacing: 4; rowSpacing: 4

                        // Cell width = (total width minus 4 inner column gaps) / 5 columns
                        readonly property real cellW: Math.max(1, (width - 4 * columnSpacing) / columns)
                        // Each tile is 16:9 landscape
                        readonly property real cellH: Math.round(cellW * 9 / 16)

                        Repeater {
                            model: 10
                            MiniWs {
                                required property int index
                                Layout.fillWidth: true
                                Layout.preferredHeight: wsDiagGrid.cellH
                                wsNum: index + 1
                                wsLayout: root.workspaceLayouts[index]
                                wsFloat: root.workspaceFloats[index]
                                selected: perWsCard.sel
                            }
                        }
                    }
                }
            } // Per Workspace row


            // ── Workspace Layout Picker ───────────────────────────────────────
            // Fades in and becomes interactive only when Per Workspace is active
            Item {
                Layout.fillWidth: true
                implicitHeight: wsPickerCol.implicitHeight
                opacity: root.perWorkspace ? 1.0 : 0.32
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

                ColumnLayout {
                    id: wsPickerCol
                    width: parent.width
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 8
                        spacing: 8
                        MaterialSymbol { text: "grid_view"; iconSize: 16; color: Appearance.colors.colSubtext }
                        StyledText {
                            text: Translation.tr("Workspace Layouts")
                            font.pixelSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnLayer1
                        }
                        Item { Layout.fillWidth: true }
                        // Dimmed at the ten-workspace minimum rather than hidden.
                        MouseArea {
                            enabled: root.perWorkspace && root.workspaceLayouts.length > 10
                            implicitWidth: 26
                            implicitHeight: 26
                            hoverEnabled: true
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.removeWorkspaceGroup()
                            Rectangle {
                                anchors.fill: parent
                                opacity: root.workspaceLayouts.length > 10 ? 1 : 0.4
                                radius: Appearance.rounding.small
                                color: parent.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2
                                border.width: 1
                                border.color: Appearance.colors.colOutlineVariant
                                Behavior on color { ColorAnimation { duration: 100 } }
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "remove"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer2
                                }
                            }
                        }
                        MouseArea {
                            enabled: root.perWorkspace
                            implicitWidth: 26
                            implicitHeight: 26
                            hoverEnabled: true
                            cursorShape: root.perWorkspace ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.addWorkspaceGroup()
                            Rectangle {
                                anchors.fill: parent
                                radius: Appearance.rounding.small
                                color: parent.containsMouse ? Appearance.colors.colLayer3 : Appearance.colors.colLayer2
                                border.width: 1
                                border.color: Appearance.colors.colOutlineVariant
                                Behavior on color { ColorAnimation { duration: 100 } }
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "add"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer2
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true; height: 1
                        Layout.topMargin: 6; Layout.bottomMargin: 8
                        color: Appearance.colors.colOutlineVariant; opacity: 0.4
                    }

                    // One row per controlled workspace
                    Repeater {
                        model: root.workspaceLayouts.length
                        RowLayout {
                            id: wsRow
                            required property int index

                            Layout.fillWidth: true
                            Layout.bottomMargin: 6
                            spacing: 10
                            enabled: root.perWorkspace

                            // Numbered badge
                            Rectangle {
                                width: 28; height: 28; radius: 14
                                color: Appearance.colors.colLayer2
                                border.width: 1; border.color: Appearance.colors.colOutlineVariant
                                StyledText {
                                    anchors.centerIn: parent
                                    text: String(wsRow.index + 1)
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnLayer1
                                }
                            }

                            StyledText {
                                text: Translation.tr("Workspace %1").arg(wsRow.index + 1)
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colSubtext
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                            }

                            // True radio pills — exactly one active per workspace row
                            Repeater {
                                model: [
                                    { key: "dwindle",   label: "Dwindle"   },
                                    { key: "master",    label: "Master"    },
                                    { key: "scrolling", label: "Scrolling" },
                                    { key: "monocle",   label: "Monocle"   },
                                    { key: "float",     label: "Float"     }
                                ]

                                MouseArea {
                                    implicitWidth: pill.implicitWidth
                                    implicitHeight: 28
                                    hoverEnabled: true
                                    cursorShape: root.perWorkspace ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    // Only fire if this option isn't already the active one (radio)
                                    onClicked: {
                                        if (root.perWorkspace && !active)
                                            root.applyWorkspaceLayout(wsRow.index, modelData.key)
                                    }
                                    // Active when THIS workspace's layout matches THIS pill's key
                                    readonly property bool active: modelData.key === "float"
                                        ? root.workspaceFloats[wsRow.index] === true
                                        : (!root.workspaceFloats[wsRow.index] && root.workspaceLayouts[wsRow.index] === modelData.key)

                                    Rectangle {
                                        id: pill
                                        anchors.fill: parent
                                        implicitWidth: pillTxt.implicitWidth + 20
                                        radius: Appearance.rounding.full
                                        color: parent.active
                                            ? Appearance.colors.colPrimary
                                            : (parent.containsMouse && root.perWorkspace
                                                ? Appearance.colors.colLayer3
                                                : Appearance.colors.colLayer2)
                                        border.width: parent.active ? 0 : 1
                                        border.color: Appearance.colors.colOutlineVariant
                                        Behavior on color { enabled: root.perWorkspace; ColorAnimation { duration: 100 } }

                                        StyledText {
                                            id: pillTxt
                                            anchors.centerIn: parent
                                            text: modelData.label
                                            font.pixelSize: Appearance.font.pixelSize.small
                                            color: parent.parent.active
                                                ? Appearance.colors.colOnPrimary
                                                : Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } // Workspace picker

        } // ContentSubsection
    } // ContentSection
}
