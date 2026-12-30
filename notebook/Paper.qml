import QtQuick
import qs
import qs.services

// One sheet of notebook paper (shaders/paper.frag): warm dark, grain, faint dot grid, gutter
// shading. Falls back to solid warm paper in software renderer mode.
Item {
    id: root
    property real gutter: 0            // +1 spine on the right, -1 on the left, 0 none
    property real grid: 24             // dot pitch px (0 = none)
    property real dotR: 1.1            // dot radius px
    property real grain: 1
    property real seed: 0
    property color paper: Theme.bookPaper
    property color dotColor: Theme.bookDot
    property color tint: WallPalette.a

    Rectangle {
        anchors.fill: parent
        visible: GraphicsInfo.api === GraphicsInfo.Software
        color: root.paper
    }

    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            property real gutter: root.gutter
            property real grid: root.grid
            property real dotR: root.dotR
            property real grain: root.grain
            property real seed: root.seed
            property color paper: root.paper
            property color dotColor: root.dotColor
            property color tint: root.tint
            readonly property vector2d size: Qt.vector2d(width, height)
            fragmentShader: Qt.resolvedUrl("shaders/paper-2.qsb")
        }
    }
}
