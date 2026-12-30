pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services

// A list of NotifCards with the motion done once, for the popups and the inbox. The model is
// Notifs groups (one card per app; a group that gains a notification updates in place):
//  - enter: comes into focus in place with a small scale settle while the others glide down to
//    make room (when slideIn; off while the pocket is itself opening, so a first popup just
//    materialises with the pocket instead of moving twice)
//  - exit (delayRemove, Caelestia pattern): the gap closes at once (others glide up) while the
//    card sinks out of focus where it was; clearing the lot goes top to bottom in a quick
//    cascade; a card already swiped away only closes its
//    gap; with retractLast the last card stays put and leaves with the pocket
//  - nonAnimHeight: the final height (sum of cards' target heights), for sizing the pocket
//    with no lag; heldHeight keeps a clipped list tall until exiting cards are gone
ListView {
    id: list

    property bool popup: false
    property bool paused: false
    property bool slideIn: true
    property bool retractLast: false
    readonly property real gap: 8
    // neighbours: a bezier fitted to the critically damped resize spring (omega 17, kick 0.3)
    // over 350ms, so they travel with the pocket's own edge
    readonly property var glide: [0.17, 0.45, 0.35, 1, 1, 1]
    readonly property int glideDur: Theme.reducedMotion ? 90 : 350

    property real nonAnimHeight: 0
    property int exiting: 0
    property real held: 0
    readonly property real heldHeight: exiting > 0 ? Math.max(held, nonAnimHeight) : nonAnimHeight

    function recalc() {
        let h = 0;
        for (let i = 0; i < count; i++) {
            const it = itemAtIndex(i);
            if (it) h += it.nonAnimHeight;
        }
        nonAnimHeight = h > 0 ? h - gap : 0;
    }
    onCountChanged: Qt.callLater(recalc)

    spacing: 0
    boundsBehavior: Flickable.StopAtBounds

    delegate: Item {
        id: wrapper
        required property var modelData
        width: list.width
        property bool holding: false
        property int cascade: 0      // latched before the exit runs: a bound duration would restart its pause
        // the gap lives under each card, so a leaving card takes its gap with it
        readonly property real nonAnimHeight: card.targetHeight + list.gap
        implicitHeight: card.height + list.gap
        onNonAnimHeightChanged: Qt.callLater(list.recalc)
        Component.onCompleted: Qt.callLater(list.recalc)
        Component.onDestruction: {
            if (wrapper.holding) list.exiting = Math.max(0, list.exiting - 1);   // never leave it held
            Qt.callLater(list.recalc);
        }

        NotifCard {
            id: card
            width: parent.width
            g: wrapper.modelData
            popup: list.popup
            paused: list.paused
        }

        ListView.onAdd: if (list.slideIn) { wrapper.z = 1; card.appear(); }
        ListView.onRemove: {
            if (list.retractLast && list.count === 0 && !card.flung) {
                retractAnim.start();
            } else if (!card.flung) {
                wrapper.cascade = list.count === 0 ? Math.max(0, Math.min(90, wrapper.y * 0.25)) : 0;
                exitAnim.start();
            }
            Qt.callLater(list.recalc);
        }

        // loses focus and sinks where it is
        SequentialAnimation {
            id: exitAnim
            // recalc is deferred (callLater), so nonAnimHeight is still the pre-removal height here
            ScriptAction { script: { if (list.exiting === 0) list.held = list.nonAnimHeight; list.exiting++; wrapper.holding = true; } }
            PropertyAction { target: wrapper; property: "ListView.delayRemove"; value: true }
            PropertyAction { target: wrapper; property: "enabled"; value: false }
            PropertyAction { target: wrapper; property: "z"; value: 1 }
            PauseAnimation { duration: wrapper.cascade }
            PropertyAction { target: card; property: "leaving"; value: true }
            PauseAnimation { duration: Theme.reducedMotion ? 30 : 230 }
            // count down before releasing: the delegate (and this animation) can die on release
            ScriptAction { script: { wrapper.holding = false; list.exiting = Math.max(0, list.exiting - 1); } }
            PropertyAction { target: wrapper; property: "ListView.delayRemove"; value: false }
        }
        // stays where it is while the pocket retracts over it
        SequentialAnimation {
            id: retractAnim
            PropertyAction { target: wrapper; property: "ListView.delayRemove"; value: true }
            PropertyAction { target: wrapper; property: "enabled"; value: false }
            PauseAnimation { duration: 480 }
            PropertyAction { target: wrapper; property: "ListView.delayRemove"; value: false }
        }
    }

    displaced: Transition {
        Anim { property: "y"; duration: list.glideDur; easing.bezierCurve: list.glide }
    }
    // a group that gets a new notification moves to the top: glide there like a displacement
    move: Transition {
        Anim { property: "y"; duration: list.glideDur; easing.bezierCurve: list.glide }
    }
}
