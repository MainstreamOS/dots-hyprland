import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

// Hover popup for the automatic update chip on ReleaseUpdatesIndicator: the
// state in one sentence, and the step under way while an update runs.
StyledPopup {
    id: root

    ColumnLayout {
        anchors.centerIn: parent
        spacing: 4 * root.uiScale

        StyledPopupHeaderRow {
            icon: AutoUpdate.icon
            label: AutoUpdate.sentence
        }

        StyledPopupValueRow {
            visible: AutoUpdate.indicator === "running" && AutoUpdate.step !== ""
            icon: "subdirectory_arrow_right"
            label: AutoUpdate.step
            value: ""
        }
    }
}
