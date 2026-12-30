import QtQuick
import qs

Text {
    anchors.verticalCenter: parent?.verticalCenter
    color: Theme.text
    font.family: Theme.font
    font.pixelSize: Theme.fontSize
    font.weight: Font.Medium
    font.features: { "tnum": 1 }
    renderType: Text.NativeRendering
}
