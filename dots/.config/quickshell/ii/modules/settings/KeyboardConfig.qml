import QtQuick
import QtQuick.Layouts
import qs.modules.common.widgets
import qs.modules.settings.keyboard

ContentPage {
    property alias editorOpen: keybinds.editorOpen
    forceWidth: true

    // Layouts above the shortcut editor, sharing this page's one scroll area —
    // the editor as a page of its own would nest a flickable inside this one.
    LayoutsSection {}
    InputSourcesSection {}
    KeybindsSection { id: keybinds }
}
