import qs.modules.common
import qs.modules.common.widgets
import qs.services
import qs.modules.ii.sidebarRight.calendar
import QtQuick
import QtQuick.Layouts
import Quickshell

StyledPopup {
    id: root
    property string formattedDate: Qt.locale().toString(DateTime.clock.date, "dddd, MMMM dd, yyyy")
    property bool pinned: false
    property real dismissedAt: 0
    // Reading the list loads it with the bar, so the popup already has it the
    // first time it opens.
    readonly property int taskCount: Todo.list.length

    // Hovering shows the calendar and keeps it up while the pointer is on it;
    // a click on the clock or inside the popup pins it, so it stays after the
    // pointer leaves.
    forceShow: pinned
    keepOpenOnHover: hoverTarget?.hoverEnabled ?? true
    onActiveChanged: if (active) CalendarEvents.refreshIfOlderThan(60 * 1000)
    function pin(): void {
        GlobalFocusGrab.dismiss();
        pinned = true;
    }
    onPressedInside: if (!pinned) pin()
    onDismissed: {
        pinned = false;
        dismissedAt = Date.now();
    }

    // The click on the clock that unpinned the popup arrives with, or just
    // after, the dismissal, and shouldn't pin it straight back.
    property Connections clickHandler: Connections {
        target: root.hoverTarget
        function onPressed(): void {
            if (root.pinned) {
                root.pinned = false;
            } else if (Date.now() - root.dismissedAt >= 300) {
                root.pin();
            }
        }
    }

    ColumnLayout {
        id: columnLayout
        anchors.centerIn: parent
        spacing: 4 * root.uiScale

        StyledPopupHeaderRow {
            icon: "calendar_month"
            label: root.formattedDate
        }

        // Built once the popup's window holds it: made any earlier, it would pick
        // up the popup's scale only after the popup maps, and animate to it.
        Loader {
            active: !!QsWindow.window
            sourceComponent: CalendarWidget {
                showAccountActions: false
            }
        }

        Loader {
            active: !!QsWindow.window
            Layout.fillWidth: true
            sourceComponent: TodoCycleCard {
                contentColors: Appearance.colors
                radius: (RoundedCorners.on ? Appearance.rounding.verysmall : 0) * root.uiScale
            }
        }
    }
}
