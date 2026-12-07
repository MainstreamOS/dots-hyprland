import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

RippleButton {
    id: button
    property string day
    property int isToday
    property bool bold
    property bool hasTasks: false
    property var tasksForDay: []
    property bool hasEvents: false
    property var eventsForDay: []
    readonly property real uiScale: QsWindow.window?.uiScale ?? 1
    readonly property real todoMargin: 5 * uiScale

    Layout.fillWidth: false
    Layout.fillHeight: false
    // Grows with the number in it, and so gives the month heading above the room it needs.
    implicitWidth: Math.round(38 * Appearance.font.textScaleFor(QsWindow.window) * uiScale)
    implicitHeight: implicitWidth

    toggled: (isToday == 1)
    // Round, as the Dynamic Island marks today.
    buttonRadius: Appearance.rounding.full

    property Popup dayPopUp: null
    // Made by the click that opens it: most days are never opened, and the bar's
    // clock builds a fresh calendar every time its popup opens.
    Component {
        id: dayPopUpComponent
        Popup {
            x: (button.width - width) / 2
            y: -height - 4 * button.uiScale
            margins: 10 * button.uiScale
            width: 240 * button.uiScale
            height: Math.min(popUpColumnLayout.implicitHeight + 2 * todoMargin, 450 * button.uiScale)
            padding: 0
            // Escape only reaches a focused popup, and a press on the day is left to the
            // day's click, which closes it; closing on the press would let the click reopen it.
            focus: true
            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

            background: Rectangle {
                color: Appearance.m3colors.m3background
                radius: Appearance.rounding.small
            }

            contentItem: StyledFlickable {
                anchors.fill: parent
                anchors.margins: todoMargin
                contentWidth: width
                contentHeight: popUpColumnLayout.implicitHeight
                clip: true

                ColumnLayout {
                    id: popUpColumnLayout

                    width: parent.width
                    spacing: 8 * button.uiScale

                    Repeater {
                        model: ScriptModel {
                            values: button.eventsForDay
                        }

                        delegate: Rectangle {
                            width: parent.width
                            color: Appearance.surfaces.raised
                            radius: Appearance.rounding.small
                            implicitHeight: eventRow.implicitHeight + 16 * button.uiScale

                            RowLayout {
                                id: eventRow
                                anchors.fill: parent
                                anchors.margins: 8 * button.uiScale
                                spacing: 8 * button.uiScale

                                Rectangle {
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 4 * button.uiScale
                                    width: 8 * button.uiScale
                                    height: 8 * button.uiScale
                                    radius: 4 * button.uiScale
                                    color: modelData.color ?? Appearance.colors.colPrimary
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2 * button.uiScale

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: modelData.title
                                        wrapMode: Text.Wrap
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: (modelData.allDay
                                            ? Translation.tr("All day")
                                            : `${modelData.start} – ${modelData.end}`)
                                            + "  ·  " + modelData.calendar
                                        font.pixelSize: fontSizes.smaller * uiScale
                                        color: Appearance.m3colors.m3outline
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }
                        }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: button.tasksForDay
                        }

                        delegate: Rectangle {
                            width: parent.width
                            color: Appearance.surfaces.raised
                            radius: Appearance.rounding.small
                            implicitHeight: contentColumn.implicitHeight

                            ColumnLayout {
                                id: contentColumn

                                width: parent.width
                                spacing: 4 * button.uiScale
                                Layout.margins: 10 * button.uiScale

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 10 * button.uiScale
                                    Layout.rightMargin: 10 * button.uiScale
                                    Layout.topMargin: 8 * button.uiScale
                                    text: modelData.content
                                    wrapMode: Text.Wrap
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 10 * button.uiScale
                                    Layout.rightMargin: 10 * button.uiScale
                                    Layout.topMargin: 8 * button.uiScale
                                    text: {
                                        if (!modelData.date) return ""
                                        var d = new Date(modelData.date)
                                        var dateStr = Qt.locale().toString(d, Config.options?.time.dateWithYearFormat ?? "dd/MM/yyyy")
                                        return Translation.tr("Deadline") + ": " + dateStr
                                    }
                                    color: Appearance.m3colors.m3outline
                                    wrapMode: Text.Wrap
                                }

                                RowLayout {
                                    Layout.fillWidth: true

                                    Item {
                                        Layout.fillWidth: true
                                    }

                                    MaterialSymbol {
                                        text: modelData.done ? "check" : "remove_done"
                                        iconSize: fontSizes.larger * uiScale
                                        color: Appearance.colors.colOnLayer1
                                    }
                                }
                            }
                        }
                    }
                }
            }

            onClosed: {
                button.dayPopUp = null;
                destroy();
            }
        }
    }

    contentItem: Item {
        anchors.fill: parent

        StyledText {
            anchors.centerIn: parent
            text: day
            horizontalAlignment: Text.AlignHCenter
            font.weight: bold ? Font.DemiBold : Font.Normal
            color: (isToday == 1) ? Appearance.m3colors.m3onPrimary :
                (isToday == 0) ? Appearance.colors.colOnLayer1 :
                Appearance.colors.colOutlineVariant

            MouseArea {
                anchors.fill: parent
                hoverEnabled: false
                onClicked: {
                    if (button.dayPopUp) {
                        button.dayPopUp.close();
                    } else if (button.tasksForDay.length > 0 || button.eventsForDay.length > 0) {
                        button.dayPopUp = dayPopUpComponent.createObject(button);
                        button.dayPopUp.open();
                    }
                }
            }

            Behavior on color {
                animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
            }
        }

        // Task indicator dot
        Rectangle {
            visible: button.hasTasks
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.leftMargin: 4 * button.uiScale
            anchors.topMargin: 4 * button.uiScale
            width: 5 * button.uiScale
            height: 5 * button.uiScale
            radius: 2.5 * button.uiScale
            color: (isToday == 1) ? Appearance.m3colors.m3onPrimary : Appearance.colors.colPrimary
        }

        // Event indicator dot, tinted by the event's calendar
        Rectangle {
            visible: button.hasEvents
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: 4 * button.uiScale
            anchors.topMargin: 4 * button.uiScale
            width: 5 * button.uiScale
            height: 5 * button.uiScale
            radius: 2.5 * button.uiScale
            color: (isToday == 1) ? Appearance.m3colors.m3onPrimary
                : (button.eventsForDay.length > 0 && button.eventsForDay[0].color)
                    ? button.eventsForDay[0].color
                    : Appearance.colors.colPrimary
        }
    }
}
