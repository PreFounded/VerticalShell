import QtQuick
import qs

// A small rounded chip for the Notch Drop card (icon, label, optional keycap). `t` 0..1 drives
// its staggered slide-in.
Item {
    id: chip
    property real t: 1
    property string icon: ""
    property string label: ""
    property color fg: Theme.textDim
    property color bg: Qt.rgba(1, 1, 1, 0.06)
    property string key: ""
    implicitWidth: chipContent.implicitWidth + 20
    implicitHeight: 26
    opacity: t
    transform: Translate { y: (1 - chip.t) * 6 }
    Behavior on implicitWidth { NumberAnimation { duration: Theme.durSmall; easing.type: Easing.OutCubic } }
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: chip.bg
        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
    }
    Row {
        id: chipContent
        anchors.centerIn: parent
        spacing: 6
        MaterialSymbol {
            anchors.verticalCenter: parent.verticalCenter
            visible: chip.icon !== ""
            text: chip.icon
            iconSize: 14
            color: chip.fg
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: chip.label
            color: chip.fg
            font { family: Theme.font; pixelSize: 12; weight: Font.Medium; features: { "tnum": 1 } }
        }
        NotchKeycap {
            anchors.verticalCenter: parent.verticalCenter
            visible: chip.key !== ""
            label: chip.key
        }
    }
}
