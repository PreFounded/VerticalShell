pragma ComponentBehavior: Bound
import QtQuick
import qs

// Small radio switch for the wide tiles (Wi-Fi / Bluetooth). The knob's two edges ride separate
// springs, the leading one quicker, so it stretches toward where it's going and gathers itself
// on arrival. Held down, it leans toward the side it's about to go to.
Item {
    id: root
    property bool checked: false
    signal toggled()
    implicitWidth: 34
    implicitHeight: 20

    readonly property real inset: 2
    readonly property real knob: height - inset * 2
    readonly property real lean: m.pressed ? 4 : 0

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: root.checked ? Theme.green : Qt.rgba(1, 1, 1, m.containsMouse ? 0.22 : 0.16)
        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
    }

    // edges measured from the left; lead is whichever edge faces the direction of travel
    Spring {
        id: le
        target: root.checked ? root.width - root.inset - root.knob - root.lean : root.inset
        omega: root.checked ? 19 : 32
        damping: root.checked ? 1 : 0.78
        epsilon: 0.02
    }
    Spring {
        id: re
        target: root.checked ? root.width - root.inset : root.inset + root.knob + root.lean
        omega: root.checked ? 32 : 19
        damping: root.checked ? 0.78 : 1
        epsilon: 0.02
    }
    Rectangle {
        y: root.inset
        x: le.value
        width: Math.max(root.knob, re.value - le.value)
        height: root.knob
        radius: height / 2
        color: "white"
    }
    MouseArea {
        id: m
        anchors.fill: parent
        anchors.margins: -6
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled()
    }
}
