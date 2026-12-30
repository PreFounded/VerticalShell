import QtQuick
import QtQuick.Effects

// One Board card: a rounded surface with a soft shadow by day (none at night).
Rectangle {
    id: card
    property bool shadow: true
    radius: 46
    Loader {
        z: -1
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: RectangularShadow {
            anchors.fill: parent
            radius: card.radius
            blur: 34
            offset: Qt.vector2d(0, 6)
            color: Qt.rgba(0, 0, 0, 0.06)
            visible: card.shadow
            cached: true
        }
    }
}
