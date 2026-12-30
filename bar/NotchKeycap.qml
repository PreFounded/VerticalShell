import QtQuick
import qs

// Outlined key hint ("Tab", "↵") for the Notch Drop card.
Rectangle {
    id: cap
    property string label: ""
    implicitWidth: Math.max(18, capText.implicitWidth + 10)
    implicitHeight: 17
    radius: 5
    color: "transparent"
    border.width: 1
    border.color: Qt.rgba(1, 1, 1, 0.18)
    Text {
        id: capText
        anchors.centerIn: parent
        text: cap.label
        color: Theme.textDim
        font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.Medium }
    }
}
