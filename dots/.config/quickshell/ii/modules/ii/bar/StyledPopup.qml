import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland

LazyLoader {
    id: root

    readonly property real uiScale: Appearance.sizes.barPopupScale
    property Item hoverTarget
    default property Item contentItem
    property real popupBackgroundMargin: 0
    // Manual-show path for right-click / click-triggered popups. When
    // showOnHover is false the popup ignores hover entirely and only obeys
    // forceShow; hoverTarget is still required for positioning math. A hover
    // popup can set forceShow too, to stay up after a click.
    property bool forceShow: false
    property bool showOnHover: true

    // A hover popup goes away with the pointer, but one held up by forceShow
    // has nothing to close it. Callers should clear their open flag from
    // here, so clicking away puts the popup down.
    signal dismissed()
    // The click that dismissed it arrives with, or just after, the dismissal,
    // and shouldn't open it straight back up.
    property real dismissedAt: 0
    function justDismissed(): bool {
        return Date.now() - dismissedAt < 300;
    }

    // Opt-in: a hover popup with controls in it stays up while the pointer is
    // on the popup, and through a short grace that covers the gap between the
    // widget and the popup's visible edge.
    property bool keepOpenOnHover: false
    property bool popupHovered: false
    property bool hoverLingers: false
    signal pressedInside()
    readonly property bool pointerOver: (hoverTarget?.containsMouse ?? false) || popupHovered
    onKeepOpenOnHoverChanged: if (!keepOpenOnHover) {
        hoverGrace.stop();
        hoverLingers = false;
    }
    onPointerOverChanged: {
        if (!keepOpenOnHover) return;
        if (pointerOver) {
            hoverGrace.stop();
            hoverLingers = true;
        } else {
            hoverGrace.restart();
        }
    }
    property Timer hoverGrace: Timer {
        interval: 150
        onTriggered: root.hoverLingers = false
    }

    active: forceShow || (showOnHover && hoverTarget && (hoverTarget.containsMouse || hoverLingers))

    // An auto-hiding bar stays out while one of its popups is up, so the popup
    // never hangs below a bar that slid away.
    property QtObject heldBar: null
    function holdBar(hold: bool): void {
        const bar = hold ? (root.QsWindow?.window ?? null) : null;
        if (bar === heldBar) return;
        if (heldBar) heldBar.popupHolds--;
        heldBar = bar?.popupHolds === undefined ? null : bar;
        if (heldBar) heldBar.popupHolds++;
    }
    onActiveChanged: holdBar(active)
    Component.onDestruction: holdBar(false)

    component: PanelWindow {
        id: popupWindow
        property real uiScale: root.uiScale
        color: "transparent"

        // Taking focus is what keeps the bar out of the grab: while every
        // dismissable is unfocusable the grab also covers the persistent
        // windows, and a click on the bar would then count as clicking inside
        // it. A menu should close whatever you click next, the bar included.
        WlrLayershell.keyboardFocus: root.forceShow ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        // Only a popup held up by forceShow takes part: a hover popup closes when
        // the pointer leaves and has nothing to tell the grab, so registering
        // one and then listening for a dismissal it can never act on would put
        // a connection on every bar widget you happen to hover over.
        readonly property bool held: root.forceShow
        onHeldChanged: held ? GlobalFocusGrab.addDismissable(popupWindow) : GlobalFocusGrab.removeDismissable(popupWindow)
        Component.onCompleted: if (held) GlobalFocusGrab.addDismissable(popupWindow)
        Component.onDestruction: {
            GlobalFocusGrab.removeDismissable(popupWindow);
            root.popupHovered = false;
        }

        Connections {
            enabled: root.forceShow
            target: GlobalFocusGrab
            function onDismissed(): void {
                root.dismissedAt = Date.now();
                root.dismissed();
            }
        }

        anchors.left: !Config.options.bar.vertical || (Config.options.bar.vertical && !Config.options.bar.bottom)
        anchors.right: Config.options.bar.vertical && Config.options.bar.bottom
        anchors.top: Config.options.bar.vertical || (!Config.options.bar.vertical && !Config.options.bar.bottom)
        anchors.bottom: !Config.options.bar.vertical && Config.options.bar.bottom

        implicitWidth: popupBackground.implicitWidth + Appearance.sizes.elevationMargin * 2 + root.popupBackgroundMargin
        implicitHeight: popupBackground.implicitHeight + Appearance.sizes.elevationMargin * 2 + root.popupBackgroundMargin

        mask: Region {
            item: popupBackground
        }

        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        margins {
            // These margins place the WINDOW, but what should center on the
            // widget is the visible pill, which sits inset from the window's
            // anchored edge by the shadow padding below. Subtracting the
            // background's own margin keeps the pill centered rather than
            // shifted by a shadow's width.
            left: {
                if (!Config.options.bar.vertical) {
                    let mapped = root.QsWindow?.mapFromItem(
                        root.hoverTarget,
                        (root.hoverTarget.width - popupBackground.implicitWidth) / 2
                            - popupBackground.anchors.leftMargin, 0
                    );
                    // Clamp to screen edges
                    let screenW = popupWindow.screen?.width ?? 1920;
                    let x = mapped?.x ?? 0;
                    return Math.max(0, Math.min(x, screenW - popupWindow.implicitWidth));
                }
                return Appearance.sizes.verticalBarWidth
            }
            top: {
                if (!Config.options.bar.vertical) return Appearance.sizes.barHeight;
                let mapped = root.QsWindow?.mapFromItem(
                    root.hoverTarget, 0,
                    (root.hoverTarget.height - popupBackground.implicitHeight) / 2
                        - popupBackground.anchors.topMargin
                );
                // Clamp to screen edges
                let screenH = popupWindow.screen?.height ?? 1080;
                let y = mapped?.y ?? 0;
                return Math.max(0, Math.min(y, screenH - popupWindow.implicitHeight));
            }
            right: Appearance.sizes.verticalBarWidth
            bottom: Appearance.sizes.barHeight
        }
        WlrLayershell.namespace: "quickshell:popup"
        WlrLayershell.layer: WlrLayer.Overlay

        StyledRectangularShadow {
            target: popupBackground
        }

        Rectangle {
            id: popupBackground
            readonly property real margin: 10 * root.uiScale
            anchors {
                fill: parent
                leftMargin: Appearance.sizes.elevationMargin + root.popupBackgroundMargin * (!popupWindow.anchors.left)
                rightMargin: Appearance.sizes.elevationMargin + root.popupBackgroundMargin * (!popupWindow.anchors.right)
                topMargin: Appearance.sizes.elevationMargin + root.popupBackgroundMargin * (!popupWindow.anchors.top)
                bottomMargin: Appearance.sizes.elevationMargin + root.popupBackgroundMargin * (!popupWindow.anchors.bottom)
            }
            implicitWidth: root.contentItem.implicitWidth + margin * 2
            implicitHeight: root.contentItem.implicitHeight + margin * 2
            color: Appearance.m3colors.m3surfaceContainer
            radius: RoundedCorners.on ? Appearance.rounding.small : 0
            children: [root.contentItem]

            border.width: 1
            border.color: Appearance.colors.colLayer0Border

            HoverHandler {
                enabled: root.keepOpenOnHover
                onHoveredChanged: root.popupHovered = hovered
            }
        }

        // Sees each press before the controls under it and lets it through, so the caller can
        // pin the popup before a control opens a popup of its own outside the hover area.
        MouseArea {
            anchors.fill: popupBackground
            enabled: root.keepOpenOnHover
            acceptedButtons: Qt.AllButtons
            onPressed: mouse => {
                root.pressedInside();
                mouse.accepted = false;
            }
        }
    }
}
