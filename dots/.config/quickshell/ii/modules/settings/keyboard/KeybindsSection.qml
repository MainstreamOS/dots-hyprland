pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settings.keybinds

ContentSection {
    id: root
    icon: "keyboard"
    title: Translation.tr("Keybinds")

    readonly property string userPath: HyprlandKeybindsRaw.userPath
    readonly property string captureSubmapName: "qs_keybind_capture"
    readonly property string editorScript: Quickshell.shellPath("scripts/hyprland/edit_keybinds.py")

    property bool showHidden: true
    property string searchTerm: ""

    Dispatchers {
        id: dispatchers
    }

    // ── Merged data ──────────────────────────────────────────────────────
    property var merged: ({ owned: [], locked: [] })

    function _refreshMerged() {
        merged = HyprlandKeybindsRaw.buildMergedList()
    }

    // The default and user files are parsed by separate processes, each
    // reporting on its own, so one rebuild waits for both.
    Timer {
        id: mergeTimer
        interval: 100
        onTriggered: root._refreshMerged()
    }

    Connections {
        target: HyprlandKeybindsRaw
        function onReloaded() { mergeTimer.restart() }
    }

    Component.onCompleted: {
        HyprlandKeybindsRaw.refresh()
        _editFile("ensure_submap", { name: root.captureSubmapName })
        _refreshMerged()
    }

    // ── Writing the user keybind file ─────────────────────────────────────
    // Edits queue rather than restart the writer: a restart kills the edit in
    // flight, and the next one would act on lines the first had moved.
    property var _pendingEdits: []
    property bool _reloadAfterEdits: false

    Process {
        id: writeFileProc
        stdout: StdioCollector { id: writeOutput }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0 && writeOutput.text.indexOf("changed") >= 0)
                root._reloadAfterEdits = true
            if (root._pendingEdits.length > 0) {
                root._runNextEdit()
            } else if (root._reloadAfterEdits) {
                root._reloadAfterEdits = false
                Quickshell.execDetached(["hyprctl", "reload"])
            }
        }
    }

    function _editFile(op, payload) {
        _pendingEdits = _pendingEdits.concat([{ op: op, payload: payload }])
        if (!writeFileProc.running)
            _runNextEdit()
    }

    function _runNextEdit() {
        const next = _pendingEdits[0]
        _pendingEdits = _pendingEdits.slice(1)
        writeFileProc.command = ["python3", root.editorScript, root.userPath, next.op, JSON.stringify(next.payload)]
        writeFileProc.running = true
    }

    // ── User actions ──────────────────────────────────────────────────────
    // Bind types compared without the description flag, letters in one order:
    // bindld and binddl both come out as bindl.
    function _functionalType(bt) {
        return "bind" + (bt || "bind").slice(4).replace(/d/g, "").split("").sort().join("")
    }

    // Does `bind` functionally match a bind in hyprland/keybinds.lua? The
    // description is cosmetic and ignored. A match means the edit restores a
    // default, so nothing is written for it.
    function _matchesDefault(bind) {
        const defaults = HyprlandKeybindsRaw.defaultData.binds || []
        const tCombo = HyprlandKeybindsRaw._comboKey(bind.mods, bind.key)
        const tBT = _functionalType(bind.bindType)
        const tDisp = bind.dispatcher || ""
        const tArgs = String(bind.args || "").trim()
        return defaults.some(d => _functionalType(d.bindType) === tBT
            && HyprlandKeybindsRaw._comboKey(d.mods, d.key) === tCombo
            && (d.dispatcher || "") === tDisp
            && String(d.args || "").trim() === tArgs)
    }

    function actionAdd(bind) {
        if (_matchesDefault(bind))
            return
        _editFile("append", { bind: bind })
    }

    function actionEdit(oldBind, newBind) {
        // Edited back to a default: the user line and its unbind go, and the
        // reload brings the default back.
        if (_matchesDefault(newBind)) {
            actionDelete(oldBind)
            return
        }
        _editFile("replace", { lineNumber: oldBind.lineNumber, raw: oldBind.raw, bind: newBind })
    }

    function actionOverride(lockedBind, newBind) {
        if (_matchesDefault(newBind))
            return
        _editFile("override", { bind: newBind, origMods: lockedBind.mods, origKey: lockedBind.key })
    }

    function actionDelete(bind) {
        _editFile("delete_with_unbind_cleanup", {
            lineNumber: bind.lineNumber,
            raw: bind.raw,
            mods: bind.mods,
            key: bind.key
        })
    }

    // ── Filtering ─────────────────────────────────────────────────────────
    // The name a row shows: the bind's own description first, then the
    // settings-side name table, then the raw action as the last resort.
    function _bindDisplayName(b) {
        if (b.comment && b.comment.length > 0) return b.comment
        const friendly = dispatchers.friendlyBindName(b.dispatcher || "", b.args || "")
        if (friendly.length > 0) return friendly
        return dispatchers.formatBindAction(b.bindType || "", b.dispatcher || "", b.args || "")
    }

    function _filterBind(b) {
        if (!root.showHidden && b.isHidden) return false
        if (b.submap && b.submap !== "global") return false
        const term = root.searchTerm.toLowerCase()
        if (!term) return true
        // Search what the rows show: the plain-words name, not the command
        // behind it, so "play" finds media keys without anyone knowing about
        // playerctl. The raw action still matches for unnamed binds through
        // the display-name fallback.
        const shortcut = dispatchers.formatShortcut(b.mods || [], b.key || "").toLowerCase()
        const name = root._bindDisplayName(b).toLowerCase()
        const cat = dispatchers.categoryById(dispatchers.categorizeBind(b.bindType || "", b.dispatcher || "")).label.toLowerCase()
        return shortcut.indexOf(term) >= 0 || name.indexOf(term) >= 0 || cat.indexOf(term) >= 0
    }

    function _binsByCategory() {
        // Only non-hidden binds go into per-dispatcher categories.
        // Hidden binds collect into _hiddenBinds and render as a single
        // group at the bottom — keeps the main view tidy when there are
        // many [hidden]-tagged defaults.
        const result = {}
        for (const cat of dispatchers.categories) result[cat.id] = []
        const owned = (merged.owned || []).filter(_filterBind)
        const locked = (merged.locked || []).filter(_filterBind)
        for (const b of owned) {
            if (b.isHidden) continue
            const cid = dispatchers.categorizeBind(b.bindType || "", b.dispatcher || "")
            if (!result[cid]) result[cid] = []
            result[cid].push(b)
        }
        for (const b of locked) {
            if (b.isHidden) continue
            const cid = dispatchers.categorizeBind(b.bindType || "", b.dispatcher || "")
            if (!result[cid]) result[cid] = []
            result[cid].push(b)
        }
        return result
    }

    function _collectHidden() {
        if (!showHidden) return []
        const all = (merged.owned || []).concat(merged.locked || [])
        return all.filter(b => b && b.isHidden && _filterBind(b))
    }

    property var _bindsByCat: ({})
    property var _hiddenBinds: []
    function _recomputeCategoryMap() {
        _bindsByCat = _binsByCategory()
        _hiddenBinds = _collectHidden()
    }

    onMergedChanged:    _recomputeCategoryMap()
    onShowHiddenChanged: _recomputeCategoryMap()
    onSearchTermChanged: _recomputeCategoryMap()

    function _totalVisible() {
        let n = 0
        for (const k in _bindsByCat) n += _bindsByCat[k].length
        n += (_hiddenBinds || []).length
        return n
    }

    // ── Edit dialog state ─────────────────────────────────────────────────
    property var _editingOldBind: null
    property var _overridingLockedBind: null

    function openAdd() {
        editDialog.mode = "add"
        editDialog.initialBindType = "bind"
        editDialog.initialMods = []
        editDialog.initialKey = ""
        editDialog.initialDispatcher = "exec"
        editDialog.initialArgs = ""
        editDialog.initialCategoryId = "apps"
        editDialog.allBinds = (merged.owned || []).concat(merged.locked || [])
        _editingOldBind = null
        _overridingLockedBind = null
        editDialog.show = true
    }

    function openEdit(bind) {
        editDialog.mode = "edit"
        editDialog.initialBindType = bind.bindType || "bind"
        editDialog.initialMods = bind.mods || []
        editDialog.initialKey = bind.key || ""
        editDialog.initialDispatcher = bind.dispatcher || ""
        editDialog.initialArgs = bind.args || ""
        editDialog.initialCategoryId = dispatchers.categorizeBind(bind.bindType || "", bind.dispatcher || "")
        editDialog.allBinds = (merged.owned || []).concat(merged.locked || [])
        _editingOldBind = bind
        _overridingLockedBind = null
        editDialog.show = true
    }

    function openOverride(bind) {
        editDialog.mode = "override"
        editDialog.initialBindType = bind.bindType || "bind"
        editDialog.initialMods = bind.mods || []
        editDialog.initialKey = bind.key || ""
        editDialog.initialDispatcher = bind.dispatcher || ""
        editDialog.initialArgs = bind.args || ""
        editDialog.initialCategoryId = dispatchers.categorizeBind(bind.bindType || "", bind.dispatcher || "")
        editDialog.allBinds = (merged.owned || []).concat(merged.locked || [])
        _editingOldBind = null
        _overridingLockedBind = bind
        editDialog.show = true
    }

    // ── UI ────────────────────────────────────────────────────────────────
        // Header controls
        ContentSubsection {
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    MaterialTextField {
                        Layout.fillWidth: true
                        placeholderText: Translation.tr("Filter keybinds…")
                        text: root.searchTerm
                        onTextEdited: root.searchTerm = text
                    }

                    RippleButton {
                        Layout.preferredHeight: 40
                        Layout.preferredWidth: contentItem.implicitWidth + 24
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        colRipple: Appearance.colors.colPrimaryActive
                        contentItem: RowLayout {
                            spacing: 6
                            anchors.centerIn: parent
                            MaterialSymbol { text: "add"; iconSize: 18; color: Appearance.colors.colOnPrimary }
                            StyledText {
                                text: Translation.tr("Add")
                                color: Appearance.colors.colOnPrimary
                                font.pixelSize: Appearance.font.pixelSize.small
                            }
                        }
                        onClicked: root.openAdd()
                    }
                }

                StyledText {
                    visible: (root.merged.locked || []).length > 0
                    Layout.fillWidth: true
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    text: Translation.tr("Click the edit icon to replace one in your custom file.")
                    wrapMode: Text.Wrap
                }
            }
        }

        // ── Categorized list ─────────────────────────────────────────────
        Repeater {
            model: dispatchers.categories
            delegate: ContentSubsection {
                required property var modelData
                visible: (root._bindsByCat[modelData.id] || []).length > 0
                title: modelData.label

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Repeater {
                        model: root._bindsByCat[modelData.id] || []
                        delegate: BindRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            bind: modelData
                            categoryIcon: root._bindsByCat[modelData.dispatcherCategory] !== undefined
                                ? root._bindsByCat[modelData.dispatcherCategory].icon
                                : ""
                            onEditRequested: root.openEdit(modelData)
                            onOverrideRequested: root.openOverride(modelData)
                            onDeleteRequested: root.actionDelete(modelData)
                        }
                    }
                }
            }
        }

        // ── Hidden binds (always at the bottom) ───────────────────────────
        ContentSubsection {
            visible: (root._hiddenBinds || []).length > 0
            title: Translation.tr("Hidden")

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                StyledText {
                    Layout.fillWidth: true
                    text: Translation.tr("Tagged [hidden] in your config — kept off the cheatsheet but still active.")
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    wrapMode: Text.Wrap
                }

                Repeater {
                    model: root._hiddenBinds || []
                    delegate: BindRow {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        bind: modelData
                        onEditRequested: root.openEdit(modelData)
                        onOverrideRequested: root.openOverride(modelData)
                        onDeleteRequested: root.actionDelete(modelData)
                    }
                }
            }
        }

        // Empty state
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 120
            visible: root._totalVisible() === 0
            ColumnLayout {
                anchors.centerIn: parent
                spacing: 6
                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    text: "search_off"
                    iconSize: 36
                    color: Appearance.colors.colSubtext
                }
                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.searchTerm
                        ? Translation.tr("No keybinds match \"%1\"").arg(root.searchTerm)
                        : Translation.tr("No keybinds to show")
                    color: Appearance.colors.colSubtext
                }
            }
        }
    // ── Inline row component ─────────────────────────────────────────────
    component BindRow: Rectangle {
        id: bindRow
        property var bind
        property string categoryIcon: ""
        signal editRequested()
        signal overrideRequested()
        signal deleteRequested()

        readonly property bool isOwned: bind ? !!bind.isOwned : false
        readonly property bool isHidden: bind ? !!bind.isHidden : false

        implicitHeight: rowLayout.implicitHeight + 16
        radius: Appearance.rounding.normal
        color: hoverArea.containsMouse
            ? Appearance.colors.colLayer2Hover
            : ColorUtils.transparentize(Appearance.colors.colLayer2, 1)

        Behavior on color {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }

        MouseArea {
            id: hoverArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: bindRow.isOwned ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: { if (bindRow.isOwned) bindRow.editRequested() }
        }

        RowLayout {
            id: rowLayout
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            // Hidden indicator
            MaterialSymbol {
                visible: bindRow.isHidden
                text: "visibility_off"
                iconSize: 14
                color: Appearance.colors.colSubtext
                opacity: 0.5
            }

            // Key pills
            Row {
                Layout.preferredWidth: implicitWidth
                spacing: 4
                Repeater {
                    model: (bindRow.bind && bindRow.bind.mods) ? bindRow.bind.mods.filter(m => m && m.length > 0) : []
                    delegate: KeyboardKey {
                        required property var modelData
                        key: modelData
                    }
                }
                StyledText {
                    visible: bindRow.bind && bindRow.bind.mods && bindRow.bind.mods.filter(m => m && m.length > 0).length > 0
                             && bindRow.bind.key && bindRow.bind.key.length > 0
                    text: "+"
                    color: Appearance.colors.colSubtext
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 2
                    rightPadding: 2
                }
                KeyboardKey {
                    visible: bindRow.bind && bindRow.bind.key && bindRow.bind.key.length > 0
                    key: bindRow.bind ? bindRow.bind.key : ""
                }
            }

            // Action name. What the bind does in plain words, from its
            // description or the settings-side name table; the raw command
            // only shows when neither knows the bind, so a user's own
            // additions are never mislabeled.
            StyledText {
                Layout.fillWidth: true
                text: bindRow.bind ? root._bindDisplayName(bindRow.bind) : ""
                color: Appearance.colors.colOnLayer1
                font.pixelSize: Appearance.font.pixelSize.small
                elide: Text.ElideRight
            }

            // Locked badge — relies on the adjacent Override button's
            // tooltip ("Override this keybind") to convey meaning. Adding
            // a StyledToolTip here would always render (the symbol has no
            // hovered property, so the tooltip's hover gate falls through).
            MaterialSymbol {
                visible: !bindRow.isOwned
                text: "lock"
                iconSize: 16
                color: Appearance.colors.colSubtext
                opacity: 0.6
            }

            // Override button (locked rows)
            RippleButton {
                visible: !bindRow.isOwned
                buttonRadius: Appearance.rounding.full
                implicitWidth: 30
                implicitHeight: 30
                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer3, 1)
                colBackgroundHover: Appearance.colors.colLayer3Hover
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "edit"
                    iconSize: 16
                    color: Appearance.colors.colOnLayer1
                }
                onClicked: bindRow.overrideRequested()
                StyledToolTip { text: Translation.tr("Override this keybind") }
            }

            // Edit button (owned rows)
            RippleButton {
                visible: bindRow.isOwned
                buttonRadius: Appearance.rounding.full
                implicitWidth: 30
                implicitHeight: 30
                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer3, 1)
                colBackgroundHover: Appearance.colors.colLayer3Hover
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "edit"
                    iconSize: 16
                    color: Appearance.colors.colOnLayer1
                }
                onClicked: bindRow.editRequested()
                StyledToolTip { text: Translation.tr("Edit") }
            }

            // Delete button (owned rows)
            RippleButton {
                visible: bindRow.isOwned
                buttonRadius: Appearance.rounding.full
                implicitWidth: 30
                implicitHeight: 30
                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer3, 1)
                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.8)
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "delete"
                    iconSize: 16
                    color: Appearance.colors.colError
                }
                onClicked: bindRow.deleteRequested()
                StyledToolTip { text: Translation.tr("Delete") }
            }
        }
    }

    // ── Edit dialog overlay ──────────────────────────────────────────────
    // Note: the dialog reparents itself to the Window's content item in
    // its own Component.onCompleted to escape the settings page's scroll
    // layout. We don't set anchors here.
    KeybindEditDialog {
        id: editDialog
        z: 1000
        dispatchers: dispatchers
        onApplied: (bindType, mods, key, dispatcher, args) => {
            const newBind = {
                bindType: bindType,
                mods: mods,
                key: key,
                dispatcher: dispatcher,
                args: args
            }
            if (root._editingOldBind) {
                root.actionEdit(root._editingOldBind, newBind)
            } else if (root._overridingLockedBind) {
                root.actionOverride(root._overridingLockedBind, newBind)
            } else {
                root.actionAdd(newBind)
            }
            editDialog.show = false
        }
        onDismissed: { /* no-op */ }
    }
}
