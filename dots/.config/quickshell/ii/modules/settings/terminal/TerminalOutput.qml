import QtQuick
import QtQuick.Controls
import qs.modules.common
import qs.modules.common.widgets

// The output of a run on the Update and Recovery pages.
// Uses a chunked ListView so long runs (up to 250k chars) only shape and wrap
// the visible viewport instead of O(N²) re-wrapping a monolithic Text item.
Rectangle {
    id: root

    property string text: ""
    property string placeholderText: ""
    property bool running: false
    // The view keeps only the newest part of a long run.
    readonly property int keepChars: 250000
    property bool trimmed: false
    // Batched so a burst of lines costs one append, not one per line.
    property var pendingLines: []

    readonly property int chunkMaxLines: 20
    readonly property int chunkMaxChars: 2000
    property string _syncedText: ""
    property bool _endsWithNewline: true
    property bool _syncingText: false

    ListModel {
        id: chunkModel
    }

    onTextChanged: {
        if (root._syncingText)
            return;
        root._syncFromText(root.text);
    }

    function _appendToModel(str) {
        if (!str || str.length === 0)
            return;
        const trailingNl = str.endsWith("\n");
        const parts = str.split("\n");
        if (trailingNl)
            parts.pop();

        let idx = 0;
        if (chunkModel.count > 0 && !root._endsWithNewline && parts.length > 0) {
            const lastIdx = chunkModel.count - 1;
            const prev = chunkModel.get(lastIdx);
            if (parts[0].length > 0)
                chunkModel.setProperty(lastIdx, "chunk", prev.chunk + parts[0]);
            idx = 1;
        }

        if (idx < parts.length) {
            let curLines = [];
            let curChars = 0;
            // Top up the last chunk first when it still has headroom.
            if (chunkModel.count > 0) {
                const lastIdx = chunkModel.count - 1;
                const prev = chunkModel.get(lastIdx);
                let prevChunk = prev.chunk;
                let prevLines = prev.lineCount;
                let added = [];
                while (idx < parts.length
                        && prevLines < root.chunkMaxLines
                        && prevChunk.length + curChars + parts[idx].length + 1 <= root.chunkMaxChars) {
                    added.push(parts[idx]);
                    curChars += parts[idx].length + 1;
                    prevLines++;
                    idx++;
                }
                if (added.length > 0) {
                    chunkModel.set(lastIdx, {
                        chunk: prevChunk + "\n" + added.join("\n"),
                        lineCount: prevLines
                    });
                }
                curChars = 0;
            }

            while (idx < parts.length) {
                const line = parts[idx];
                if (curLines.length > 0
                        && (curLines.length >= root.chunkMaxLines
                            || curChars + line.length + 1 > root.chunkMaxChars)) {
                    chunkModel.append({ chunk: curLines.join("\n"), lineCount: curLines.length });
                    curLines = [];
                    curChars = 0;
                }
                curLines.push(line);
                curChars += line.length + 1;
                idx++;
            }
            if (curLines.length > 0)
                chunkModel.append({ chunk: curLines.join("\n"), lineCount: curLines.length });
        }

        root._endsWithNewline = trailingNl;
        listView.scrollToTailIfFollowing();
    }

    function _rebuildModel(fullText) {
        chunkModel.clear();
        root._endsWithNewline = true;
        if (fullText.length > 0)
            root._appendToModel(fullText);
        root._syncedText = fullText;
    }

    function _syncFromText(nextText) {
        if (nextText === root._syncedText)
            return;
        if (nextText.length === 0) {
            chunkModel.clear();
            root._syncedText = "";
            root._endsWithNewline = true;
            return;
        }
        if (root._syncedText.length > 0 && nextText.startsWith(root._syncedText)) {
            const delta = nextText.substring(root._syncedText.length);
            root._syncedText = nextText;
            root._appendToModel(delta);
            return;
        }
        root._rebuildModel(nextText);
    }

    function queue(text) {
        root.pendingLines.push(text);
        if (!flushTimer.running)
            flushTimer.start();
    }

    function flush() {
        flushTimer.stop();
        if (root.pendingLines.length === 0)
            return;
        const delta = root.pendingLines.join("");
        root.pendingLines = [];
        let nextText = root.text + delta;
        let wasTrimmed = false;
        if (nextText.length > root.keepChars) {
            const from = nextText.length - root.keepChars;
            const cut = nextText.indexOf("\n", from);
            nextText = nextText.substring(cut === -1 ? from : cut + 1);
            root.trimmed = true;
            wasTrimmed = true;
        }
        root._syncingText = true;
        root.text = nextText;
        root._syncingText = false;
        if (!wasTrimmed && root._syncedText.length + delta.length === nextText.length) {
            root._syncedText = nextText;
            root._appendToModel(delta);
        } else {
            root._rebuildModel(nextText);
        }
    }

    // The room a notice above the box takes from it while it shows.
    function spaceFor(item) {
        return item.visible ? item.implicitHeight + (item.parent ? item.parent.spacing : 4) : 0;
    }

    function clear() {
        flushTimer.stop();
        root.pendingLines = [];
        root.trimmed = false;
        root._syncingText = true;
        root.text = "";
        root._syncingText = false;
        chunkModel.clear();
        root._syncedText = "";
        root._endsWithNewline = true;
        listView.followTail = true;
    }

    radius: Appearance.rounding.small
    color: Appearance.colors.colLayer0
    clip: true

    Timer {
        id: flushTimer
        interval: 60
        onTriggered: root.flush()
    }

    StyledText {
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: 10
        }
        visible: root.text.length === 0
        text: root.placeholderText
        font.family: Appearance.font.family.monospace
        font.pixelSize: Appearance.font.pixelSize.small
        color: Appearance.m3colors.m3outlineVariant
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }

    ListView {
        id: listView
        anchors {
            fill: parent
            margins: 10
        }
        visible: root.text.length > 0
        model: chunkModel
        clip: true
        spacing: 0
        boundsBehavior: Flickable.StopAtBounds
        cacheBuffer: 400

        // Follows the end unless the reader scrolls up. Not tied to running,
        // since the result lines land after the run ends.
        property bool followTail: true
        property bool _autoScrolling: false
        property real _lastContentHeight: 0

        function scrollToTailIfFollowing() {
            if (!followTail || count === 0)
                return;
            _autoScrolling = true;
            positionViewAtEnd();
            _autoScrolling = false;
            Qt.callLater(() => {
                if (listView.followTail && listView.count > 0) {
                    listView._autoScrolling = true;
                    listView.positionViewAtEnd();
                    listView._autoScrolling = false;
                }
            });
        }

        onContentYChanged: {
            if (!_autoScrolling && contentHeight === _lastContentHeight)
                followTail = atYEnd;
        }
        onContentHeightChanged: {
            _lastContentHeight = contentHeight;
            if (followTail)
                scrollToTailIfFollowing();
        }

        delegate: StyledText {
            required property string chunk
            width: listView.width
            text: chunk
            font.family: Appearance.font.family.monospace
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colOnLayer0
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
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
