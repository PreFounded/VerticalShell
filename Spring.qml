import QtQuick

// Damped spring: the motion primitive for every surface that grows out of the frame.
//  - damping < 1 swells a touch past the target and settles (liquid); 1 = no overshoot
//  - kick: a launch velocity (fraction of omega * distance) applied when it starts moving
//    toward a new target, so it leaves fast instead of easing in from rest
//  - interruptible: retargeting mid-flight keeps the current velocity when it already heads
//    the right way, so reversing a half-open pocket or notch turns around without a restart
// Defaults (omega 16.5, damping 0.78, kick 0.25) track Caelestia's open curve
// (expressive spatial [0.38, 1.21, 0.22, 1], 500ms): ~50% at 75ms, ~1.5% swell, settled ~320ms.
// Exact closed-form step, stable at any frame time.
//   Spring { id: s; target: open ? 1 : 0 }   ...   height: s.value * 300
FrameAnimation {
    id: s
    property real target: 0
    property real value: 0
    property real velocity: 0
    property real omega: Theme.springOmega
    property real damping: Theme.springOpenDamping
    property real kick: Theme.springKick
    // retract parameters, used while heading to a lower target when `retract` is on
    // (open/close springs: grows liquid, retracts straight into the edge)
    property bool retract: false
    property real closeOmega: Theme.springCloseOmega
    property real closeDamping: 1
    property real closeKick: Theme.springCloseKick
    property real epsilon: 0.01
    property real maxStep: 0.05        // s; longest frame it will follow. Lower: a stall pauses it instead of jumping
    property bool settled: true
    property bool _ready: false
    property bool _closing: false
    readonly property real _w: _closing ? closeOmega : omega
    readonly property real _z: _closing ? closeDamping : damping

    function snap() { value = target; velocity = 0; settled = true }

    function launch(from, to) {
        if (!_ready || Theme.reducedMotion) {
            target = to;
            value = to;
            velocity = 0;
            settled = true;
            return;
        }
        value = from;
        velocity = 0;
        if (target !== to) {
            target = to;
        } else {
            const d = target - value;
            _closing = retract && d < 0;
            if (Math.abs(d) < epsilon) {
                value = target; velocity = 0; settled = true; return;
            }
            velocity = (_closing ? closeKick : kick) * _w * d;
            settled = false;
        }
    }

    onTargetChanged: {
        if (!_ready || Theme.reducedMotion) { value = target; velocity = 0; settled = true; return; }
        const d = target - value;
        _closing = retract && d < 0;
        if (Math.abs(d) < epsilon && Math.abs(velocity) < epsilon * _w) {
            value = target; velocity = 0; settled = true; return;
        }
        // launch: at least `kick` speed toward the new target (keeps faster existing motion)
        const launch = (_closing ? closeKick : kick) * _w * d;
        if (velocity * d < launch * d) velocity = launch;
        settled = false;
    }
    Component.onCompleted: { value = target; _ready = true }

    running: !settled
    onTriggered: {
        const dt = Math.min(Math.max(frameTime, 0), maxStep) * Theme.motionTimeScale;
        if (dt <= 0) return;
        const w = _w;
        const z = Math.min(1, Math.max(0.05, _z));
        const x = value - target;
        const v = velocity;
        let nx, nv;
        if (z >= 0.999) {
            const e = Math.exp(-w * dt);
            const k = v + w * x;
            nx = (x + k * dt) * e;
            nv = (v - w * k * dt) * e;
        } else {
            const wd = w * Math.sqrt(1 - z * z);
            const e = Math.exp(-z * w * dt);
            const c = Math.cos(wd * dt), sn = Math.sin(wd * dt);
            nx = e * (x * c + (v + z * w * x) / wd * sn);
            nv = e * (v * c - (w * w * x + z * w * v) / wd * sn);
        }
        if (Math.abs(nx) < epsilon && Math.abs(nv) < epsilon * w) {
            value = target;
            velocity = 0;
            settled = true;
        } else {
            velocity = nv;
            value = target + nx;
        }
    }
}
