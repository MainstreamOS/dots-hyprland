import QtQuick
import QtQuick.Controls
import qs.modules.common
import qs.modules.common.widgets

// The output of a run on the Update and Recovery pages.
Rectangle {
    id: root

    property string text: ""
    property string placeholderText: ""
    property bool running: false
    // The view keeps only the newest part of a long run.
    readonly property int keepChars: 250000
    property bool trimmed: false
    // Batched so a burst of lines costs one text layout, not one per line.
    property var pendingLines: []

    function queue(text) {
        root.pendingLines.push(text);
        if (!flushTimer.running)
            flushTimer.start();
    }

    function flush() {
        flushTimer.stop();
        if (root.pendingLines.length === 0)
            return;
        let text = root.text + root.pendingLines.join("");
        root.pendingLines = [];
        if (text.length > root.keepChars) {
            const from = text.length - root.keepChars;
            const cut = text.indexOf("\n", from);
            text = text.substring(cut === -1 ? from : cut + 1);
            root.trimmed = true;
        }
        root.text = text;
    }

    // The room a notice above the box takes from it while it shows.
    function spaceFor(item) {
        return item.visible ? item.implicitHeight + (item.parent ? item.parent.spacing : 4) : 0;
    }

    function clear() {
        flushTimer.stop();
        root.pendingLines = [];
        root.trimmed = false;
        root.text = "";
    }

    radius: Appearance.rounding.small
    color: Appearance.colors.colLayer0
    clip: true

    Timer {
        id: flushTimer
        interval: 60
        onTriggered: root.flush()
    }

    Flickable {
        id: flickable
        anchors {
            fill: parent
            margins: 10
        }
        contentHeight: display.implicitHeight
        clip: true
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds

        StyledText {
            id: display
            width: flickable.width
            text: root.text || root.placeholderText
            font.family: Appearance.font.family.monospace
            font.pixelSize: Appearance.font.pixelSize.small
            color: root.text ? Appearance.colors.colOnLayer0 : Appearance.m3colors.m3outlineVariant
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }

        // Follows the end unless the reader scrolls up. Not tied to running,
        // since the result lines land after the run ends.
        property bool followTail: true
        onContentYChanged: followTail = atYEnd
        onContentHeightChanged: {
            if (followTail)
                contentY = Math.max(0, contentHeight - height);
        }

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
        }
    }

    Rectangle {
        visible: root.running
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        height: 3
        color: Appearance.m3colors.m3primary
        radius: 2

        SequentialAnimation on opacity {
            running: root.running
            loops: Animation.Infinite
            NumberAnimation { from: 0.3; to: 1.0; duration: 800 }
            NumberAnimation { from: 1.0; to: 0.3; duration: 800 }
        }
    }
}
