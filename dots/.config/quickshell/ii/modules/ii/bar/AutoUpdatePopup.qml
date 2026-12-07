import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

// Click popup for the automatic update chip on ReleaseUpdatesIndicator: the
// choices a waiting update or a needed restart leaves.
StyledPopup {
    id: root
    property bool open: false
    forceShow: open
    showOnHover: false
    property real dismissedAt: 0
    onDismissed: {
        root.open = false;
        root.dismissedAt = Date.now();
    }

    readonly property bool offersUpdate: AutoUpdate.indicator === "pending" || AutoUpdate.indicator === "waiting"
    readonly property bool offersRestart: AutoUpdate.indicator === "restart"
    readonly property bool offers: root.offersUpdate || root.offersRestart
    onOffersChanged: if (!root.offers) root.open = false
    // The update the buttons were offered for, so a press after it changed does nothing.
    property string offeredSlot: ""
    readonly property real pendingSlot: AutoUpdate.pendingSlot
    onOpenChanged: if (root.open) root.offeredSlot = String(AutoUpdate.pendingSlot)
    onPendingSlotChanged: root.open = false

    ColumnLayout {
        anchors.centerIn: parent
        spacing: 4 * root.uiScale

        StyledPopupHeaderRow {
            icon: AutoUpdate.icon
            label: AutoUpdate.sentence
        }

        RippleButtonWithIcon {
            visible: root.offersUpdate
            Layout.fillWidth: true
            Layout.minimumWidth: 210 * root.uiScale
            materialIcon: "download"
            mainText: Translation.tr("Update now")
            Accessible.name: mainText
            onClicked: {
                root.open = false;
                AutoUpdate.updateNow(root.offeredSlot);
            }
        }
        RippleButtonWithIcon {
            visible: root.offersUpdate
            Layout.fillWidth: true
            Layout.minimumWidth: 210 * root.uiScale
            materialIcon: "schedule"
            mainText: Translation.tr("Update in 3 hours")
            Accessible.name: mainText
            onClicked: {
                root.open = false;
                AutoUpdate.postpone(root.offeredSlot);
            }
        }
        RippleButtonWithIcon {
            visible: root.offersUpdate
            Layout.fillWidth: true
            Layout.minimumWidth: 210 * root.uiScale
            materialIcon: "skip_next"
            mainText: Translation.tr("Skip this one")
            Accessible.name: mainText
            onClicked: {
                root.open = false;
                AutoUpdate.skip(root.offeredSlot);
            }
        }
        RippleButtonWithIcon {
            visible: root.offersRestart
            Layout.fillWidth: true
            Layout.minimumWidth: 210 * root.uiScale
            materialIcon: "restart_alt"
            mainText: Translation.tr("Restart")
            Accessible.name: mainText
            onClicked: {
                root.open = false;
                AutoUpdate.openPower();
            }
        }
    }
}
