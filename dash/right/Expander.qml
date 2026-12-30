pragma ComponentBehavior: Bound
import QtQuick
import qs

// Inline list under a tile or slider. Its height rides a spring and everything below or above it
// moves with that one edge; while `moving`, the pocket's shape follows the content 1:1
// (Pocket.qml, `drivesSize`) instead of chasing it. The rows come into focus as the edge
// uncovers them and lose focus before it closes over them.
Item {
    id: root
    property bool open: false
    property string title: ""
    property string note: ""            // right side of the header (e.g. "Scanning…")
    default property alias rows: col.data

    readonly property real fullHeight: col.implicitHeight + 12
    readonly property bool moving: !h.settled
    // 0 closed .. 1 open: a layout can use it to grow this item's spacing along with it
    readonly property real openness: Math.max(0, Math.min(1, h.value / Math.max(1, fullHeight)))

    implicitHeight: Math.max(0, h.value)
    visible: open || h.value > 0.05
    clip: true

    Spring { id: h; target: root.open ? root.fullHeight : 0; omega: Theme.springSize; damping: 1; kick: 0.3; epsilon: 0.05 }
    Spring { id: focus_; target: root.open && root.openness > 0.2 ? 1 : 0; omega: 18; damping: 1; kick: 0.3; retract: true; closeOmega: 38; epsilon: 0.002 }

    Rectangle {
        width: parent.width
        height: parent.height
        radius: Math.min(18, height / 2)
        color: Qt.rgba(1, 1, 1, 0.05)
    }
    Column {
        id: col
        readonly property real soft: Theme.defocus(focus_.value)
        x: 6; y: 6
        width: parent.width - 12
        spacing: 0
        opacity: Theme.emerge(focus_.value)
        layer.enabled: soft > 0.01 && root.visible
        layer.effect: Defocus { amount: col.soft }
        Item {
            width: parent.width
            height: root.title.length ? 26 : 0
            visible: root.title.length > 0
            Text {
                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                text: root.title
                color: Theme.textDim
                font { family: Theme.font; pixelSize: 11; weight: Font.DemiBold }
            }
            Text {
                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                text: root.note
                color: Theme.textDim
                font { family: Theme.font; pixelSize: 11 }
            }
        }
    }
}
