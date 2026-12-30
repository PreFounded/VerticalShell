import QtQuick
import qs
import qs.services

// One hardcover board (shaders/board.frag): book cloth, rounded outer corners, wallpaper sheen
// on the edges, hinge groove by the spine. Falls back to a flat rounded board in software mode.
Item {
    id: root
    property color base: Qt.rgba(0.05, 0.05, 0.06, 1)
    property color tint: WallPalette.a
    property real radius: 12
    property real spineSide: -1        // -1 spine on the left edge, +1 on the right
    property real sheen: 1
    property real groove: 1
    property real seed: 0

    Rectangle {
        anchors.fill: parent
        visible: GraphicsInfo.api === GraphicsInfo.Software
        color: root.base
        radius: root.radius
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.08)
    }

    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            property color base: root.base
            property color tint: root.tint
            property real radius: root.radius
            property real spineSide: root.spineSide
            property real sheen: root.sheen
            property real groove: root.groove
            property real seed: root.seed
            readonly property vector2d size: Qt.vector2d(width, height)
            fragmentShader: Qt.resolvedUrl("shaders/board-2.qsb")
        }
    }
}
