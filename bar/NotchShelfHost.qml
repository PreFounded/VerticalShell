pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import "notch.js" as Notch

// Music shelf host: keeps NotchShelf at its fixed size on the notch's lower edge and only builds it
// while it is up. When a song is picked, the notch turns from shelf into that song's pill and the
// cover goes along (`leaving` follows the notch's height).
Item {
    id: root
    anchors.fill: parent

    required property string mode
    required property real shelfReveal
    required property bool alive
    required property real pillH
    required property real pillReveal

    readonly property real shelfW: 600
    readonly property real shelfH: Theme.frame + 154

    function focusField() { shelf.item?.focusField(); }

    // the light on the notch's edge: the cover in front
    ColorQuantizer {
        id: colors
        depth: 3; rescaleSize: 48
        source: (shelf.item?.lightArt ?? "") !== "" ? "file://" + shelf.item.lightArt : ""
    }
    readonly property color tint: {
        const v = Notch.vivid(colors.colors);
        return v ? Qt.rgba(v.r, v.g, v.b, 1) : WallPalette.a;
    }

    Item {
        id: layer_
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: root.shelfW
        height: root.shelfH
        visible: root.alive

        Loader {
            id: shelf
            active: root.alive
            y: Theme.frame
            sourceComponent: NotchShelf {
                active: root.mode === "shelf"
                reveal: root.shelfReveal
                liveW: root.width
                liveH: root.height - Theme.frame
                pillReveal: root.pillReveal
                pillComes: root.mode === "swell"
                leaving: Math.max(0, Math.min(1, (root.height - root.pillH) / Math.max(1, root.shelfH - root.pillH)))
                // the pill's cover rides the notch's live left edge: its inset (NotchPillHost) and half its size in
                pillCover: Qt.point(-root.width / 2 + 17 + 11, 154 - (root.height - Theme.frame) / 2)
            }
        }
    }
}
