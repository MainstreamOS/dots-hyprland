pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import "../sidebarRight/calendar/calendar_layout.js" as CalendarLayout
import qs.modules.common.widgets.shell

ColumnLayout {
    id: root
    property var contentColors: Appearance.islandContent
    property int monthOffset: 0
    readonly property date month: CalendarLayout.getDateInXMonthsTime(monthOffset)
    readonly property int firstDayOfWeek: Qt.locale().firstDayOfWeek
    readonly property var days: CalendarLayout.getCalendarLayout(month, monthOffset === 0, firstDayOfWeek).reduce((days, week) => days.concat(week), [])
    // The Island stays open while a ticked task animates away.
    readonly property bool busy: taskCard.busy
    spacing: 2 * Appearance.sizes.islandScale

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 154 * Appearance.sizes.islandScale
        topLeftRadius: (Appearance?.rounding?.normal ?? 17) * Appearance.sizes.islandScale
        topRightRadius: (Appearance?.rounding?.normal ?? 17) * Appearance.sizes.islandScale
        bottomLeftRadius: 5 * Appearance.sizes.islandScale
        bottomRightRadius: 5 * Appearance.sizes.islandScale
        color: Appearance.surfaces.raised

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 8 * Appearance.sizes.islandScale
            anchors.topMargin: 6 * Appearance.sizes.islandScale
            anchors.bottomMargin: 6 * Appearance.sizes.islandScale
            spacing: 2 * Appearance.sizes.islandScale

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 24 * Appearance.sizes.islandScale
                IslandButton {
                    contentColors: root.contentColors
                    implicitHeight: 24 * Appearance.sizes.islandScale
                    implicitWidth: 24 * Appearance.sizes.islandScale
                    symbol: "chevron_left"
                    Accessible.name: Translation.tr("Previous month")
                    onClicked: root.monthOffset--
                }
                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: 24 * Appearance.sizes.islandScale
                    topPadding: 0
                    bottomPadding: 0
                    buttonRadius: 8 * Appearance.sizes.islandScale
                    Accessible.name: Translation.tr("Return to today")
                    onClicked: root.monthOffset = 0
                    contentItem: StyledText {
                        text: Qt.formatDate(root.month, "MMMM yyyy")
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.pixelSize: 13 * Appearance.sizes.islandScale
                        font.weight: Font.DemiBold
                        color: root.contentColors.colOnLayer0
                    }
                }
                IslandButton {
                    contentColors: root.contentColors
                    implicitHeight: 24 * Appearance.sizes.islandScale
                    implicitWidth: 24 * Appearance.sizes.islandScale
                    symbol: "chevron_right"
                    Accessible.name: Translation.tr("Next month")
                    onClicked: root.monthOffset++
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 14 * Appearance.sizes.islandScale
                spacing: 0
                Repeater {
                    model: CalendarLayout.getWeekDays(root.firstDayOfWeek)
                    StyledText {
                        required property var modelData
                        Layout.fillWidth: true
                        text: modelData
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: root.contentColors.colSubtext
                        font.pixelSize: 10 * Appearance.sizes.islandScale
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 7
                rowSpacing: 1 * Appearance.sizes.islandScale
                columnSpacing: 0
                Repeater {
                    model: root.days
                    Item {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 16 * Appearance.sizes.islandScale
                        Rectangle {
                            anchors.centerIn: parent
                            width: 17 * Appearance.sizes.islandScale
                            height: 17 * Appearance.sizes.islandScale
                            radius: 5 * Appearance.sizes.islandScale
                            color: Appearance.colors.colPrimary
                            visible: parent.modelData.today === 1
                        }
                        StyledText {
                            anchors.centerIn: parent
                            text: parent.modelData.day
                            opacity: parent.modelData.today === -1 ? 0.35 : 1
                            color: parent.modelData.today === 1 ? Appearance.colors.colOnPrimary : root.contentColors.colOnLayer0
                            font.pixelSize: 11 * Appearance.sizes.islandScale
                            font.weight: parent.modelData.today === 1 ? Font.DemiBold : Font.Normal
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }
    }

    TodoCycleCard {
        id: taskCard
        Layout.fillWidth: true
        contentColors: root.contentColors
        topLeftRadius: 5 * Appearance.sizes.islandScale
        topRightRadius: 5 * Appearance.sizes.islandScale
    }
}
