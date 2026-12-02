import qs.modules.common
import qs.modules.common.widgets
import QtQuick

// The round icon button on a network or device row.
Item {
    id: root
    signal clicked

    property string icon
    property string tip: ""
    property color colBackground: Appearance.colors.colLayer3
    property color colBackgroundHover: Appearance.colors.colLayer3Hover
    property color colIcon: Appearance.colors.colOnLayer3
    // StyledToolTip shows only while its parent reports hovered.
    readonly property bool hovered: mouse.containsMouse

    implicitWidth: 36
    implicitHeight: 36

    Rectangle {
        anchors.fill: parent
        radius: 18
        color: root.hovered ? root.colBackgroundHover : root.colBackground

        Behavior on color {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }
    }

    MaterialSymbol {
        anchors.centerIn: parent
        text: root.icon
        iconSize: 20
        color: root.colIcon
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    StyledToolTip {
        extraVisibleCondition: root.tip.length > 0
        text: root.tip
    }
}
