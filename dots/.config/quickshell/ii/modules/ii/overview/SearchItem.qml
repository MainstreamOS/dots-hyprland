// pragma NativeMethodBehavior: AcceptThisObject
import qs
import qs.services
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.widgets
import qs.modules.common.widgets.shell
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Hyprland

RippleButton {
    id: root
    property var contentColors: Appearance.launcherContent
    property real uiScale: 1
    readonly property QtObject fontSizes: Appearance.font.sizesFor(QsWindow.window)
    property LauncherSearchResult entry
    property string query
    property bool isSeparator: entry?.isSeparator ?? false
    property bool entryShown: isSeparator || (entry?.shown ?? true)
    property string itemType: entry?.type ?? Translation.tr("App")
    property string itemName: entry?.name ?? ""
    property var iconType: entry?.iconType
    property string iconName: entry?.iconName ?? ""
    property var itemExecute: entry?.execute
    property var fontType: switch(entry?.fontType) {
        case LauncherSearchResult.FontType.Monospace:
            return "monospace"
        case LauncherSearchResult.FontType.Normal:
            return "main"
        default:
            return "main"
    }
    property string itemClickActionName: entry?.verb ?? "Open"
    property string bigText: entry?.iconType === LauncherSearchResult.IconType.Text ? entry?.iconName ?? "" : ""
    property string materialSymbol: entry.iconType === LauncherSearchResult.IconType.Material ? entry?.iconName ?? "" : ""
    property string cliphistRawString: entry?.rawValue ?? ""
    
    visible: root.entryShown
    enabled: !root.isSeparator
    focusPolicy: root.isSeparator ? Qt.NoFocus : Qt.StrongFocus
    property real horizontalMargin: 10 * uiScale
    property real buttonHorizontalPadding: 10 * uiScale
    property real buttonVerticalPadding: 6 * uiScale
    property bool keyboardDown: false
    property bool keyboardSelected: false
    property var dismiss: () => { GlobalStates.overviewOpen = false; }
    readonly property bool selected: root.hovered || root.focus || root.keyboardSelected

    implicitHeight: root.isSeparator ? separatorItem.implicitHeight : (rowLayout.implicitHeight + root.buttonVerticalPadding * 2)
    implicitWidth: root.isSeparator ? separatorItem.implicitWidth : (rowLayout.implicitWidth + root.buttonHorizontalPadding * 2)
    buttonRadius: root.isSeparator ? 0 : Appearance.rounding.normal * root.uiScale
    // A press that does not hover the row, as a touch does, paints the
    // ripple's own color, so the text keeps the fills it is held on.
    colBackground: root.isSeparator ? "transparent" :
        (root.down ? root.contentColors.colPrimaryContainerRipple :
        root.keyboardDown ? root.contentColors.colPrimaryContainerActive :
        (selected ? root.contentColors.colPrimaryContainer :
        ColorUtils.transparentize(root.contentColors.colPrimaryContainer, 1)))
    colBackgroundHover: root.isSeparator ? "transparent" : root.contentColors.colPrimaryContainer
    colRipple: root.isSeparator ? "transparent" : root.contentColors.colPrimaryContainerRipple
    // Held against the fills painted under it. The pointer on the row paints
    // the hover fill, which a pointer press spreads the ripple over; a key
    // pressed with the pointer elsewhere paints the pressed fill.
    property color colOnFill: root.down ? root.contentColors.colOnPrimaryContainerActive
        : (root.keyboardDown && !root.hovered) ? root.contentColors.colOnPrimaryContainerPressed
        : root.contentColors.colOnPrimaryContainer
    property color colForeground: selected ? colOnFill
        : root.down ? root.contentColors.m3onSurfaceOnRipple
        : root.keyboardDown ? root.contentColors.m3onSurfacePressed : root.contentColors.m3onSurface
    // The copied entry's check disc and its glyph, held on the fills the
    // text is held on; off a picked or pressed row the disc keeps the accent.
    property color colCheck: root.down ? root.contentColors.colPrimaryOnContainerActive
        : (root.keyboardDown && !root.hovered) ? root.contentColors.colPrimaryOnContainerPressed
        : root.selected ? root.contentColors.colPrimaryOnContainer : root.contentColors.colPrimary
    property color colOnCheck: root.down ? root.contentColors.colOnPrimaryOnContainerActive
        : (root.keyboardDown && !root.hovered) ? root.contentColors.colOnPrimaryOnContainerPressed
        : root.selected ? root.contentColors.colOnPrimaryOnContainer : root.contentColors.m3onPrimary

    // Separator divider line
    Item {
        id: separatorItem
        visible: root.isSeparator
        anchors.left: parent.left
        anchors.right: parent.right
        implicitHeight: 13 * root.uiScale

        Rectangle {
            anchors.centerIn: parent
            width: parent.width - 40 * root.uiScale
            height: root.uiScale
            color: root.contentColors.colOutlineVariant
        }
    }

    // The match letters lie on the same fill as the title. A picked row
    // shows its name without them, so they are held only on the fills a row
    // that is not picked paints: the panel, the ripple's color under a
    // press, and the pressed fill under a key pressed on it.
    readonly property color colHighlight: root.selected ? root.contentColors.colPrimaryInk
        : root.down ? root.contentColors.colPrimaryInkOnRipple
        : root.keyboardDown ? root.contentColors.colPrimaryInkPressed : root.contentColors.colPrimaryInk
    readonly property string highlightPrefix: `<u><font color="${root.colHighlight}">`
    readonly property string highlightSuffix: `</font></u>`
    // Note that this highlighting is independent from the search
    // It's close, but does not accurately represent how the fuzzy algorithm works
    function highlightContent(content, query) {
        if (!query || query.length === 0 || content == query || fontType === "monospace")
            return StringUtils.escapeHtml(content);

        let contentLower = content.toLowerCase();
        let queryLower = query.toLowerCase();

        let result = "";
        let lastIndex = 0;
        let qIndex = 0;

        for (let i = 0; i < content.length && qIndex < query.length; i++) {
            if (contentLower[i] === queryLower[qIndex]) {
                // Add non-highlighted part (escaped)
                if (i > lastIndex)
                    result += StringUtils.escapeHtml(content.slice(lastIndex, i));
                // Add highlighted character (escaped)
                result += root.highlightPrefix + StringUtils.escapeHtml(content[i]) + root.highlightSuffix;
                lastIndex = i + 1;
                qIndex++;
            }
        }
        // Add the rest of the string (escaped)
        if (lastIndex < content.length)
            result += StringUtils.escapeHtml(content.slice(lastIndex));

        return result;
    }
    property string displayContent: highlightContent(root.itemName, root.query)

    property list<string> urls: {
        if (!root.itemName) return [];
        // Regular expression to match URLs
        const urlRegex = /https?:\/\/[^\s<>"{}|\\^`[\]]+/gi;
        const matches = root.itemName?.match(urlRegex)
            ?.filter(url => !url.includes("…")) // Elided = invalid
        return matches ? matches : [];
    }
    
    PointingHandInteraction {}

    background {
        anchors.fill: root
        anchors.leftMargin: root.horizontalMargin
        anchors.rightMargin: root.horizontalMargin
    }

    onClicked: {
        const execute = root.itemExecute;
        root.dismiss();
        if (execute) execute();
    }
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Delete && event.modifiers === Qt.ShiftModifier) {
            const deleteAction = root.entry.actions.find(action => action.name == Translation.tr("Delete"));

            if (deleteAction) {
                deleteAction.execute()
            }
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.keyboardDown = true
            root.clicked()
            event.accepted = true;
        }
    }
    Keys.onReleased: (event) => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.keyboardDown = false
            event.accepted = true;
        }
    }

    RowLayout {
        id: rowLayout
        visible: !root.isSeparator
        spacing: iconLoader.sourceComponent === null ? 0 : 10 * root.uiScale
        anchors.fill: parent
        anchors.leftMargin: root.horizontalMargin + root.buttonHorizontalPadding
        anchors.rightMargin: root.horizontalMargin + root.buttonHorizontalPadding

        // Icon
        Loader {
            id: iconLoader
            active: true
            sourceComponent: switch(root.iconType) {
                case LauncherSearchResult.IconType.Material:
                    return materialSymbolComponent
                case LauncherSearchResult.IconType.Text:
                    return bigTextComponent
                case LauncherSearchResult.IconType.System:
                    return iconImageComponent
                case LauncherSearchResult.IconType.None:
                    return null
                default:
                    return null
            }
        }

        Component {
            id: iconImageComponent
            IconImage {
                source: Quickshell.iconPath(root.iconName, "image-missing")
                width: 35 * root.uiScale
                height: 35 * root.uiScale
            }
        }

        Component {
            id: materialSymbolComponent
            MaterialSymbol {
                text: root.materialSymbol
                iconSize: 30 * root.uiScale
                color: root.colForeground
            }
        }

        Component {
            id: bigTextComponent
            StyledText {
                text: root.bigText
                font.pixelSize: root.fontSizes.larger * root.uiScale
                color: root.colForeground
            }
        }

        // Main text
        ColumnLayout {
            id: contentColumn
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 0
            StyledText {
                font.pixelSize: root.fontSizes.smaller * root.uiScale
                color: root.selected ? root.colOnFill
                    : root.down ? root.contentColors.colSubtextOnRipple
                    : root.keyboardDown ? root.contentColors.colSubtextPressed : root.contentColors.colSubtextRead
                visible: root.itemType && root.itemType != Translation.tr("App")
                text: root.itemType
            }
            RowLayout {
                Loader { // Checkmark for copied clipboard entry
                    visible: itemName == Quickshell.clipboardText && root.cliphistRawString
                    active: itemName == Quickshell.clipboardText && root.cliphistRawString
                    sourceComponent: Rectangle {
                        implicitWidth: activeText.implicitHeight
                        implicitHeight: activeText.implicitHeight
                        radius: Appearance.rounding.full
                        color: root.colCheck
                        MaterialSymbol {
                            id: activeText
                            anchors.centerIn: parent
                            text: "check"
                            font.pixelSize: root.fontSizes.normal * root.uiScale
                            color: root.colOnCheck
                        }
                    }
                }
                Repeater { // Favicons for links
                    model: root.query == root.itemName ? [] : root.urls
                    Favicon {
                        required property var modelData
                        size: parent.height
                        url: modelData
                    }
                }
                StyledText { // Item name/content
                    Layout.fillWidth: true
                    id: nameText
                    textFormat: Text.StyledText // RichText also works, but StyledText ensures elide work
                    font.pixelSize: root.fontSizes.small * root.uiScale
                    font.family: Appearance.font.family[root.fontType]
                    color: root.colForeground
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: root.selected ? StringUtils.escapeHtml(root.itemName) : root.displayContent
                }
            }
            Loader { // Clipboard image preview
                active: root.cliphistRawString && Cliphist.entryIsImage(root.cliphistRawString)
                sourceComponent: CliphistImage {
                    Layout.fillWidth: true
                    entry: root.cliphistRawString
                    maxWidth: contentColumn.width
                    maxHeight: 140 * root.uiScale
                }
            }
        }

        // Action text
        StyledText {
            Layout.fillWidth: false
            visible: root.selected
            id: clickAction
            font.pixelSize: root.fontSizes.normal * root.uiScale
            color: root.colOnFill
            horizontalAlignment: Text.AlignRight
            text: root.itemClickActionName
        }

        RowLayout {
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: root.buttonVerticalPadding
            Layout.bottomMargin: -root.buttonVerticalPadding // Why is this necessary? Good question.
            spacing: 4 * root.uiScale
            Repeater {
                model: (root.entry.actions ?? []).slice(0, 4)
                delegate: RippleButton {
                    id: actionButton
                    required property var modelData
                    property var iconType: modelData.iconType
                    property string iconName: modelData.iconName ?? ""
                    implicitHeight: 34 * root.uiScale
                    implicitWidth: 34 * root.uiScale

                    colBackgroundHover: root.contentColors.colActionHover
                    colRipple: root.contentColors.colActionRipple

                    contentItem: Item {
                        id: actionContentItem
                        anchors.centerIn: parent
                        Loader {
                            anchors.centerIn: parent
                            active: actionButton.iconType === LauncherSearchResult.IconType.Material || actionButton.iconName === ""
                            sourceComponent: MaterialSymbol {
                                text: actionButton.iconName || "video_settings"
                                font.pixelSize: root.fontSizes.hugeass * root.uiScale
                                color: actionButton.down ? root.contentColors.colOnActionActive :
                                    (actionButton.hovered ? root.contentColors.colOnActionHover : root.colForeground)
                            }
                        }
                        Loader {
                            anchors.centerIn: parent
                            active: actionButton.iconType === LauncherSearchResult.IconType.System && actionButton.iconName !== ""
                            sourceComponent: IconImage {
                                source: Quickshell.iconPath(actionButton.iconName)
                                implicitSize: 20 * root.uiScale
                            }
                        }
                    }

                    onClicked: modelData.execute()

                    StyledToolTip {
                        text: modelData.name
                    }
                }
            }
        }

    }
}
