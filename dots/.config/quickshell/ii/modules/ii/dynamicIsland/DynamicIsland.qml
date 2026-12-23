pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.ii.bar
import qs.modules.common.widgets.shell

Scope {
    Variants {
        model: Quickshell.screens.filter(s => !Config.options.bar.screenList.length || Config.options.bar.screenList.includes(s.name))
        PanelWindow {
            id: window
            required property var modelData
            screen: modelData
            readonly property HyprlandMonitor monitor: Hyprland.monitorFor(window.screen)
            readonly property bool hasFullscreenWindow: HyprlandData.activeWorkspaceHasFullscreen(modelData.name)
            visible: GlobalStates.barOpen && !GlobalStates.screenLocked && !hasFullscreenWindow
            contentItem.visible: !GlobalStates.scrollOverviewOpen
            onVisibleChanged: {
                if (!visible) {
                    closeTimer.stop();
                    opened = false;
                    if (window.drawerRequested) IslandLauncher.close();
                }
            }
            anchors { top: !Config.options.bar.bottom; bottom: Config.options.bar.bottom }
            exclusionMode: ExclusionMode.Ignore
            // -1 ignores the zones others reserve, so a pinned sidebar cannot
            // pull the island off the screen's center.
            exclusiveZone: (Config.options.bar.autoHide.enable && (concealed || !Config.options.bar.autoHide.pushWindows)) ? -1 : Appearance.sizes.horizontalBarExclusiveZone
            // Allocate the Wayland buffer once; only the items inside it morph.
            implicitWidth: Math.min(screen.width, Math.ceil(Math.max(compactWidth, expandedWidth) + Math.max(48, 2 * cornerRadius + 2)))
            implicitHeight: Math.ceil(Math.max(Appearance.sizes.baseBarHeight, expandedChromeHeight + 258 * Appearance.sizes.islandScale) + 24 + edgeGap * 2)
            color: "transparent"
            WlrLayershell.namespace: "quickshell:dynamicIsland"
            // Match the standard bar's arrangement priority when a side panel
            // reserves space, keeping the island on the physical screen center.
            WlrLayershell.layer: ((Config.options.dock.enable && GlobalStates.dockPinned
                    && (Appearance.sizes.dockEdge === "left" || Appearance.sizes.dockEdge === "right"))
                    || GlobalStates.sidebarLeftPinned) ? WlrLayer.Top : WlrLayer.Overlay
            // These panels use pointer controls. Taking keyboard focus here
            // makes an open sidebar's focus grab repeatedly exclude and
            // reinclude the island as the pointer moves between surfaces,
            // Empty inline editors use OnDemand + GlobalFocusGrab so clicking outside
            // closes the island; once text is typed, Exclusive holds focus until Esc or Send.
            readonly property bool otherDismissableOpen: GlobalFocusGrab.dismissable.some(w => w !== window)
            readonly property bool inlineFocusActive: !window.drawerRequested && window.expanded
                && !GlobalStates.overviewOpen && !GlobalStates.sessionOpen
                && !window.otherDismissableOpen
                && (content.item?.needsKeyboardFocus ?? false)
            readonly property bool inlineHasDraft: window.inlineFocusActive && (content.item?.hasDraft ?? false)
            readonly property bool inlineGrabActive: window.inlineFocusActive && !window.inlineHasDraft
            WlrLayershell.keyboardFocus: GlobalStates.scrollOverviewOpen ? WlrKeyboardFocus.None
                : window.drawerRequested ? WlrKeyboardFocus.OnDemand
                : window.inlineHasDraft ? WlrKeyboardFocus.Exclusive
                : window.inlineFocusActive ? WlrKeyboardFocus.OnDemand
                : WlrKeyboardFocus.None
            Component.onCompleted: GlobalFocusGrab.addPersistent(window)
            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(window);
                GlobalFocusGrab.removePersistent(window);
            }
            mask: Region {
                item: hoverArea
                Region { item: window.notch ? leftFlare : null }
                Region { item: window.notch ? rightFlare : null }
                Region { item: Config.options.bar.autoHide.enable ? edgeReveal : null }
                Region {
                    intersection: Intersection.Intersect
                    width: GlobalStates.scrollOverviewOpen ? 0 : window.width
                    height: window.height
                }
            }
            property bool opened: false
            property bool drawerMode: false
            property bool drawerYielding: false
            readonly property bool drawerRequested: IslandLauncher.opened && IslandLauncher.screenName === screen.name
            onDrawerRequestedChanged: {
                drawerYielding = false;
                if (drawerRequested) {
                    drawerMode = true;
                    closeTimer.stop();
                    Qt.callLater(window.focusDrawer);
                } else {
                    GlobalFocusGrab.removeDismissable(window);
                    window.opened = false;
                }
            }
            function dismissDrawer() {
                if (window.drawerRequested) IslandLauncher.close();
                window.opened = false;
                closeTimer.stop();
            }
            function focusDrawer() {
                if (!window.drawerRequested || window.drawerYielding || !content.item?.focusSearch) return;
                content.item.focusSearch();
                GlobalFocusGrab.focus(window);
            }
            onOtherDismissableOpenChanged: {
                if (otherDismissableOpen && !window.drawerRequested && content.item?.releaseFocus)
                    content.item.releaseFocus();
            }
            onInlineFocusActiveChanged: {
                if (inlineFocusActive) {
                    closeTimer.stop();
                    Qt.callLater(window.focusInline);
                } else if (!window.drawerRequested) {
                    GlobalFocusGrab.removeDismissable(window);
                }
            }
            onInlineGrabActiveChanged: {
                if (inlineGrabActive) {
                    GlobalFocusGrab.focus(window);
                    Qt.callLater(window.focusInline);
                } else if (!window.drawerRequested) {
                    GlobalFocusGrab.removeDismissable(window);
                }
            }
            function focusInline() {
                if (!window.inlineFocusActive || !content.item?.focusInlineInput) return;
                content.item.focusInlineInput();
            }
            function dismissInlineFocus() {
                if (content.item?.releaseFocus) content.item.releaseFocus();
                GlobalFocusGrab.removeDismissable(window);
                closeTimer.stop();
                window.opened = false;
                if (IslandState.alertOpen && IslandState.calls.length === 0)
                    IslandState.alertOpen = false;
            }
            Connections {
                target: window.contentItem.Window.window
                function onActiveChanged() {
                    if (window.drawerRequested) {
                        if (window.drawerYielding && !window.contentItem.Window.active) window.dismissDrawer();
                        else if (window.contentItem.Window.active) Qt.callLater(window.focusDrawer);
                    } else if (window.inlineFocusActive && window.contentItem.Window.active) {
                        Qt.callLater(window.focusInline);
                    }
                }
            }
            Connections {
                target: IslandLauncher
                function onFocusRequested() {
                    if (window.drawerRequested) Qt.callLater(window.focusDrawer);
                }
            }
            Connections {
                target: GlobalFocusGrab
                function onFocusTargetChanged() {
                    if (!window.drawerRequested || GlobalFocusGrab.focusTarget === window) return;
                    window.drawerYielding = true;
                    // Keep this surface admitted until the replacement has
                    // keyboard focus; removing it sooner can clear both popups.
                    if (!window.contentItem.Window.active) window.dismissDrawer();
                }
                function onDismissed() {
                    if (window.drawerRequested) window.dismissDrawer();
                    else if (window.inlineGrabActive) window.dismissInlineFocus();
                }
            }
            property bool superShow: false
            readonly property bool superHeld: visible && Config.options.bar.autoHide.enable
                && Config.options.bar.autoHide.showWhenPressingSuper.enable && GlobalStates.superDown
            onSuperHeldChanged: {
                if (superHeld) showBarTimer.restart();
                else {
                    showBarTimer.stop();
                    superShow = false;
                }
            }
            Timer {
                id: showBarTimer
                interval: Config.options.bar.autoHide.showWhenPressingSuper.delay
                onTriggered: window.superShow = window.superHeld
            }
            readonly property bool panelBusy: drawerMode ? drawerRequested : (content.item?.busy ?? false)
            readonly property bool concealed: Config.options.bar.autoHide.enable && !(opened || automatic || superShow || panelBusy || drawerRequested)
            property real hideOffset: concealed ? (bottom ? height : -height) : 0
            Behavior on hideOffset {
                animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
            }
            function revealPanel() {
                closeTimer.stop();
                if (window.drawerRequested) return;
                window.drawerMode = false;
                if (!expanded && IslandState.selected !== "localsend" && !IslandState.alertOpen)
                    IslandState.showDefaultPanel();
                else if (!expanded && IslandState.calls.length > 0 && IslandState.panels.includes("call") && IslandState.selected !== "call" && IslandState.selected !== "localsend")
                    IslandState.selected = "call";
                opened = true;
            }
            function toggleSidebar(left) {
                if (left) GlobalStates.sidebarLeftOpen = !GlobalStates.sidebarLeftOpen;
                else GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
                closeTimer.stop();
            }
            function validPanel(panel) {
                if (panel === "localsend" && IslandPanels.enabled(panel)) return panel;
                return IslandState.panels.includes(panel) ? panel : (IslandState.panels[0] ?? "");
            }
            property string displayedPanel: window.validPanel(IslandState.selected)
            readonly property bool automatic: !drawerMode && IslandState.alertOpen && Hyprland.focusedMonitor?.name === screen.name
            readonly property bool expanded: visible && (drawerRequested || (!drawerMode && (IslandState.panels.length > 0 || (IslandState.selected === "localsend" && IslandPanels.enabled("localsend"))) && (opened || automatic || panelBusy)))
            readonly property bool bottom: Config.options.bar.bottom
            readonly property bool notch: Appearance.sizes.islandShape === "notch"
            readonly property bool floating: Appearance.sizes.islandShape === "float"
            // Fade the outline with the notch, using the bar's own material.
            readonly property color surfaceOutline: window.notch
                ? ColorUtils.applyAlpha(Appearance.colors.colBarBackgroundBorder, 1)
                : Appearance.colors.colBarBackgroundBorder
            // Shared widgets read this, at the panels' size; the closed clock sets its own.
            property real uiScale: Appearance.sizes.islandScale
            readonly property real edgeGap: floating ? Appearance.sizes.hyprlandGapsOut : 0
            readonly property real cornerRadius: Appearance.sizes.islandShape === "rect" ? 0 : Appearance.rounding.barFloat
            readonly property real compactWidth: compactRow.implicitWidth + 32 * Appearance.sizes.barScale
            readonly property real baseExpandedWidth: Appearance.sizes.mediaControlsWidth + 32
            readonly property real expandedWidth: Math.round(baseExpandedWidth * Appearance.sizes.islandScale)
            readonly property real contentPadding: 16 * Appearance.sizes.islandScale
            readonly property real navigationHeight: 36 * Appearance.sizes.islandScale
            readonly property real contentSpacing: 10 * Appearance.sizes.islandScale
            readonly property real expandedChromeHeight: contentPadding * 2 + navigationHeight + contentSpacing
            Connections {
                target: GlobalStates
                function onMediaControlsOpenChanged() {
                    if (window.drawerRequested) return;
                    window.drawerMode = false;
                    if (GlobalStates.mediaControlsOpen && Hyprland.focusedMonitor?.name === window.screen.name) {
                        if (GlobalStates.mediaReceiveActive && !IslandState.transferSession) return;
                        if (!IslandState.transferSession && !IslandState.panels.includes("media")) return;
                        IslandState.selected = IslandState.transferSession ? "localsend" : "media";
                        window.opened = true;
                    } else if (!GlobalStates.mediaControlsOpen && IslandState.selected === "localsend") {
                        window.opened = false;
                    }
                }
            }
            onExpandedChanged: {
                if (expanded) {
                    unloadContent.stop();
                    if (!window.drawerMode) {
                        if (IslandPanels.enabled("weather")) Weather.refreshOnOpen();
                        IslandState.mediaCoverArt.prepare();
                    }
                    displayedPanel = window.validPanel(IslandState.selected);
                    content.active = true;
                } else {
                    // Finish the surface morph before destroying the card's
                    // render layers or switching back to the previous panel.
                    unloadContent.restart();
                    if (!window.drawerMode && GlobalStates.mediaControlsOpen) GlobalStates.mediaControlsOpen = false;
                }
            }
            Connections {
                target: IslandState
                function onSelectedChanged() {
                    if (window.expanded) window.displayedPanel = window.validPanel(IslandState.selected);
                }
            }
            Timer {
                id: unloadContent
                interval: 320
                onTriggered: {
                    if (window.expanded) return;
                    content.active = false;
                    window.drawerMode = false;
                    IslandState.endTransferView();
                }
            }

            Timer {
                id: closeTimer
                interval: 550
                onTriggered: {
                    if (hoverArea.containsMouse || edgeReveal.containsMouse) return;
                    if (fileDrop.containsDrag) { restart(); return; }
                    if (content.item?.busy ?? false) { restart(); return; }
                    window.opened = false;
                    // Once the pointer has been and gone, an alert closes as fast as any other open;
                    // only a ringing call stays up for its full time.
                    if (IslandState.alertOpen && IslandState.calls.length === 0)
                        IslandState.alertOpen = false;
                }
            }
            // Keep a small input region on the edge while the island slides
            // out of view. The window buffer stays the same size throughout.
            MouseArea {
                id: edgeReveal
                visible: Config.options.bar.autoHide.enable
                width: window.compactWidth + 2 * Appearance.rounding.barFloat
                height: Math.max(1, Config.options.bar.autoHide.hoverRegionWidth)
                anchors.horizontalCenter: parent.horizontalCenter
                y: window.bottom ? window.height - height : 0
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onEntered: window.revealPanel()
                onExited: closeTimer.restart()
                DropArea {
                    anchors.fill: parent
                    onEntered: drag => {
                        if (drag.hasUrls && !window.drawerRequested) window.revealPanel();
                        else drag.accepted = false;
                    }
                    onExited: closeTimer.restart()
                }
            }
            MouseArea {
                id: hoverArea
                width: surface.width
                height: surface.height
                anchors.horizontalCenter: parent.horizontalCenter
                y: (window.bottom ? window.height - height - window.edgeGap : window.edgeGap) + window.hideOffset
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onEntered: window.revealPanel()
                onExited: closeTimer.restart()
                StyledRectangularShadow {
                    target: surface
                    z: -1
                    visible: window.floating && Config.options.bar.floatStyleShadow
                    color: Appearance.colors.colBarShadow
                }
                Rectangle {
                    id: surface
                    // Layouts round each scaled size up to a whole pixel, so a panel that fills the limit at 100%
                    // comes out up to a few pixels taller at other sizes; the 8 keeps its last row from being cut.
                    readonly property real expandedHeight: (window.drawerMode ? window.contentPadding * 2 : window.expandedChromeHeight)
                        + Math.min((window.drawerMode ? 258 : 208) * Appearance.sizes.islandScale + 8, content.implicitHeight)
                    width: Math.min(window.width - 48, window.expanded ? window.expandedWidth : window.compactWidth)
                    height: window.expanded ? Math.round(expandedHeight) : Appearance.sizes.baseBarHeight
                    color: "transparent"
                    radius: window.cornerRadius
                    topLeftRadius: window.floating || window.bottom ? radius : 0
                    topRightRadius: topLeftRadius
                    bottomLeftRadius: window.floating || !window.bottom ? radius : 0
                    bottomRightRadius: bottomLeftRadius
                    Loader {
                        id: backdropSource
                        active: BackdropPresets.backdropOn(Config.options.bar.backdrop) || Appearance.colors.colBarBackground.a < 1
                        sourceComponent: ScreenWallpaperSource {}
                    }
                    SurfaceBackdrop {
                        anchors.fill: parent
                        source: backdropSource.item
                        topLeftRadius: surface.topLeftRadius
                        topRightRadius: surface.topRightRadius
                        bottomLeftRadius: surface.bottomLeftRadius
                        bottomRightRadius: surface.bottomRightRadius
                        trackX: surface.x
                        trackY: surface.y
                        regionWidth: window.width
                        regionHeight: window.height
                        growsFrom: window.bottom ? "bottom" : "top"
                        notchEdge: window.notch ? (window.bottom ? "bottom" : "top") : ""
                        notchSize: Appearance.rounding.barFloat
                    }
                    Item {
                        id: shape
                        // Keep the translucent group's texture stable as well.
                        width: window.width
                        height: window.height
                        x: (surface.width - width) / 2
                        y: window.bottom ? surface.height - height : 0
                        opacity: window.notch ? Appearance.colors.colBarBackground.a : 1
                        layer.enabled: window.notch && opacity < 1
                        Rectangle {
                            // Well past the screen edge it sits on, so fractional scaling cannot smear the outline back onto it.
                            readonly property real edgeLap: window.floating ? 0 : border.width * 2
                            width: surface.width
                            height: surface.height + edgeLap
                            x: (shape.width - width) / 2
                            y: window.bottom ? shape.height - surface.height : -edgeLap
                            color: window.notch ? Appearance.colors.colBarBackgroundOpaque : Appearance.colors.colBarBackground
                            border.width: 1
                            border.color: window.surfaceOutline
                            topLeftRadius: surface.topLeftRadius
                            topRightRadius: surface.topRightRadius
                            bottomLeftRadius: surface.bottomLeftRadius
                            bottomRightRadius: surface.bottomRightRadius
                        }
                        RoundCorner {
                            id: leftFlare
                            visible: window.notch
                            implicitSize: Appearance.rounding.barFloat
                            color: Appearance.colors.colBarBackgroundOpaque
                            outlineWidth: 1
                            outlineColor: window.surfaceOutline
                            x: (shape.width - surface.width) / 2 - width + 2
                            y: window.bottom ? shape.height - height : 0
                            corner: window.bottom ? RoundCorner.CornerEnum.BottomRight : RoundCorner.CornerEnum.TopRight
                        }
                        RoundCorner {
                            id: rightFlare
                            visible: window.notch
                            implicitSize: Appearance.rounding.barFloat
                            color: Appearance.colors.colBarBackgroundOpaque
                            outlineWidth: 1
                            outlineColor: window.surfaceOutline
                            x: (shape.width + surface.width) / 2 - 2
                            y: leftFlare.y
                            corner: window.bottom ? RoundCorner.CornerEnum.BottomLeft : RoundCorner.CornerEnum.TopLeft
                        }
                    }
                    Behavior on width {
                        // The update beside the clock slides open on its own; the pill keeps to it rather than chasing it.
                        enabled: window.expanded || !autoUpdateStatus.sliding
                        NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                    }
                    Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

                    DropArea {
                        id: fileDrop
                        anchors.fill: parent
                        z: 5
                        onEntered: drag => {
                            if (window.drawerMode || !IslandPanels.enabled("localsend") || !drag.hasUrls) {
                                drag.accepted = false;
                                return;
                            }
                            GlobalStates.mediaTransferActive = true;
                            GlobalStates.mediaReceiveActive = false;
                            window.opened = true;
                            IslandState.beginTransfer();
                            GlobalStates.mediaControlsOpen = true;
                            closeTimer.stop();
                            if (LocalSend.state === LocalSend.stateSending) drag.accepted = false;
                        }
                        onExited: closeTimer.restart()
                        onDropped: drop => {
                            if (window.drawerMode || !IslandPanels.enabled("localsend") || LocalSend.state === LocalSend.stateSending) return;
                            const urls = (drop.urls ?? []).map(url => String(url)).filter(url => url.startsWith("file://"));
                            if (!urls.length) return;
                            GlobalStates.mediaTransferUrls = urls;
                            drop.accept(Qt.CopyAction);
                            closeTimer.restart();
                        }
                    }

                    Row {
                        id: compactRow
                        anchors.centerIn: parent
                        visible: !window.expanded
                        spacing: 3 * Appearance.sizes.barScale

                        ClockWidget {
                            uiScale: Appearance.sizes.barScale
                            contentColor: Appearance.barStripContent.colOnLayer1
                            interactive: false
                        }
                        // Stays until the release is installed, giving way to an automatic update while one shows.
                        // Hovering opens the Island, which says what it is.
                        // Raised to the time's cap height, like the bar icon's badge, so it never reads as the date's separator.
                        UpdateDot {
                            visible: ReleaseUpdates.showIndicator && AutoUpdate.indicator === ""
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: -Appearance.font.basePixelSize.large * 0.35 * Appearance.sizes.barScale
                            size: 6 * Appearance.sizes.barScale
                            tones: Appearance.barStripContent
                        }
                        // Running and pending keep their words so the time shows, and so does the boot menu warning.
                        Revealer {
                            id: autoUpdateStatus
                            readonly property bool sliding: implicitWidth !== (reveal ? childrenRect.width : 0)
                            readonly property color tone: AutoUpdate.urgent ? Appearance.barStripContent.colErrorMark : Appearance.barStripContent.colOnLayer1
                            reveal: AutoUpdate.indicator !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            Accessible.role: Accessible.StaticText
                            Accessible.name: AutoUpdate.sentence

                            Row {
                                // A height of its own keeps it in the clock's row while it slides shut with nothing left in it.
                                height: Appearance.sizes.baseBarHeight
                                leftPadding: 3 * Appearance.sizes.barScale
                                spacing: 5 * Appearance.sizes.barScale

                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: AutoUpdate.icon
                                    iconSize: Appearance.font.basePixelSize.large * Appearance.sizes.barScale
                                    color: autoUpdateStatus.tone
                                }
                                StyledText {
                                    visible: ["running", "pending", "norestart"].includes(AutoUpdate.indicator)
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: AutoUpdate.label
                                    color: autoUpdateStatus.tone
                                    font.pixelSize: Appearance.font.basePixelSize.small * Appearance.sizes.barScale
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                        }
                    }
                    Item {
                        id: expandedContentContainer
                        anchors.fill: parent
                        visible: window.expanded
                        opacity: window.expanded ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 150 } }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: window.contentPadding
                            spacing: window.contentSpacing
                            RowLayout {
                                visible: !window.drawerMode
                                Layout.fillWidth: true
                                Layout.preferredHeight: window.navigationHeight
                                spacing: 8 * Appearance.sizes.islandScale

                                RippleButton {
                                    id: leftSidebarButton
                                    Layout.preferredWidth: window.navigationHeight
                                    Layout.preferredHeight: window.navigationHeight
                                    topPadding: 0
                                    bottomPadding: 0
                                    buttonRadius: 10 * Appearance.sizes.islandScale
                                    colBackground: highlighted ? Appearance.colors.colPrimaryContainer : Appearance.surfaces.raised
                                    colBackgroundHover: highlighted ? Appearance.colors.colPrimaryContainerHover : Appearance.colors.colLayer2Hover
                                    colRipple: highlighted ? Appearance.colors.colPrimaryContainerActive : Appearance.colors.colLayer2Active
                                    highlighted: GlobalStates.sidebarLeftOpen
                                    Accessible.name: Translation.tr("Toggle left sidebar")
                                    onClicked: window.toggleSidebar(true)
                                    contentItem: MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "left_panel_open"
                                        iconSize: 18 * Appearance.sizes.islandScale
                                        color: leftSidebarButton.highlighted ? Appearance.colors.colOnPrimaryContainer : Appearance.islandContent.colOnLayer1
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }

                                Rectangle {
                                    id: navigator
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: window.navigationHeight
                                    radius: 12 * Appearance.sizes.islandScale
                                    color: Appearance.surfaces.raised

                                    // A waiting release holds the title until it is clicked, so hovering
                                    // leaves it in place; scrolling still flashes the workspaces. An automatic update
                                    // comes first; one that lasts holds it only until tapped, then waits on the small button.
                                    readonly property bool autoBanner: ["running", "pending"].includes(AutoUpdate.indicator)
                                        || (["restart", "failed", "norestart"].includes(AutoUpdate.indicator)
                                            && IslandState.updateBannerTapped !== AutoUpdate.indicator)
                                    readonly property bool autoButton: !autoBanner && AutoUpdate.indicator !== "" && AutoUpdate.indicator !== "done"
                                    readonly property bool updateBanner: autoBanner || ReleaseUpdates.islandBanner
                                    readonly property bool isHovered: navHover.hovered || workspacesWidget.containsMouse
                                    readonly property bool showWorkspaces: (isHovered && !updateBanner) || workspaceHoldTimer.running

                                    function holdWorkspaces(): void {
                                        workspaceHoldTimer.restart();
                                    }

                                    function dismissIsland(): void {
                                        workspaceHoldTimer.stop();
                                        closeTimer.stop();
                                        window.opened = false;
                                        IslandState.alertOpen = false;
                                    }

                                    function openUpdates(): void {
                                        navigator.dismissIsland();
                                        ReleaseUpdates.openUpdatesPage();
                                    }

                                    function openAutoUpdate(): void {
                                        if (navigator.autoBanner)
                                            IslandState.updateBannerTapped = AutoUpdate.indicator;
                                        navigator.dismissIsland();
                                        if (AutoUpdate.indicator === "restart")
                                            AutoUpdate.openPower();
                                        else
                                            AutoUpdate.openPage();
                                    }

                                    Timer {
                                        id: workspaceHoldTimer
                                        interval: 400
                                    }

                                    onIsHoveredChanged: {
                                        if (!isHovered && !updateBanner)
                                            navigator.holdWorkspaces();
                                    }

                                    Connections {
                                        target: window
                                        function onExpandedChanged() {
                                            if (!window.expanded)
                                                workspaceHoldTimer.stop();
                                        }
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 4 * Appearance.sizes.islandScale
                                        anchors.rightMargin: 4 * Appearance.sizes.islandScale
                                        spacing: 4 * Appearance.sizes.islandScale

                                        RippleButton {
                                            Layout.preferredWidth: 28 * Appearance.sizes.islandScale
                                            Layout.preferredHeight: 28 * Appearance.sizes.islandScale
                                            topPadding: 0
                                            bottomPadding: 0
                                            buttonRadius: 8 * Appearance.sizes.islandScale
                                            colBackground: "transparent"
                                            colBackgroundHover: Appearance.surfaces.row
                                            enabled: IslandState.panels.length > 1
                                            Accessible.name: Translation.tr("Previous panel")
                                            onClicked: IslandState.step(-1)
                                            contentItem: MaterialSymbol {
                                                anchors.centerIn: parent
                                                text: "chevron_left"
                                                iconSize: 18 * Appearance.sizes.islandScale
                                                color: Appearance.islandContent.colOnLayer1
                                                horizontalAlignment: Text.AlignHCenter
                                                verticalAlignment: Text.AlignVCenter
                                            }
                                        }

                                        Rectangle {
                                            id: titleBox
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 28 * Appearance.sizes.islandScale
                                            radius: 8 * Appearance.sizes.islandScale
                                            color: Appearance.surfaces.row

                                            RowLayout {
                                                id: titleRow
                                                // A long title ends in an ellipsis instead of running under the buttons beside it.
                                                readonly property real room: parent.width - 16 * Appearance.sizes.islandScale
                                                anchors.centerIn: parent
                                                width: Math.min(implicitWidth, room)
                                                spacing: 6 * Appearance.sizes.islandScale
                                                opacity: navigator.showWorkspaces ? 0 : 1
                                                Behavior on opacity { NumberAnimation { duration: 150 } }

                                                MaterialSymbol {
                                                    visible: !navigator.updateBanner || navigator.autoBanner
                                                    text: navigator.autoBanner ? AutoUpdate.icon : (IslandPanels.entry(window.displayedPanel)?.icon ?? "tune")
                                                    iconSize: 14 * Appearance.sizes.islandScale
                                                    color: navigator.autoBanner && AutoUpdate.urgent ? Appearance.islandContent.colErrorMark : Appearance.islandContent.colPrimary
                                                }

                                                UpdateDot {
                                                    visible: navigator.updateBanner && !navigator.autoBanner
                                                    size: 8 * Appearance.sizes.islandScale
                                                    tones: Appearance.islandContent
                                                }

                                                // Whole pixels: the layout hands out no fractions, and one short would cut the last letter.
                                                StyledText {
                                                    Layout.preferredWidth: Math.ceil(implicitWidth)
                                                    Layout.maximumWidth: titleRow.room - 20 * Appearance.sizes.islandScale
                                                    text: navigator.autoBanner ? AutoUpdate.sentence
                                                        : navigator.updateBanner ? Translation.tr("Update available") : (IslandPanels.entry(window.displayedPanel)?.name ?? "")
                                                    elide: Text.ElideRight
                                                    color: Appearance.islandContent.colOnLayer0
                                                    font.pixelSize: 12 * Appearance.sizes.islandScale
                                                    font.weight: Font.DemiBold
                                                }

                                                // What the update is busy with; the first to give way when the title runs long.
                                                StyledText {
                                                    visible: navigator.autoBanner && AutoUpdate.showsStep
                                                    Layout.fillWidth: true
                                                    Layout.preferredWidth: Math.ceil(implicitWidth)
                                                    Layout.maximumWidth: Math.ceil(implicitWidth)
                                                    text: AutoUpdate.step
                                                    elide: Text.ElideRight
                                                    color: Appearance.islandContent.colSubtext
                                                    font.pixelSize: 12 * Appearance.sizes.islandScale
                                                }
                                            }

                                            Workspaces {
                                                id: workspacesWidget
                                                contentColors: Appearance.islandContent
                                                anchors.centerIn: parent
                                                implicitHeight: 28 * Appearance.sizes.islandScale
                                                shownCount: Math.min(Config.options.bar.workspaces.shown, 10)
                                                slotSpacing: (shownCount >= 10 || shownCount <= 1) ? 0
                                                    : Math.max(0, (titleBox.width - shownCount * workspaceButtonWidth) / (shownCount + 1))
                                                monitor: window.monitor
                                                alwaysShowNumbers: true
                                                enableWheel: false
                                                enableRightClick: false
                                                opacity: navigator.showWorkspaces ? 1 : 0
                                                visible: opacity > 0
                                                Behavior on opacity {
                                                    NumberAnimation { duration: 150 }
                                                }
                                            }

                                            HoverHandler {
                                                id: navHover
                                                cursorShape: navigator.updateBanner ? Qt.PointingHandCursor : undefined
                                            }
                                            TapHandler {
                                                acceptedButtons: Qt.RightButton
                                                onTapped: {
                                                    Hyprland.dispatch('hl.dsp.workspace.toggle_special()');
                                                    navigator.dismissIsland();
                                                }
                                            }
                                            TapHandler {
                                                enabled: navigator.updateBanner && !navigator.showWorkspaces
                                                onTapped: navigator.autoBanner ? navigator.openAutoUpdate() : navigator.openUpdates()
                                            }
                                            WheelHandler {
                                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                                target: null

                                                onWheel: event => {
                                                    const vertical = event.angleDelta.y || event.pixelDelta.y;
                                                    const horizontal = event.angleDelta.x || event.pixelDelta.x;
                                                    const delta = vertical || horizontal;
                                                    if (!delta) return;

                                                    event.accepted = true;
                                                    navigator.holdWorkspaces();

                                                    // Use the same workspace order as the Super + wheel binding.
                                                    const workspace = delta < 0 ? "+1" : "-1";
                                                    Hyprland.dispatch(`hl.dsp.focus({workspace = "${workspace}"})`);
                                                }
                                            }
                                        }

                                        // Once the banner has been opened, the way back to the Update page until the release is installed.
                                        // An automatic update takes it over while it waits or still needs something.
                                        RippleButton {
                                            visible: navigator.autoButton || (ReleaseUpdates.showIndicator && !navigator.updateBanner)
                                            Layout.preferredWidth: 28 * Appearance.sizes.islandScale
                                            Layout.preferredHeight: 28 * Appearance.sizes.islandScale
                                            topPadding: 0
                                            bottomPadding: 0
                                            buttonRadius: 8 * Appearance.sizes.islandScale
                                            colBackground: "transparent"
                                            colBackgroundHover: Appearance.surfaces.row
                                            Accessible.name: navigator.autoButton ? AutoUpdate.sentence : ReleaseUpdates.availableLine(ReleaseUpdates.latest?.version ?? "")
                                            onClicked: navigator.autoButton ? navigator.openAutoUpdate() : navigator.openUpdates()
                                            contentItem: Item {
                                                UpdateDot {
                                                    visible: !navigator.autoButton
                                                    anchors.centerIn: parent
                                                    size: 8 * Appearance.sizes.islandScale
                                                    tones: Appearance.islandContent
                                                }
                                                MaterialSymbol {
                                                    visible: navigator.autoButton
                                                    anchors.centerIn: parent
                                                    text: AutoUpdate.icon
                                                    iconSize: 18 * Appearance.sizes.islandScale
                                                    color: AutoUpdate.urgent ? Appearance.islandContent.colErrorMark : Appearance.islandContent.colOnLayer1
                                                }
                                            }
                                        }

                                        RippleButton {
                                            Layout.preferredWidth: 28 * Appearance.sizes.islandScale
                                            Layout.preferredHeight: 28 * Appearance.sizes.islandScale
                                            topPadding: 0
                                            bottomPadding: 0
                                            buttonRadius: 8 * Appearance.sizes.islandScale
                                            colBackground: "transparent"
                                            colBackgroundHover: Appearance.surfaces.row
                                            enabled: IslandState.panels.length > 1
                                            Accessible.name: Translation.tr("Next panel")
                                            onClicked: IslandState.step(1)
                                            contentItem: MaterialSymbol {
                                                anchors.centerIn: parent
                                                text: "chevron_right"
                                                iconSize: 18 * Appearance.sizes.islandScale
                                                color: Appearance.islandContent.colOnLayer1
                                                horizontalAlignment: Text.AlignHCenter
                                                verticalAlignment: Text.AlignVCenter
                                            }
                                        }
                                    }
                                }

                                RippleButton {
                                    id: rightSidebarButton
                                    Layout.preferredWidth: window.navigationHeight
                                    Layout.preferredHeight: window.navigationHeight
                                    topPadding: 0
                                    bottomPadding: 0
                                    buttonRadius: 10 * Appearance.sizes.islandScale
                                    colBackground: highlighted ? Appearance.colors.colPrimaryContainer : Appearance.surfaces.raised
                                    colBackgroundHover: highlighted ? Appearance.colors.colPrimaryContainerHover : Appearance.colors.colLayer2Hover
                                    colRipple: highlighted ? Appearance.colors.colPrimaryContainerActive : Appearance.colors.colLayer2Active
                                    highlighted: GlobalStates.sidebarRightOpen
                                    Accessible.name: Translation.tr("Toggle right sidebar")
                                    onClicked: window.toggleSidebar(false)
                                    contentItem: MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "right_panel_open"
                                        iconSize: 18 * Appearance.sizes.islandScale
                                        color: rightSidebarButton.highlighted ? Appearance.colors.colOnPrimaryContainer : Appearance.islandContent.colOnLayer1
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                            }
                            Loader {
                                id: content
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                active: false
                                sourceComponent: {
                                    if (window.drawerMode) return appDrawer;
                                    switch (window.displayedPanel) {
                                    case "media": return media;
                                    case "localsend": return localSend;
                                    case "weather": return weather;
                                    case "timers": return timers;
                                    case "calendar": return calendar;
                                    case "resources": return resources;
                                    case "call": return call;
                                    case "text": return messages;
                                    case "notifications": return notifications;
                                    default: return system;
                                    }
                                }
                                onLoaded: if (window.drawerRequested) Qt.callLater(window.focusDrawer)
                            }
                        }
                    }
                }
            }
            Component { id: media; MediaPanel {} }
            Component {
                id: appDrawer
                AppDrawerPanel {
                    active: window.expanded && window.drawerMode
                    searchRequested: window.drawerRequested
                    onDismissed: window.dismissDrawer()
                }
            }
            Component { id: weather; WeatherPanel {} }
            Component { id: calendar; CalendarPanel {} }
            Component { id: timers; TimersPanel {} }
            Component { id: system; SystemPanel { screen: window.screen } }
            Component { id: resources; ResourcesPanel {} }
            Component { id: call; PhonePanel { calls: true; onDismissed: window.dismissInlineFocus() } }
            Component { id: messages; PhonePanel { calls: false; onDismissed: window.dismissInlineFocus() } }
            Component { id: notifications; NotificationsPanel { onDismissed: window.dismissInlineFocus() } }
            Component { id: localSend; LocalSendPanel {} }
        }
    }
}
