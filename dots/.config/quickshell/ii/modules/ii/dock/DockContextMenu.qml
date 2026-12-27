import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Item {
    id: root

    property var appToplevel
    property Item targetButton
    property alias isOpen: menuLoader.active
    readonly property bool pointerOn: menuLoader.item?.pointerOn ?? false
    readonly property bool isFolder: appToplevel?.isFolder === true
    readonly property bool isSidebar: root.appToplevel?.appId === "mainstream-sidebar" || root.appToplevel?.appId === "sidebar"
    readonly property var desktopEntry: (!isFolder && !isSidebar && appToplevel) ? DesktopEntries.heuristicLookup(appToplevel.appId) : null
    readonly property bool hasWindows: (appToplevel?.toplevels.length ?? 0) > 0
    readonly property bool hasDesktopActions: (!isFolder && desktopEntry?.actions.length) ?? false
    readonly property bool volumeFeatureEnabled: Config.options.dock.contextMenuVolume.enable
    readonly property string volumeGrouping: Config.options.dock.contextMenuVolume.grouping
    readonly property var audioStreams: (volumeFeatureEnabled && !isFolder && appToplevel) ? Audio.streamsForAppId(appToplevel.appId) : []
    readonly property bool hasAudioStreams: audioStreams.length > 0
    readonly property var audioGroups: {
        if (!hasAudioStreams) return [];
        if (volumeGrouping === "perApp") return [audioStreams];
        return audioStreams.map(n => [n]);
    }

    function open(button, appToplevelData) {
        targetButton = button;
        appToplevel = appToplevelData;
        menuLoader.active = true;
    }

    function close() {
        menuLoader.active = false;
    }
    // A button that goes away (an app's last window closed) hides the menu,
    // which would otherwise stay in the grab unseen.
    onTargetButtonChanged: if (!targetButton) close()

    // Every window of the app, whichever row of the menu named the workspace.
    function moveWindowsTo(ws) {
        // 0.55 Lua dispatch; follow = false keeps "silent" semantics.
        for (const toplevel of root.appToplevel.toplevels) {
            const addr = `0x${toplevel.HyprlandToplevel?.address}`;
            Hyprland.dispatch(
                `hl.dsp.window.move({workspace = ${ws}, follow = false, window = "address:${addr}"})`
            );
        }
        root.close();
    }

    Loader {
        id: menuLoader
        active: false
        sourceComponent: PopupWindow {
            // The dock keeps its own size, apart from UI text size (Appearance.font.sizesFor).
            property real uiScale: 1
            id: contextPopup
            visible: true

            anchor {
                item: root.targetButton
                gravity: dockRoot.awayEdges
                edges: dockRoot.awayEdges
                // The menu grows along X whatever the edge, so a vertical dock
                // needs SlideX on top of its cross-axis SlideY or a wide menu
                // runs off the far side of the screen.
                adjustment: dockRoot.dockVertical ? (PopupAdjustment.SlideX | PopupAdjustment.SlideY) : PopupAdjustment.SlideX
            }

            // The docks share its grab, so their hover and clicks keep working.
            readonly property var grabAdmits: Object.values(GlobalStates.dockWindows)
            Component.onCompleted: root.targetButton.appListRoot.joinGrab(contextPopup, false)
            Component.onDestruction: GlobalFocusGrab.removeDismissable(contextPopup)
            // On the window rather than the card, so the margin between card and dock counts too.
            readonly property bool pointerOn: menuHover.hovered
            HoverHandler { id: menuHover }

            color: "transparent"
            implicitWidth: menuBackground.implicitWidth + Appearance.sizes.elevationMargin * 2
            implicitHeight: menuBackground.implicitHeight + Appearance.sizes.elevationMargin * 2

            ContextMenuCard {
                id: menuBackground
                focus: true
                Keys.onEscapePressed: root.close()

                // The window is the background plus a shadow margin on every
                // side, so centring insets it evenly and the breathing room
                // sits between popup and dock.
                anchors.centerIn: parent
                implicitWidth: menuColumn.implicitWidth + padding * 2
                implicitHeight: menuColumn.implicitHeight + padding * 2

                ColumnLayout {
                    id: menuColumn
                    anchors {
                        fill: parent
                        margins: parent.padding
                    }
                    spacing: 0

                    // ── Folder-specific options ──────────────
                    // Rename folder (opens popup in rename mode)
                    Loader {
                        active: root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuItem {
                            iconName: "edit"
                            label: Translation.tr("Rename folder")
                            onClicked: {
                                root.close();
                                const folderId = root.appToplevel.appId.substring(TaskbarApps.folderPrefix.length);
                                const folder = AppFolderManager.getFolder(folderId);
                                if (folder && root.targetButton) {
                                    // The rename takes the grab for itself, so a sidebar left open would close on its first click.
                                    GlobalFocusGrab.dismiss();
                                    // Over the launcher the keys would go to a window it hides when the rename ends.
                                    GlobalStates.closeLauncherForSwitch();
                                    root.targetButton.appListRoot.showFolderPopup(
                                        root.targetButton, folder, true);
                                }
                            }
                        }
                    }

                    // Separator
                    Loader {
                        active: root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuSeparator {}
                    }

                    // Unpin folder
                    Loader {
                        active: root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuItem {
                            iconName: "keep_off"
                            label: Translation.tr("Unpin from dock")
                            onClicked: {
                                const folderId = root.appToplevel.appId.substring(TaskbarApps.folderPrefix.length);
                                TaskbarApps.toggleFolderPin(folderId);
                                root.close();
                            }
                        }
                    }

                    // Separator
                    Loader {
                        active: root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuSeparator {}
                    }

                    // Delete folder
                    Loader {
                        active: root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuItem {
                            iconName: "delete"
                            label: Translation.tr("Delete folder")
                            onClicked: {
                                const folderId = root.appToplevel.appId.substring(TaskbarApps.folderPrefix.length);
                                AppFolderManager.deleteFolder(folderId);
                                root.close();
                            }
                        }
                    }

                    // ── Regular app options ──────────────────

                    // Desktop entry actions
                    Repeater {
                        model: root.hasDesktopActions ? root.desktopEntry.actions : []
                        delegate: ContextMenuItem {
                            required property var modelData
                            Layout.fillWidth: true
                            // Every other item here names a Material Symbol, but a
                            // desktop action carries an icon theme name. Handing one
                            // to the symbol font draws it as its own letters, and any
                            // word that happens to be a ligature turns into a glyph.
                            iconName: ""
                            label: modelData.name
                            onClicked: {
                                modelData.execute();
                                root.close();
                            }
                        }
                    }

                    // Separator after desktop actions
                    Loader {
                        active: root.hasDesktopActions
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuSeparator {}
                    }

                    // Reattach sidebar (detached sidebar only)
                    ContextMenuItem {
                        Layout.fillWidth: true
                        visible: root.isSidebar && (GlobalStates.sidebarLeftDetached || root.hasWindows)
                        iconName: "left_panel_close"
                        label: Translation.tr("Reattach sidebar")
                        onClicked: {
                            Hyprland.dispatch('hl.dsp.global("quickshell:sidebarLeftReattach")');
                            root.close();
                        }
                    }

                    // Open new instance
                    ContextMenuItem {
                        Layout.fillWidth: true
                        visible: !root.isFolder && !root.isSidebar
                        iconName: "open_in_new"
                        label: Translation.tr("Open new instance")
                        enabled: root.desktopEntry !== null
                        onClicked: {
                            root.desktopEntry?.execute();
                            root.close();
                        }
                    }

                    // Separator
                    ContextMenuSeparator {
                        Layout.fillWidth: true
                        visible: !root.isFolder && (!root.isSidebar || GlobalStates.sidebarLeftDetached || root.hasWindows)
                    }

                    // Per-app volume slider + mute (only when app has active audio streams)
                    // Three rows at once; when more exist the fourth shows
                    // mostly-cut so the list clearly reads as scrollable —
                    // same treatment as the bar's volume popup, shorter
                    // because this menu also carries windows and workspace
                    // actions.
                    Loader {
                        active: root.hasAudioStreams && !root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: StyledListView {
                            id: volList
                            readonly property int maxVisible: 3
                            clip: true
                            spacing: 0
                            implicitWidth: 200
                            implicitHeight: {
                                if (count === 0) return 0;
                                const per = (contentHeight + spacing) / count;
                                const rows = count > maxVisible ? maxVisible + 0.7 : count;
                                return Math.round(rows * per - spacing);
                            }
                            ScrollBar.vertical: StyledScrollBar {
                                policy: volList.count > volList.maxVisible ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                            }
                            model: ScriptModel { values: root.audioGroups }
                            delegate: ContextMenuVolumeRow {
                                required property var modelData
                                width: volList.width
                                nodes: modelData
                                rowRadius: menuBackground.rowRadius
                            }
                        }
                    }

                    // Separator after volume controls
                    Loader {
                        active: root.hasAudioStreams && !root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuSeparator {}
                    }

                    // Move to workspace (only when has windows)
                    Loader {
                        active: root.hasWindows && !root.isFolder && !root.isSidebar
                        Layout.fillWidth: true
                        sourceComponent: ColumnLayout {
                            id: moveToWorkspaceBlock
                            spacing: 0

                            // Offer the workspace group the user is currently in
                            // (same group-of-N math as the bar's indicator): on
                            // workspace 12 the row reads 11-20, on 34 it reads
                            // 31-40. Special workspaces (negative ids) fall back
                            // to the first group.
                            readonly property int workspacesShown: Config.options.bar.workspaces.shown
                            readonly property int activeWorkspaceId: Hyprland.monitorFor(root.QsWindow.window?.screen)?.activeWorkspace?.id ?? 1
                            readonly property int workspaceBase: Math.max(0, Math.floor((activeWorkspaceId - 1) / workspacesShown)) * workspacesShown
                            // Whether some window of the app is on a workspace other than the one on
                            // screen. Only then is this workspace somewhere to move it to.
                            readonly property bool appElsewhere: (root.appToplevel?.toplevels ?? []).some(t =>
                                HyprlandData.clientForToplevel(t)?.workspace?.id !== moveToWorkspaceBlock.activeWorkspaceId)
                            // The named workspaces worth offering: all of them, except the one on screen
                            // while the app is already all there.
                            readonly property var namedEntries: WorkspaceNames.entries.filter(entry =>
                                entry.id !== moveToWorkspaceBlock.activeWorkspaceId || moveToWorkspaceBlock.appElsewhere)
                            readonly property string shows: Config.options.dock.moveToWorkspaceShows
                            readonly property bool showNumbers: shows !== "named"
                            // The list of names, led by the workspace on screen as "Current" when it has
                            // no name of its own to go by.
                            readonly property var listEntries: {
                                if (shows === "numbers") return [];
                                const id = activeWorkspaceId;
                                const unnamed = appElsewhere && WorkspaceNames.canName(id) && WorkspaceNames.nameFor(id).length === 0;
                                return (unnamed ? [{ id: id, name: Translation.tr("Current") }] : []).concat(namedEntries);
                            }

                            ContextMenuItem {
                                Layout.fillWidth: true
                                visible: moveToWorkspaceBlock.showNumbers || moveToWorkspaceBlock.listEntries.length > 0
                                iconName: "move_item"
                                label: Translation.tr("Move to workspace")
                                enabled: false
                                pointingHandCursor: false
                            }

                            RowLayout {
                                visible: moveToWorkspaceBlock.showNumbers
                                Layout.leftMargin: 8
                                Layout.rightMargin: 8
                                Layout.bottomMargin: 4
                                spacing: 2

                                Repeater {
                                    model: moveToWorkspaceBlock.workspacesShown
                                    delegate: RippleButton {
                                        id: wsButton
                                        required property int index
                                        readonly property int workspaceValue: moveToWorkspaceBlock.workspaceBase + index + 1
                                        // The workspace on screen stands out, so bringing the
                                        // app over to where you are is one obvious click.
                                        readonly property bool isCurrent: wsButton.workspaceValue === moveToWorkspaceBlock.activeWorkspaceId
                                        implicitWidth: 28
                                        implicitHeight: 28
                                        buttonRadius: menuBackground.rowRadius
                                        colBackground: wsButton.isCurrent ? Appearance.colors.colSecondaryContainer
                                            : ColorUtils.transparentize(Appearance.colors.colLayer1Hover, 1)
                                        // The same state layer as the menu's rows, which the
                                        // layer colors are too faint to show on this surface.
                                        colBackgroundHover: wsButton.isCurrent ? Appearance.colors.colSecondaryContainerHover
                                            : Appearance.colors.colMenuItemHover
                                        colRipple: wsButton.isCurrent ? Appearance.colors.colSecondaryContainerActive
                                            : Appearance.colors.colMenuItemActive
                                        contentItem: StyledText {
                                            anchors.centerIn: parent
                                            text: String(wsButton.workspaceValue)
                                            font.pixelSize: Appearance.font.basePixelSize.small
                                            font.variableAxes: wsButton.isCurrent ? Appearance.font.variableAxes.title : Appearance.font.variableAxes.main
                                            horizontalAlignment: Text.AlignHCenter
                                            color: wsButton.isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.m3colors.m3onSurface
                                        }
                                        StyledToolTip {
                                            extraVisibleCondition: wsButton.isCurrent
                                            text: Translation.tr("Current workspace")
                                        }
                                        onClicked: root.moveWindowsTo(wsButton.workspaceValue)
                                    }
                                }
                            }

                            // The workspaces given a name from the bar, wherever
                            // they fall in the numbering, set apart from the row
                            // above so they read as the user's own.
                            ContextMenuSeparator {
                                visible: moveToWorkspaceBlock.showNumbers && moveToWorkspaceBlock.listEntries.length > 0
                            }

                            StyledText {
                                visible: moveToWorkspaceBlock.shows === "both" && moveToWorkspaceBlock.namedEntries.length > 0
                                Layout.leftMargin: 10
                                Layout.bottomMargin: 2
                                text: Translation.tr("Named workspaces")
                                font.pixelSize: Appearance.font.basePixelSize.smaller
                                color: Appearance.m3colors.m3outline
                            }

                            // Five at once; with more, the sixth shows mostly cut
                            // and the list scrolls, as the volume list above does,
                            // so a long list cannot run the menu off the screen.
                            StyledListView {
                                id: namedList
                                readonly property int maxVisible: 5
                                visible: count > 0
                                Layout.fillWidth: true
                                Layout.bottomMargin: 4
                                clip: true
                                spacing: 0
                                implicitWidth: 200
                                implicitHeight: {
                                    if (count === 0) return 0;
                                    const per = (contentHeight + spacing) / count;
                                    const rows = count > maxVisible ? maxVisible + 0.7 : count;
                                    return Math.round(rows * per - spacing);
                                }
                                ScrollBar.vertical: StyledScrollBar {
                                    policy: namedList.count > namedList.maxVisible ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                                }
                                model: ScriptModel { values: moveToWorkspaceBlock.listEntries }
                                // The number drawn as that workspace's button in the
                                // row above, the one on screen filled as it is there,
                                // with the name beside it.
                                delegate: RippleButton {
                                    id: namedButton
                                    required property var modelData
                                    readonly property bool isCurrent: namedButton.modelData.id === moveToWorkspaceBlock.activeWorkspaceId
                                    width: namedList.width
                                    implicitHeight: 32
                                    buttonRadius: menuBackground.rowRadius
                                    colBackground: ColorUtils.transparentize(Appearance.colors.colLayer1Hover, 1)
                                    colBackgroundHover: Appearance.colors.colMenuItemHover
                                    colRipple: Appearance.colors.colMenuItemActive
                                    contentItem: RowLayout {
                                        anchors {
                                            fill: parent
                                            leftMargin: 10
                                            rightMargin: 14
                                        }
                                        spacing: 8
                                        Rectangle {
                                            implicitWidth: Math.max(28, namedNumber.implicitWidth + 12)
                                            implicitHeight: 28
                                            radius: menuBackground.rowRadius
                                            color: namedButton.isCurrent ? Appearance.colors.colSecondaryContainer
                                                : "transparent"
                                            StyledText {
                                                id: namedNumber
                                                anchors.centerIn: parent
                                                text: String(namedButton.modelData.id)
                                                font.pixelSize: Appearance.font.basePixelSize.small
                                                font.variableAxes: namedButton.isCurrent ? Appearance.font.variableAxes.title : Appearance.font.variableAxes.main
                                                color: namedButton.isCurrent ? Appearance.colors.colOnSecondaryContainer
                                                    : Appearance.m3colors.m3onSurface
                                            }
                                        }
                                        StyledText {
                                            Layout.fillWidth: true
                                            text: namedButton.modelData.name
                                            horizontalAlignment: Text.AlignLeft
                                            font.pixelSize: Appearance.font.basePixelSize.small
                                            font.variableAxes: namedButton.isCurrent ? Appearance.font.variableAxes.title : Appearance.font.variableAxes.main
                                            color: Appearance.m3colors.m3onSurface
                                            elide: Text.ElideRight
                                        }
                                    }
                                    StyledToolTip {
                                        extraVisibleCondition: namedButton.isCurrent
                                        text: Translation.tr("Current workspace")
                                    }
                                    onClicked: root.moveWindowsTo(namedButton.modelData.id)
                                }
                            }
                        }
                    }

                    // Pin / Unpin (apps only)
                    ContextMenuItem {
                        Layout.fillWidth: true
                        visible: !root.isFolder
                        iconName: TaskbarApps.isPinned(root.appToplevel?.appId ?? "") ? "keep_off" : "keep"
                        label: TaskbarApps.isPinned(root.appToplevel?.appId ?? "") ? Translation.tr("Unpin") : Translation.tr("Pin to dock")
                        onClicked: {
                            TaskbarApps.togglePin(root.appToplevel.appId);
                            root.close();
                        }
                    }

                    // Separator before close (only when has windows)
                    Loader {
                        active: root.hasWindows && !root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuSeparator {}
                    }

                    // Close window(s) (only when has windows)
                    Loader {
                        active: root.hasWindows && !root.isFolder
                        Layout.fillWidth: true
                        sourceComponent: ContextMenuItem {
                            iconName: "close"
                            label: (root.appToplevel?.toplevels.length ?? 0) > 1 ? Translation.tr("Close all windows") : Translation.tr("Close window")
                            onClicked: {
                                for (const toplevel of root.appToplevel.toplevels) {
                                    toplevel.close();
                                }
                                root.close();
                            }
                        }
                    }
                }
            }
        }
    }

    component ContextMenuVolumeRow: Item {
        id: volRow
        required property var nodes
        // The card's, handed in: this row is declared outside the menu.
        property real rowRadius: 0
        readonly property var primaryNode: (nodes && nodes.length > 0) ? nodes[0] : null
        readonly property bool allMuted: {
            if (!nodes || nodes.length === 0) return false;
            for (const n of nodes) if (!n?.audio?.muted) return false;
            return true;
        }
        readonly property real aggregateVolume: {
            if (!nodes || nodes.length === 0) return 0;
            let sum = 0, count = 0;
            for (const n of nodes) { if (n?.audio) { sum += n.audio.volume; count++; } }
            return count > 0 ? sum / count : 0;
        }
        readonly property string streamTitle: {
            if (!primaryNode) return "";
            if (nodes.length > 1) {
                return `${Audio.appNodeDisplayName(primaryNode)} (${nodes.length})`;
            }
            const media = primaryNode.properties["media.name"];
            if (media) return media;
            return Audio.appNodeDisplayName(primaryNode);
        }
        function setVolumeAll(v) {
            for (const n of nodes) if (n?.audio) n.audio.volume = v;
        }
        function setMutedAll(m) {
            for (const n of nodes) if (n?.audio) n.audio.muted = m;
        }
        implicitHeight: volColumn.implicitHeight + 6
        implicitWidth: Math.max(rowLayout.implicitWidth + 20, 180)

        PwObjectTracker { objects: volRow.nodes ?? [] }

        ColumnLayout {
            id: volColumn
            anchors {
                fill: parent
                leftMargin: 10
                rightMargin: 10
                topMargin: 3
                bottomMargin: 3
            }
            spacing: 0

            Item {
                Layout.fillWidth: true
                Layout.leftMargin: 2
                Layout.preferredWidth: 0
                implicitHeight: titleText.implicitHeight
                clip: true
                StyledText {
                    id: titleText
                    anchors.left: parent.left
                    anchors.right: parent.right
                    textFormat: Text.PlainText
                    text: volRow.streamTitle
                    horizontalAlignment: Text.AlignLeft
                    font.pixelSize: Appearance.font.basePixelSize.smaller
                    color: Appearance.m3colors.m3onSurface
                    elide: Text.ElideRight
                }
            }

        RowLayout {
            id: rowLayout
            Layout.fillWidth: true
            spacing: 6

            RippleButton {
                id: muteBtn
                implicitWidth: 30
                implicitHeight: 30
                buttonRadius: volRow.rowRadius
                colBackgroundHover: Appearance.colors.colMenuItemHover
                colRipple: Appearance.colors.colMenuItemActive
                Layout.alignment: Qt.AlignVCenter
                onClicked: volRow.setMutedAll(!volRow.allMuted)
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: volRow.allMuted
                        ? "volume_off"
                        : (volRow.aggregateVolume < 0.01 ? "volume_mute"
                            : (volRow.aggregateVolume < 0.5 ? "volume_down" : "volume_up"))
                    iconSize: Appearance.font.basePixelSize.normal
                    color: volRow.allMuted ? Appearance.m3colors.m3outline : Appearance.m3colors.m3onSurface
                }
                StyledToolTip {
                    text: volRow.allMuted ? Translation.tr("Click to unmute") : Translation.tr("Click to mute")
                }
            }

            StyledSlider {
                id: volSlider
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                configuration: StyledSlider.Configuration.XS
                from: 0
                to: 1
                value: volRow.aggregateVolume
                onMoved: volRow.setVolumeAll(value)
                opacity: volRow.allMuted ? 0.5 : 1.0
                Behavior on opacity { NumberAnimation { duration: 150 } }
            }

            StyledText {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 34
                horizontalAlignment: Text.AlignRight
                font.pixelSize: Appearance.font.basePixelSize.smaller
                color: Appearance.m3colors.m3onSurface
                text: `${Math.round(volRow.aggregateVolume * 100)}%`
            }
        }
        }
    }

}
