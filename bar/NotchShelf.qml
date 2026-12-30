pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.dash.right

// The music shelf in the notch: covers in a row, the one in front flat and large, the others turned
// towards it. Name under it, where it comes from on the left, the music's volume on the right.
//   arrows / Tab / scroll flip     Enter plays, Shift+Enter lines it up next     Space pauses
//   up / down (or Shift+scroll) set the music's volume     typing searches     Esc closes
// Playing the one in front hands it over: its cover shrinks to where the song's pill puts it.
// The software renderer can't turn a picture in space: there the others are narrower instead, and
// they darken rather than turn transparent (the notch is black, so it looks the same).
Item {
    id: root

    property bool active: false
    property real reveal: 0             // words and the other covers
    property real leaving: 1            // 1 = the notch is a shelf, 0 = it has become a pill
    property point pillCover: Qt.point(0, 0)    // where the pill's cover sits, from this item's top middle

    property real liveW: implicitWidth  // the notch right now: everything rides on its moving edges
    property real liveH: implicitHeight
    property real pillReveal: 0         // the pill has taken over once this is up

    implicitWidth: 600
    implicitHeight: 154

    readonly property real spread: Math.max(0, Math.min(1, liveW / implicitWidth))
    readonly property real rise: Math.max(0.15, Math.min(1, (liveH - 62) / 92))     // room for the covers
    readonly property real cy: 104 - 46 * rise                                      // their feet stay put
    readonly property real edge: Math.max(0, implicitWidth - liveW) / 2
    readonly property real big: 92
    readonly property real small: 62
    readonly property int slots: 11

    readonly property real pillWait: pillComes ? Math.max(0, Math.min(1, (0.97 - pillReveal) / 0.2)) : 0
    property bool pillComes: false      // a pill for the picked song is on its way
    property bool taken: false          // a song was picked, its cover is on its way to the pill
    function focusField() { keys.forceActiveFocus() }

    // ------------------------------------------------------------ the row
    Spring { id: row; target: MusicShelf.pos; omega: 19; damping: 0.8; kick: 0.2; epsilon: 0.002 }
    Spring { id: seat; omega: 26; damping: 0.4 }
    property int _detent: 0
    function tick() {
        const d = Math.round(row.value);
        if (d === _detent) return;
        _detent = d;
        if (!root.active) return;
        if (!Theme.reducedMotion) { seat.target = 0; seat.value = 1; seat.velocity = 0; seat.settled = false; }
        Sfx.nb("shelf_tick", 4, { vol: 0.5, gap: 28, cat: "shelf", group: "shelf" });
    }
    Connections { target: row; function onValueChanged() { root.tick() } }
    onActiveChanged: if (active) { taken = false; row.snap(); _detent = Math.round(row.value); note.text = ""; focusField(); }
    Component.onCompleted: { row.snap(); _detent = Math.round(row.value); if (active) focusField(); }
    Connections {
        target: MusicShelf
        function onPicked() { root.taken = true; Sfx.nb("shelf_pick", 0, { vol: 0.6, group: "shelf" }); }
        function onLinedUp() { note.text = "Plays next"; noteTimer.restart(); }
        function onStepped() { note.text = ""; }
    }
    function mod(a, m) { return m > 0 ? ((a % m) + m) % m : 0 }

    // the light of the cover in front, for the notch's edge; a fast flick doesn't repaint it each time
    property string _lightId: MusicShelf.selId
    readonly property string _wanted: MusicShelf.selId
    on_WantedChanged: lightTimer.restart()
    Timer { id: lightTimer; interval: 70; onTriggered: if (root.active) root._lightId = root._wanted }
    readonly property string lightArt: Music.byId[_lightId]?.art ?? ""

    Item {
        id: keys
        focus: true
        Keys.onPressed: e => {
            const mods = e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);
            if (!MusicShelf.open) {
                // still typing while the launcher comes up
                if (MusicShelf.handover && !mods && e.text >= " ") MusicShelf.search(e.text);
                e.accepted = true;
                return;
            }
            switch (e.key) {
            case Qt.Key_Left: case Qt.Key_Backtab: MusicShelf.step(-1); break;
            case Qt.Key_Right: case Qt.Key_Tab: MusicShelf.step(1); break;
            case Qt.Key_PageUp: MusicShelf.goTo(MusicShelf.pos - 5); break;
            case Qt.Key_PageDown: MusicShelf.goTo(MusicShelf.pos + 5); break;
            case Qt.Key_Home: MusicShelf.goTo(Math.round(MusicShelf.pos / Math.max(1, MusicShelf.n)) * MusicShelf.n); break;
            case Qt.Key_Up: Music.stepVolume(1); break;
            case Qt.Key_Down: Music.stepVolume(-1); break;
            case Qt.Key_Space: Music.toggle(); break;
            case Qt.Key_Return: case Qt.Key_Enter:
                if (e.modifiers & Qt.ShiftModifier) MusicShelf.lineUp(); else MusicShelf.commit();
                break;
            case Qt.Key_Escape: MusicShelf.hide(); break;
            default:
                if (mods || !(e.text > " ")) return;
                MusicShelf.search(e.text === "\\" ? "" : e.text);
            }
            e.accepted = true;
        }
    }

    WheelHandler {
        property real acc: 0
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: e => {
            const d = e.angleDelta.y !== 0 ? e.angleDelta.y : e.angleDelta.x;
            if (acc * d < 0) acc = 0;
            acc += d;
            while (Math.abs(acc) >= 120) {
                const up = acc > 0;
                if (e.modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) Music.stepVolume(up ? 1 : -1);
                else MusicShelf.step(up ? -1 : 1);
                acc -= up ? 120 : -120;
            }
        }
    }

    MouseArea { anchors.fill: parent }  // the shelf's own black is not "outside"

    // ------------------------------------------------------------ covers
    Repeater {
        // Each place keeps the same song while the row moves (places are taken modulo `slots`), so
        // only the farthest one, already out of sight, ever loads a new cover.
        model: Math.min(root.slots, MusicShelf.n)
        delegate: Item {
            id: slot
            required property int index
            readonly property int count: Math.min(root.slots, MusicShelf.n)
            readonly property int k: {
                const near = Math.round(row.value);
                return near + root.mod(index - near + Math.floor(count / 2), count) - Math.floor(count / 2);
            }
            readonly property string sid: MusicShelf.order[root.mod(k, MusicShelf.n)] ?? ""
            readonly property var song: Music.byId[sid] ?? null
            readonly property real off: k - row.value
            readonly property real a: Math.abs(off)
            readonly property real near: Math.min(1, a)
            readonly property real ease: near * near * (3 - 2 * near)
            readonly property bool front: k === MusicShelf.pos
            readonly property bool now: sid !== "" && sid === Music.state.id

            // the one that was picked travels to its place in the pill
            readonly property real go: root.taken && front ? 1 - root.leaving : 0
            readonly property real side: root.big - (root.big - root.small) * ease - Math.max(0, a - 1) * 3
            readonly property real shift: (off < 0 ? -1 : 1) * (a < 1 ? 80 * ease : 80 + (a - 1) * 54) * root.spread

            width: root.big + 4
            height: width
            x: root.width / 2 + shift + (root.pillCover.x - shift) * go - width / 2
            y: (root.taken && front ? 58 + (root.pillCover.y - 58) * go : root.cy) - height / 2
            z: 20 - a
            visible: opacity > 0.005
            readonly property real seen: root.taken && front ? Math.min(1, root.leaving * 6 + root.pillWait)
                : Math.max(0, Math.min(1, 1.22 - a * 0.27)) * Theme.emerge(Math.max(0, Math.min(1, root.reveal * 1.5 - a * 0.12)))
            readonly property bool solid: Theme.software && !(root.taken && front)
            opacity: solid ? (seen > 0.005 ? 1 : 0) : seen
            scale: (root.taken && front ? side + (22 - side) * go : side * root.rise) / root.big * (1 + 0.03 * seat.value * (1 - near)) * (1 - 0.04 * press.value)
            transform: Theme.software ? narrow : turn
            Rotation {
                id: turn
                origin { x: slot.width / 2; y: slot.height / 2 }
                axis { x: 0; y: 1; z: 0 }
                angle: (slot.off < 0 ? 46 : -46) * slot.ease * (1 - slot.go)
            }
            Scale { id: narrow; origin.x: slot.width / 2; xScale: 1 - 0.28 * slot.ease * (1 - slot.go) }
            // turned edges stay smooth: drawn flat first, with a clear margin round it
            layer.enabled: visible && near > 0.002 && !Theme.software
            layer.smooth: true

            Spring { id: press; target: tap.pressed ? 1 : 0; omega: 30; damping: 0.7 }
            Item {
                anchors { fill: parent; margins: 2 }
                RoundImage {
                    id: pic
                    anchors.fill: parent
                    radius: 13 + 9 * slot.go
                    color: "#1c1c1e"
                    source: (slot.song?.art ?? "") !== "" ? "file://" + slot.song.art : ""
                    sourceSize: Theme.software ? Qt.size(128, 128) : Qt.size(192, 192)
                }
                MaterialSymbol {
                    anchors.centerIn: parent
                    visible: pic.status !== Image.Ready
                    text: "music_note"; iconSize: 34; color: Theme.textDim
                }
                Rectangle {
                    // on black a square shade is the same, and leaves no bright pixels at the round corners
                    anchors { fill: parent; margins: slot.solid ? -1 : 0 }
                    radius: slot.solid ? 0 : pic.radius
                    color: "black"
                    opacity: slot.solid ? 1 - slot.seen * (1 - 0.38 * slot.ease) : 0.38 * slot.ease
                }
                // the current song says whether it plays
                Rectangle {
                    anchors.fill: parent
                    radius: pic.radius
                    color: Qt.rgba(0, 0, 0, 0.5)
                    opacity: slot.now && !Music.playing ? 1 - slot.near : 0
                    visible: opacity > 0.01
                    MaterialSymbol { anchors.centerIn: parent; text: "pause"; fill: 1; iconSize: 34; color: Theme.text }
                }
            }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            TapHandler {
                id: tap
                onTapped: if (slot.front) MusicShelf.commit(); else MusicShelf.goTo(slot.k)
            }
        }
    }

    // ------------------------------------------------------------ words
    Item {
        id: words
        anchors.fill: parent
        opacity: Theme.emerge(root.reveal)

        MorphText {
            id: title
            anchors.horizontalCenter: parent.horizontalCenter
            y: 111
            alignment: Text.AlignHCenter
            maxWidth: 330
            text: MusicShelf.song?.title ?? ""
            color: MusicShelf.selId === Music.state.id ? Theme.accent : Theme.text
            font { family: Theme.font; pixelSize: Theme.textTitle; weight: Font.DemiBold }
        }
        MorphText {
            id: artist
            anchors.horizontalCenter: parent.horizontalCenter
            y: 130
            alignment: Text.AlignHCenter
            maxWidth: 330
            text: MusicShelf.song?.artist ?? ""
            color: Theme.textDim
            font { family: Theme.font; pixelSize: Theme.textSub }
        }

        // left: where this one comes from
        MorphText {
            id: note
            visible: text !== ""
            x: root.edge + 24
            y: artist.y
            maxWidth: 110
            text: ""
            color: Theme.accent
            font: artist.font
        }
        Timer { id: noteTimer; interval: 1400; onTriggered: note.text = "" }
        MorphText {
            visible: note.text === ""
            x: root.edge + 24
            y: artist.y
            maxWidth: 110
            text: MusicShelf.section
            color: Theme.textDim
            font: artist.font
        }

        // right: the music's own volume
        Row {
            anchors { right: parent.right; rightMargin: root.edge + 24 }
            y: artist.y
            height: artist.implicitHeight
            spacing: 7
            MaterialSymbol {
                anchors.verticalCenter: parent.verticalCenter
                text: Music.volume <= 0.001 ? "music_off" : "music_note"
                fill: 1; iconSize: 14; color: Theme.textDim
            }
            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: 58; height: 4
                Rectangle { anchors.fill: parent; radius: 2; color: Qt.rgba(1, 1, 1, 0.16) }
                Rectangle {
                    height: parent.height; radius: 2
                    width: Music.volume <= 0.001 ? 0 : Math.max(height, parent.width * level.value)
                    color: Theme.text
                    Spring { id: level; target: Music.volume; omega: 24; damping: 0.85; epsilon: 0.002 }
                }
            }
        }
    }
}
