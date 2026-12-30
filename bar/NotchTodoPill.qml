pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// Notch Drop pill: content of the notch after Enter (Bar.qml, mode "todoPill"). The item's title
// with a pulsing accent dot while haven POSTs, a tick that pops in on success, amber with the
// pending count on failure (Bar makes the pill clickable then: it reopens the card).
Row {
    id: pill
    spacing: 9

    Connections {
        target: TodoDrop
        function onTicked() { tickPop.value = 0.25; tickPop.velocity = 0; tickPop.settled = false; }
    }
    Spring { id: tickPop; target: 1; omega: 15; damping: 0.42 }   // the one small bounce

    Item {
        width: 18; height: 18
        anchors.verticalCenter: parent.verticalCenter
        Rectangle {
            id: busyDot
            anchors.centerIn: parent
            width: 8; height: 8; radius: 4
            color: Theme.accent
            visible: TodoDrop.phase === "busy"
            SequentialAnimation on scale {
                running: busyDot.visible && TodoDrop.busy
                loops: Animation.Infinite
                NumberAnimation { from: 0.7; to: 1.25; duration: 380; easing.type: Easing.InOutSine }
                NumberAnimation { from: 1.25; to: 0.7; duration: 380; easing.type: Easing.InOutSine }
            }
        }
        Rectangle {
            anchors.centerIn: parent
            width: 18; height: 18; radius: 9
            color: Theme.accent
            visible: TodoDrop.phase === "ok"
            scale: tickPop.value
            MaterialSymbol {
                anchors.centerIn: parent
                text: "check"; iconSize: 14; fill: 1
                color: "#000000"
                font.weight: Font.Bold
            }
        }
        MaterialSymbol {
            anchors.centerIn: parent
            visible: TodoDrop.phase === "fail"
            text: "cloud_off"; iconSize: 17; fill: 1
            color: Theme.orange
        }
    }
    Text {
        anchors.verticalCenter: parent.verticalCenter
        text: TodoDrop.pillTitle
        width: Math.min(implicitWidth, 250)
        elide: Text.ElideRight
        color: TodoDrop.phase === "fail" ? Theme.orange : Theme.text
        font { family: Theme.font; pixelSize: 13; weight: Font.Medium }
        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
    }
    Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: TodoDrop.phase === "fail"
        text: TodoDrop.pending + " waiting"
        color: Qt.rgba(1, 0.62, 0.04, 0.7)
        font { family: Theme.font; pixelSize: 12; weight: Font.Medium; features: { "tnum": 1 } }
    }
}
