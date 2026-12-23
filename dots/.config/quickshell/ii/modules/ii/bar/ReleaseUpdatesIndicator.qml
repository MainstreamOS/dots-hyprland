import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts
import qs.modules.common.widgets.shell

/*
 * Shows only while a Mainstream release is waiting, with a dot whose colour
 * says how urgent it has become. Left click opens the Update page, right
 * click offers the same choices the settings page does. While an automatic
 * update has something to say, a chip with its state takes the mark's place.
 */
MouseArea {
    id: root
    property real uiScale: QsWindow.window?.uiScale ?? 1
    // Handed the strip's tones when this sits bare on it rather than in a group.
    property Appearance.SurfaceContent tones: Appearance.barContent
    // On a narrow screen the chip keeps its icon and drops the label.
    property bool narrow: false

    readonly property bool chipShown: AutoUpdate.indicator !== ""
    // "Don't restart yet" is a warning the icon alone doesn't carry.
    readonly property bool chipLabelShown: !root.narrow || AutoUpdate.indicator === "norestart"

    // CustomIcon is a plain Item and carries no implicit size of its own. The
    // extra width on the right is the gutter the dot sits in — the M is solid
    // to all four corners, so a badge laid over it would be unreadable.
    implicitWidth: root.chipShown ? chipRow.implicitWidth + 4 * root.uiScale : icon.width + (4 + 7) * root.uiScale
    Behavior on implicitWidth {
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutQuart
        }
    }
    // baseBarHeight, not barHeight: this renders without a pill, and on a
    // floating bar barHeight is taller by the gap on each side, which would
    // stretch the row and drop everything sharing it.
    implicitHeight: Appearance.sizes.baseBarHeight

    acceptedButtons: Qt.LeftButton | Qt.RightButton
    hoverEnabled: !Config.options.bar.tooltips.clickToShow

    onPressed: event => root.press(event.button)

    function press(button) {
        // The release's own choices stay on the right button while one is waiting.
        if (root.chipShown && (button !== Qt.RightButton || !ReleaseUpdates.updateAvailable)) {
            root.chipPressed();
            return;
        }
        if (button === Qt.RightButton) optionsPopup.open = !optionsPopup.open;
        else ReleaseUpdates.openUpdatesPage();
    }

    function chipPressed() {
        switch (AutoUpdate.indicator) {
        case "running":
        case "failed":
        case "norestart":
            AutoUpdate.openPage();
            break;
        case "pending":
        case "waiting":
        case "restart":
            // The press that put the popup away lands just after the dismissal.
            if (!actionsPopup.justDismissed())
                actionsPopup.open = !actionsPopup.open;
            break;
        }
    }

    CustomIcon {
        id: icon
        visible: !root.chipShown
        anchors {
            left: parent.left
            leftMargin: 2 * root.uiScale
            verticalCenter: parent.verticalCenter
        }
        // 238x104 in the source, kept to that ratio. Sized so the M itself
        // still lands at the same width it did alone and the stream strokes
        // account for the rest. The viewBox padding is scaled to survive this
        // size — too little and antialiasing shaves the outer stems.
        width: 36 * root.uiScale
        height: 16 * root.uiScale
        source: "mainstream-symbolic.svg"
        colorize: true
        color: root.tones.colOnLayer1

        UpdateDot {
            anchors {
                left: parent.right
                leftMargin: 1 * root.uiScale
                top: parent.top
                // Above the mark's cap rather than level with it, so it reads
                // as a badge on the icon instead of part of the artwork.
                topMargin: -3 * root.uiScale
            }
            size: 6 * root.uiScale
            tones: root.tones
        }
    }

    Item {
        id: chip
        anchors.fill: parent
        visible: root.chipShown
        // The width animates while the row is already at its full size.
        clip: true

        Accessible.role: Accessible.Button
        Accessible.name: AutoUpdate.sentence
        Accessible.onPressAction: root.chipPressed()

        RowLayout {
            id: chipRow
            anchors {
                left: parent.left
                leftMargin: 2 * root.uiScale
                verticalCenter: parent.verticalCenter
            }
            spacing: 5 * root.uiScale
            readonly property color colText: AutoUpdate.urgent ? root.tones.colErrorMark : root.tones.colOnLayer1

            MaterialSymbol {
                text: AutoUpdate.icon
                iconSize: Appearance.font.basePixelSize.large * root.uiScale
                color: chipRow.colText
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                visible: root.chipLabelShown
                text: AutoUpdate.label
                color: chipRow.colText
                font.pixelSize: Appearance.font.basePixelSize.small * root.uiScale
                // Tabular figures: the time doesn't change the chip's width as it changes.
                font.features: ({ "tnum": 1 })
                Layout.alignment: Qt.AlignVCenter
            }
        }
    }

    ReleaseUpdatesHoverPopup {
        hoverTarget: root
        // Suppress the hover popup whenever the options popup is open so they
        // don't stack on top of each other.
        showOnHover: !optionsPopup.open && !root.chipShown
    }

    ReleaseUpdatesPopup {
        id: optionsPopup
        hoverTarget: root
    }

    AutoUpdateHoverPopup {
        hoverTarget: root
        showOnHover: root.chipShown && !optionsPopup.open && !actionsPopup.open
    }

    AutoUpdatePopup {
        id: actionsPopup
        hoverTarget: root
    }
}
