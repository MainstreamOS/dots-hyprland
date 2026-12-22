import QtQuick
import Qt5Compat.GraphicalEffects
import QtMultimedia
import qs.modules.common

Rectangle {
    id: videoContainer
    color: "transparent"

    VideoOutput {
        id: videoOutput
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
    }

    MediaPlayer {
        id: mediaPlayer
        source: videoContainer.visible ? Config.options.background.wallpaperPath : ""
        videoOutput: videoOutput
        audioOutput: AudioOutput {
            muted: true
        }
        loops: MediaPlayer.Infinite
        playbackRate: 1.0

        onPlaybackStateChanged: {
            if (playbackState === MediaPlayer.StoppedState && source !== "") {
                play();
            }
        }

        onSourceChanged: {
            if (source !== "" && videoContainer.visible) {
                // Small delay to ensure video output is ready
                playTimer.restart();
            }
        }

        Component.onCompleted: {
            if (source !== "" && videoContainer.visible) {
                playTimer.restart();
            }
        }
    }

    Timer {
        id: playTimer
        interval: 100
        repeat: false
        onTriggered: {
            if (mediaPlayer.source !== "" && videoContainer.visible) {
                mediaPlayer.play();
            }
        }
    }

    layer.enabled: visible
    layer.effect: OpacityMask {
        maskSource: Rectangle {
            width: videoContainer.width
            height: videoContainer.height
            radius: Appearance.rounding.normal
        }
    }
}
