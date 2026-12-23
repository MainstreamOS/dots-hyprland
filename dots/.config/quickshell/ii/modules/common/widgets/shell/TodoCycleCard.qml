import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets

// One unfinished task at a time, with arrows to step through the rest and a box to tick it off.
Rectangle {
    id: root
    readonly property real uiScale: QsWindow.window?.uiScale ?? 1
    property var contentColors: Appearance.islandContent
    property int taskIndex: 0
    readonly property var tasks: Todo.list.filter(task => !task.done)
    readonly property var currentTask: tasks[Math.min(taskIndex, tasks.length - 1)] ?? null
    property var completingTask: null
    property string completionCaption: ""
    property real checkProgress: 0
    readonly property var displayedTask: completingTask || currentTask
    readonly property bool busy: completion.running
    readonly property string caption: Translation.tr("Tasks") + (tasks.length ? " · " + (taskIndex + 1) + " / " + tasks.length : "")
    function step(delta: int): void {
        taskIndex = (taskIndex + delta + tasks.length) % tasks.length;
    }
    function completeCurrentTask() {
        if (busy || !currentTask) return;
        const index = Todo.list.indexOf(currentTask);
        if (index < 0) return;
        completionCaption = caption;
        completingTask = currentTask;
        // Persist immediately; keep this task's visual snapshot until the
        // check has animated and the row has faded out.
        Todo.markDone(index);
        completion.restart();
    }
    SequentialAnimation {
        id: completion
        NumberAnimation { target: root; property: "checkProgress"; to: 1; duration: 160; easing.type: Easing.OutCubic }
        PauseAnimation { duration: 140 }
        NumberAnimation { target: taskRow; property: "opacity"; to: 0; duration: 180; easing.type: Easing.InCubic }
        ScriptAction { script: { root.completingTask = null; root.completionCaption = ""; root.checkProgress = 0; } }
        NumberAnimation { target: taskRow; property: "opacity"; to: 1; duration: 140; easing.type: Easing.OutCubic }
    }
    onTasksChanged: taskIndex = Math.max(0, Math.min(taskIndex, tasks.length - 1))

    implicitHeight: 46 * root.uiScale
    radius: (Appearance?.rounding?.normal ?? 17) * root.uiScale
    color: Appearance.surfaces.raised

    RowLayout {
        id: taskRow
        anchors.fill: parent
        anchors.margins: 6 * root.uiScale
        anchors.leftMargin: 8 * root.uiScale
        anchors.rightMargin: 8 * root.uiScale
        spacing: 8 * root.uiScale

        IslandButton {
            contentColors: root.contentColors
            symbol: "chevron_left"
            implicitHeight: 26 * root.uiScale
            implicitWidth: 26 * root.uiScale
            enabled: root.tasks.length > 1 && !root.busy
            Accessible.name: Translation.tr("Previous task")
            onClicked: root.step(-1)
        }

        RippleButton {
            implicitHeight: 26 * root.uiScale
            implicitWidth: 26 * root.uiScale
            topPadding: 0
            bottomPadding: 0
            buttonRadius: 6 * root.uiScale
            enabled: !!root.displayedTask
            Accessible.role: Accessible.CheckBox
            Accessible.name: Translation.tr("Complete task")
            Accessible.checked: !!root.completingTask
            Accessible.onToggleAction: root.completeCurrentTask()
            onClicked: root.completeCurrentTask()
            contentItem: Item {
                Rectangle {
                    anchors.centerIn: parent
                    width: 18 * root.uiScale
                    height: 18 * root.uiScale
                    radius: 5 * root.uiScale
                    border.width: 2
                    border.color: root.completingTask ? Appearance.colors.colPrimary : root.contentColors.colOnSurfaceVariant
                    color: root.completingTask ? Appearance.colors.colPrimary : "transparent"
                    Behavior on color { ColorAnimation { duration: 160 } }
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "check"
                        iconSize: 14 * root.uiScale
                        color: Appearance.colors.colOnPrimary
                        opacity: root.checkProgress
                        scale: 0.5 + root.checkProgress * 0.5
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 0

            StyledText {
                text: root.completionCaption || root.caption
                color: root.contentColors.colSubtext
                font.pixelSize: fontSizes.smallest * uiScale
            }

            StyledText {
                Layout.fillWidth: true
                text: root.displayedTask?.content || Translation.tr("All caught up")
                color: root.contentColors.colOnLayer0
                font.pixelSize: fontSizes.smaller * uiScale
                wrapMode: Text.WordWrap
                maximumLineCount: 1
                elide: Text.ElideRight
            }
        }

        IslandButton {
            contentColors: root.contentColors
            symbol: "chevron_right"
            implicitHeight: 26 * root.uiScale
            implicitWidth: 26 * root.uiScale
            enabled: root.tasks.length > 1 && !root.busy
            Accessible.name: Translation.tr("Next task")
            onClicked: root.step(1)
        }
    }
}
