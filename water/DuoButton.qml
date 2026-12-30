import QtQuick
import qs

// Chunky pill button: a face sitting on a darker 4px "press" edge. Pressing sinks the face onto
// the edge (spring, no bounce), so it feels like a physical key. Used by the water overlay.
//   DuoButton { text: "Bypass"; onClicked: ... }
Item {
    id: b

    property string text: ""
    property color face: "#1CB0F6"
    property color edge: "#1480C2"
    property color label: "#FFFFFF"
    property real size: 18
    property bool active: true               // false: dimmed, clicks ignored
    signal clicked()

    readonly property real depth: 4
    implicitWidth: lab.implicitWidth + size * 2.6
    implicitHeight: Math.round(size * 2.7) + depth
    opacity: active ? 1 : 0.4

    Spring { id: press; target: mouse.pressed && b.active ? 1 : 0; omega: 34; damping: 1; kick: 0.6 }

    Rectangle {
        y: b.depth
        width: parent.width
        height: parent.height - b.depth
        radius: height / 2
        color: b.edge
    }
    Rectangle {
        y: b.depth * press.value
        width: parent.width
        height: parent.height - b.depth
        radius: height / 2
        color: mouse.containsMouse && b.active ? Qt.lighter(b.face, 1.07) : b.face

        Text {
            id: lab
            anchors.centerIn: parent
            text: b.text.toUpperCase()
            color: b.label
            font { family: Theme.font; pixelSize: b.size; weight: Font.Black; letterSpacing: 1.4 }
        }
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: b.active ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: if (b.active) b.clicked()
    }
}
