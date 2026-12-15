import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import qs
import qs.modules.common.functions

import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Mpris

import qs.modules.ii.bar as Bar

MouseArea {
    id: root
    property real uiScale: QsWindow.window?.uiScale ?? 1
    property bool borderless: Config.options.bar.borderless
    readonly property MprisPlayer activePlayer: MprisController.activePlayer
    readonly property string cleanedTitle: StringUtils.cleanMusicTitle(activePlayer?.trackTitle) || Translation.tr("No media")

    // What the controls popup lines itself up with. Matches the horizontal
    // widget so the popup opens beside whichever one was clicked rather than
    // at a fixed spot on the screen edge.
    readonly property Item popupAnchorItem: parent?.popupAnchor ?? root

    Layout.fillHeight: true
    implicitHeight: mediaCircProg.implicitHeight
    implicitWidth: Appearance.sizes.verticalBarWidth

    Timer {
        running: (activePlayer?.playbackState == MprisPlaybackState.Playing) && (root.QsWindow.window?.visible ?? true)
        interval: Config.options.resources.updateInterval
        repeat: true
        triggeredOnStart: true
        onTriggered: activePlayer?.positionChanged()
    }

    acceptedButtons: Qt.MiddleButton | Qt.BackButton | Qt.ForwardButton | Qt.RightButton | Qt.LeftButton
    hoverEnabled: !Config.options.bar.tooltips.clickToShow
    onPressed: (event) => {
        if (event.button === Qt.MiddleButton) {
            activePlayer.togglePlaying();
        } else if (event.button === Qt.BackButton) {
            activePlayer.previous();
        } else if (event.button === Qt.ForwardButton || event.button === Qt.RightButton) {
            activePlayer.next();
        } else if (event.button === Qt.LeftButton) {
            GlobalStates.mediaWidgetItem = root.popupAnchorItem;
            GlobalStates.mediaControlsOpen = !GlobalStates.mediaControlsOpen
        }
    }

    Bar.MediaTransferDropArea {
        anchors.fill: parent
        popupAnchorItem: root.popupAnchorItem
    }

    ClippedFilledCircularProgress {
        id: mediaCircProg
        anchors.centerIn: parent
        implicitSize: 20 * root.uiScale

        lineWidth: Appearance.rounding.unsharpen * root.uiScale
        value: activePlayer?.position / activePlayer?.length
        colPrimary: Appearance.barContent.colOnLayer1
        colSecondary: Appearance.barContent.faded(colPrimary, 0.5)
        enableAnimation: false

        Item {
            anchors.centerIn: parent
            width: mediaCircProg.implicitSize
            height: mediaCircProg.implicitSize
            
            MaterialSymbol {
                anchors.centerIn: parent
                fill: 1
                text: activePlayer?.isPlaying ? "pause" : "music_note"
                iconSize: Appearance.font.basePixelSize.normal * root.uiScale
                color: Appearance.barContent.m3onSecondaryContainer
            }
        }
    }

    Bar.StyledPopup {
        hoverTarget: root
        active: GlobalStates.mediaControlsOpen ? false : root.containsMouse

        Column {
            anchors.centerIn: parent
            spacing: 4 * root.uiScale

            Bar.StyledPopupHeaderRow {
                icon: "music_note"
                label: Translation.tr("Media")
            }

            StyledText {
                color: Appearance.barContent.colOnSurfaceVariant
                text: `${cleanedTitle}${activePlayer?.trackArtist ? '\n' + activePlayer.trackArtist : ''}`
                textFormat: Text.PlainText
            }
        }
    }

}
