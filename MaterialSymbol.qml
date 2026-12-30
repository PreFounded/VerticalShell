import QtQuick

// Material Symbols glyph. `fill` 0..1 switches outlined -> filled.
Text {
    property real iconSize: 16
    property real fill: 0
    renderType: Text.NativeRendering
    color: Theme.text
    font {
        family: Theme.iconFont
        pixelSize: iconSize
        hintingPreference: Font.PreferNoHinting
        variableAxes: { "FILL": fill, "opsz": iconSize }
    }
}
