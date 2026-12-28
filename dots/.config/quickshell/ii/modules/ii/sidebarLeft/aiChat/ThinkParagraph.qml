pragma ComponentBehavior: Bound

import qs.modules.common
import QtQuick
import QtQuick.Layouts
import Quickshell
import "safemarkdown.js" as SafeMarkdown

// Thought text between activity rows, with its original indentation.
Item {
    id: root
    required property string text
    property bool renderMarkdown: true
    property bool enableMouseSelection: false

    // Text wrapped before the layout gives it a width stands one word per line,
    // so the text is set only once the width is known.
    readonly property bool sized: root.width > 0
    property bool created: false
    function apply(): void {
        if (!root.created) return;
        const format = root.renderMarkdown ? TextEdit.MarkdownText : TextEdit.PlainText;
        if (paragraphText.textFormat !== format) {
            // A switch with the text in place writes it out as Markdown and reads that back,
            // which can turn plain characters into a picture.
            paragraphText.text = "";
            paragraphText.textFormat = format;
        }
        paragraphText.text = root.sized ? SafeMarkdown.harmless(root.text) : "";
    }
    onSizedChanged: root.apply()
    onTextChanged: root.apply()
    onRenderMarkdownChanged: root.apply()
    Component.onCompleted: {
        root.created = true;
        root.apply();
    }

    Layout.fillWidth: true
    implicitHeight: root.sized ? paragraphText.implicitHeight : 0

    TextEdit {
        id: paragraphText
        anchors.left: parent.left
        anchors.right: parent.right
        readOnly: true
        selectByMouse: root.enableMouseSelection
        renderType: Text.NativeRendering
        font.family: Appearance.font.family.reading
        font.pixelSize: Appearance.font.pixelSize.small
        selectedTextColor: Appearance.m3colors.m3onSecondaryContainer
        selectionColor: Appearance.colors.colSecondaryContainer
        wrapMode: TextEdit.Wrap
        color: Appearance.colors.colSubtext
        onLinkActivated: (link) => linkArea.activate(link)

        Keys.onPressed: event => {
            const copied = event.matches(StandardKey.Copy) ? SafeMarkdown.withoutGaps(paragraphText.selectedText) : "";
            if (copied === "") return;
            Quickshell.clipboardText = copied;
            event.accepted = true;
        }

        MessageLinkArea {
            id: linkArea
            textItem: paragraphText
            selectable: root.enableMouseSelection
        }
    }
}
