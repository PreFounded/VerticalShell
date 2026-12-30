import QtQuick

// One morning in the clean dawn's row (DawnClean.qml), by its history char:
//   o on time: green disc     l late: grey disc     m missed: hollow ring
//   L / M a freeze saved it: a small snowflake      r rest day: a short dash
// `lift` (0..1) warms and brightens it for a moment (the press ripple, the landing).
Item {
    id: dot

    property string ch: "o"
    property real d: 12
    property real lift: 0

    readonly property color green: "#30D158"
    width: dot.d * 2
    height: dot.d * 2

    Rectangle {
        visible: dot.ch === "o" || dot.ch === "l"
        anchors.centerIn: parent
        width: dot.d; height: dot.d; radius: dot.d / 2
        color: dot.ch === "o" ? Qt.tint(dot.green, Qt.rgba(1, 0.95, 0.8, 0.55 * dot.lift))
                              : Qt.rgba(1, 1, 1, 0.30 + 0.3 * dot.lift)
    }
    Rectangle {
        visible: dot.ch === "m"
        anchors.centerIn: parent
        width: dot.d - 1; height: dot.d - 1; radius: width / 2
        color: "transparent"
        border.width: 1.5
        border.color: Qt.rgba(1, 1, 1, 0.26 + 0.3 * dot.lift)
    }
    Loader {
        active: dot.ch === "L" || dot.ch === "M"
        anchors.centerIn: parent
        sourceComponent: DawnFlake {
            size: dot.d + 4
            color: dot.ch === "L" ? Qt.rgba(0.66, 0.86, 1, 0.95) : Qt.rgba(0.66, 0.86, 1, 0.6)
        }
    }
    Rectangle {
        visible: dot.ch === "r"
        anchors.centerIn: parent
        width: dot.d * 0.6; height: 2; radius: 1
        color: Qt.rgba(1, 1, 1, 0.28)
    }
}
