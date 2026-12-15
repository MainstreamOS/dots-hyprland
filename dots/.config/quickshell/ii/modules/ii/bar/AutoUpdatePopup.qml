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
    onDismissed: root.open = false

    readonly property bool offersUpdate: AutoUpdate.offersChoice
    readonly property bool offersRestart: AutoUpdate.indicator === "restart"
    readonly property bool offers: root.offersUpdate || root.offersRestart
    onOffersChanged: if (!root.offers) root.open = false
    // The update the buttons were offered for, so a press after it changed does nothing.
    property string offeredSlot: ""
    readonly property real pendingSlot: AutoUpdate.pendingSlot
    onOpenChanged: if (root.open) root.offeredSlot = String(AutoUpdate.pendingSlot)
    onPendingSlotChanged: root.open = false

    component Choice: RippleButtonWithIcon {
        signal chosen()
        Layout.fillWidth: true
        Layout.minimumWidth: 210 * root.uiScale
        Accessible.name: mainText
        onClicked: {
            root.open = false;
            chosen();
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        spacing: 4 * root.uiScale

        StyledPopupHeaderRow {
            icon: AutoUpdate.icon
            label: AutoUpdate.sentence
        }

        Choice {
            visible: root.offersUpdate
            materialIcon: "download"
            mainText: Translation.tr("Update now")
            onChosen: AutoUpdate.updateNow(root.offeredSlot)
        }
        Choice {
            visible: root.offersUpdate
            materialIcon: "schedule"
            mainText: Translation.tr("Update in 3 hours")
            onChosen: AutoUpdate.postpone(root.offeredSlot)
        }
        Choice {
            visible: root.offersUpdate
            materialIcon: "skip_next"
            mainText: Translation.tr("Skip this one")
            onChosen: AutoUpdate.skip(root.offeredSlot)
        }
        Choice {
            visible: root.offersRestart
            materialIcon: "restart_alt"
            mainText: Translation.tr("Restart")
            onChosen: AutoUpdate.openPower()
        }
    }
}
