pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import Quickshell.Widgets
import qs.services
import qs.modules.common
import qs.modules.common.widgets

ColumnLayout {
    id: root
    implicitHeight: 204 * Appearance.sizes.islandScale
    spacing: 6 * Appearance.sizes.islandScale
    property int currentIndex: 0
    readonly property var entries: IslandState.notifications
    readonly property string newestId: entries[0]?.id ?? ""
    onNewestIdChanged: currentIndex = 0
    readonly property var entry: entries[Math.min(currentIndex, entries.length - 1)] ?? null
    readonly property bool privateContact: Boolean(entry?.phoneOrigin && !Config.options.bar.island.showContactName)
    readonly property bool privateBody: Boolean(entry?.phoneOrigin && !Config.options.bar.island.showMessage)
    onEntriesChanged: currentIndex = Math.max(0, Math.min(currentIndex, entries.length - 1))

    readonly property string resolvedIcon: Notifications.resolveAppIcon(root.entry)
    readonly property bool isVectorIcon: resolvedIcon.startsWith("image://icon/")
    readonly property var extraImages: {
        if (!entry || root.privateBody) return [];
        function normalize(src) {
            if (!src) return "";
            const s = src.toString();
            if (s.startsWith("image://icon//")) {
                return "file://" + s.slice("image://icon".length);
            }
            if (s.startsWith("image://icon/") && !s.startsWith("image://icon//")) {
                return "";
            }
            if (s.startsWith("/") && !s.startsWith("//")) {
                return "file://" + s;
            }
            return s;
        }
        if (entry.images && entry.images.length > 0) {
            return entry.images.map(normalize).filter(s => !!s);
        }
        if (entry.image && typeof entry.image === "string" && entry.image.length > 0) {
            const normalized = normalize(entry.image);
            if (!normalized) return [];
            // An image already shown as the main icon is not repeated in the body.
            if (root.resolvedIcon && (root.resolvedIcon === entry.image || root.resolvedIcon === normalized)) {
                return [];
            }
            return [normalized];
        }
        return [];
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 44 * Appearance.sizes.islandScale
        radius: 12 * Appearance.sizes.islandScale
        color: Appearance.surfaces.raised

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 8 * Appearance.sizes.islandScale
            anchors.rightMargin: 6 * Appearance.sizes.islandScale
            spacing: 10 * Appearance.sizes.islandScale

            ClippingRectangle {
                visible: !root.privateContact && (!root.entry?.phoneOrigin || Config.options.bar.island.showContactPicture)
                Layout.preferredWidth: 32 * Appearance.sizes.islandScale
                Layout.preferredHeight: 32 * Appearance.sizes.islandScale
                radius: 10 * Appearance.sizes.islandScale
                color: Appearance.colors.colSecondaryContainer

                IconImage {
                    id: iconDisplay
                    anchors.fill: parent
                    anchors.margins: (root.isVectorIcon ? 3 : 0) * Appearance.sizes.islandScale
                    visible: !!source.toString() && status !== Image.Error
                    source: root.resolvedIcon
                    backer.sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
                    mipmap: !root.isVectorIcon
                }

                MaterialSymbol {
                    anchors.centerIn: parent
                    visible: !iconDisplay.visible || iconDisplay.status === Image.Error
                    text: "notifications"
                    color: Appearance.colors.colOnSecondaryContainer
                    iconSize: 18 * Appearance.sizes.islandScale
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 1 * Appearance.sizes.islandScale

                StyledText {
                    Layout.fillWidth: true
                    text: root.entry?.sourceApp || Translation.tr("Notifications")
                    font.pixelSize: 10 * Appearance.sizes.islandScale
                    color: Appearance.islandContent.colSubtext
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                StyledText {
                    Layout.fillWidth: true
                    text: !root.entry ? Translation.tr("You're all caught up") : root.privateContact ? Translation.tr("Private notification") : root.entry.summary
                    font.pixelSize: 13 * Appearance.sizes.islandScale
                    font.weight: Font.DemiBold
                    color: Appearance.islandContent.colOnLayer0
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }

            RippleButton {
                visible: !!root.entry
                Layout.preferredWidth: 30 * Appearance.sizes.islandScale
                Layout.preferredHeight: 30 * Appearance.sizes.islandScale
                topPadding: 0
                bottomPadding: 0
                buttonRadius: 9 * Appearance.sizes.islandScale
                colBackground: Appearance.surfaces.row
                colBackgroundHover: Appearance.colors.colLayer2Hover
                Accessible.name: Translation.tr("Dismiss notification")
                onClicked: IslandState.dismissNotification(root.entry)
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "close"
                    iconSize: 16 * Appearance.sizes.islandScale
                    color: Appearance.islandContent.colOnLayer1
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }

            RippleButton {
                visible: !!root.entry
                Layout.preferredWidth: 30 * Appearance.sizes.islandScale
                Layout.preferredHeight: 30 * Appearance.sizes.islandScale
                topPadding: 0
                bottomPadding: 0
                buttonRadius: 9 * Appearance.sizes.islandScale
                colBackground: Appearance.surfaces.row
                colBackgroundHover: Appearance.colors.colLayer2Hover
                Accessible.name: Translation.tr("Clear all notifications")
                onClicked: IslandState.dismissNotifications(root.entries)
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "clear_all"
                    iconSize: 16 * Appearance.sizes.islandScale
                    color: Appearance.islandContent.colOnLayer1
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
                StyledToolTip {
                    text: Translation.tr("Clear all notifications")
                }
            }
        }
    }

    MessageBody {
        Layout.fillWidth: true
        Layout.fillHeight: true
        images: root.extraImages
        imagesOnRight: true
        markup: true
        text: !root.entry ? Translation.tr("New notifications will appear here.") : root.privateBody ? Translation.tr("Message contents hidden") : root.entry.body
    }

    property bool replying: false
    signal dismissed()
    readonly property bool hasDraft: replying && replyInput.text.trim().length > 0
    readonly property bool busy: replying || replyInput.focus || replyInput.activeFocus
    readonly property bool needsKeyboardFocus: replying || replyInput.focus || replyInput.activeFocus

    function releaseFocus(): void {
        cancelReply();
    }

    function focusInlineInput(): void {
        if (root.replying) replyInput.forceActiveFocus();
    }
    readonly property var liveNotif: root.entry?.notificationId !== undefined
        ? (Notifications.list.find(n => n.notificationId === root.entry.notificationId) ?? null)
        : null
    readonly property bool entryCanReply: Boolean(liveNotif?.canReply)
    // A hidden message keeps its link hidden too: the address is part of the text.
    readonly property string entryLink: root.privateBody ? "" : Notifications.linkFor(root.entry)
    readonly property int buttonCount: (root.entry?.actions?.length ?? 0) + (root.entryCanReply ? 1 : 0) + (root.entryLink ? 1 : 0)
    readonly property string entryReplyPlaceholder: liveNotif?.inlineReplyPlaceholder || ""

    Connections {
        target: root
        function onNewestIdChanged() { root.cancelReply(); }
        function onEntryChanged() {
            if (!root.entry) root.cancelReply();
            else if (root.liveNotif?.replyDraft && !root.liveNotif?.actionPending) {
                replyInput.text = root.liveNotif.replyDraft;
                root.replying = true;
            }
        }
    }
    Connections {
        target: IslandState
        function onReplyRequested() {
            if (root.entryCanReply) {
                root.replying = true;
                Qt.callLater(() => replyInput.forceActiveFocus());
            }
        }
    }

    Connections {
        target: Notifications
        function onPhoneActionFinished(id, success) {
            if (id !== root.entry?.notificationId) return;
            if (success) root.cancelReply();
            else if (replyInput.text.trim().length === 0 && root.liveNotif?.replyDraft) {
                replyInput.text = root.liveNotif.replyDraft;
                replyInput.cursorPosition = replyInput.text.length;
            }
        }
    }
    StyledText {
        Layout.fillWidth: true
        visible: !!root.liveNotif?.actionError
        text: root.liveNotif?.actionError || ""
        color: Appearance.barStripContent.colErrorMark
        font.pixelSize: 11 * Appearance.sizes.islandScale
        wrapMode: Text.WordWrap
    }

    function cancelReply() {
        replying = false;
        replyInput.text = "";
        replyInput.focus = false;
    }

    function submitReply() {
        const text = (replyInput.text || "").trim();
        if (!text || !entry || entry.notificationId === undefined) return;
        const targetId = entry.notificationId;
        if (Notifications.sendReply(targetId, text)) {
            replyInput.text = "";
        }
    }

    function actionSymbol(text, id) {
        const raw = (text || id || "").toLowerCase().trim();
        if (/^(delete|trash|remove|discard)\b/.test(raw)) return "delete";
        if (/^(archive)\b/.test(raw)) return "archive";
        if (/^(read|mark\s*as\s*read|mark\s*read|seen)\b/.test(raw)) return "mark_chat_read";
        if (/^(done|mark\s*as\s*done|complete)\b/.test(raw)) return "check";
        if (/^(copy)\b/.test(raw)) return "content_copy";
        if (/^(mute|silence)\b/.test(raw)) return "volume_off";
        if (/^(unmute)\b/.test(raw)) return "volume_up";
        if (/^(approve|accept)\b/.test(raw)) return "check_circle";
        if (/^(deny|reject|decline)\b/.test(raw)) return "cancel";
        if (/^(cancel|dismiss|clear|stop|close)\b/.test(raw)) return "close";
        if (/^(reply|respond)\b/.test(raw)) return "reply";
        return "open_in_new";
    }

    RowLayout {
        Layout.fillWidth: true
        visible: !root.replying
        spacing: 6 * Appearance.sizes.islandScale

        IslandButton { symbol: "chevron_left"; enabled: root.currentIndex > 0; onClicked: { root.cancelReply(); root.currentIndex--; } }

        Rectangle {
            implicitHeight: 24 * Appearance.sizes.islandScale
            implicitWidth: countText.implicitWidth + 12 * Appearance.sizes.islandScale
            radius: 6 * Appearance.sizes.islandScale
            color: Appearance.surfaces.row

            StyledText {
                id: countText
                anchors.centerIn: parent
                text: root.entries.length ? (root.currentIndex + 1) + " / " + root.entries.length : "0"
                font.pixelSize: 11 * Appearance.sizes.islandScale
                font.weight: Font.Medium
                color: Appearance.islandContent.colOnLayer1
            }
        }

        IslandButton { symbol: "chevron_right"; enabled: root.currentIndex + 1 < root.entries.length; onClicked: { root.cancelReply(); root.currentIndex++; } }
        Item { Layout.fillWidth: true }
        Flickable {
            id: notificationActions
            visible: actionButtons.implicitWidth > 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: actionButtons.implicitWidth
            Layout.maximumWidth: actionButtons.implicitWidth
            Layout.preferredHeight: actionButtons.implicitHeight
            contentWidth: actionButtons.width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Connections {
                target: root
                function onEntryChanged() { notificationActions.contentX = 0; }
            }

            RowLayout {
                id: actionButtons
                spacing: 6 * Appearance.sizes.islandScale
                Repeater {
                    model: (root.entry?.actions ?? []).filter(a => a && (a.text || a.identifier))
                    delegate: IslandButton {
                        id: actionButton
                        required property var modelData

                        readonly property string actionText: modelData.text || modelData.identifier || ""
                        readonly property string actionId: modelData.identifier || modelData.text || ""

                        symbol: root.actionSymbol(actionText, actionId)
                        text: root.buttonCount <= 2 ? actionText : (root.buttonCount === 3 && actionText.length <= 7) ? actionText : ""
                        Accessible.name: actionText

                        StyledToolTip {
                            extraVisibleCondition: actionButton.text === "" && actionButton.actionText.length > 0
                            text: actionButton.actionText
                        }

                        onClicked: {
                            if (Notifications.attemptInvokeAction(root.entry.notificationId, actionId, actionText)) {
                                root.dismissed();
                            }
                        }
                    }
                }
            }
        }
        IslandButton {
            visible: root.entryCanReply
            symbol: "reply"
            text: Translation.tr("Reply")
            onClicked: {
                root.replying = true;
                Qt.callLater(() => replyInput.forceActiveFocus());
            }
        }
        IslandButton {
            visible: root.entryLink.length > 0
            symbol: "open_in_browser"
            text: Translation.tr("Open link")
            onClicked: Qt.openUrlExternally(root.entryLink)
        }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 34 * Appearance.sizes.islandScale
        radius: 10 * Appearance.sizes.islandScale
        color: Appearance.surfaces.raised
        visible: root.replying

        TapHandler {
            onTapped: replyInput.forceActiveFocus()
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 6 * Appearance.sizes.islandScale
            anchors.rightMargin: 4 * Appearance.sizes.islandScale
            spacing: 6 * Appearance.sizes.islandScale

            RippleButton {
                Layout.preferredWidth: 26 * Appearance.sizes.islandScale
                Layout.preferredHeight: 26 * Appearance.sizes.islandScale
                topPadding: 0
                bottomPadding: 0
                buttonRadius: 8 * Appearance.sizes.islandScale
                colBackground: "transparent"
                colBackgroundHover: Appearance.surfaces.row
                Accessible.name: Translation.tr("Cancel reply")
                onClicked: root.cancelReply()
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "close"
                    iconSize: 15 * Appearance.sizes.islandScale
                    color: Appearance.islandContent.colOnLayer1
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }

            ToolbarTextField {
                id: replyInput
                Layout.fillWidth: true
                Layout.fillHeight: true
                leftPadding: 4 * Appearance.sizes.islandScale
                rightPadding: 4 * Appearance.sizes.islandScale
                topPadding: 0
                bottomPadding: 0
                font.pixelSize: 12 * Appearance.sizes.islandScale
                colBackground: "transparent"
                placeholderText: root.entryReplyPlaceholder || Translation.tr("Reply…")
                onAccepted: root.submitReply()
                Keys.onEscapePressed: {
                    root.cancelReply();
                    root.dismissed();
                }
            }

            RippleButton {
                id: sendNotifBtn
                readonly property bool canSend: replyInput.text.trim().length > 0
                Layout.preferredWidth: 26 * Appearance.sizes.islandScale
                Layout.preferredHeight: 26 * Appearance.sizes.islandScale
                topPadding: 0
                bottomPadding: 0
                buttonRadius: 13 * Appearance.sizes.islandScale
                colBackground: canSend ? Appearance.colors.colPrimary : "transparent"
                colBackgroundHover: canSend ? Appearance.colors.colPrimaryHover : Appearance.colors.colLayer2Hover
                enabled: canSend && !root.liveNotif?.actionPending
                Accessible.name: Translation.tr("Send reply")
                onClicked: root.submitReply()
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "arrow_upward"
                    iconSize: 16 * Appearance.sizes.islandScale
                    color: sendNotifBtn.canSend ? Appearance.colors.colOnPrimary : Appearance.islandContent.colSubtext
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }
    }
}
