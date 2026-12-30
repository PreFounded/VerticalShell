pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs
import qs.services

// Tide: the bottom frame comes alive. While music plays, the black frame swells upward as a
// liquid surface (48 bands, stereo, bass in the middle) with a rim of light in the wallpaper's
// colours along its edge and a soft bloom above it. Drawn by one shader (shaders/tide.frag).
//
// Motion is physical, not raw cava: each band is a damped spring chasing its cava level
// (fast underdamped attack, slower release) AND the bands are coupled like a 1D water surface
// (each pulls on its neighbours), so a kick in the bass sends a ripple outward along the edge.
// The whole surface rises out of the frame on VerticalShell's open spring and sinks back on close.
//
// cava runs only while `active` and something plays. When it stops, the surface settles back
// into the frame, then the shader and the frame clock stop (visible: false, nothing ticking).
//
// Dev tool: `qs -c verticalshell ipc call desktop demo` feeds synthetic levels for 12 s instead of cava
// (no audio needed), for screenshots / motion review. It obeys the same power/visibility gate.
Item {
    id: root
    property bool active: false
    property real base: Theme.frame      // the surface rests on the frame's inner line
    property real reach: 170             // tallest swell above the frame, px
    readonly property bool playing: Mpris.players.values.some(p => p.isPlaying)
    readonly property bool demo: DesktopState.demo
    readonly property bool live: active && (playing || demo)
    readonly property int n: 48

    // physics state (plain JS arrays, reused: no per-frame allocation)
    property var target: new Array(n).fill(0)
    property var targetPow: new Array(n).fill(0)
    property var pos: new Array(n).fill(0)
    property var vel: new Array(n).fill(0)
    property var _vecs: {
        const a = [];
        for (let i = 0; i < 12; i++) a.push(Qt.vector4d(0, 0, 0, 0));
        return a;
    }
    property real energy: 0
    property real energyV: 0
    property real clock: 0
    property bool settled: true

    Spring { id: openness; target: root.live ? 1 : 0; retract: true }

    // the host window maps only while this is true
    readonly property bool needed: live || openness.value > 0.002 || !settled
    visible: needed
    onLiveChanged: if (live) settled = false

    // ------------------------------------------------------------ input
    Process {
        id: cava
        // Not a `running:` binding: when the process exits on its own, Process sets running=false
        // and the binding never brings it back (Tide stayed dark with music playing). `want` drives
        // it explicitly, and an unexpected exit is retried after a second.
        readonly property bool want: root.active && root.playing && !root.demo && !root.softwareRenderer
        onWantChanged: running = want
        Component.onCompleted: running = want
        // wrapper: listens to the sink that's actually playing (not just the default one)
        command: [Quickshell.shellDir + "/scripts/cava-run.sh", Quickshell.shellDir + "/scripts/cava-desktop.conf"]
        stdout: SplitParser {
            onRead: line => {
                const v = line.split(";");
                const t = root.target, tp = root.targetPow;
                for (let i = 0; i < root.n; i++) {
                    const val = Math.min(1000, Number(v[i]) || 0) / 1000;
                    t[i] = val;
                    tp[i] = Math.pow(val, 0.75);
                }
                root.settled = false;
            }
        }
        onRunningChanged: if (!running) { root.target.fill(0); root.targetPow.fill(0); if (want) cavaRetry.restart(); }
    }
    Timer { id: cavaRetry; interval: 1000; onTriggered: if (cava.want && !cava.running) cava.running = true }

    // synthetic music for the demo: a 118 bpm kick in the bass, a snare-ish mid burst on the
    // off-beat, wandering melody bands, hats up top
    property real _demoT: 0
    function demoLevels(dt) {
        _demoT += dt;
        const t = _demoT, beat = (t * 118 / 60) % 1, bar = Math.floor(t * 118 / 60);
        const kick = Math.exp(-beat * 7), snare = bar % 2 === 1 ? Math.exp(-beat * 9) : 0;
        const half = n / 2;
        for (let i = 0; i < half; i++) {
            const f = i / (half - 1);                     // 0 bass .. 1 treble
            let v = 0.85 * kick * Math.exp(-f * f * 30);
            v += 0.45 * snare * Math.exp(-Math.pow((f - 0.35) * 5, 2));
            v += 0.32 * (0.5 + 0.5 * Math.sin(t * 2.1 + f * 9)) * Math.exp(-Math.pow((f - 0.5) * 3, 2));
            v += 0.18 * Math.abs(Math.sin(t * 13 + f * 40)) * f;
            v *= 0.9 + 0.1 * Math.sin(t * 0.5 + i);
            const vl = Math.min(1, v);
            const vr = Math.min(1, v * (0.92 + 0.08 * Math.sin(t * 3 + f * 5)));
            target[half - 1 - i] = vl;                     // left channel: treble at the edge
            target[half + i] = vr;
            targetPow[half - 1 - i] = Math.pow(vl, 0.75);
            targetPow[half + i] = Math.pow(vr, 0.75);
        }
        if (t > 12) DesktopState.demo = false;
    }
    onDemoChanged: { _demoT = 0; if (!demo) { target.fill(0); targetPow.fill(0); } }

    readonly property bool softwareRenderer: GraphicsInfo.api === GraphicsInfo.Software

    // ------------------------------------------------------------ physics
    FrameAnimation {
        running: root.needed && !root.softwareRenderer
        onTriggered: {
            const dtAll = Math.min(Math.max(frameTime, 0), 0.05) * Theme.motionTimeScale;
            if (dtAll <= 0) return;
            if (root.demo) root.demoLevels(dtAll);
            root.clock += dtAll;
            const N = root.n, x = root.pos, v = root.vel, tg = root.target, tp = root.targetPow;
            const h = 1 / 120;
            const steps = Math.max(1, Math.ceil(dtAll / h));
            const dt = dtAll / steps;
            let moving = false;
            for (let s = 0; s < steps; s++) {
                for (let i = 0; i < N; i++) {
                    const want = tp[i];
                    const up = want > x[i];
                    // attack: stiff + springy (overshoots a touch); release: softer, settles
                    const w = up ? 30 : 9, z = up ? 0.38 : 0.62;
                    const l = i > 0 ? x[i - 1] : 0, r = i < N - 1 ? x[i + 1] : 0;
                    const a = w * w * (want - x[i]) - 2 * z * w * v[i] + 110 * (l + r - 2 * x[i]);
                    v[i] += a * dt;
                }
                for (let i = 0; i < N; i++) x[i] = Math.max(-0.04, x[i] + v[i] * dt);
            }
            let sum = 0;
            for (let i = 0; i < N; i++) {
                sum += tg[i];
                if (Math.abs(x[i]) > 0.002 || Math.abs(v[i]) > 0.01 || tg[i] > 0.002) moving = true;
            }
            // loudness: quick up, slow down
            const e = Math.min(1, 2.2 * sum / N);
            const k = e > root.energy ? 18 : 3;
            root.energy += (e - root.energy) * Math.min(1, k * dtAll);
            if (!moving && !root.live) {
                x.fill(0); v.fill(0);
                root.settled = true;
            }
            root.push();
        }
    }

    function push() {
        const fx = fxLoader.item;
        if (!fx) return;
        const x = pos, vecs = _vecs;
        for (let i = 0; i < 12; i++) {
            const j = i * 4, v = vecs[i];
            v.x = x[j]; v.y = x[j + 1]; v.z = x[j + 2]; v.w = x[j + 3];
        }
        fx.l0 = vecs[0]; fx.l1 = vecs[1]; fx.l2 = vecs[2]; fx.l3 = vecs[3];
        fx.l4 = vecs[4]; fx.l5 = vecs[5]; fx.l6 = vecs[6]; fx.l7 = vecs[7];
        fx.l8 = vecs[8]; fx.l9 = vecs[9]; fx.l10 = vecs[10]; fx.l11 = vecs[11];
    }

    // ------------------------------------------------------------ drawing (hardware GL only)
    Loader {
        id: fxLoader
        anchors.fill: parent
        active: !root.softwareRenderer
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            fragmentShader: Qt.resolvedUrl("shaders/tide-6.qsb")
            blending: true
            property vector4d l0; property vector4d l1; property vector4d l2; property vector4d l3
            property vector4d l4; property vector4d l5; property vector4d l6; property vector4d l7
            property vector4d l8; property vector4d l9; property vector4d l10; property vector4d l11
            property color colA: WallPalette.a
            property color colB: WallPalette.b
            property color colC: WallPalette.c
            property vector2d size: Qt.vector2d(width, height)
            property real base: root.base
            property real reach: root.reach
            property real energy: root.energy
            property real open: openness.value
            property real time: root.clock
        }
    }
}
