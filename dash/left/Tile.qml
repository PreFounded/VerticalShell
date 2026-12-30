import QtQuick
import qs

// Widget tile: soft glass rounded rect, same family as the controls pocket tiles.
// Children go in `body`, which is inset by `pad`. Set implicitHeight from the consumer.
Rectangle {
    id: root
    property real pad: 14
    default property alias content: body.data
    readonly property real innerWidth: width - pad * 2

    color: Qt.rgba(1, 1, 1, 0.07)
    radius: 20

    Item {
        id: body
        anchors { fill: parent; margins: root.pad }
    }
}
