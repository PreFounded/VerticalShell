pragma ComponentBehavior: Bound
import QtQuick
import qs

// Open notch content: media visualizer | workspaces (true centre) | day progress.
// Laid out at its final width (no reflow while the notch grows), rides down with the
// growing edge, and comes into focus over the second half of the shape.
Item {
    id: root

    required property real openW
    required property real reveal
    required property real progress

    readonly property real contentWidth: content.implicitWidth

    anchors.centerIn: parent
    anchors.verticalCenterOffset: Theme.frame / 2   // sit below the frame line
    width: root.openW - Theme.padding * 2
    height: Theme.islandHeight
    opacity: Theme.emerge(root.reveal)
    scale: 0.9 + 0.1 * root.progress
    visible: opacity > 0.01
    readonly property real soft: Theme.defocus(reveal)
    layer.enabled: soft > 0.01 && visible
    layer.effect: Defocus { amount: root.soft }

    Item {
        id: content
        anchors.fill: parent
        readonly property real sideBudget: Math.max(viz.implicitWidth, day.implicitWidth)
        implicitWidth: ws.implicitWidth + 2 * sideBudget + 2 * 18

        Item {
            id: leftZone
            implicitWidth: viz.implicitWidth
            anchors { left: parent.left; right: leftSep.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            height: parent.height
            Visualizer { id: viz; anchors.centerIn: parent }
        }

        Rectangle {
            id: leftSep
            width: 1
            height: 12
            radius: 0.5
            color: Theme.separator
            anchors { right: ws.left; rightMargin: 9; verticalCenter: parent.verticalCenter }
        }

        Workspaces { id: ws; anchors.centerIn: parent }

        Rectangle {
            id: rightSep
            width: 1
            height: 12
            radius: 0.5
            color: Theme.separator
            anchors { left: ws.right; leftMargin: 9; verticalCenter: parent.verticalCenter }
        }

        Item {
            id: rightZone
            implicitWidth: day.implicitWidth
            anchors { left: rightSep.right; leftMargin: 8; right: parent.right; verticalCenter: parent.verticalCenter }
            height: parent.height
            DayProgress { id: day; anchors.centerIn: parent }
        }
    }
}
