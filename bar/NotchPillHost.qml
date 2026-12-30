pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// Live-activity pill inside the notch, sized to its content, clickable to act or dismiss.
// Two layers: when one activity replaces another while the pill is up, the old content loses
// focus and leaves while the new one comes into focus. Both ride the notch's moving edges, so
// symbol and label slide apart as the island grows, like the phone's.
Item {
    id: root

    required property string mode
    required property var current       // NotchEvents.current: { kind, key, info, serial }
    required property real pillReveal
    required property real liveW       // the island's width right now

    readonly property NotchActivity front: flipped ? slotB : slotA
    readonly property real inset: 17
    readonly property real pillW: 2 * Math.round(Math.max(170, Math.min(460, front.implicitWidth + 2 * inset)) / 2) + (lifted ? 8 : 0)
    // the sung line stays for a whole song, so it is shallower and clicks go through it
    readonly property bool quiet: current.kind === "lyrics"
    readonly property real pillH: Theme.frame + (quiet ? 24 : 30)
    readonly property bool lifted: hover.hovered && mode === "swell" && !press.pressed
    readonly property string kind: current.kind
    readonly property real pulse: front.pulse

    signal clicked()

    anchors.fill: parent
    visible: pillReveal > 0.01

    // ---------------------------------------------------------- hand-over
    property bool flipped: false
    onCurrentChanged: {
        const c = current;
        if (c.kind === "") return;
        if (c.key === front.key) { front.info = c.info; return; }
        const showing = pillReveal > 0.05 && front.kind !== "";
        if (showing) {
            flipped = !flipped;                 // `front` is the other layer from here on
            side.target = flipped ? 1 : 0;
        }
        const slot = flipped ? slotB : slotA;
        slot.info = c.info;
        slot.kind = c.kind;
        slot.key = c.key;
        slot.arrive();
    }
    Spring { id: side; target: 0; omega: 15; damping: 1; kick: 0.45; epsilon: 0.004 }

    HoverHandler { id: hover; enabled: root.mode === "swell" && !root.quiet }
    // under the activity: its own buttons (pause) take their clicks first
    MouseArea {
        id: press
        anchors.fill: parent
        anchors.topMargin: Theme.frame
        enabled: root.mode === "swell" && !root.quiet
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton || mouse.button === Qt.MiddleButton) {
                if (root.kind === "chrono") Chrono.toggleTuck();
                return;
            }
            root.clicked();
        }
    }
    Press { id: sink; down: press.pressed; depth: 0.04 }

    component Slot: NotchActivity {
        id: slot
        property string key: ""
        property real turn: 1            // 1 = this layer's activity is current
        readonly property real seen: Math.min(root.pillReveal, turn)
        readonly property real soft: Theme.defocus(seen)
        live: turn > 0.5
        interactive: root.mode === "swell" && live
        // Narrower than its content: first the black between the groups gives way, then the
        // whole row shrinks. The two groups never run into each other.
        readonly property real inner: Math.max(20, root.liveW - 2 * root.inset)
        readonly property real least: implicitWidth - gap + Math.min(gap, 14)
        readonly property real fit: Math.min(1, inner / Math.max(1, least))
        width: Math.max(inner, least)
        x: (root.width - width) / 2
        height: root.pillH - Theme.frame
        y: (Theme.frame + root.height - height) / 2
        opacity: Theme.emerge(seen)
        scale: (0.9 + 0.1 * seen) * fit * sink.value
        visible: opacity > 0.01 && kind !== ""
        layer.enabled: soft > 0.01 && visible
        layer.effect: Defocus { amount: slot.soft }
    }
    // the old one is mostly gone before the new one is readable, so they never pile up
    function leaving(t) { return Math.max(0, 1 - t * 2.2) }
    function coming(t) { return Math.max(0, Math.min(1, (t - 0.22) / 0.78)) }
    Slot { id: slotA; turn: root.flipped ? root.leaving(side.value) : root.coming(1 - side.value) }
    Slot { id: slotB; turn: root.flipped ? root.coming(side.value) : root.leaving(1 - side.value) }
}
