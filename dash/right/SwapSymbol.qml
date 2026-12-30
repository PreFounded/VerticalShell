pragma ComponentBehavior: Bound
import QtQuick
import qs

// MaterialSymbol whose glyph changes the way SF Symbols replace: the old one shrinks out of
// focus while the new one springs up in its place. A change of `fill` alone (same glyph turning
// on or off) gives a small bounce. Nothing runs, and no layer exists, at rest.
Item {
    id: root
    property string text: ""
    property real iconSize: 16
    property real fill: 0
    property color color: Theme.text

    property string _now: ""
    property string _was: ""
    property bool _ready: false
    readonly property real _t: swap.value

    implicitWidth: now.implicitWidth
    implicitHeight: now.implicitHeight

    Component.onCompleted: { _now = text; _ready = true }
    onTextChanged: {
        if (!_ready) return;
        if (Theme.reducedMotion) { _now = text; return; }
        if (text === _now) return;
        _was = _now;
        _now = text;
        swap.value = 0; swap.velocity = 0;
        swap.target = 0; swap.target = 1;
    }
    onFillChanged: if (_ready) bounce()
    function bounce() {
        if (Theme.reducedMotion || swap.value < 0.9) return;    // already swapping
        pop.velocity = 5;
        pop.settled = false;
    }

    Spring {
        id: swap
        target: 1
        omega: Theme.glideOmega
        damping: 0.62
        kick: 0.3
        epsilon: 0.002
        onSettledChanged: if (settled) root._was = ""
    }
    Spring { id: pop; target: 1; omega: Theme.pressOmega; damping: 0.45; epsilon: 0.002 }

    MaterialSymbol {
        id: was
        readonly property real soft: Theme.defocus(1 - root._t)
        anchors.centerIn: parent
        visible: root._was !== "" && opacity > 0.01
        text: root._was
        iconSize: root.iconSize
        fill: now.fill
        color: root.color
        scale: 1 - 0.45 * Math.min(1, root._t)
        opacity: Math.max(0, 1 - root._t * 1.8)
        layer.enabled: visible && opacity > 0.01 && soft > 0.01
        layer.effect: Defocus { amount: was.soft * 0.6 }
    }
    MaterialSymbol {
        id: now
        readonly property real soft: Theme.defocus(root._t)
        anchors.centerIn: parent
        text: root._now
        iconSize: root.iconSize
        fill: root.fill
        color: root.color
        scale: (0.5 + 0.5 * root._t) * pop.value
        opacity: Theme.emerge(root._t)
        layer.enabled: visible && opacity > 0.01 && soft > 0.01
        layer.effect: Defocus { amount: now.soft * 0.6 }
        Behavior on fill { Anim { duration: Theme.durSmall } }
    }
}
