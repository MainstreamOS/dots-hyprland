pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

Scope {
    id: bar
    property bool showBarBackground: Config.options.bar.showBackground

    Variants {
        // For each monitor
        model: {
            const screens = Quickshell.screens;
            const list = Config.options.bar.screenList;
            if (!list || list.length === 0)
                return screens;
            return screens.filter(screen => list.includes(screen.name));
        }
        LazyLoader {
            id: barLoader
            // In island style the Dynamic Island takes the bar's place.
            active: GlobalStates.barOpen && !GlobalStates.screenLocked && !Appearance.sizes.barIsIsland
            required property ShellScreen modelData
            component: PanelWindow { // Bar window
                id: barRoot
                // Read by the widgets inside, which are laid out at this size.
                property real uiScale: Appearance.sizes.barScale
                screen: barLoader.modelData

                Timer {
                    id: showBarTimer
                    interval: (Config?.options.bar.autoHide.showWhenPressingSuper.delay ?? 100)
                    repeat: false
                    onTriggered: {
                        barRoot.superShow = true
                    }
                }
                Connections {
                    target: GlobalStates
                    function onSuperDownChanged() {
                        if (!Config?.options.bar.autoHide.showWhenPressingSuper.enable) return;
                        if (GlobalStates.superDown) showBarTimer.restart();
                        else {
                            showBarTimer.stop();
                            barRoot.superShow = false;
                        }
                    }
                }
                property bool superShow: false
                // Counted by StyledPopup while one of this bar's popups is open.
                property int popupHolds: 0
                property bool mustShow: hoverRegion.containsMouse || hoverGrace.running || superShow || popupHolds > 0
                // Opening a sidebar from the bar starts a focus grab, and Hyprland
                // answers a grab by sending the pointer out and straight back in.
                // A leave counts only once it has held this long, so that round
                // trip does not slide the bar away and back, windows and all.
                Timer {
                    id: hoverGrace
                    interval: 150
                }
                // Hidden, the surfaces ride off the window with the strip, so a
                // surfaces-only mask would go empty and the pointer could never
                // reach the sliver that brings the bar back.
                readonly property bool concealed: Config.options.bar.autoHide.enable && !barRoot.mustShow
                readonly property HyprlandMonitor monitor: Hyprland.monitorFor(barRoot.screen)
                property bool hasFullscreenWindow: HyprlandData.activeWorkspaceHasFullscreen(monitor?.name)
                visible: !hasFullscreenWindow
                // Keep the reserved area while the native overview hides the
                // chrome, so its workspace previews retain their geometry.
                contentItem.visible: !GlobalStates.scrollOverviewOpen
                exclusionMode: ExclusionMode.Ignore
                // Reserving nothing, the bar also ignores the zones others
                // reserve (-1), so a pinned sidebar cannot push it aside.
                exclusiveZone: (Config?.options.bar.autoHide.enable && (!mustShow || !Config?.options.bar.autoHide.pushWindows)) ? -1 :
                    Appearance.sizes.horizontalBarExclusiveZone
                WlrLayershell.namespace: "quickshell:bar"
                // The compositor subtracts Top-layer exclusive zones before it
                // arranges the Overlay layer, so a pinned side dock or a pinned
                // left sidebar pushes a horizontal bar out of its corner.
                // Joining their layer in exactly those cases lets the bar's
                // higher arrangement order (hyprland/rules.lua) claim the edge
                // first: the bar keeps its full width and the dock or sidebar
                // is shortened to sit beside it.
                WlrLayershell.layer: ((Config.options.dock.enable && GlobalStates.dockPinned
                        && (Appearance.sizes.dockEdge === "left" || Appearance.sizes.dockEdge === "right"))
                        || GlobalStates.sidebarLeftPinned)
                    ? WlrLayer.Top : WlrLayer.Overlay
                implicitHeight: Appearance.sizes.barHeight + Appearance.rounding.screenRounding
                // Split into three, the strip is three surfaces with desktop
                // showing between them, so one rectangle over the lot would take
                // clicks meant for what lies in the gaps. Each surface masks
                // itself instead, and unsplit there is still only the one.
                mask: Region {
                    item: barContent.floatSplit && !barRoot.concealed ? null : hoverMaskRegion
                    // Declared children, so the mask owns them for its own
                    // lifetime. A region built by script with no parent belongs
                    // to the collector, and the list under the mask keeps only
                    // bare pointers, so the window would go on holding whatever
                    // mask it last built while the surfaces move out from under
                    // it. An empty slot contributes nothing.
                    Region { item: barContent.floatSurfaces[0] ?? null }
                    Region { item: barContent.floatSurfaces[1] ?? null }
                    Region { item: barContent.floatSurfaces[2] ?? null }
                    Region {
                        intersection: Intersection.Intersect
                        width: GlobalStates.scrollOverviewOpen ? 0 : barRoot.width
                        height: barRoot.height
                    }
                }
                color: "transparent"

                // Positioning
                anchors {
                    top: !Config.options.bar.bottom
                    bottom: Config.options.bar.bottom
                    left: true
                    right: true
                }

                margins {
                    right: (Config.options.interactions.deadPixelWorkaround.enable && barRoot.anchors.right) * -1
                    bottom: (Config.options.interactions.deadPixelWorkaround.enable && barRoot.anchors.bottom) * -1
                }

                readonly property bool overlapsSidebar: visible && Config.options.bar.autoHide.enable && mustShow && !Config.options.bar.autoHide.pushWindows
                function publishOverlap(overlaps) {
                    const name = barRoot.screen?.name ?? "";
                    const others = GlobalStates.barOverlapScreens.filter(s => s !== name);
                    GlobalStates.barOverlapScreens = overlaps ? others.concat([name]) : others;
                }
                onOverlapsSidebarChanged: publishOverlap(overlapsSidebar)

                // Include in focus grab
                Component.onCompleted: {
                    GlobalFocusGrab.addPersistent(barRoot);
                    barRoot.publishOverlap(barRoot.overlapsSidebar);
                }
                Component.onDestruction: {
                    GlobalFocusGrab.removePersistent(barRoot);
                    barRoot.publishOverlap(false);
                }

                MouseArea  {
                    id: hoverRegion
                    hoverEnabled: true
                    onContainsMouseChanged: if (!containsMouse) hoverGrace.restart()
                    anchors {
                        fill: parent
                        rightMargin: (Config.options.interactions.deadPixelWorkaround.enable && barRoot.anchors.right) * 1
                        bottomMargin: (Config.options.interactions.deadPixelWorkaround.enable && barRoot.anchors.bottom) * 1
                    }

                    Item {
                        id: hoverMaskRegion
                        anchors {
                            fill: barContent
                            topMargin: -Config.options.bar.autoHide.hoverRegionWidth
                            bottomMargin: -Config.options.bar.autoHide.hoverRegionWidth
                            // The window still reaches across the screen so the
                            // strip can sit centered in it, but only the strip
                            // itself should take the pointer. Without this a
                            // narrowed bar leaves a wide invisible margin either
                            // side that swallows clicks meant for what is behind.
                            leftMargin: barContent.floatSideInset
                            rightMargin: barContent.floatSideInset
                        }
                    }

                    BarContent {
                        id: barContent
                        implicitHeight: Appearance.sizes.barHeight
                        anchors {
                            right: parent.right
                            left: parent.left
                            top: parent.top
                            bottom: undefined
                            topMargin: (Config?.options.bar.autoHide.enable && !mustShow) ? -Appearance.sizes.barHeight : 0
                            bottomMargin: (Config.options.interactions.deadPixelWorkaround.enable && barRoot.anchors.bottom) * -1
                            rightMargin: (Config.options.interactions.deadPixelWorkaround.enable && barRoot.anchors.right) * -1
                        }
                        Behavior on anchors.topMargin {
                            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                        }
                        Behavior on anchors.bottomMargin {
                            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                        }

                        states: State {
                            name: "bottom"
                            when: Config.options.bar.bottom
                            AnchorChanges {
                                target: barContent
                                anchors {
                                    right: parent.right
                                    left: parent.left
                                    top: undefined
                                    bottom: parent.bottom
                                }
                            }
                            PropertyChanges {
                                target: barContent
                                anchors.topMargin: 0
                                anchors.bottomMargin: (Config?.options.bar.autoHide.enable && !mustShow) ? -Appearance.sizes.barHeight : 0
                            }
                        }
                    }

                    // Round decorators
                    Loader {
                        id: roundDecorators
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: barContent.bottom
                            bottom: undefined
                        }
                        height: Appearance.rounding.screenRounding
                        active: showBarBackground && Config.options.bar.cornerStyle === 0 // Hug

                        states: State {
                            name: "bottom"
                            when: Config.options.bar.bottom
                            AnchorChanges {
                                target: roundDecorators
                                anchors {
                                    right: parent.right
                                    left: parent.left
                                    top: undefined
                                    bottom: barContent.top
                                }
                            }
                        }

                        sourceComponent: Item {
                            implicitHeight: Appearance.rounding.screenRounding
                            RoundCorner {
                                id: leftCorner
                                anchors {
                                    top: parent.top
                                    bottom: parent.bottom
                                    left: parent.left
                                }

                                implicitSize: Appearance.rounding.screenRounding
                                color: showBarBackground ? Appearance.colors.colBarBackground : "transparent"

                                corner: RoundCorner.CornerEnum.TopLeft
                                states: State {
                                    name: "bottom"
                                    when: Config.options.bar.bottom
                                    PropertyChanges {
                                        leftCorner.corner: RoundCorner.CornerEnum.BottomLeft
                                    }
                                }
                            }
                            RoundCorner {
                                id: rightCorner
                                anchors {
                                    right: parent.right
                                    top: !Config.options.bar.bottom ? parent.top : undefined
                                    bottom: Config.options.bar.bottom ? parent.bottom : undefined
                                }
                                implicitSize: Appearance.rounding.screenRounding
                                color: showBarBackground ? Appearance.colors.colBarBackground : "transparent"

                                corner: RoundCorner.CornerEnum.TopRight
                                states: State {
                                    name: "bottom"
                                    when: Config.options.bar.bottom
                                    PropertyChanges {
                                        rightCorner.corner: RoundCorner.CornerEnum.BottomRight
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "bar"

        function toggle(): void {
            GlobalStates.barOpen = !GlobalStates.barOpen
        }

        function close(): void {
            GlobalStates.barOpen = false
        }

        function open(): void {
            GlobalStates.barOpen = true
        }
    }

    GlobalShortcut {
        name: "barToggle"
        description: "Toggles bar on press"

        onPressed: {
            GlobalStates.barOpen = !GlobalStates.barOpen;
        }
    }

    GlobalShortcut {
        name: "barOpen"
        description: "Opens bar on press"

        onPressed: {
            GlobalStates.barOpen = true;
        }
    }

    GlobalShortcut {
        name: "barClose"
        description: "Closes bar on press"

        onPressed: {
            GlobalStates.barOpen = false;
        }
    }
}
