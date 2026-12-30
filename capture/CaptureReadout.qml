import QtQuick
import qs

// The selection's size, Shottr style: a small black chip that rides along with the cutout.
// It reads the cutout's spring values, so the numbers count through the motion instead of
// snapping. Tabular figures keep the chip from twitching while they roll.
Rectangle {
    id: chip
    property real selW: 0
    property real selH: 0

    width: row.implicitWidth + 18
    height: 26
    radius: 13
    color: Theme.bg

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5
        Text {
            text: Math.round(chip.selW)
            color: Theme.text
            font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
        Text {
            text: "×"
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
            anchors.verticalCenter: parent.verticalCenter
        }
        Text {
            text: Math.round(chip.selH)
            color: Theme.text
            font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
    }
}
