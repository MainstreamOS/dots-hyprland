import QtQuick
import qs.modules.common

NumberAnimation {
    alwaysRunToEnd: true
    duration: Appearance?.animation.clickBounce.duration ?? 400
    easing.type: Appearance?.animation.clickBounce.type ?? Easing.BezierSpline
    easing.bezierCurve: Appearance?.animation.clickBounce.bezierCurve ?? [0.38, 1.21, 0.22, 1.00, 1, 1]
}
