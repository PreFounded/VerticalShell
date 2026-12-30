pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// Phase progress as one soft segment per item: done segments fill with the accent from the left,
// each on its own spring, so ticking a row visibly lands one step. No track outline, no numbers
// (the caller shows "2/6" next to the phase name).
Item {
    id: p

    property int total: 0
    property int done: 0
    property real gap: 10

    implicitHeight: 10
    visible: total > 0

    Repeater {
        model: Math.max(0, p.total)

        Item {
            id: seg
            required property int index
            readonly property real w: (p.width - p.gap * (p.total - 1)) / Math.max(1, p.total)
            x: index * (w + p.gap)
            width: w
            height: p.height

            Spring { id: s; target: seg.index < p.done ? 1 : 0; omega: 14; damping: 0.8; kick: 0.3 }

            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.09)
            }
            Rectangle {
                width: Math.max(0, Math.min(1, s.value)) * parent.width
                height: parent.height
                radius: height / 2
                color: WallPalette.a
                visible: s.value > 0.005
            }
        }
    }
}
