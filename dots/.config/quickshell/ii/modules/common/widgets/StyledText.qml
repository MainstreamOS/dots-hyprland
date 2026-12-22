import qs.modules.common
import QtQuick
import Quickshell

Text {
    id: root
    // The size its window draws at, for the bar and the Island; 1 everywhere else.
    property real uiScale: QsWindow.window?.uiScale ?? 1
    readonly property QtObject fontSizes: Appearance.font.sizesFor(QsWindow.window)

    // Sidebars opt into native glyphs without changing ordinary interface text.
    // Large display text still rasterizes at its final size, as before.
    renderType: (QsWindow.window?.nativeTextRendering ?? false) || font.pixelSize > 40
        ? Text.NativeRendering : Text.QtRendering
    verticalAlignment: Text.AlignVCenter
    property bool shouldUseNumberFont: /^\d+$/.test(root.text)
    property var defaultFont: shouldUseNumberFont ? Appearance.font.family.numbers : Appearance.font.family.main
    
    font {
        hintingPreference: Font.PreferDefaultHinting
        family: defaultFont
        pixelSize: (root.fontSizes?.small ?? 15) * root.uiScale
        variableAxes: shouldUseNumberFont ? ({}) : Appearance.font.variableAxes.main
    }
    color: Appearance?.m3colors.m3onBackground ?? "black"
    linkColor: Appearance?.m3colors.m3primary
}
