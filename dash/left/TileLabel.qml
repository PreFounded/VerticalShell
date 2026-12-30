import QtQuick
import qs

// Tile heading, Apple widget style: tinted glyph + tinted semibold name.
Row {
    id: root
    property string icon
    property string text
    property color tint: Theme.accent
    spacing: 5

    MaterialSymbol {
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        iconSize: 15
        fill: 1
        color: root.tint
    }
    Text {
        anchors.verticalCenter: parent.verticalCenter
        text: root.text
        color: root.tint
        font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
    }
}
