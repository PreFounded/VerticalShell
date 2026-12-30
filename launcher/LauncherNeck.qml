pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs
import qs.services

// Liquid metaball bridge between the top notch and the descending launcher pill.
// Uses SDF ShaderEffect on GPU, and a smooth concave-Bezier ShapePath hourglass in softwareRenderer
// so software-rendered setups get a real curved liquid pinch (never a straight-sided T-stick) at 0 MiB GPU.
Item {
    id: root

    required property real screenW
    required property real notchX
    required property real notchY
    required property real notchW
    required property real notchH

    required property real pillX
    required property real pillY
    required property real pillW
    required property real pillH

    property real notchRadius: Theme.bottomRadius
    property real pillRadius: 26
    property real blendK: 0
    property real glowAmt: 0
    property color glowColor: WallPalette.a

    readonly property real canvasW: Math.min(screenW, Math.max(notchW, pillW) + blendK * 2 + 48)
    readonly property real _top: Math.max(0, Math.min(notchY + notchH, pillY) - Math.max(notchRadius, blendK) - 16)
    readonly property real _bot: Math.min(pillY + pillH + 16, Math.max(notchY + notchH, pillY) + Math.max(pillRadius, blendK) + 20)

    x: Math.round((screenW - canvasW) * 0.5)
    y: Math.floor(_top)
    width: Math.max(1, canvasW)
    height: Math.max(1, Math.ceil(_bot - _top))
    visible: blendK > 0.25

    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software && root.blendK > 0.25
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            fragmentShader: Qt.resolvedUrl("shaders/neck-2.qsb")
            blending: true

            property vector2d size: Qt.vector2d(width, height)
            property vector4d notchRect: Qt.vector4d(
                root.notchX - root.x,
                root.notchY - root.y,
                root.notchW,
                root.notchH
            )
            property vector4d pillRect: Qt.vector4d(
                root.pillX - root.x,
                root.pillY - root.y,
                root.pillW,
                root.pillH
            )
            property color glowColor: root.glowColor
            property real notchRadius: root.notchRadius
            property real pillRadius: root.pillRadius
            property real blendK: root.blendK
            property real glowAmt: root.glowAmt
        }
    }

    // Software-renderer liquid hourglass: single ShapePath with concave Bezier flanks
    // that flare cleanly into the notch and pill and pinch smoothly to a thin waist as t -> 0.
    Shape {
        id: softNeck
        anchors.fill: parent
        visible: GraphicsInfo.api === GraphicsInfo.Software && root.blendK > 0.25
        preferredRendererType: Shape.CurveRenderer

        readonly property real t: Math.max(0, Math.min(1, root.blendK / 36))
        readonly property real cx: root.width * 0.5
        readonly property real yTop: Math.max(0, root.notchY + root.notchH - 6 - root.y)
        readonly property real yBot: Math.max(yTop + 2, root.pillY + 8 - root.y)
        readonly property real yMid: (yTop + yBot) * 0.5
        // Wide flared shoulders matching notch & pill, pinching inward at the waist
        readonly property real topHalf: Math.min(root.notchW * 0.44, 62) * (0.45 + 0.55 * t)
        readonly property real botHalf: Math.min(root.pillW * 0.44, 56) * (0.45 + 0.55 * t)
        readonly property real waistHalf: Math.max(1.5, Math.min(topHalf, botHalf) * 0.42 * t * t)

        ShapePath {
            fillColor: Theme.bg
            strokeColor: "transparent"
            strokeWidth: -1
            startX: softNeck.cx - softNeck.topHalf
            startY: softNeck.yTop
            PathLine { x: softNeck.cx + softNeck.topHalf; y: softNeck.yTop }
            // Right concave liquid curve pinching through waistHalf
            PathQuad {
                x: softNeck.cx + softNeck.botHalf
                y: softNeck.yBot
                controlX: softNeck.cx + softNeck.waistHalf
                controlY: softNeck.yMid
            }
            PathLine { x: softNeck.cx - softNeck.botHalf; y: softNeck.yBot }
            // Left concave liquid curve pinching through waistHalf
            PathQuad {
                x: softNeck.cx - softNeck.topHalf
                y: softNeck.yTop
                controlX: softNeck.cx - softNeck.waistHalf
                controlY: softNeck.yMid
            }
        }
    }
}
