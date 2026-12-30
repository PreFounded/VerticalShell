pragma ComponentBehavior: Bound
import QtQuick
import qs

// The leading symbol of a notch activity. It arrives with a small bounce (or rings, for alerts)
// and, when the state flips in place, the old symbol shrinks away under the new one.
Item {
    id: root
    property string icon: ""
    property color color: Theme.text
    property real size: 18
    property string effect: "bounce"      // bounce | wiggle
    implicitWidth: size
    implicitHeight: size

    property string _now: ""
    property string _old: ""
    Component.onCompleted: { _now = icon; }
    onIconChanged: {
        if (icon === _now) return;
        _old = _now;
        _now = icon;
        if (_old !== "") play();
    }
    function play() {
        if (Theme.reducedMotion) return;
        pop.value = 0.35; pop.velocity = 0; pop.settled = false;
        if (effect === "wiggle") { ring.value = 0; ring.velocity = 620; ring.settled = false; }
    }
    Spring { id: pop; target: 1; omega: 17; damping: 0.48; epsilon: 0.002; onSettledChanged: if (settled) root._old = "" }
    Spring { id: ring; target: 0; omega: 27; damping: 0.13; epsilon: 0.15 }

    MaterialSymbol {
        anchors.centerIn: parent
        visible: root._old !== ""
        text: root._old; fill: 1; iconSize: root.size; color: root.color
        opacity: Math.max(0, 1 - (pop.value - 0.35) * 3.2)
        scale: Math.max(0.3, 1.2 - pop.value * 0.8)
    }
    MaterialSymbol {
        anchors.centerIn: parent
        text: root._now; fill: 1; iconSize: root.size; color: root.color
        transformOrigin: Item.Top
        rotation: ring.value
        scale: pop.value
        opacity: Math.min(1, (pop.value - 0.3) * 3)
        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
    }
}
