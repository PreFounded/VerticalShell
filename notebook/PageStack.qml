pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// The block of pages under one side of the spread, seen as thin slices of page edge peeking out
// past the outer edge and the bottom. Thickness follows how many days lie on that side, so the
// book looks fuller toward wherever most of your days are. The slices start at the page's own
// tone and fall away into the board's shade the deeper they sit (only a whisper of alternation
// between sheets), so the block reads as thickness, not as a light frame drawn round the page.
// Sits exactly under its page, same size.
Item {
    id: root
    property int count: 0               // days on this side of the current one
    property real side: 1               // +1 slices step out to the right, -1 to the left
    readonly property real want: 2 + (count <= 0 ? 0 : Math.min(6, 1 + Math.log(count + 1) / Math.LN2 * 1.4))
    readonly property color edge: Qt.tint(Theme.bookPaperEdge, Qt.rgba(WallPalette.a.r, WallPalette.a.g, WallPalette.a.b, 0.06))

    Spring { id: layers; target: root.want; omega: 11; damping: 0.85; kick: 0.2 }

    Repeater {
        model: 8
        Rectangle {
            id: sheet
            required property int index
            readonly property real a: Math.max(0, Math.min(1, layers.value - index))
            z: -index
            x: root.side * (index + 1) * 1.6 * a
            y: (index + 1) * 1.0 * a
            width: root.width
            height: root.height
            radius: 2
            // nearest sheet ~ the paper's tone, each deeper one a step darker; odd sheets 4% off
            color: Qt.darker(root.edge, 1.5 + sheet.index * 0.13 + (sheet.index % 2) * 0.05)
            opacity: a
            visible: a > 0.01
        }
    }
}
