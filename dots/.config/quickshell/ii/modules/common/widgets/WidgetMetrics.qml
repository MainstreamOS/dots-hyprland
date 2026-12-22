pragma Singleton
import QtQuick
import Quickshell
import qs.modules.common

Singleton {
    id: root

    TextMetrics {
        id: normalTextMetrics
        font.family: Appearance?.font.family.main ?? ""
        font.pixelSize: Appearance?.font.pixelSize.normal ?? 16
        text: "Abc"
    }

    readonly property real normalTextHeight: normalTextMetrics.height
    readonly property real normalTextRatio: {
        const px = Appearance?.font.pixelSize.normal ?? 16;
        return px > 0 && normalTextMetrics.height > 0 ? (normalTextMetrics.height / px) : 1.3;
    }

    function textHeightFor(pixelSize) {
        const basePx = Appearance?.font.pixelSize.normal ?? 16;
        if (pixelSize === basePx)
            return normalTextHeight;
        return Math.ceil(pixelSize * normalTextRatio);
    }
}
