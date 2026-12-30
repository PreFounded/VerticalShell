pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs

// Right of the notch: how much of the waking day (06:30 to 22:00) is gone.
// Pure minimal capsule (no text); asleep window shows a calm moon glyph.
Chip {
    id: root
    interactive: false
    padding: 8
    spacing: 0

    function parseHm(s, fallback) {
        const m = /^(\d{1,2}):(\d{2})$/.exec(String(s ?? "").trim());
        if (!m) return fallback;
        const h = parseInt(m[1], 10), mn = parseInt(m[2], 10);
        return (h >= 0 && h < 24 && mn >= 0 && mn < 60) ? h * 60 + mn : fallback;
    }
    readonly property int startMin: parseHm(Config.theme.dayStart, 6 * 60 + 30)
    readonly property int endMin: parseHm(Config.theme.dayEnd, 22 * 60)
    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property int nowMin: clock.date.getHours() * 60 + clock.date.getMinutes()
    readonly property bool awake: nowMin >= startMin && nowMin < endMin
    readonly property real progress: Math.max(0, Math.min(1, (nowMin - startMin) / (endMin - startMin)))
    readonly property int leftMin: Math.max(0, endMin - nowMin)
    // last 90 minutes: warm up the colour as a nudge
    readonly property color fill: leftMin <= 90 ? Theme.orange : Theme.accent

    Item {
        anchors.verticalCenter: parent?.verticalCenter
        visible: root.awake
        implicitWidth: 68
        implicitHeight: 6
        Rectangle {
            anchors.fill: parent
            radius: 3
            color: Qt.rgba(1, 1, 1, 0.13)
        }
        Rectangle {
            id: fillBar
            height: parent.height
            radius: 3
            width: Math.max(height, parent.width * root.progress)
            color: root.fill
            Behavior on width { enabled: root.barShown; Anim { duration: Theme.durSpatial; easing.bezierCurve: Theme.curveEmphasizedDecel } }
        }
    }

    MaterialSymbol {
        visible: !root.awake
        anchors.verticalCenter: parent?.verticalCenter
        text: "bedtime"
        fill: 1
        iconSize: 15
        color: Theme.sleep
    }
}
