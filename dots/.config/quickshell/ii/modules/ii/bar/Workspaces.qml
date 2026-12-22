pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import Qt5Compat.GraphicalEffects

ButtonMouseArea {
    id: root
    property real uiScale: QsWindow.window?.uiScale ?? 1
    property var contentColors: Appearance.barContent

    property HyprlandMonitor monitor: Hyprland.monitorFor(root.QsWindow.window?.screen)
    property alias shownCount: wsModel.shownCount
    property bool alwaysShowNumbers: Config.options?.bar.workspaces.alwaysShowNumbers
    WorkspaceModel {
        id: wsModel
        monitor: root.monitor
    }

    property bool vertical: Config.options.bar.vertical
    property bool superPressAndHeld: false // Relevant modifications at bottom of file

    property real workspaceButtonWidth: 26 * root.uiScale
    property real slotSpacing: 0
    readonly property real slotStride: workspaceButtonWidth + slotSpacing
    property real activeWorkspaceMargin: 2 * root.uiScale
    property real activeWorkspaceSize: workspaceButtonWidth - activeWorkspaceMargin * 2
    property real workspaceIconSize: workspaceButtonWidth * (Config.options.bar.workspaces.circleAppIcons ? 0.69 : 0.57)
    property real workspaceIconSizeShrinked: workspaceButtonWidth * 0.55
    property real workspaceIconOpacityShrinked: 1
    property real workspaceIconMarginShrinked: -4 * root.uiScale
    property int workspaceIndexInGroup: (monitor?.activeWorkspace?.id - 1) % wsModel.shownCount
    property real specialTextSize: workspaceButtonWidth * 0.5

    // Exposed for the parent BarGroup pill to glow while a drag-to-scroll
    // is in progress. Mirrors dragScrollArea.dragActive.
    readonly property bool dragOver: dragScrollArea.dragActive

    Layout.alignment: vertical ? Qt.AlignHCenter : Qt.AlignVCenter
    Layout.fillWidth: vertical
    Layout.fillHeight: !vertical
    readonly property real barThickness: vertical ? Appearance.sizes.verticalBarWidth : Appearance.sizes.barHeight
    implicitWidth: vertical ? barThickness : occupiedIndicators.implicitWidth
    implicitHeight: vertical ? occupiedIndicators.implicitHeight : barThickness

    property real specialBlur: (wsModel.specialWorkspaceActive && !containsMouse) ? 1 : 0
    Behavior on specialBlur {
        animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
    }

    // Interactions
    property bool enableRightClick: true
    acceptedButtons: enableRightClick ? (Qt.LeftButton | Qt.RightButton) : Qt.LeftButton
    hoverEnabled: true
    property int hoverIndex: {
        const position = root.vertical ? mouseY : mouseX;
        const raw = Math.floor((position + root.slotSpacing / 2) / root.slotStride);
        return Math.max(0, Math.min(wsModel.shownCount - 1, raw));
    }

    function switchWorkspaceToHovered() {
        Hyprland.dispatch(`hl.dsp.focus({workspace = ${wsModel.getWorkspaceIdAt(hoverIndex)}})`);
    }
    onPressed: mouse => {
        if (mouse.button == Qt.LeftButton)
            switchWorkspaceToHovered();
        else if (mouse.button == Qt.RightButton && enableRightClick)
            Hyprland.dispatch('hl.dsp.workspace.toggle_special()');
    }
    property bool enableWheel: true
    onWheel: event => {
        if (!root.enableWheel) {
            event.accepted = false;
            return;
        }
        if (event.angleDelta.y < 0)
            Hyprland.dispatch(`hl.dsp.focus({workspace = "r+1"})`);
        else if (event.angleDelta.y > 0)
            Hyprland.dispatch(`hl.dsp.focus({workspace = "r-1"})`);
    }

    // Drag-to-scroll: hover a dragged file over the widget to cycle workspaces.
    // Position within the widget determines direction and speed; center is a dead zone.
    DropArea {
        id: dragScrollArea
        anchors.fill: parent
        anchors.leftMargin: root.vertical ? 0 : -dragExtension
        anchors.rightMargin: root.vertical ? 0 : -dragExtension
        anchors.topMargin: root.vertical ? -dragExtension : 0
        anchors.bottomMargin: root.vertical ? -dragExtension : 0
        z: 10

        property real dragExtension: 50 * root.uiScale    // extra px of catch area on each side
        property real deadZone: 0.18
        property real minSpeed: 1.5       // workspaces per second just outside dead zone
        property real maxSpeed: 2.0       // workspaces per second at the edge
        property real normalizedOffset: 0 // -1 (far start) to +1 (far end), 0 = center
        property bool dragActive: false

        function updateFromDrag(drag) {
            const size = root.vertical ? height : width;
            const pos = root.vertical ? drag.y : drag.x;
            if (size <= 0) {
                normalizedOffset = 0;
                return;
            }
            // Map [0, size] to [-1, +1]
            normalizedOffset = Math.max(-1, Math.min(1, (pos / size) * 2 - 1));
        }

        onEntered: (drag) => {
            dragActive = true;
            updateFromDrag(drag);
        }
        onPositionChanged: (drag) => {
            updateFromDrag(drag);
        }
        onExited: {
            dragActive = false;
            normalizedOffset = 0;
        }
        onDropped: {
            dragActive = false;
            normalizedOffset = 0;
        }

        Timer {
            id: dragScrollTimer
            interval: 16
            repeat: true
            running: dragScrollArea.dragActive
                     && Math.abs(dragScrollArea.normalizedOffset) > dragScrollArea.deadZone

            property real accumulator: 0

            onRunningChanged: if (!running) accumulator = 0

            onTriggered: {
                const offset = dragScrollArea.normalizedOffset;
                const absOffset = Math.abs(offset);
                if (absOffset <= dragScrollArea.deadZone) {
                    accumulator = 0;
                    return;
                }
                const t = (absOffset - dragScrollArea.deadZone) / (1 - dragScrollArea.deadZone);
                const speed = dragScrollArea.minSpeed
                              + (dragScrollArea.maxSpeed - dragScrollArea.minSpeed) * t * t;
                accumulator += speed * (interval / 1000);
                if (accumulator >= 1) {
                    accumulator -= 1;
                    if (offset > 0) Hyprland.dispatch(`hl.dsp.focus({workspace = "r+1"})`);
                    else Hyprland.dispatch(`hl.dsp.focus({workspace = "r-1"})`);
                }
            }
        }
    }

    // Indications
    Item {
        id: regularWorkspaces
        anchors.fill: parent

        scale: 1 - 0.08 * root.specialBlur
        layer.smooth: true
        layer.enabled: root.specialBlur > 0
        layer.effect: MultiEffect {
            brightness: -0.1 * root.specialBlur
            blurEnabled: true
            blur: root.specialBlur
            blurMax: 32
        }

        /////////////////// Occupied indicators ///////////////////
        StyledRectangle {
            id: occupiedIndicatorsBg
            anchors.fill: parent
            contentLayer: StyledRectangle.ContentLayer.Group
            color: ColorUtils.transparentize(root.contentColors.m3secondaryContainer, 0.4)
            visible: false
        }

        WorkspaceLayout {
            id: occupiedIndicators
            anchors.centerIn: parent

            layer.enabled: true
            visible: false

            Repeater {
                model: wsModel.shownCount
                delegate: Item {
                    id: wsBg
                    required property int index
                    readonly property int wsId: wsModel.getWorkspaceIdAt(index)
                    property bool currentOccupied: wsModel.occupied[index] && wsId != wsModel.fakeWorkspace
                    property bool previousOccupied: root.slotSpacing <= 0 && index > 0 && wsModel.occupied[index - 1] && (wsId - 1) != wsModel.fakeWorkspace
                    property bool nextOccupied: root.slotSpacing <= 0 && index < wsModel.shownCount - 1 && wsModel.occupied[index + 1] && (wsId + 1) != wsModel.fakeWorkspace
                    implicitWidth: root.workspaceButtonWidth
                    implicitHeight: root.workspaceButtonWidth

                    // The idea: over-stretch to occupied sides, animate this for a smooth transition.
                    //           masking already prevents weird overlaps
                    Pill {
                        property real undirectionalWidth: root.workspaceButtonWidth * wsBg.currentOccupied
                        property real undirectionalLength: root.workspaceButtonWidth * (1 + 0.5 * wsBg.previousOccupied + 0.5 * wsBg.nextOccupied) * currentOccupied
                        property real undirectionalOffset: (!wsBg.currentOccupied ? 0.5 : -0.5 * wsBg.previousOccupied) * root.workspaceButtonWidth
                        anchors.verticalCenter: root.vertical ? undefined : parent.verticalCenter
                        anchors.horizontalCenter: root.vertical ? parent.horizontalCenter : undefined
                        x: root.vertical ? 0 : undirectionalOffset
                        y: root.vertical ? undirectionalOffset : 0
                        implicitWidth: root.vertical ? undirectionalWidth : undirectionalLength
                        implicitHeight: root.vertical ? undirectionalLength : undirectionalWidth

                        Behavior on undirectionalWidth {
                            animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
                        }
                        Behavior on undirectionalLength {
                            animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
                        }
                        Behavior on undirectionalOffset {
                            animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
                        }
                    }
                }
            }
        }

        MaskMultiEffect {
            id: occupiedIndicatorsMultiEffect
            z: 1
            anchors.centerIn: parent
            implicitWidth: occupiedIndicators.implicitWidth
            implicitHeight: occupiedIndicators.implicitHeight
            source: occupiedIndicatorsBg
            maskSource: occupiedIndicators
        }

        /////////////////// Active indicator ///////////////////
        TrailingIndicator {
            id: activeIndicator
            anchors.fill: parent
            z: 2

            index: root.workspaceIndexInGroup
        }

        /////////////////// Hover ///////////////////
        TrailingIndicator {
            id: interactionIndicator
            z: 3
            index: root.containsMouse ? root.hoverIndex : root.workspaceIndexInGroup
            color: "transparent"
            StateOverlay {
                id: hoverOverlay
                anchors.fill: interactionIndicator.indicatorRectangle
                radius: root.activeWorkspaceSize / 2
                hover: root.containsMouse
                press: root.containsPress
                drag: true // There are too many layers so we need to force this to be a lil more opaque
                contentColor: root.contentColors.colPrimary
            }
        }

        /////////////////// Numbers ///////////////////
        WorkspaceLayout {
            id: numbersGrid
            z: 4
            onWidthChanged: numbersMask.requestRefresh()
            onHeightChanged: numbersMask.requestRefresh()

            Repeater {
                model: wsModel.shownCount
                delegate: NumberWorkspaceItem {}
            }
        }
        // Only the mask reads the numbers as a texture. Shown from one, they are
        // resampled off the pixel grid at fractional scales and break up.
        // Kept non-live at rest so workspace-indicator slides and bar repaints
        // do not re-rasterize the mask FBO every frame; briefly live only while
        // NumberWorkspaceItem FadeLoaders animate.
        ShaderEffectSource {
            id: numbersMask
            sourceItem: numbersGrid
            visible: false
            live: numbersMaskFadeTimer.running

            // Qt.callLater merges repeated calls only for the same function, so a
            // burst of change signals queues one refresh.
            function requestRefresh() {
                Qt.callLater(numbersMask.refreshNow);
            }
            function refreshNow() {
                if (numbersGrid.width > 0 && numbersGrid.height > 0)
                    numbersMask.scheduleUpdate();
            }
            function requestAnimatedRefresh() {
                numbersMaskFadeTimer.restart();
            }

            Component.onCompleted: requestRefresh()
        }
        Timer {
            id: numbersMaskFadeTimer
            interval: Appearance.animation.elementMoveFast.duration + 60
            repeat: false
            onTriggered: numbersMask.requestRefresh()
        }
        Connections {
            target: wsModel
            function onGroupChanged() { numbersMask.requestRefresh(); }
            function onShownCountChanged() { numbersMask.requestRefresh(); }
            function onOccupiedChanged() { numbersMask.requestRefresh(); }
            function onFakeWorkspaceChanged() { numbersMask.requestRefresh(); }
            function onBiggestWindowChanged() { numbersMask.requestAnimatedRefresh(); }
        }
        Connections {
            target: root
            function onVerticalChanged() { numbersMask.requestRefresh(); }
            function onUiScaleChanged() { numbersMask.requestRefresh(); }
            function onWorkspaceButtonWidthChanged() { numbersMask.requestRefresh(); }
            function onSlotSpacingChanged() { numbersMask.requestRefresh(); }
            function onContentColorsChanged() { numbersMask.requestRefresh(); }
            function onSuperPressAndHeldChanged() { numbersMask.requestAnimatedRefresh(); }
            function onDragOverChanged() { numbersMask.requestAnimatedRefresh(); }
            function onAlwaysShowNumbersChanged() { numbersMask.requestAnimatedRefresh(); }
        }
        Connections {
            target: Config.options.bar.workspaces
            function onUseNerdFontChanged() { numbersMask.requestRefresh(); }
            function onNumberMapChanged() { numbersMask.requestRefresh(); }
            function onShowAppIconsChanged() { numbersMask.requestAnimatedRefresh(); }
        }
        Connections {
            target: Appearance.font.family
            function onMainChanged() { numbersMask.requestRefresh(); }
            function onNumbersChanged() { numbersMask.requestRefresh(); }
            function onIconNerdChanged() { numbersMask.requestRefresh(); }
        }
        Connections {
            target: Appearance.font.basePixelSize
            function onSmallChanged() { numbersMask.requestRefresh(); }
        }
        Connections {
            target: Appearance.m3colors
            function onDarkmodeChanged() { numbersMask.requestRefresh(); }
        }
        Connections {
            target: GlobalStates
            function onScreenLockedChanged() { numbersMask.requestAnimatedRefresh(); }
        }
        Colorizer {
            z: 5
            anchors.fill: numbersGrid
            colorizationColor: root.contentColors.colOnPrimary
            sourceColor: root.contentColors.colOnSecondaryContainer

            source: activeIndicator
            maskEnabled: true
            maskSource: numbersMask

            maskThresholdMin: 0.5
            maskSpreadAtMin: 1
        }

        /////////////////// App icons ///////////////////
        WorkspaceLayout {
            id: appsGrid
            z: 6

            Repeater {
                model: wsModel.shownCount
                delegate: WorkspaceItem {
                    id: wsApp
                    property var biggestWindow: wsModel.biggestWindow[index]
                    property var mainAppIconSource: Quickshell.iconPath(AppSearch.guessIcon(biggestWindow?.class), "image-missing")
                    readonly property color contentColor: (wsModel.occupied[index] && wsModel.getWorkspaceIdAt(index) !== wsModel.fakeWorkspace) ? root.contentColors.colOnSecondaryContainer : root.contentColors.colOnLayer1Inactive
                    property real cornerMargin: (!root.superPressAndHeld && Config.options?.bar.workspaces.showAppIcons && wsApp.biggestWindow) ? (root.workspaceButtonWidth - root.workspaceIconSize) / 2 : root.workspaceIconMarginShrinked
                    Behavior on cornerMargin {
                        animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
                    }

                    // ── Circular mode: hidden AppIcon copied through a colorizer + circle mask ──
                    Loader {
                        anchors.fill: parent
                        active: Config.options.bar.workspaces.circleAppIcons
                        sourceComponent: Item {
                            anchors.fill: parent
                            AppIcon {
                                id: appIcon
                                anchors {
                                    bottom: parent.bottom
                                    right: parent.right
                                    bottomMargin: (wsApp.height - root.workspaceButtonWidth) / 2 + wsApp.cornerMargin
                                    rightMargin: (wsApp.width - root.workspaceButtonWidth) / 2 + wsApp.cornerMargin
                                }
                                animated: !wsApp.biggestWindow
                                visible: false
                                source: wsApp.mainAppIconSource
                                implicitSize: NumberUtils.roundToEven(root.workspaceIconSize)
                            }
                            Circle {
                                id: iconMask
                                visible: false
                                layer.enabled: true
                                diameter: appIcon.implicitSize
                            }
                            Loader {
                                anchors.fill: appIcon
                                sourceComponent: Colorizer {
                                    implicitWidth: appIcon.implicitWidth
                                    implicitHeight: appIcon.implicitHeight
                                    colorizationColor: root.contentColors.darkmode ? root.contentColors.colOnSecondaryContainer : root.contentColors.colOnPrimary
                                    colorization: Config.options.bar.workspaces.monochromeIcons ? 0.8 : 0.5
                                    brightness: 0
                                    source: appIcon
                                    opacity: !Config.options?.bar.workspaces.showAppIcons ? 0 : (wsApp.biggestWindow && !root.superPressAndHeld) ? 1 : wsApp.biggestWindow ? root.workspaceIconOpacityShrinked : 0
                                    visible: opacity > 0
                                    scale: ((!root.superPressAndHeld && Config.options?.bar.workspaces.showAppIcons) ? root.workspaceIconSize : root.workspaceIconSizeShrinked) / root.workspaceIconSize
                                    Behavior on opacity {
                                        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                                    }
                                    Behavior on scale {
                                        animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
                                    }
                                    maskEnabled: true
                                    maskSource: iconMask
                                    maskThresholdMin: 0.5
                                    maskSpreadAtMin: 1
                                }
                            }
                        }
                    }

                    // ── Default mode: IconImage rendered directly, with a light monochrome overlay (the old look) ──
                    Loader {
                        anchors.fill: parent
                        active: !Config.options.bar.workspaces.circleAppIcons
                        sourceComponent: Item {
                            anchors.fill: parent
                            opacity: !Config.options?.bar.workspaces.showAppIcons ? 0 : (wsApp.biggestWindow && !root.superPressAndHeld) ? 1 : wsApp.biggestWindow ? root.workspaceIconOpacityShrinked : 0
                            visible: opacity > 0
                            Behavior on opacity {
                                animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                            }
                            IconImage {
                                id: plainAppIcon
                                anchors {
                                    bottom: parent.bottom
                                    right: parent.right
                                    bottomMargin: (wsApp.height - root.workspaceButtonWidth) / 2 + wsApp.cornerMargin
                                    rightMargin: (wsApp.width - root.workspaceButtonWidth) / 2 + wsApp.cornerMargin
                                }
                                source: wsApp.mainAppIconSource
                                implicitSize: (!root.superPressAndHeld && Config.options?.bar.workspaces.showAppIcons) ? root.workspaceIconSize : root.workspaceIconSizeShrinked
                                Behavior on implicitSize {
                                    animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                                }
                            }
                            Loader {
                                active: Config.options.bar.workspaces.monochromeIcons
                                anchors.fill: plainAppIcon
                                sourceComponent: Item {
                                    Desaturate {
                                        id: desaturatedIcon
                                        visible: false
                                        anchors.fill: parent
                                        source: plainAppIcon
                                        desaturation: 0.8
                                    }
                                    ColorOverlay {
                                        anchors.fill: desaturatedIcon
                                        source: desaturatedIcon
                                        color: ColorUtils.transparentize(wsApp.contentColor, 0.9)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    FadeLoader {
        anchors.centerIn: parent
        shown: false
        scale: 0.8 + 0.2 * root.specialBlur

        sourceComponent: Pill {
            anchors.centerIn: parent
            property real undirectionalWidth: root.activeWorkspaceSize
            property real undirectionalLength: {
                const base = root.workspaceButtonWidth * Math.min(1.35, wsModel.shownCount); // Who tf only configures only 2 workspaces shown anyway?
                if (root.vertical)
                    return base;
                return root.workspaceButtonWidth;
            }
            color: root.contentColors.colPrimary

            implicitWidth: root.vertical ? undirectionalWidth : undirectionalLength
            implicitHeight: root.vertical ? undirectionalLength : undirectionalWidth

            Behavior on undirectionalLength {
                animation: Appearance.animation.elementMoveEnter.numberAnimation.createObject(this)
            }
        }
    }

    /////////////////// Super key press handling ///////////////////
    Timer {
        id: superPressAndHeldTimer
        interval: (Config?.options.bar.autoHide.showWhenPressingSuper.delay ?? 100)
        repeat: false
        onTriggered: {
            root.superPressAndHeld = true;
        }
    }
    Connections {
        target: GlobalStates
        function onSuperDownChanged() {
            if (!Config?.options.bar.autoHide.showWhenPressingSuper.enable)
                return;
            if (GlobalStates.superDown)
                superPressAndHeldTimer.restart();
            else {
                superPressAndHeldTimer.stop();
                root.superPressAndHeld = false;
            }
        }
        function onSuperReleaseMightTriggerChanged() {
            superPressAndHeldTimer.stop();
        }
    }

    component WorkspaceLayout: Box {
        anchors {
            top: !root.vertical ? parent.top : undefined
            bottom: !root.vertical ? parent.bottom : undefined
            left: root.vertical ? parent.left : undefined
            right: root.vertical ? parent.right : undefined
        }

        rowSpacing: root.vertical ? root.slotSpacing : 0
        columnSpacing: root.vertical ? 0 : root.slotSpacing
        vertical: root.vertical
    }

    component WorkspaceItem: Item {
        required property int index
        readonly property int wsId: wsModel.getWorkspaceIdAt(index)
        implicitWidth: root.vertical ? root.barThickness : root.workspaceButtonWidth
        implicitHeight: root.vertical ? root.workspaceButtonWidth : root.barThickness
        width: root.vertical ? root.width : implicitWidth
        height: root.vertical ? implicitHeight : root.height
    }

    component NumberWorkspaceItem: WorkspaceItem {
        id: wsNum
        property bool hasBiggestWindow: !!wsModel.biggestWindow[index]
        property int wsId: wsModel.getWorkspaceIdAt(index)
        property color contentColor: (wsModel.occupied[wsNum.index] && wsId !== wsModel.fakeWorkspace) ? root.contentColors.colOnSecondaryContainer : root.contentColors.colOnLayer1Inactive

        // Drag-to-scroll: slots left of centre show a left chevron, slots to
        // the right show a right chevron; the middle slot(s) keep the dot.
        readonly property real centerIdx: (wsModel.shownCount - 1) / 2
        readonly property bool isLeft: (index - centerIdx) < -0.5
        readonly property bool isRight: (index - centerIdx) > 0.5
        readonly property bool isMiddle: !isLeft && !isRight

        property bool showingNumbers: {
            if (root.superPressAndHeld)
                return true;
            if (GlobalStates.screenLocked)
                return false;
            if (root.alwaysShowNumbers && (!Config.options?.bar.workspaces.showAppIcons || !wsNum.hasBiggestWindow))
                return true;
            return false;
        }

        FadeLoader {
            shown: !wsNum.showingNumbers && !(root.dragOver && !wsNum.isMiddle)
            anchors.centerIn: parent
            Circle {
                anchors.centerIn: parent
                diameter: root.workspaceButtonWidth * 0.18
                color: wsNum.contentColor
            }
        }
        FadeLoader {
            shown: root.dragOver && !wsNum.isMiddle
            anchors.centerIn: parent
            MaterialSymbol {
                anchors.centerIn: parent
                text: wsNum.isLeft ? "chevron_left" : "chevron_right"
                iconSize: root.workspaceButtonWidth * 0.7
                color: wsNum.contentColor
            }
        }
        FadeLoader {
            shown: wsNum.showingNumbers
            anchors.centerIn: parent
            StyledText {
                anchors.centerIn: parent
                font {
                    pixelSize: (Appearance.font.basePixelSize.small - ((text.length - 1) * (text !== "10") * 2)) * root.uiScale
                    family: Config.options?.bar.workspaces.useNerdFont ? Appearance.font.family.iconNerd : defaultFont
                }
                color: wsNum.contentColor
                text: Config.options?.bar.workspaces.numberMap[wsNum.wsId - 1] || wsNum.wsId
            }
        }
    }

    component TrailingIndicator: Item {
        id: trailingIndicator
        anchors.fill: parent
        required property int index
        property alias indicatorRectangle: indicatorRect
        property alias color: indicatorRect.color

        property var indexPair: AnimatedTabIndexPair {
            id: idxPair
            index: trailingIndicator.index
        }

        StyledRectangle {
            id: indicatorRect

            anchors {
                verticalCenter: root.vertical ? undefined : parent.verticalCenter
                horizontalCenter: root.vertical ? parent.horizontalCenter : undefined
            }

            property real indicatorPosition: Math.min(idxPair.idx1, idxPair.idx2) * root.slotStride + root.activeWorkspaceMargin
            property real indicatorLength: Math.abs(idxPair.idx1 - idxPair.idx2) * root.slotStride + root.activeWorkspaceSize
            property real indicatorThickness: root.activeWorkspaceSize

            contentLayer: StyledRectangle.ContentLayer.Group
            radius: indicatorThickness / 2
            color: root.contentColors.colPrimary

            x: root.vertical ? null : indicatorPosition
            y: root.vertical ? indicatorPosition : null
            implicitWidth: root.vertical ? indicatorThickness : indicatorLength
            implicitHeight: root.vertical ? indicatorLength : indicatorThickness
        }
    }
}
