import qs.services
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Notifications
import qs.modules.common.widgets

/**
 * A group of notifications from the same app.
 * Similar to Android's notifications
 */
MouseArea { // Notification group area
    id: root
    property var notificationGroup
    property var notifications: notificationGroup?.notifications ?? []
    property int notificationCount: notifications.length
    property bool multipleNotifications: notificationCount > 1
    property bool expanded: false
    property bool popup: false
    // Bound large groups so ListView only creates visible notification cards.
    readonly property bool scrollExpandedGroup: expanded && !popup && notificationCount > 8
    readonly property real expandedViewportHeight: Math.max(180, Math.min(480,
        (root.ListView.view?.height ?? 540) - topRow.implicitHeight - root.padding * 2))
    property real padding: 10
    implicitHeight: background.implicitHeight

    property real dragConfirmThreshold: 70 // Drag further to discard notification
    property real dismissOvershoot: 20 // Account for gaps and bouncy animations
    // Which way the card leaves when no swipe picked one (middle-click): 1
    // right, -1 left, 0 fades it where it is, for a column with no screen
    // edge beside it to slide past.
    property int dismissDirection: 1
    property real dismissFade: 1
    property var qmlParent: root?.parent?.parent // There's something between this and the parent ListView
    property var parentDragIndex: qmlParent?.dragIndex
    property var parentDragDistance: qmlParent?.dragDistance
    property var dragIndexDiff: Math.abs(parentDragIndex - index)
    property real xOffset: dragIndexDiff == 0 ? parentDragDistance : 
        Math.abs(parentDragDistance) > dragConfirmThreshold ? 0 :
        dragIndexDiff == 1 ? (parentDragDistance * 0.3) :
        dragIndexDiff == 2 ? (parentDragDistance * 0.1) : 0

    function destroyWithAnimation(left) {
        root.qmlParent.resetDrag()
        background.anchors.leftMargin = background.anchors.leftMargin; // Break binding
        const direction = left === undefined ? root.dismissDirection : (left ? -1 : 1);
        destroyAnimation.slideTo = direction === 0 ? background.anchors.leftMargin
            : (root.width + root.dismissOvershoot) * direction;
        destroyAnimation.fadeTo = root.dismissDirection === 0 ? 0 : 1;
        destroyAnimation.running = true;
    }

    hoverEnabled: true
    onContainsMouseChanged: {
        if (!root.popup) return;
        if (root.containsMouse) root.notifications.forEach(notif => {
            Notifications.cancelTimeout(notif.notificationId);
        });
        else root.notifications.forEach(notif => {
            Notifications.timeoutNotification(notif.notificationId);
        });
    }

    SequentialAnimation { // Drag finish animation
        id: destroyAnimation
        property real slideTo: 0
        property real fadeTo: 1
        running: false

        ParallelAnimation {
            NumberAnimation {
                target: background.anchors
                property: "leftMargin"
                to: destroyAnimation.slideTo
                duration: Appearance.animation.elementMove.duration
                easing.type: Appearance.animation.elementMove.type
                easing.bezierCurve: Appearance.animation.elementMove.bezierCurve
            }
            NumberAnimation {
                target: root
                property: "dismissFade"
                to: destroyAnimation.fadeTo
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
        onFinished: () => {
            const name = root.notificationGroup?.appName ?? "";
            root.notifications.forEach((notif) => {
                Qt.callLater(() => {
                    Notifications.discardNotification(notif.notificationId);
                });
            });
            if (name) {
                IslandState.dismissNotificationsForApp(name);
            }
        }
    }

    function toggleExpanded() {
        if (expanded) implicitHeightAnim.enabled = true;
        else implicitHeightAnim.enabled = false;
        root.expanded = !root.expanded;
    }

    DragManager { // Drag manager
        id: dragManager
        anchors.fill: parent
        interactive: !expanded
        automaticallyReset: false
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

        onPressed: (mouse) => {
            if (mouse.button === Qt.RightButton) 
                root.toggleExpanded();
        }

        onClicked: (mouse) => {
            if (mouse.button === Qt.MiddleButton) 
                root.destroyWithAnimation();
        }

        onDraggingChanged: () => {
            if (dragging) {
                root.qmlParent.dragIndex = root.index ?? root.parent.children.indexOf(root);
            }
        }

        onDragDiffXChanged: () => {
            root.qmlParent.dragDistance = dragDiffX;
        }

        onDragReleased: (diffX, diffY) => {
            if (Math.abs(diffX) > root.dragConfirmThreshold)
                root.destroyWithAnimation(diffX < 0);
            else 
                dragManager.resetDrag();
        }
    }

    // The fade goes on the card and its shadow rather than on root, whose
    // opacity the list's own transitions write.
    StyledRectangularShadow {
        target: background
        visible: popup
        opacity: root.dismissFade
    }
    Rectangle { // Background of the notification
        id: background
        anchors.left: parent.left
        width: parent.width
        color: popup ? Appearance.colors.colBackgroundSurfaceContainer : Appearance.surfaces.row
        // A popup stands on its own on the screen, so it squares off with the
        // windows; in the sidebar's list it is a card like the others there.
        radius: popup && !RoundedCorners.on ? 0 : Appearance.rounding.normal
        anchors.leftMargin: root.xOffset
        opacity: root.dismissFade

        Behavior on anchors.leftMargin {
            enabled: !dragManager.dragging
            NumberAnimation {
                duration: Appearance.animation.elementMove.duration
                easing.type: Appearance.animation.elementMove.type
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }
        
        clip: true
        implicitHeight: root.expanded ? 
            row.implicitHeight + padding * 2 :
            Math.min(Appearance.font.scaled(80), row.implicitHeight + padding * 2)

        Behavior on implicitHeight {
            id: implicitHeightAnim
            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
        }

        RowLayout { // Left column for icon, right column for content
            id: row
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: root.padding
            spacing: 10

            NotificationAppIcon { // Icons
                id: groupIcon
                Layout.alignment: Qt.AlignTop
                Layout.fillWidth: false
                image: root?.multipleNotifications ? "" : notificationGroup?.notifications[0]?.image ?? ""
                appIcon: root.notificationGroup?.appIcon
                summary: root.notificationGroup?.notifications[root.notificationCount - 1]?.summary
                urgency: root.notifications.some(n => n.urgency === NotificationUrgency.Critical.toString()) ? 
                    NotificationUrgency.Critical : NotificationUrgency.Normal
            }

            ColumnLayout { // Content
                Layout.fillWidth: true
                spacing: expanded ? (root.multipleNotifications ? 
                    (notificationGroup?.notifications[root.notificationCount - 1].image != "") ? 35 : 
                    5 : 0) : 0
                // spacing: 00
                Behavior on spacing {
                    animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                }

                Item { // App name (or summary when there's only 1 notif) and time
                    id: topRow
                    // spacing: 0
                    Layout.fillWidth: true
                    property real fontSize: Appearance.font.pixelSize.smaller
                    property bool showAppName: root.multipleNotifications
                    implicitHeight: Math.max(topTextRow.implicitHeight, groupActions.implicitHeight)

                    RowLayout {
                        id: topTextRow
                        anchors.left: parent.left
                        anchors.right: groupActions.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5
                        StyledText {
                            id: appName
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: (topRow.showAppName ?
                                notificationGroup?.appName :
                                notificationGroup?.notifications[0]?.summary) || ""
                            font.pixelSize: topRow.showAppName ?
                                topRow.fontSize :
                                Appearance.font.pixelSize.small
                            color: topRow.showAppName ?
                                Appearance.colors.colSubtext :
                                Appearance.colors.colOnLayer2
                        }
                        StyledText {
                            id: timeText
                            // Layout.fillWidth: true
                            Layout.rightMargin: 10
                            horizontalAlignment: Text.AlignLeft
                            text: NotificationUtils.getFriendlyNotifTimeString(notificationGroup?.time)
                            font.pixelSize: topRow.fontSize
                            color: Appearance.colors.colSubtext
                        }
                    }
                    RowLayout {
                        id: groupActions
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4
                        RippleButton {
                            id: clearAppButton
                            visible: !root.popup
                            implicitHeight: topRow.fontSize + 8
                            implicitWidth: implicitHeight
                            buttonRadius: Appearance.rounding.full
                            Accessible.name: Translation.tr("Clear") + " — " + (root.notificationGroup?.appName ?? "")
                            onClicked: {
                                const name = root.notificationGroup?.appName ?? "";
                                const ids = (root.notificationGroup?.notifications ?? []).map(n => n.notificationId);
                                if (ids.length > 0) Notifications.discardNotifications(ids);
                                if (name) IslandState.dismissNotificationsForApp(name);
                            }
                            contentItem: MaterialSymbol {
                                text: "delete_sweep"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colSubtext
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            StyledToolTip { text: clearAppButton.Accessible.name }
                        }
                        NotificationGroupExpandButton {
                            id: expandButton
                            count: root.notificationCount
                            expanded: root.expanded
                            fontSize: topRow.fontSize
                            onClicked: { root.toggleExpanded() }
                            altAction: () => { root.toggleExpanded() }

                            StyledToolTip {
                                text: Translation.tr("Tip: right-clicking a group\nalso expands it")
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    // Include the contact-image gutter inside the clipped viewport.
                    Layout.leftMargin: root.scrollExpandedGroup ? -(groupIcon.implicitWidth + row.spacing) : 0
                    implicitHeight: notificationsColumn.implicitHeight
                    clip: root.scrollExpandedGroup
                    StyledListView { // Notification body (expanded)
                        id: notificationsColumn
                        anchors.fill: parent
                        implicitHeight: root.scrollExpandedGroup ? root.expandedViewportHeight : contentHeight
                        cacheBuffer: root.scrollExpandedGroup ? 64 : 320
                        animateAppearance: !root.scrollExpandedGroup
                        animateRemovalDisplacement: root.popup
                        boundsBehavior: Flickable.StopAtBounds
                        // The card clips its rows, so a centered column keeps the
                        // slide rather than fading them.
                        removeDirection: root.dismissDirection < 0 ? -1 : 1
                        spacing: root.expanded ? 5 : 3
                        // clip: true
                        interactive: root.scrollExpandedGroup
                        Behavior on spacing {
                            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                        }
                        model: ScriptModel {
                            objectProp: "notificationId"
                            values: root.expanded ? root.notifications.slice().reverse() :
                                root.notifications.slice().reverse().slice(0, 2)
                        }
                        delegate: NotificationItem {
                            required property int index
                            required property var modelData
                            notificationObject: modelData
                            dismissDirection: root.dismissDirection
                            expanded: root.expanded
                            onlyNotification: (root.notificationCount === 1)
                            opacity: (!root.expanded && index == 1 && root.notificationCount > 2) ? 0.5 : 1
                            visible: root.expanded || (index < 2)
                            anchors.left: parent?.left
                            anchors.leftMargin: root.scrollExpandedGroup ? groupIcon.implicitWidth + row.spacing : 0
                            anchors.right: parent?.right
                        }
                    }
                }

            }
        }
    }
}
