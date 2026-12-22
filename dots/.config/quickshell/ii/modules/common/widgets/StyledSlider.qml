pragma ComponentBehavior: Bound
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Widgets

/**
 * Material 3 slider. See https://m3.material.io/components/sliders/overview
 * It doesn't exactly match the spec because it does not make sense to have stuff on a computer that fucking huge.
 * Should be at 3/4 scale...
 */

Slider {
    id: root

    property real uiScale: QsWindow.window?.uiScale ?? 1
    property list<real> stopIndicatorValues: [1]
    property list<real> dividerValues: []
    enum Configuration {
        Wavy = 4,
        XS = 12,
        S = 18,
        M = 30,
        L = 42,
        XL = 72
    }

    property var configuration: StyledSlider.Configuration.S

    property bool showHandle: true
    property real handleDefaultWidth: 3 * root.uiScale
    property real handlePressedWidth: 1.5 * root.uiScale
    property color highlightColor: Appearance.colors.colPrimary
    property color trackColor: Appearance.colors.colSecondaryContainer
    property color handleColor: Appearance.colors.colPrimary
    property color dotColor: Appearance.m3colors.m3onSecondaryContainer
    property color dotColorHighlighted: Appearance.m3colors.m3onPrimary
    property real unsharpenRadius: Appearance.rounding.unsharpen
    property real trackWidth: configuration * root.uiScale
    // The configurations name unscaled widths, so the track is measured back at that size.
    readonly property real baseTrackWidth: trackWidth / root.uiScale
    property real trackRadius: (!showHandle ? (baseTrackWidth / 2)
        : baseTrackWidth >= StyledSlider.Configuration.XL ? 21
        : baseTrackWidth >= StyledSlider.Configuration.L ? 12
        : baseTrackWidth >= StyledSlider.Configuration.M ? 9
        : baseTrackWidth >= StyledSlider.Configuration.S ? 6
        : baseTrackWidth / 2) * root.uiScale
    property real handleHeight: showHandle ? ((configuration === StyledSlider.Configuration.Wavy) ? Appearance.sizes.wavySliderHeight : Math.max(33, baseTrackWidth + 9)) * root.uiScale : 0
    property real handleWidth: showHandle ? (root.pressed ? handlePressedWidth : handleDefaultWidth) : 0
    property real handleMargins: showHandle ? 4 * root.uiScale : 0
    property real dividerMargins: 2 * root.uiScale
    property real trackDotSize: 3 * root.uiScale
    property bool usePercentTooltip: true
    property string tooltipContent: usePercentTooltip ? `${Math.round(((value - from) / (to - from)) * 100)}%` : `${Math.round(value)}`
    property bool wavy: configuration === StyledSlider.Configuration.Wavy // If true, the progress bar will have a wavy fill effect
    property bool animateWave: true
    property real waveAmplitudeMultiplier: wavy ? 0.5 : 0
    property real waveFrequency: 6

    leftPadding: handleMargins
    rightPadding: handleMargins
    property real effectiveDraggingWidth: Math.max(0, width - leftPadding - rightPadding)

    Layout.fillWidth: true
    from: 0
    to: 1

    Behavior on value { // This makes the adjusted value (like volume) shift smoothly
        SmoothedAnimation {
            velocity: Appearance.animation.elementMoveFast.velocity
        }
    }

    Behavior on handleMargins {
        FastNumberAnimation {}
    }

    component TrackDot: Rectangle {
        required property real value
        property real normalizedValue: (value - root.from) / (root.to - root.from)
        anchors.verticalCenter: parent.verticalCenter
        x: root.handleMargins + (normalizedValue * root.effectiveDraggingWidth) - (root.trackDotSize / 2)
        width: root.trackDotSize
        height: root.trackDotSize
        radius: Appearance.rounding.full
        color: normalizedValue > root.visualPosition ? root.dotColor : root.dotColorHighlighted

        Behavior on color {
            FastColorAnimation {}
        }
    }

    MouseArea {
        anchors.fill: parent
        onPressed: (mouse) => mouse.accepted = false
        cursorShape: root.pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor 
    }

    background: Item {
        id: background
        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.width
        implicitHeight: Math.max(root.trackWidth, root.handleHeight)

        Rectangle {
            id: pillTrack
            visible: !root.showHandle
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.trackWidth
            radius: root.trackRadius
            color: root.trackColor
        }

        Rectangle {
            id: pillFill
            visible: !root.showHandle && root.visualPosition > 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            width: Math.max(0, parent.width * root.visualPosition)
            height: root.trackWidth
            radius: root.trackRadius
            color: root.highlightColor
        }

        readonly property bool hasDividers: root.dividerValues.length > 0
        property var normalized: hasDividers ? root.dividerValues.map(v => (v - root.from) / (root.to - root.from)) : []
        property var filtered: hasDividers ? normalized.filter(v => Math.abs(v - root.visualPosition) * effectiveDraggingWidth > handleMargins + handleWidth / 2 - dividerMargins) : []
        property var leftValues: hasDividers ? [0, ...filtered.filter(v => v < root.visualPosition), root.visualPosition] : []
        property var rightValues: hasDividers ? [root.visualPosition, ...filtered.filter(v => v > root.visualPosition), 1] : []
        property var leftWidths: hasDividers ? leftValues.map((v, i, a) => a[i + 1] - v).slice(0, -1) : []
        property var rightWidths: hasDividers ? rightValues.map((v, i, a) => a[i + 1] - v).slice(0, -1) : []

        // Fast path when dividerValues is empty (avoids per-drag array churn and Repeaters)
        Rectangle {
            visible: root.showHandle && !background.hasDividers && !root.wavy
            anchors.verticalCenter: background.verticalCenter
            x: 0
            width: Math.max(0, root.visualPosition * root.effectiveDraggingWidth - root.handleMargins - root.handleWidth / 2 + root.leftPadding)
            height: root.trackWidth
            color: root.highlightColor
            topLeftRadius: root.trackRadius
            bottomLeftRadius: root.trackRadius
            topRightRadius: root.unsharpenRadius
            bottomRightRadius: root.unsharpenRadius
        }

        Loader {
            active: root.showHandle && !background.hasDividers && root.wavy
            visible: active
            anchors.verticalCenter: background.verticalCenter
            x: 0
            width: Math.max(0, root.visualPosition * root.effectiveDraggingWidth - root.handleMargins - root.handleWidth / 2 + root.leftPadding)
            height: Math.ceil(root.trackWidth * (1 + 2 * root.waveAmplitudeMultiplier)) + 2
            sourceComponent: WavyLine {
                animate: root.animateWave
                frequency: root.waveFrequency
                fullLength: root.width
                color: root.highlightColor
                lineWidth: root.trackWidth
                amplitudeMultiplier: root.waveAmplitudeMultiplier
            }
        }

        Rectangle {
            visible: root.showHandle && !background.hasDividers
            anchors.verticalCenter: background.verticalCenter
            x: root.visualPosition * root.effectiveDraggingWidth + root.handleMargins + root.handleWidth / 2 + root.leftPadding
            width: Math.max(0, (1 - root.visualPosition) * root.effectiveDraggingWidth - root.handleMargins - root.handleWidth / 2 + root.rightPadding)
            height: root.trackWidth
            color: root.trackColor
            topRightRadius: root.trackRadius
            bottomRightRadius: root.trackRadius
            topLeftRadius: root.unsharpenRadius
            bottomLeftRadius: root.unsharpenRadius
        }

        // Fill left (multi-segment divider path)
        Repeater {
            model: (root.showHandle && background.hasDividers && !root.wavy) ? background.leftWidths.length : 0

            Rectangle {
                required property int index
                anchors.verticalCenter: background.verticalCenter
                property real leftMargin: index > 0 ? root.dividerMargins : 0
                property real rightMargin: index < background.leftWidths.length - 1 ? root.dividerMargins : root.handleMargins
                x: background.leftValues[index] * root.effectiveDraggingWidth + leftMargin + (index > 0 ? leftPadding : 0)
                width: background.leftWidths[index] * root.effectiveDraggingWidth - leftMargin - rightMargin - (index === background.leftWidths.length - 1 ? handleWidth / 2 : 0) + (index === 0 ? leftPadding : 0)
                height: root.trackWidth
                color: root.highlightColor
                topLeftRadius: index === 0 ? root.trackRadius : root.unsharpenRadius
                bottomLeftRadius: index === 0 ? root.trackRadius : root.unsharpenRadius
                topRightRadius: root.unsharpenRadius
                bottomRightRadius: root.unsharpenRadius
            }
        }

        Repeater {
            model: (root.showHandle && background.hasDividers && root.wavy) ? background.leftWidths.length : 0

            WavyLine {
                required property int index
                anchors.verticalCenter: background.verticalCenter
                property real leftMargin: index > 0 ? root.dividerMargins : 0
                property real rightMargin: index < background.leftWidths.length - 1 ? root.dividerMargins : root.handleMargins
                x: background.leftValues[index] * root.effectiveDraggingWidth + leftMargin + (index > 0 ? leftPadding : 0)
                width: background.leftWidths[index] * root.effectiveDraggingWidth - leftMargin - rightMargin - (index === background.leftWidths.length - 1 ? handleWidth / 2 : 0) + (index === 0 ? leftPadding : 0)
                height: Math.ceil(root.trackWidth * (1 + 2 * root.waveAmplitudeMultiplier)) + 2
                animate: root.animateWave
                frequency: root.waveFrequency
                fullLength: root.width
                color: root.highlightColor
                lineWidth: root.trackWidth
                amplitudeMultiplier: root.waveAmplitudeMultiplier
            }
        }

        // Fill right (multi-segment divider path)
        Repeater {
            model: (root.showHandle && background.hasDividers) ? background.rightWidths.length : 0

            Rectangle {
                required property int index
                anchors.verticalCenter: background.verticalCenter
                property real leftMargin: index > 0 ? root.dividerMargins : root.handleMargins
                property real rightMargin: index < background.rightWidths.length - 1 ? root.dividerMargins : 0
                x: background.rightValues[index] * root.effectiveDraggingWidth + leftMargin + (index === 0 ? handleWidth / 2 : 0) + leftPadding
                width: background.rightWidths[index] * root.effectiveDraggingWidth - leftMargin - rightMargin - (index === 0 ? handleWidth / 2 : 0) + (index === background.rightWidths.length - 1 ? rightPadding : 0)
                height: trackWidth
                color: root.trackColor
                topRightRadius: index === background.rightWidths.length - 1 ? root.trackRadius : root.unsharpenRadius
                bottomRightRadius: index === background.rightWidths.length - 1 ? root.trackRadius : root.unsharpenRadius
                topLeftRadius: root.unsharpenRadius
                bottomLeftRadius: root.unsharpenRadius
            }
        }

        // Stop indicators
        Repeater {
            model: root.showHandle ? root.stopIndicatorValues : []
            TrackDot {
                required property real modelData
                value: modelData
                anchors.verticalCenter: parent?.verticalCenter
            }
        }
    }

    handle: Rectangle {
        id: handle
        visible: root.showHandle || root.hovered
        implicitWidth: root.handleWidth
        implicitHeight: root.handleHeight
        x: root.leftPadding + (root.visualPosition * root.effectiveDraggingWidth) - (root.handleWidth / 2)
        anchors.verticalCenter: parent.verticalCenter
        radius: Appearance.rounding.full
        color: root.showHandle ? root.handleColor : "transparent"

        Behavior on implicitWidth {
            FastNumberAnimation {}
        }

        StyledToolTip {
            extraVisibleCondition: root.pressed
            text: root.tooltipContent
            font {
                family: Appearance.font.family.numbers
                variableAxes: Appearance.font.variableAxes.numbers
            }
        }
    }
}
