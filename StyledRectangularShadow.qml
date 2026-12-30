import QtQuick
import QtQuick.Effects

Item {
    id: root
    required property var target
    property bool cached: true
    anchors.fill: target

    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: RectangularShadow {
            anchors.fill: parent
            radius: root.target.radius
            blur: 18
            offset: Qt.vector2d(0, 2)
            spread: 1
            color: Qt.rgba(0, 0, 0, 0.55)
            cached: root.cached
        }
    }
}
