import QtQuick
import qs
import qs.services

// A soft filled pill. `primary` fills it with the wallpaper accent (dark text on top); otherwise a
// faint white wash. No outline. Press sinks it a touch on a spring; disabled fades it and ignores
// clicks. `quiet` drops the fill entirely (a text action, e.g. Bypass).
Item {
    id: b

    property string text: ""
    property bool primary: false
    property color tint: WallPalette.a   // the primary fill; the Board passes amber during a takeover
    property string fontFamily: Theme.font
    property bool quiet: false
    property real size: 24           // label pixel size; the pill scales from it
    signal clicked()

    implicitWidth: label.implicitWidth + (quiet ? size * 0.8 : size * 1.9)
    implicitHeight: Math.round(size * 2.3)
    opacity: enabled ? 1 : 0.32

    Spring { id: press; target: area.pressed ? 0.95 : 1; omega: 22; damping: 0.6; kick: 0.2 }
    Spring { id: hov; target: area.containsMouse && b.enabled ? 1 : 0; omega: 18; damping: 1; kick: 0.3 }

    Rectangle {
        anchors.fill: parent
        scale: press.value
        radius: height / 2
        visible: !b.quiet || hov.value > 0.01
        color: b.primary ? b.tint
             : b.quiet ? Qt.rgba(1, 1, 1, 0.06 * hov.value)
             : Qt.rgba(1, 1, 1, 0.08 + 0.06 * hov.value)
    }

    Text {
        id: label
        anchors.centerIn: parent
        scale: press.value
        text: b.text
        color: b.primary ? Theme.bg : b.quiet ? Qt.rgba(1, 1, 1, 0.45 + 0.5 * hov.value) : Theme.text
        font { family: b.fontFamily; pixelSize: b.size; weight: b.primary ? Font.DemiBold : Font.Medium }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: b.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: b.clicked()
    }
}
