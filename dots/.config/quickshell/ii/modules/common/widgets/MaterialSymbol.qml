import qs.modules.common
import QtQuick
import Quickshell

Text {
    id: root
    property real uiScale: QsWindow.window?.uiScale ?? 1
    readonly property QtObject fontSizes: Appearance.font.sizesFor(QsWindow.window)
    property real iconSize: (fontSizes?.small ?? 16) * uiScale
    property real fill: 0
    property bool animateFill: true
    property real truncatedFill: Math.round(fill * 10) / 10 // Reduce memory consumption spikes from constant font remapping
    property real truncatedOpsz: Math.round(iconSize / 4) * 4
    verticalAlignment: Text.AlignVCenter
    color: Appearance?.m3colors.m3onBackground ?? "black"
    // These glyphs animate their own outline: FILL runs 0 to 1 on a click and opsz
    // changes with the icon size. Distance-field glyphs are cached by glyph
    // index, which a variable axis does not change, so the cache keeps serving
    // the outline it first rasterized and the fill animation tears while an
    // icon at an unusual size can be wrong sitting still. Rasterizing each
    // time costs nothing here and is always right. None of what makes native
    // rendering wrong for text applies: hinting is off just below.
    renderType: Text.NativeRendering
    font {
        hintingPreference: Font.PreferNoHinting
        family: Appearance?.font.family.iconMaterial ?? "Material Symbols Rounded"
        pixelSize: iconSize
        weight: Font.Normal + (Font.DemiBold - Font.Normal) * truncatedFill
        variableAxes: { 
            "FILL": truncatedFill,
            // "wght": font.weight,
            // "GRAD": 0,
            "opsz": truncatedOpsz,
        }
    }

    Behavior on fill {
        enabled: root.animateFill
        FastNumberAnimation {
            alwaysRunToEnd: false
        }
    }
}
