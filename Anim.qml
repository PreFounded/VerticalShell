import QtQuick

// The one animation VerticalShell uses: Material standard curve, 400ms. Override curve/duration per use.
NumberAnimation {
    duration: Theme.durNormal
    easing.type: Easing.BezierSpline
    easing.bezierCurve: Theme.curveStandard
}
