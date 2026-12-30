pragma ComponentBehavior: Bound
import QtQuick
import qs

// Light on the notch's edge (shaders/rim.frag). Give it a colour and an energy; it does the rest:
// a new colour sweeps in from the leading side, the same colour just glows up or down, and while
// the shape itself is moving the edge catches a little neutral light. Nothing is drawn at rest
// with energy 0, so an idle notch stays plain black. NotchRimSoft.qml stands in for the shader when
// the software renderer is on.
Item {
    id: root

    required property real islandX
    required property real islandY
    required property real islandWidth
    required property real islandHeight
    required property var bend           // {sin, cos} of the ear/corner arcs, same as NotchShape

    property color tint: Theme.text
    property real energy: 0              // 0..1 at rest
    property real charge: 1              // lit part of the rim, from the frame towards the middle
    property real pulse: 1               // follows a blinking dot, when there is one
    property real speed: 0               // px/s of the moving edge
    property real gain: 1                // user setting (Config.notch.glow)

    readonly property real level: eB.value                  // for tests
    readonly property bool lit: gain > 0 && (eA.value > 0.004 || eB.value > 0.004 || shine.value > 0.01)

    // ---------------------------------------------------------- colour hand-over
    property color _a: Theme.text          // plain values, not bindings: the rim keeps its colour
    property color _b: Theme.text          // while it fades, after `tint` has already moved on
    onTintChanged: Qt.callLater(root._retint)
    onEnergyChanged: Qt.callLater(root._retint)
    onGainChanged: Qt.callLater(root._retint)
    function _retint() {
        if (root.gain <= 0) {
            eA.target = 0; eA.snap();
            eB.target = 0; eB.snap();
            sweep.target = 1; sweep.snap();
            return;
        }
        const same = Qt.colorEqual(root.tint, root._b);
        if (root.energy > 0 && !same) {
            // the front starts from what is on screen now
            if (sweep.value > 0.5) { root._a = root._b; eA.value = eB.value; }
            eA.target = eA.value; eA.snap();
            root._b = root.tint;
            eB.target = root.energy; eB.snap();
            sweep.value = 0; sweep.velocity = 0; sweep.target = 0; sweep.target = 1;
            return;
        }
        if (root.energy > 0 && eB.value < 0.02 && sweep.settled) {
            // coming on from dark: also a sweep, from nothing
            eA.target = 0; eA.snap();
            eB.target = root.energy; eB.snap();
            sweep.value = 0; sweep.velocity = 0; sweep.target = 0; sweep.target = 1;
            return;
        }
        eB.target = root.energy;
        if (root.energy === 0) eA.target = 0;
    }
    Spring { id: sweep; target: 1; omega: 7.5; damping: 1; kick: 0.9; epsilon: 0.004 }
    Spring { id: eA; target: 0; omega: 13; damping: 1; kick: 0; epsilon: 0.004 }
    Spring { id: eB; target: 0; omega: 13; damping: 1; kick: 0; epsilon: 0.004 }
    Spring { id: chargeSpring; target: root.charge; omega: 11; damping: 1; kick: 0.2; epsilon: 0.002; onTargetChanged: if (root.gain <= 0) snap() }
    // low-passed so the light swells with the motion instead of switching on
    Spring { id: shine; target: Theme.reducedMotion || Theme.software || root.gain <= 0 ? 0 : Math.min(1, Math.max(0, root.speed - 40) / 900); omega: 26; damping: 1; kick: 0; epsilon: 0.01 }

    Loader {
        anchors.fill: parent
        active: !Theme.software
        sourceComponent: Item {
            ShaderEffect {
                readonly property real pad: 26
                x: Math.floor(root.islandX - Theme.earRadius - pad)
                y: root.islandY
                width: Math.ceil(root.islandWidth + 2 * (Theme.earRadius + pad))
                height: Math.ceil(root.islandHeight + pad)
                visible: root.lit
                blending: true
                fragmentShader: Qt.resolvedUrl("shaders/rim-4.qsb")

                readonly property vector2d size: Qt.vector2d(width, height)
                readonly property vector4d box: Qt.vector4d(root.islandX - x, root.islandWidth, root.islandHeight, Theme.frame)
                readonly property vector4d radii: Qt.vector4d(Theme.earRadius, Math.min(Theme.bottomRadius, root.islandWidth / 2), root.bend.sin, root.bend.cos)
                readonly property color tintA: root._a
                readonly property color tintB: root._b
                readonly property real breath: 0.62 + 0.38 * root.pulse
                readonly property real energyA: eA.value * root.gain
                readonly property real energyB: eB.value * breath * root.gain
                readonly property real sweep: root.sweepRef.value
                readonly property real glint: Math.sin(Math.PI * Math.max(0, Math.min(1, root.sweepRef.value))) * Math.min(1, eB.value * 1.4) * root.gain
                readonly property real charge: chargeSpring.value
                readonly property real motion: shine.value * Math.min(1, root.gain)
                readonly property real spill: 1
            }
        }
    }
    // no shaders: the same light drawn as plain shapes, the colour crossing over with the sweep
    Loader {
        anchors.fill: parent
        active: Theme.software
        sourceComponent: NotchRimSoft {
            readonly property real over: Math.max(0, Math.min(1, root.sweepRef.value * 1.5))
            visible: energy > 0.01
            y: root.islandY
            islandX: root.islandX
            islandWidth: root.islandWidth
            islandHeight: root.islandHeight
            bend: root.bend
            tint: Qt.rgba(root._a.r + (root._b.r - root._a.r) * over, root._a.g + (root._b.g - root._a.g) * over,
                          root._a.b + (root._b.b - root._a.b) * over, 1)
            energy: (eA.value + (eB.value - eA.value) * over) * root.gain
            charge: chargeSpring.value
        }
    }
    readonly property QtObject sweepRef: sweep
}
