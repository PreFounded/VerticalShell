import QtQuick
import qs

// How a light on an edge behaves, without knowing the shape (NotchRim's rules, for EdgeLight):
// the light runs in along the edge and runs back out when it goes; a new colour sweeps in, the same colour only glows up or down, ping() runs one glint along the
// edge, speed (px/s of the moving edge) lets it catch a little neutral light.
// Feed `tint` plain colours: one that is itself animated would restart the sweep every frame.
Item {
    id: root
    visible: false

    property color tint: Theme.text
    property real energy: 0
    property real charge: 1
    property real speed: 0
    property bool runsOut: true          // false: it only fades when it goes, nothing travels
    readonly property real gain: Math.max(0, Math.min(1.5, Number(Config.notch.glow)))

    readonly property bool lit: gain > 0 && (eA.value > 0.004 || eB.value > 0.004 || shine.value > 0.01)
    readonly property color tintA: _a
    readonly property color tintB: _b
    readonly property real energyA: eA.value * gain
    readonly property real energyB: eB.value * gain
    readonly property real front: sweep.value
    readonly property real glint: Math.sin(Math.PI * Math.max(0, Math.min(1, sweep.value))) * Math.min(1, eB.value * 1.4) * gain
    readonly property real chargeNow: chargeSpring.value
    readonly property real motion: shine.value * Math.min(1, gain)

    property color _a: Theme.text
    property color _b: Theme.text
    onTintChanged: Qt.callLater(root._retint)
    onEnergyChanged: Qt.callLater(root._retint)
    onGainChanged: Qt.callLater(root._retint)
    Component.onCompleted: Qt.callLater(root._retint)

    property bool _out: false            // on its way back out
    function _run() { _out = false; sweep.omega = 5.5; sweep.value = 0; sweep.velocity = 0; sweep.target = 0; sweep.target = 1; }
    function ping() {
        if (gain <= 0 || energy <= 0 || Theme.reducedMotion) return;
        _a = _b;
        eA.target = eB.value; eA.snap();
        eB.target = energy;
        _run();
    }
    function _retint() {
        if (gain <= 0) {
            eA.target = 0; eA.snap(); eB.target = 0; eB.snap();
            sweep.target = 1; sweep.snap();
            return;
        }
        if (energy <= 0) {
            if (_out || eB.value < 0.02) return;
            if (Theme.reducedMotion || !runsOut) { eA.target = 0; eB.target = 0; return; }
            // back the way it came, quicker: the surface is already leaving
            _out = true;
            _a = _b;
            eA.target = 0; eA.snap();
            eB.target = eB.value; eB.snap();
            sweep.omega = 15;
            sweep.target = 0;
            return;
        }
        if (_out) {                      // called back halfway
            _out = false;
            _b = tint;
            eB.target = energy;
            sweep.omega = 5.5;
            sweep.target = 1;
            return;
        }
        const dark = eB.value < 0.02 && sweep.settled;
        if (dark || !Qt.colorEqual(tint, _b)) {
            if (dark) { eA.target = 0; eA.snap(); _a = tint; }
            else {
                if (sweep.value > 0.5) { _a = _b; eA.value = eB.value; }
                eA.target = eA.value; eA.snap();
            }
            _b = tint;
            eB.target = energy; eB.snap();
            _run();
            return;
        }
        eB.target = energy;
    }
    Spring {
        id: sweep
        target: 1; omega: 5.5; damping: 1; kick: 0.9; epsilon: 0.004
        onSettledChanged: {
            if (!settled || !root._out) return;
            root._out = false;
            eB.target = 0; eB.snap();
            target = 1; snap();
        }
    }
    Spring { id: eA; omega: 13; damping: 1; kick: 0; epsilon: 0.004 }
    Spring { id: eB; omega: 13; damping: 1; kick: 0; epsilon: 0.004 }
    Spring { id: chargeSpring; target: root.charge; omega: 11; damping: 1; kick: 0.2; epsilon: 0.002 }
    Spring { id: shine; target: Theme.reducedMotion || root.gain <= 0 ? 0 : Math.min(1, Math.max(0, root.speed - 40) / 900); omega: 26; damping: 1; kick: 0; epsilon: 0.01 }
}
