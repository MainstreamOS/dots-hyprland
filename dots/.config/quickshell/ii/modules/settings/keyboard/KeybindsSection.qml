pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settings.keybinds
import qs.services.settings

ContentSection {
    id: root
    icon: "keyboard"
    title: Translation.tr("Keybinds")

    readonly property string userPath: HyprlandKeybindsRaw.userPath
    readonly property string editorScript: Quickshell.shellPath("scripts/hyprland/edit_keybinds.py")

    property string searchInput: ""
    property string searchTerm: ""
    readonly property string lowerSearchTerm: searchTerm.toLowerCase()

    Timer {
        id: searchDebounce
        interval: 140
        repeat: false
        onTriggered: root.searchTerm = root.searchInput
    }

    Dispatchers {
        id: dispatchers
    }

    // Read by the window, which can't find the dialog under this page.
    readonly property bool editorOpen: editDialogLoader.item?.show ?? false

    // ── Merged data ──────────────────────────────────────────────────────
    property var merged: ({ owned: [], locked: [] })

    function _refreshMerged() {
        merged = HyprlandKeybindsRaw.buildMergedList()
    }

    Connections {
        target: HyprlandKeybindsRaw
        function onReloaded() { root._refreshMerged() }
    }

    Component.onCompleted: {
        if (HyprlandKeybindsRaw.loaded)
            _refreshMerged()
        HyprlandKeybindsRaw.refresh()
    }

    // ── Writing the user keybind file ─────────────────────────────────────
    // Edits queue rather than restart the writer: a restart kills the edit in
    // flight, and the next one would act on lines the first had moved.
    property var _pendingEdits: []
    property bool _reloadAfterEdits: false

    Process {
        id: writeFileProc
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0)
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

    // An unbind left by an earlier edit, or written by hand, keeps the default off.
    function _defaultWorks(bind) {
        const combo = HyprlandKeybindsRaw._comboKey(bind.mods, bind.key)
        return _matchesDefault(bind) && !(HyprlandKeybindsRaw.userData.unbinds || [])
            .some(u => HyprlandKeybindsRaw._comboKey(u.mods, u.key) === combo)
    }

    function actionAdd(bind) {
        if (_defaultWorks(bind))
            return
        _editFile("append", { bind: bind })
    }

    function actionEdit(oldBind, newBind) {
        // Edited back to a default: the user line and its unbind go, and the
        // reload brings the default back. The line stays if another unbind keeps it off.
        if (_matchesDefault(newBind)) {
            _editFile("restore_default", {
                lineNumber: oldBind.lineNumber,
                raw: oldBind.raw,
                mods: oldBind.mods,
                key: oldBind.key,
                bind: newBind
            })
            return
        }
        _editFile("replace", { lineNumber: oldBind.lineNumber, raw: oldBind.raw, bind: newBind })
    }

    function actionOverride(lockedBind, newBind) {
        if (_defaultWorks(newBind))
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
        if (b.comment && b.comment.length > 0) return Translation.tr(b.comment)
        const friendly = dispatchers.friendlyBindName(b.dispatcher || "", b.args || "")
        if (friendly.length > 0) return friendly
        return dispatchers.formatBindAction(b.bindType || "", b.dispatcher || "", b.args || "")
    }

    function _bindSearchText(b, catLabel) {
        // Search what the rows show: the plain-words name, not the command
        // behind it, so "play" finds media keys without anyone knowing about
        // playerctl. The raw action still matches for unnamed binds through
        // the display-name fallback.
        const shortcut = dispatchers.formatShortcut(b.mods || [], b.key || "").toLowerCase()
        const name = root._bindDisplayName(b).toLowerCase()
        return shortcut + "\n" + name + "\n" + catLabel
    }

    function _matchesSearch(b, lowerTerm) {
        if (!lowerTerm) return true
        return b && b._searchText ? b._searchText.indexOf(lowerTerm) >= 0 : false
    }

    // Hidden binds collect into one group at the bottom instead of their
    // categories, which keeps the main view tidy. Category arrays stay stable
    // across search keystrokes — filtering toggles delegate visibility instead
    // of tearing down and recreating 131+ rows.
    property var _bindsByCat: ({})
    property var _hiddenBinds: []
    property var _catVisibleCounts: ({})
    property int _hiddenVisibleCount: 0
    property int _totalVisibleCount: 0

    function _recomputeCategoryMap() {
        const result = {}
        const catLabels = {}
        for (const cat of dispatchers.categories) {
            result[cat.id] = []
            catLabels[cat.id] = (cat.label || "").toLowerCase()
        }
        const hidden = []
        for (const b of (merged.owned || []).concat(merged.locked || [])) {
            if (!b || (b.submap && b.submap !== "global")) continue
            const cid = dispatchers.categorizeBind(b.bindType || "", b.dispatcher || "")
            const catLabel = catLabels[cid] !== undefined
                ? catLabels[cid]
                : (dispatchers.categoryById(cid).label || "").toLowerCase()
            const entry = Object.assign({}, b, { _searchText: root._bindSearchText(b, catLabel) })
            if (entry.isHidden) {
                hidden.push(entry)
            } else {
                if (!result[cid]) result[cid] = []
                result[cid].push(entry)
            }
        }
        _bindsByCat = result
        _hiddenBinds = hidden
        _recomputeVisibleCounts()
    }

    function _recomputeVisibleCounts() {
        const term = root.lowerSearchTerm
        const counts = {}
        let total = 0
        for (const cid in _bindsByCat) {
            const list = _bindsByCat[cid] || []
            let n = 0
            if (!term) {
                n = list.length
            } else {
                for (let i = 0; i < list.length; i++) {
                    if (root._matchesSearch(list[i], term)) n++
                }
            }
            counts[cid] = n
            total += n
        }
        let hCount = 0
        const hList = _hiddenBinds || []
        if (!term) {
            hCount = hList.length
        } else {
            for (let i = 0; i < hList.length; i++) {
                if (root._matchesSearch(hList[i], term)) hCount++
            }
        }
        _catVisibleCounts = counts
        _hiddenVisibleCount = hCount
        _totalVisibleCount = total + hCount
    }

    onMergedChanged:         _recomputeCategoryMap()
    onLowerSearchTermChanged: _recomputeVisibleCounts()

    // ── Edit dialog state ─────────────────────────────────────────────────
    // The bind being edited or overridden; null while adding.
    property var _dialogBind: null
    property string _dialogMode: "add"
    property bool _dialogOpenRequested: false

    function _configureAndShowDialog(dlg) {
        const bind = root._dialogBind
        dlg.mode = root._dialogMode
        dlg.initialBindType = bind ? (bind.bindType || "bind") : "bind"
        dlg.initialMods = bind ? (bind.mods || []) : []
        dlg.initialKey = bind ? (bind.key || "") : ""
        dlg.initialDispatcher = bind ? (bind.dispatcher || "") : "exec"
        dlg.initialArgs = bind ? (bind.args || "") : ""
        dlg.optionsEditable = bind?.optsEditable ?? true
        dlg.initialCategoryId = bind ? dispatchers.categorizeBind(bind.bindType || "", bind.dispatcher || "") : "apps"
        dlg.allBinds = (merged.owned || []).concat(merged.locked || [])
        dlg.show = true
    }

    function _openDialog(mode, bind) {
        _dialogMode = mode
        _dialogBind = bind
        if (editDialogLoader.item) {
            _configureAndShowDialog(editDialogLoader.item)
        } else {
            _dialogOpenRequested = true
            editDialogLoader.active = true
        }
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
                        text: root.searchInput
                        onTextEdited: {
                            root.searchInput = text
                            searchDebounce.restart()
                        }
                    }

                    RippleButton {
                        Layout.preferredHeight: 40
                        Layout.preferredWidth: contentItem.implicitWidth + 24
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        colRipple: Appearance.colors.colPrimaryActive
                        contentItem: ButtonContentRow {
                            spacing: 6
                            MaterialSymbol { text: "add"; iconSize: 18; color: Appearance.colors.colOnPrimary }
                            StyledText {
                                text: Translation.tr("Add")
                                color: Appearance.colors.colOnPrimary
                                font.pixelSize: Appearance.font.pixelSize.small
                            }
                        }
                        onClicked: root._openDialog("add", null)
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
                visible: (root._catVisibleCounts[modelData.id] || 0) > 0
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
                            visible: root._matchesSearch(modelData, root.lowerSearchTerm)
                            bind: modelData
                            onEditRequested: root._openDialog("edit", modelData)
                            onOverrideRequested: root._openDialog("override", modelData)
                            onDeleteRequested: root.actionDelete(modelData)
                        }
                    }
                }
            }
        }

        // ── Hidden binds (always at the bottom) ───────────────────────────
        ContentSubsection {
            visible: root._hiddenVisibleCount > 0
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
                        visible: root._matchesSearch(modelData, root.lowerSearchTerm)
                        bind: modelData
                        onEditRequested: root._openDialog("edit", modelData)
                        onOverrideRequested: root._openDialog("override", modelData)
                        onDeleteRequested: root.actionDelete(modelData)
                    }
                }
            }
        }

        // Empty state
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 120
            visible: root._totalVisibleCount === 0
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
            FastColorAnimation {}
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

            // Unified Edit / Override button (1 RippleButton instead of 2 per row)
            RippleButton {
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
                onClicked: bindRow.isOwned ? bindRow.editRequested() : bindRow.overrideRequested()
                StyledToolTip { text: bindRow.isOwned ? Translation.tr("Edit") : Translation.tr("Override this keybind") }
            }

            // Delete button (lazy-loaded for owned rows only)
            Loader {
                active: bindRow.isOwned
                visible: active
                sourceComponent: RippleButton {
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
    }

    // ── Edit dialog overlay (lazy-loaded on first Add/Edit/Override) ─────
    // Note: the dialog reparents itself to the Window's content item in
    // its own Component.onCompleted to escape the settings page's scroll
    // layout. We don't set anchors here.
    Loader {
        id: editDialogLoader
        active: false
        onLoaded: {
            if (root._dialogOpenRequested) {
                root._dialogOpenRequested = false
                root._configureAndShowDialog(item)
            }
        }
        sourceComponent: KeybindEditDialog {
            id: editDialog
            property bool _hasOpened: false
            z: 1000
            dispatchers: dispatchers
            onShowChanged: {
                if (show) _hasOpened = true
            }
            onVisibleChanged: {
                if (_hasOpened && !show && !visible)
                    Qt.callLater(() => {
                        if (editDialogLoader.item && !editDialogLoader.item.show && !editDialogLoader.item.visible)
                            editDialogLoader.active = false
                    })
            }
            onApplied: (bindType, mods, key, dispatcher, args) => {
                const src = root._dialogBind
                // A description names the action, so it stays only while the
                // action does; the hidden tag is where the row lives, so it stays.
                const sameAction = src && (src.dispatcher || "") === dispatcher && (src.args || "") === args
                const newBind = {
                    bindType: bindType,
                    mods: mods,
                    key: key,
                    dispatcher: dispatcher,
                    args: args,
                    comment: sameAction ? (src.comment || "") : "",
                    isHidden: src ? !!src.isHidden : false
                }
                if (editDialog.mode === "edit")
                    root.actionEdit(src, newBind)
                else if (editDialog.mode === "override")
                    root.actionOverride(src, newBind)
                else
                    root.actionAdd(newBind)
                editDialog.show = false
            }
        }
    }
}
