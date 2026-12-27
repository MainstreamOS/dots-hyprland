pragma ComponentBehavior: Bound
import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.common.widgets.shell

Item {
    id: root
    property real maxWindowPreviewHeight: 200
    property real maxWindowPreviewWidth: 300
    property real windowControlsHeight: 30
    property real buttonPadding: 5

    property Item clickedButton: null
    property bool previewShow: false
    property bool previewFading: false
    property bool folderPopupShow: false
    property var folderPopupData: null  // {id, name, appIds}
    readonly property bool menuOpen: folderPopupShow || contextMenu.isOpen
    property bool requestDockShow: previewShow || menuOpen

    function showPreview(button) {
        closeAllMenus();
        clickedButton = button;
        previewFading = false;
        // A fade still in flight belongs to a preview that is gone; left
        // running, its timer would reap the one this click just asked for.
        fadeTimer.stop();
        previewLoader.active = true;
        previewShow = true;
    }
    function hidePreview() {
        // Nothing shown means nothing to fade, and a timer armed for a
        // preview that never existed would reap the next one instead.
        if (!previewLoader.active || previewFading) return;
        previewFading = true;
        fadeTimer.restart();
    }

    // Focuses a single window — mirrors what clicking its tile in the
    // preview popup does, including tearing down any preview or folder
    // popup that's currently open, so switching straight to a window never
    // leaves a stale popup anchored to a different button. Shared by the
    // preview's per-window buttons and by DockAppButton's single-window
    // fast path (see its onClicked for why 1 window skips the preview).
    function focusToplevel(tl) {
        GlobalStates.closeLauncherForSwitch();
        // Handing focus to a window is a deliberate exit from whatever the
        // shared grab was holding open. Left armed, the grab's whitelist
        // collapses with the sidebar's focus and it spends the user's next
        // click on the bar clearing itself.
        GlobalFocusGrab.dismiss();
        hideFolderPopup();
        hidePreview();
        const addr = tl?.HyprlandToplevel?.address;
        if (!addr) {
            tl?.activate();
            return;
        }
        // Address-targeted dispatch avoids Wayland activate() aliasing
        // across multiple instances of the same app.
        const fullAddr = `0x${addr}`;
        const win = HyprlandData.windowByAddress[fullAddr];
        const isSpecial = HyprlandData.isSpecialWorkspace(win?.workspace);
        if (!isSpecial) {
            Hyprland.dispatch(
                `hl.dsp.focus({window = "address:${fullAddr}"})`
            );
            if (win?.floating) raiseToplevel(fullAddr);
            return;
        }
        // Pull off special, mirroring the hyprbars title-bar special-toggle.
        Hyprland.dispatch(
            `(function() ` +
                `local m = hl.get_active_monitor(); ` +
                `local t = m and m.active_workspace; ` +
                `local destination = require("hyprland.workspace").selector(t); ` +
                `if destination then ` +
                    `return hl.dsp.window.move({workspace = destination, follow = true, window = "address:${fullAddr}"}) ` +
                `end ` +
            `end)()`
        );
        // Scratchpad windows are floating by convention, but check rather
        // than assume — win was read before the move, and floating state
        // isn't something a workspace move changes.
        if (win?.floating) raiseToplevel(fullAddr);
    }

    // focus only moves keyboard/input focus — it doesn't restack a floating
    // window above its floating siblings the way a direct mouse click does,
    // so a covered floating window stays covered until it's explicitly
    // raised to the top of the floating z-order. Callers gate this on
    // win.floating themselves since tiled windows have no z-order to alter.
    function raiseToplevel(fullAddr) {
        Hyprland.dispatch(
            `MainstreamRaiseFloat("address:${fullAddr}")`
        );
    }

    property bool folderPopupStartRenaming: false

    function showFolderPopup(button, folderData, startRenaming) {
        closeAllMenus();
        dropPreview();
        clickedButton = button;
        folderPopupData = folderData;
        folderPopupStartRenaming = startRenaming || false;
        folderPopupLoader.active = true;
        folderPopupShow = true;
    }
    function hideFolderPopup() {
        folderPopupShow = false;
        folderPopupLoader.active = false;
        folderPopupData = null;
    }
    // A button that goes away (an app's last window closed) hides its popup,
    // which would otherwise stay in the grab unseen.
    onClickedButtonChanged: if (!clickedButton && folderPopupShow) hideFolderPopup()

    // Drag-to-reorder and style-switch state
    property bool dragging: false
    property bool _reordering: false
    property bool _showSeparators: true
    property bool _suppressTranslateAnim: false
    property int dragSourceIndex: -1
    // Main-axis scalars: X on a horizontal dock, Y on a vertical one.
    property real dragCursorPos: 0
    property real dragStartCursorPos: 0
    property real slotSize: 0
    property int dragTargetIndex: {
        if (!dragging || slotSize <= 0) return dragSourceIndex;
        var delta = dragCursorPos - dragStartCursorPos;
        var slots = Math.round(delta / slotSize);
        const pins = Config.options.dock.pinnedApps;
        if (dockRoot.showIconSeparators) return Math.max(0, Math.min(dragSourceIndex + slots, pins.length - 1));
        const visible = pins.map((id, index) => ({id, index})).filter(pin => pin.id !== "SEPARATOR");
        const source = visible.findIndex(pin => pin.index === dragSourceIndex);
        if (source < 0) return dragSourceIndex;
        return visible[Math.max(0, Math.min(source + slots, visible.length - 1))].index;
    }

    // Change the model with transitions held, so separator toggles do not
    // animate every app leaving and returning to the list.
    function applySeparators() {
        root.cancelDrag();
        root._reordering = true;
        root._showSeparators = dockRoot.showIconSeparators;
        listView.forceLayout();
        Qt.callLater(() => {
            listView.forceLayout();
            reorderSettleTimer.restart();
        });
    }
    Component.onCompleted: applySeparators()
    Connections {
        target: dockRoot
        function onShowIconSeparatorsChanged() { root.applySeparators(); }
    }

    // Timer to re-enable animations after the model has fully settled.
    // Qt.callLater can race with deferred model updates, causing transitions
    // to fire on items that are still being added/removed (the flicker).
    Timer {
        id: reorderSettleTimer
        interval: 50
        onTriggered: {
            root._reordering = false;
            root._suppressTranslateAnim = false;
            listView.forceLayout();
        }
    }

    function finishDrag() {
        _suppressTranslateAnim = true;
        if (dragging && dragSourceIndex !== dragTargetIndex) {
            _reordering = true;
            TaskbarApps.reorderPinned(dragSourceIndex, dragTargetIndex);
            // Process the model change synchronously while transitions are disabled
            listViewRef.forceLayout();
        }
        dragging = false;
        dragSourceIndex = -1;
        dragCursorPos = 0;
        dragStartCursorPos = 0;
        // Allow the ListView to fully process delegate changes before
        // re-enabling transitions, preventing the opacity-flicker on add.
        reorderSettleTimer.restart();
    }

    function cancelDrag() {
        _suppressTranslateAnim = true;
        dragging = false;
        dragSourceIndex = -1;
        dragCursorPos = 0;
        dragStartCursorPos = 0;
        Qt.callLater(function() { _suppressTranslateAnim = false; });
    }

    function openContextMenu(button, appToplevelData) {
        if (dismissMenusFor(button, true)) return;
        dropPreview();
        contextMenu.open(button, appToplevelData);
    }

    function closeMenus() {
        hideFolderPopup();
        contextMenu.close();
    }
    // Every dock drops its menus before a popup opens: two PopupWindows crash Quickshell.
    function closeAllMenus() {
        GlobalStates.dockPopupOpening(root);
        closeMenus();
    }
    // A press closes the menus on every dock. Only the press that opened a popup, repeated on its
    // icon, stops there: a left click on an open folder, a right click on the app whose menu is open.
    function dismissMenusFor(button, rightClick) {
        const owned = rightClick ? contextMenu.isOpen && contextMenu.targetButton === button
            : folderPopupShow && clickedButton === button;
        closeAllMenus();
        return owned;
    }
    // At once rather than faded: two PopupWindows crash Quickshell.
    function dropPreview() {
        fadeTimer.stop();
        previewShow = false;
        previewFading = false;
        previewLoader.active = false;
        clickedButton = null;
    }

    // Menus join the shared grab with the docks: a grab of their own would close an open sidebar.
    // Over the launcher or the Alt+Tab overview they stay out of it, so those keep the keyboard.
    readonly property bool keyboardElsewhere: GlobalStates.overviewOpen || GlobalStates.scrollOverviewOpen
        || GlobalStates.windowOverviewScreen !== ""
    property var dismissableAtOpen: []
    property var knownToplevels: []
    function joinGrab(window, wantsKeyboard) {
        dismissableAtOpen = [...GlobalFocusGrab.dismissable, window];
        knownToplevels = Array.from(ToplevelManager.toplevels.values);
        activationCheck.stop();
        if (wantsKeyboard) GlobalFocusGrab.focus(window);
        else if (!keyboardElsewhere) GlobalFocusGrab.addDismissable(window);
        // The grab gives the keyboard to the dock under the pointer, where Esc closes the menus.
        root.forceActiveFocus();
    }
    Keys.onEscapePressed: closeAllMenus()

    Connections {
        target: GlobalStates
        function onOverviewOpenChanged() { root.closeMenus(); }
        function onScrollOverviewOpenChanged() { root.closeMenus(); }
        function onWindowOverviewScreenChanged() { root.closeMenus(); }
        // These take the keyboard without a grab, and the menus' grab would refuse it.
        function onSessionOpenChanged() { root.closeMenus(); }
        function onRegionSelectorOpenChanged() { root.closeMenus(); }
        function onScreenTranslatorOpenChanged() { root.closeMenus(); }
        function onDockPopupOpening(source) {
            if (source === root) return;
            root.closeMenus();
            root.dropPreview();
            // The grab can hand the keyboard to any dock, so Esc works on this one too.
            root.forceActiveFocus();
        }
    }
    Connections {
        target: GlobalFocusGrab
        enabled: root.menuOpen
        function onDismissed() { root.closeMenus(); }
        // A shell window opened after a menu takes its place.
        function onDismissableChanged() {
            if (GlobalFocusGrab.dismissable.some(w => !root.dismissableAtOpen.includes(w))) root.closeMenus();
        }
    }

    // A window focused under the grab gets no keys, so the menus close for it. Hovering a window
    // focuses it too, so only a new window, or a change with the pointer on any dock or a menu, counts.
    readonly property bool pointerOnMenus: Object.values(GlobalStates.dockWindows).some(w => w?.pointerOn)
        || (folderPopupLoader.item?.pointerOn ?? false) || contextMenu.pointerOn
    onPointerOnMenusChanged: if (!pointerOnMenus) activationCheck.stop()
    Connections {
        target: ToplevelManager
        enabled: root.menuOpen
        function onActiveToplevelChanged() {
            const active = ToplevelManager.activeToplevel;
            // A rename holds the keys, so a window closing or activating itself doesn't throw the typing away.
            const renaming = folderPopupLoader.item && GlobalFocusGrab.focusTarget === folderPopupLoader.item;
            if (active && !root.knownToplevels.includes(active)) root.closeMenus();
            else if (root.pointerOnMenus && !renaming) activationCheck.restart();
        }
    }
    // A window that maps without taking focus counts as known once it has had the chance,
    // so hovering it later is treated like hovering any other window.
    Connections {
        target: ToplevelManager.toplevels
        enabled: root.menuOpen
        function onValuesChanged() { newWindowSettle.restart(); }
    }
    Timer {
        id: newWindowSettle
        interval: 500
        onTriggered: root.knownToplevels = Array.from(ToplevelManager.toplevels.values)
    }
    // Hyprland reports a hover's focus change before the motion that moved the
    // pointer off the dock, so the pointer is given a moment to leave.
    Timer {
        id: activationCheck
        interval: 100
        onTriggered: root.closeMenus()
    }
    Connections {
        target: Hyprland
        enabled: root.menuOpen
        function onRawEvent(event) {
            if (event.name === "workspacev2" || event.name === "activespecial") root.closeMenus();
        }
    }

    property alias listViewRef: listView
    property real mousePosInList: -9999
    property bool listHovered: false
    property real maxScale: Appearance.sizes.dockMaxScale
    property real sigma: 60

    // Which button the pointer is actually over. Asked of the same mouse
    // position magnification uses, because the per-button hover areas never
    // fire: listHoverArea below fills the whole list and sits above every
    // delegate, so it takes the hover first. Position and size are along the
    // dock's own axis, the same line mousePosInList runs on.
    function pointerAt(itemPos, itemSize) {
        return listHovered && mousePosInList >= itemPos && mousePosInList < itemPos + itemSize;
    }
    function pointerIsOver(itemPos, itemSize) {
        return !previewShow && pointerAt(itemPos, itemSize);
    }
    // The same question for the button a preview hangs from, asked while the
    // preview is up, which is exactly when pointerIsOver stops answering.
    readonly property bool pointerOnClickedButton: {
        const button = root.clickedButton;
        if (!root.previewShow || !button) return false;
        return listView.orientation === ListView.Vertical
            ? root.pointerAt(button.y, button.height)
            : root.pointerAt(button.x, button.width);
    }

    // One dispatch for what hovering does to a button's size, so the three
    // effects read as one decision. The effect is asked first: a mode that
    // grows nothing never reads the mouse, and its bindings stay cold.
    function hoverScaleFor(itemPos, itemSize, isSeparator) {
        const effect = Appearance.sizes.dockHoverEffect;
        if (effect === "off" || effect === "bubble" || !listHovered || previewShow) return 1.0;
        if (effect === "glow")
            return !isSeparator && pointerIsOver(itemPos, itemSize) ? maxScale : 1.0;
        const itemCenter = itemPos + itemSize / 2;
        const dist = itemCenter - mousePosInList;
        return 1.0 + (maxScale - 1.0) * Math.exp(-(dist * dist) / (2 * sigma * sigma));
    }

    // Hover-only overlay — acceptedButtons: Qt.NoButton means it never steals clicks
    // but still receives hover position changes independently of dragEater
    MouseArea {
        id: listHoverArea
        anchors.fill: listView
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        z: 1
        onPositionChanged: mouse => {
            root.mousePosInList = dockRoot.dockVertical ? mouse.y + listView.contentY : mouse.x + listView.contentX;
        }
        onEntered:  root.listHovered = true
        onExited:   root.listHovered = false
    }

    Layout.fillHeight: !dockRoot.dockVertical
    Layout.fillWidth: dockRoot.dockVertical
    implicitWidth: dockRoot.dockVertical ? 0 : listView.implicitWidth
    implicitHeight: dockRoot.dockVertical ? listView.implicitHeight : 0

    Timer {
        id: fadeTimer
        interval: Appearance.animation.elementMoveFast.duration
        onTriggered: root.dropPreview()
    }

    StyledListView {
        id: listView
        spacing: dockRoot.listSpacing
        clip: false
        interactive: false
        animateAppearance: !root._reordering
        orientation: dockRoot.dockVertical ? ListView.Vertical : ListView.Horizontal
        anchors {
            top: dockRoot.dockVertical ? undefined : parent.top
            bottom: dockRoot.dockVertical ? undefined : parent.bottom
            left: dockRoot.dockVertical ? parent.left : undefined
            right: dockRoot.dockVertical ? parent.right : undefined
        }
        implicitWidth: dockRoot.dockVertical ? 0
            : contentWidth
        implicitHeight: !dockRoot.dockVertical ? 0
            : contentHeight

        Behavior on implicitWidth {
            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
        }
        Behavior on implicitHeight {
            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
        }

        model: ScriptModel {
            objectProp: "appId"
            values: root._showSeparators ? TaskbarApps.apps : TaskbarApps.appsWithoutSeparator
        }
        delegate: DockAppButton {
            id: delegateButton
            required property var modelData
            required property int index
            appToplevel: modelData
            appListRoot: root
            delegateIndex: {
                // Index within pinnedApps only (not the full list)
                var pinnedApps = Config.options?.dock.pinnedApps ?? [];
                return pinnedApps.findIndex(id => id.toLowerCase() === modelData.appId.toLowerCase());
            }
            buttonIndex: index

            topInset: dockRoot.dockVertical ? 0 : dockRoot.buttonInset
            bottomInset: topInset
            leftInset: !dockRoot.dockVertical ? 0 : dockRoot.buttonInset
            rightInset: leftInset
            hoverScale: root.hoverScaleFor(dockRoot.dockVertical ? y : x,
                dockRoot.dockVertical ? height : width, isSeparator)
            // Gated on the mode first, so the halo's only consumer is also the
            // only one paying the per-motion arithmetic behind it.
            pointerOver: ["glow", "bubble"].includes(Appearance.sizes.dockHoverEffect)
                && root.pointerIsOver(dockRoot.dockVertical ? y : x, dockRoot.dockVertical ? height : width)
        }
    }

    Loader {
        id: previewLoader
        active: false
        sourceComponent: PopupWindow {
            // The dock keeps its own size, apart from UI text size (Appearance.font.sizesFor).
            property real uiScale: 1
            id: previewPopup
            visible: true

            anchor {
                item: root.clickedButton
                gravity: dockRoot.awayEdges
                edges: dockRoot.awayEdges
                // The popup content grows along X whatever the edge, so a
                // vertical dock needs SlideX on top of its cross-axis SlideY
                // or a wide popup runs off the far side of the screen.
                adjustment: dockRoot.dockVertical ? (PopupAdjustment.SlideX | PopupAdjustment.SlideY) : PopupAdjustment.SlideX
            }

            readonly property bool pointerOn: root.pointerOnClickedButton || popupMouseArea.containsMouse
            // A tap brings no hover, so until the pointer has been seen here the
            // preview keeps a few seconds to pick from instead of the short grace.
            property bool pointerSeen: false
            onPointerOnChanged: if (pointerOn) pointerSeen = true
            Component.onCompleted: pointerSeen = pointerOn

            // The grace lets the pointer cross the gap between icon and popup.
            Timer {
                id: previewLeaveTimer
                interval: previewPopup.pointerSeen ? 400 : 3000
                running: !previewPopup.pointerOn
                onTriggered: root.hidePreview()
            }

            color: "transparent"
            implicitWidth: popupBackground.implicitWidth + Appearance.sizes.elevationMargin * 2
            implicitHeight: popupBackground.implicitHeight + Appearance.sizes.elevationMargin * 2

            MouseArea {
                id: popupMouseArea
                anchors.fill: parent
                hoverEnabled: true

                StyledRectangularShadow {
                    target: popupBackground
                    opacity: (root.previewShow && !root.previewFading) ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity {
                        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                    }
                }
                Rectangle {
                    id: popupBackground
                    property real padding: 5
                    opacity: (root.previewShow && !root.previewFading) ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity {
                        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                    }
                    clip: true
                    color: Appearance.m3colors.m3surfaceContainer
                    radius: Appearance.rounding.normal
                    // The window is the background plus a shadow margin on
                    // every side, so centering insets it evenly and the
                    // breathing room sits between popup and dock.
                    anchors.centerIn: parent
                    implicitHeight: previewRowLayout.implicitHeight + padding * 2
                    implicitWidth: previewRowLayout.implicitWidth + padding * 2

                    RowLayout {
                        id: previewRowLayout
                        anchors.centerIn: parent
                        Repeater {
                            model: ScriptModel {
                                values: root.clickedButton?.appToplevel?.toplevels ?? []
                            }
                            RippleButton {
                                id: windowButton
                                required property var modelData
                                property bool captureSuppressed: false
                                padding: 0
                                middleClickAction: () => {
                                    windowButton.captureSuppressed = true;
                                    windowButton.modelData?.close();
                                }
                                onClicked: root.focusToplevel(windowButton.modelData)
                                contentItem: ColumnLayout {
                                    implicitWidth: screencopyView.implicitWidth
                                    implicitHeight: screencopyView.implicitHeight

                                    ButtonGroup {
                                        contentWidth: parent.width - anchors.margins * 2
                                        StyledText {
                                            Layout.margins: 5
                                            Layout.fillWidth: true
                                            font.pixelSize: Appearance.font.basePixelSize.small
                                            textFormat: Text.PlainText
                                            text: windowButton.modelData?.title
                                            elide: Text.ElideRight
                                            color: Appearance.m3colors.m3onSurface
                                        }
                                        GroupButton {
                                            id: closeButton
                                            colBackground: ColorUtils.transparentize(Appearance.colors.colSurfaceContainer)
                                            baseWidth: windowControlsHeight
                                            baseHeight: windowControlsHeight
                                            buttonRadius: Appearance.rounding.full
                                            contentItem: MaterialSymbol {
                                                anchors.centerIn: parent
                                                horizontalAlignment: Text.AlignHCenter
                                                text: "close"
                                                iconSize: Appearance.font.basePixelSize.normal
                                                color: Appearance.m3colors.m3onSurface
                                            }
                                            onClicked: {
                                                windowButton.captureSuppressed = true;
                                                root.hidePreview();
                                                windowButton.modelData?.close();
                                            }
                                        }
                                    }
                                    Item {
                                        implicitWidth: screencopyView.implicitWidth
                                        implicitHeight: screencopyView.implicitHeight
                                        layer.enabled: true
                                        layer.effect: OpacityMask {
                                            maskSource: Rectangle {
                                                width: screencopyView.implicitWidth
                                                height: screencopyView.implicitHeight
                                                radius: Appearance.rounding.small
                                            }
                                        }

                                        HdrScreencopyView {
                                            id: screencopyView
                                            anchors.fill: parent
                                            sharpenDownscale: true
                                            captureSource: windowButton.captureSuppressed ? null : windowButton.modelData
                                            live: true
                                            paintCursor: true
                                            constraintSize: Qt.size(root.maxWindowPreviewWidth, root.maxWindowPreviewHeight)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Folder popup (PopupWindow above clicked folder icon) ──
    Loader {
        id: folderPopupLoader
        active: false
        sourceComponent: PopupWindow {
            property real uiScale: 1
            id: folderPopup
            visible: true

            anchor {
                item: root.clickedButton
                gravity: dockRoot.awayEdges
                edges: dockRoot.awayEdges
                // The popup content grows along X whatever the edge, so a
                // vertical dock needs SlideX on top of its cross-axis SlideY
                // or a wide popup runs off the far side of the screen.
                adjustment: dockRoot.dockVertical ? (PopupAdjustment.SlideX | PopupAdjustment.SlideY) : PopupAdjustment.SlideX
            }

            // The docks share its grab, so their hover and clicks keep working.
            readonly property var grabAdmits: Object.values(GlobalStates.dockWindows)
            Component.onCompleted: root.joinGrab(folderPopup, root.folderPopupStartRenaming)
            Component.onDestruction: GlobalFocusGrab.removeDismissable(folderPopup)
            // On the window rather than the card, so the margin between card and dock counts too.
            readonly property bool pointerOn: folderHover.hovered
            HoverHandler { id: folderHover }

            color: "transparent"
            implicitWidth: folderBg.implicitWidth + Appearance.sizes.elevationMargin * 2
            implicitHeight: folderBg.implicitHeight + Appearance.sizes.elevationMargin * 2

            StyledRectangularShadow {
                target: folderBg
                opacity: root.folderPopupShow ? 1 : 0
                visible: opacity > 0
                Behavior on opacity {
                    animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                }
            }

            Rectangle {
                id: folderBg
                property real padding: 12
                focus: true
                Keys.onEscapePressed: root.hideFolderPopup()

                opacity: root.folderPopupShow ? 1 : 0
                visible: opacity > 0
                Behavior on opacity {
                    animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                }

                // The window is the background plus a shadow margin on every
                // side, so centering insets it evenly and the breathing room
                // sits between popup and dock.
                anchors.centerIn: parent
                color: Appearance.m3colors.m3surfaceContainer
                radius: Appearance.rounding.normal
                implicitWidth: folderColumn.implicitWidth + padding * 2
                implicitHeight: folderColumn.implicitHeight + padding * 2

                ColumnLayout {
                    id: folderColumn
                    anchors {
                        fill: parent
                        margins: parent.padding
                    }
                    spacing: 8

                    // Folder header
                    property bool renaming: root.folderPopupStartRenaming
                    // Done typing: the keyboard goes back to the grab, or over
                    // Alt+Tab the grab is left to it.
                    onRenamingChanged: {
                        if (renaming) return;
                        if (root.keyboardElsewhere) GlobalFocusGrab.removeDismissable(folderPopup);
                        else GlobalFocusGrab.release(folderPopup);
                        folderBg.forceActiveFocus();
                    }

                    Component.onCompleted: {
                        if (folderColumn.renaming) {
                            folderRenameField.text = root.folderPopupData ? root.folderPopupData.name : "";
                            folderRenameField.forceActiveFocus();
                            folderRenameField.selectAll();
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        MaterialSymbol {
                            text: "folder"
                            iconSize: Appearance.font.basePixelSize.larger
                            color: Appearance.colors.colPrimary
                        }

                        // Static name
                        StyledText {
                            Layout.fillWidth: true
                            visible: !folderColumn.renaming
                            text: root.folderPopupData ? root.folderPopupData.name : ""
                            font.pixelSize: Appearance.font.basePixelSize.normal
                            font.weight: Font.Medium
                            color: Appearance.m3colors.m3onSurface
                            elide: Text.ElideRight
                        }

                        // Editable name (shown when renaming)
                        TextField {
                            id: folderRenameField
                            Layout.fillWidth: true
                            visible: folderColumn.renaming
                            padding: 4
                            font {
                                family: Appearance.font.family.main
                                pixelSize: Appearance.font.basePixelSize.normal
                                weight: Font.Medium
                            }
                            color: Appearance.m3colors.m3onSurface
                            selectedTextColor: Appearance.m3colors.m3onSecondaryContainer
                            selectionColor: Appearance.colors.colSecondaryContainer
                            background: Rectangle {
                                radius: Appearance.rounding.verysmall
                                color: "transparent"
                                border.width: 2
                                border.color: folderRenameField.activeFocus
                                    ? Appearance.colors.colPrimary
                                    : Appearance.m3colors.m3outline
                                Behavior on border.color {
                                    ColorAnimation { duration: 150 }
                                }
                            }
                            cursorDelegate: Rectangle {
                                width: 1
                                color: Appearance.colors.colPrimary
                                radius: 1
                            }
                            Keys.onReturnPressed: {
                                const name = folderRenameField.text.trim();
                                if (name.length > 0 && root.folderPopupData) {
                                    AppFolderManager.renameFolder(root.folderPopupData.id, name);
                                    root.folderPopupData = Object.assign({}, root.folderPopupData, { name: name });
                                }
                                folderColumn.renaming = false;
                            }
                            Keys.onEscapePressed: folderColumn.renaming = false

                            ContextMenu.menu: null

                            TextFieldContextMenuArea {}
                        }

                        // Confirm button (only visible when renaming)
                        RippleButton {
                            visible: folderColumn.renaming
                            implicitWidth: 28
                            implicitHeight: 28
                            buttonRadius: Appearance.rounding.full
                            onClicked: {
                                const name = folderRenameField.text.trim();
                                if (name.length > 0 && root.folderPopupData) {
                                    AppFolderManager.renameFolder(root.folderPopupData.id, name);
                                    root.folderPopupData = Object.assign({}, root.folderPopupData, { name: name });
                                }
                                folderColumn.renaming = false;
                            }
                            contentItem: MaterialSymbol {
                                anchors.centerIn: parent
                                text: "check"
                                iconSize: Appearance.font.basePixelSize.small
                                color: Appearance.m3colors.m3onSurface
                            }
                        }
                    }

                    // Separator
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                    }

                    // App grid
                    GridLayout {
                        id: folderAppsGrid
                        columns: Math.min(4, folderAppsRepeater.count)
                        columnSpacing: 4
                        rowSpacing: 4

                        Repeater {
                            id: folderAppsRepeater
                            model: {
                                if (!root.folderPopupData || !root.folderPopupData.appIds) return [];
                                const apps = [];
                                for (let i = 0; i < root.folderPopupData.appIds.length; i++) {
                                    const appId = root.folderPopupData.appIds[i];
                                    const entry = DesktopEntries.heuristicLookup(appId);
                                    if (entry) {
                                        apps.push({ id: appId, entry: entry });
                                    }
                                }
                                return apps;
                            }

                            RippleButton {
                                id: folderAppBtn
                                required property var modelData
                                required property int index

                                implicitWidth: 80
                                implicitHeight: 90
                                buttonRadius: Appearance.rounding.small

                                PointingHandInteraction {}

                                onClicked: {
                                    root.hideFolderPopup();
                                    folderAppBtn.modelData.entry.execute();
                                }

                                contentItem: ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    spacing: 4

                                    IconImage {
                                        Layout.alignment: Qt.AlignHCenter
                                        source: Quickshell.iconPath(
                                            folderAppBtn.modelData.entry.icon ?? AppSearch.guessIcon(folderAppBtn.modelData.id),
                                            "image-missing")
                                        implicitSize: 40
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignHCenter
                                        text: folderAppBtn.modelData.entry.name
                                        font.pixelSize: Appearance.font.basePixelSize.smaller
                                        color: Appearance.m3colors.m3onSurface
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 2
                                    }
                                }

                                StyledToolTip {
                                    text: folderAppBtn.modelData.entry.name
                                        + (folderAppBtn.modelData.entry.description
                                            ? "\n" + folderAppBtn.modelData.entry.description
                                            : "")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    DockContextMenu {
        id: contextMenu
    }
}
