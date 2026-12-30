pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs
import qs.services
import "DayFmt.js" as Fmt

// The clean dawn (dawn_style "clean"): the gate's pre-morning state drawn as one hairline horizon on the gate's
// black. Same contract as Dawn.qml (Gate swaps them by DayConfig.dawnStyle).
//
//   the horizon   a 2 px line across the screen with a soft light pooling over it (warmer as the deadline nears).
//                 Today is a small ring sitting on the line, at the centre. Right of it, a warm stretch of the
//                 line drains toward the ring: the time left to be on time.
//   the mornings  one dot per day under the line, oldest at the left, fading out toward the edge: green on
//                 time, grey late, hollow missed, a snowflake where a freeze saved the run. Month initials
//                 under the first of each month.
//   the run       a big number above, with one quiet caption line (best run, banked freezes).
//   the cue       a "space" key cap and one line with the time left.
//
// play("ontime" | "late", result): one clock `ct` (seconds, scaled like the springs):
//   0.00  anticipation: the key sinks, today's ring tightens
//   0.12  release: the ring becomes the sun and springs up out of the line; a seam of light runs out
//         along the horizon; past mornings answer in a ripple from the centre (chime)
//   0.50  the run rolls to its new value (up on time, down on a reset)
//   0.80  the key cap morphs into a disc and a check draws itself; the line under it says when he was up
//   1.05  a freeze flies: out of the sun into the caption (earned) / out of the caption onto today (used)
//   1.85  the sun sets back through the line; today's dot drops into the row; the line closes over the ring
//   2.95  handoff: everything lifts away in a stagger, the mornings rise into the line, then the line itself
//         contracts into the Morning gate's progress track (Gate passes where it sits: targetFn) and splits
//         into its segments. `finished` fires; the track lingers, cross-fading with the real one (morningIn).
// A late morning: same structure, a small cool sun, no ripple; the run resets unless a freeze covers it.
Item {
    id: root

    // ---- contract shared with Dawn.qml
    property var live: null
    property var before: null
    readonly property var wake: playing && before ? before : live
    property var clockDate: new Date()
    property real deadlineSecs: 0
    property real windowSecs: 900
    property string fDisplay: Theme.font
    property string fText: Theme.font
    property string mode: ""
    property var result: null
    property real ct: 0
    readonly property bool playing: mode !== ""
    signal finished()
    signal chime()
    signal tapped()

    // ---- handoff (Gate)
    // () => {x, y, w, h, total, done} in this item's coordinates for the Morning progress track, or null
    property var targetFn: null
    property real morningIn: 1          // the Morning list's entrance (0..1) while the track lingers
    property bool lingering: false
    property var tgt: null

    function play(m, res) {
        root.before = root.live ? JSON.parse(JSON.stringify(root.live)) : null;
        root.result = res;
        root.ct = 0;
        root.chimed = false;
        root.lingering = false;
        root.tgt = null;
        for (const s of [ant, sun, glowB, roll, morph, land, gapClose, hand, split, flight, warmS])
            s.snap();
        for (const s of [ant, sun, glowB, roll, morph, land, gapClose, hand, split, flight]) {
            s.target = 0;
            s.snap();
        }
        root.mode = m;
        warmS.target = m === "late" ? 0.12 : 1;
        clock.running = true;
    }
    function stop() {
        clock.running = false;
        root.mode = "";
        root.ct = 0;
        if (!root.lingering) root.resetIdle();
    }
    function resetIdle() {
        for (const s of [ant, sun, glowB, roll, morph, land, gapClose, hand, split, flight]) {
            s.target = 0;
            s.snap();
        }
        root.tgt = null;
    }

    // ---- helpers
    function c01(v) { return Math.max(0, Math.min(1, v)); }
    function lerp(a, b, t) { return a + (b - a) * t; }
    function eout(t) { t = c01(t); return 1 - Math.pow(1 - t, 3); }
    function eio(t) { t = c01(t); return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2; }
    function bump(t, dur) { return t <= 0 || t >= dur ? 0 : Math.sin(Math.PI * t / dur); }

    // ---- numbers
    readonly property int runBefore: wake?.run ?? 0
    readonly property int runAfter: result?.run ?? runBefore
    readonly property string hist: wake?.history ?? ""
    readonly property bool late: mode === "late" || (!playing && (wake?.late ?? false))
    readonly property bool awarding: mode === "ontime" && (result?.outcome ?? "ontime") === "ontime"
    readonly property bool freezeEarned: awarding && runAfter > 0 && runAfter % 7 === 0
    readonly property bool freezeUsed: mode === "late" && (result?.freezeUsed ?? false)
    readonly property string todayChar: awarding ? "o" : freezeUsed ? "L" : "l"
    readonly property int freezesBefore: wake?.freezes ?? 0
    // the caption's flakes: earned lands at the end of the flight, used leaves at its start
    readonly property int freezesShown: freezeEarned && flight.value > 0.92 ? Math.min(2, freezesBefore + 1)
                                      : freezeUsed && flight.target > 0 ? Math.max(0, freezesBefore - 1)
                                      : freezesBefore
    readonly property int bestShown: Math.max(wake?.best ?? 0, roll.target > 0 ? (result?.best ?? 0) : 0)

    // ---- the clock
    readonly property real tRel: 0.12
    readonly property real tRoll: 0.50
    readonly property real tMorph: 0.80
    readonly property real tCheck: 1.00
    readonly property real tFlight: 1.05
    readonly property real tSet: 1.85
    readonly property real tLand: 2.08
    readonly property real tExit: 2.95
    readonly property real tHand: 3.42
    property bool chimed: false
    FrameAnimation {
        id: clock
        running: false
        onTriggered: {
            const ct = root.ct + Math.min(Math.max(frameTime, 0), 0.05) * Theme.motionTimeScale;
            root.ct = ct;
            if (ant.target === 0 && ct < root.tRel) ant.target = 1;
            if (ct >= root.tRel && sun.target === 0 && land.target === 0) {
                ant.target = 0;
                sun.target = 1;
                glowB.target = 1;
            }
            if (!root.chimed && ct >= root.tRel) {
                root.chimed = true;
                root.chime();
            }
            if (ct >= root.tRoll && roll.target === 0) roll.target = 1;
            if (ct >= root.tMorph && morph.target === 0) morph.target = 1;
            if (ct >= root.tFlight && flight.target === 0 && (root.freezeEarned || root.freezeUsed)) flight.target = 1;
            if (ct >= root.tSet && land.target === 0 && sun.target === 1) {
                sun.target = 0;
                glowB.target = 0.35;
            }
            if (ct >= root.tLand && land.target === 0) {
                land.target = 1;
                gapClose.target = 1;
            }
            if (ct >= root.tHand && hand.target === 0) {
                root.tgt = root.targetFn ? root.targetFn() : null;
                hand.target = 1;
                glowB.target = 0;
            }
            if (hand.target === 1 && hand.value > 0.8 && split.target === 0 && root.tgt) split.target = 1;
            // hand over as the split lands (the real track fades in right under it)
            const done = root.tgt ? (split.target === 1 && split.value > 0.9 && Math.abs(hand.value - 1) < 0.006)
                                  : ct >= root.tHand + 0.7;
            if (ct >= root.tHand + 0.3 && done) {
                clock.running = false;
                root.lingering = root.tgt !== null;
                root.finished();
            }
        }
    }

    // ---- springs
    Spring { id: ant; omega: 22; damping: 0.9; kick: 0.4 }                    // anticipation
    Spring { id: sun; omega: root.mode === "late" ? 7 : 6.5; damping: sun.target > 0 ? (root.mode === "late" ? 1 : 0.58) : 0.95; kick: 0.35 }
    Spring { id: glowB; omega: 5; damping: 1; kick: 0.3 }
    Spring { id: roll; omega: 9; damping: 0.66; kick: 0.3 }
    Spring { id: morph; omega: 10; damping: 0.68; kick: 0.25 }
    Spring { id: land; omega: 13; damping: 0.45; kick: 0.2 }
    Spring { id: gapClose; omega: 9; damping: 0.85; kick: 0.2 }
    Spring { id: hand; omega: 6.2; damping: 0.84; kick: 0.15 }
    Spring { id: split; omega: 11; damping: 0.72; kick: 0.25 }
    Spring { id: flight; omega: 6.5; damping: 0.9; kick: 0.2 }
    Spring { id: warmS; target: root.late ? 0.12 : 1; omega: 4; damping: 1; kick: 0.1 }
    Spring { id: cue; target: 1; omega: 14; damping: 1; kick: 0.3 }

    property real drift: 0
    FrameAnimation { running: root.visible; onTriggered: root.drift += frameTime }
    readonly property real breathe: 0.5 + 0.5 * Math.sin(root.drift * 1.25)

    // ---- geometry (integer resting positions)
    readonly property int cx: Math.round(width / 2)
    readonly property int hy: Math.round(height * 0.62)          // top of the 2 px line
    readonly property int lineH: 2
    readonly property real lineA: 0.15
    readonly property int edge: 120                              // the line fades out this far from the sides
    readonly property real fadeW: width * 0.24
    readonly property int sp: 30                                 // one morning
    readonly property int dotD: 12
    readonly property int dotY: hy + lineH + 26                  // centre of the dots
    readonly property int ringR: 11
    readonly property int gap0: 21                               // the line's break around today's ring
    readonly property int numBase: hy - 206
    readonly property int capBase: hy - 140
    readonly property int keyTop: hy + 118

    // idle: the light grows as the deadline nears (a countdown you feel)
    readonly property real nearness: late ? 1 : c01(1 - deadlineSecs / Math.max(1, windowSecs))
    readonly property real remain: late ? 0 : c01(deadlineSecs / Math.max(1, windowSecs))

    // handoff stagger
    function exitK(delay) { return eio((root.ct - root.tExit - delay) / 0.5); }

    // ------------------------------------------------------------ the light (hardware GL only)
    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            fragmentShader: Qt.resolvedUrl("shaders/dawnglow-1.qsb")
            property vector2d size: Qt.vector2d(width, height)
            property real cx: root.cx
            property real hy: root.hy + 1
            // a late morning's light is cooler and quieter
            property real glow: (root.lingering ? 0 : ((0.55 + 0.6 * root.nearness) * (1 - root.c01(hand.value)) + 1.15 * glowB.value)
                                                      * root.lerp(0.5, 1, warmS.value))
            property real warmth: warmS.value
            property real band: root.mode === "late" ? 0.25 * glowB.value : glowB.value * (0.35 + 0.65 * Math.exp(-Math.max(0, root.ct - root.tRel) * 1.6))
        }
    }

    // ------------------------------------------------------------ the scene (gone while the track lingers)
    Item {
        id: scene
        anchors.fill: parent
        visible: !root.lingering

        // ---- the sun: today's ring, sprung up out of the line (clipped at the horizon)
        Item {
            id: sky
            width: root.width
            height: root.hy
            clip: true
            readonly property real s: sun.value
            readonly property real rMax: root.mode === "late" ? 46 : 70
            readonly property real r: root.lerp(root.ringR - 3, rMax, Math.max(0, s))
            // at rest (s = 0) the disc sits just under the line, so it rises out of it and sets fully into it
            readonly property real cy: root.lerp(root.hy + root.ringR, root.hy + 1 - (root.mode === "late" ? 26 : 34), s)
            readonly property color core: Qt.rgba(1, root.lerp(0.97, 0.965, warmS.value), root.lerp(0.98, 0.91, warmS.value), 1)
            readonly property color rim: Qt.rgba(root.lerp(0.80, 1, warmS.value), root.lerp(0.83, 0.80, warmS.value), root.lerp(0.88, 0.52, warmS.value), 1)
            visible: s > 0.003

            // halo
            Shape {
                readonly property real hr: sky.r * 2.8
                x: root.cx - hr; y: sky.cy - hr
                width: hr * 2; height: hr * 2
                preferredRendererType: Shape.CurveRenderer
                opacity: root.mode === "late" ? 0.35 : 0.6
                ShapePath {
                    strokeWidth: -1
                    fillGradient: RadialGradient {
                        centerX: sky.r * 2.8; centerY: sky.r * 2.8; centerRadius: sky.r * 2.8
                        focalX: centerX; focalY: centerY
                        GradientStop { position: 0.0; color: Qt.rgba(sky.rim.r, sky.rim.g, sky.rim.b, 0.55) }
                        GradientStop { position: 0.36; color: Qt.rgba(sky.rim.r, sky.rim.g * 0.95, sky.rim.b * 0.9, 0.22) }
                        GradientStop { position: 1.0; color: Qt.rgba(sky.rim.r, sky.rim.g, sky.rim.b, 0) }
                    }
                    PathAngleArc { centerX: sky.r * 2.8; centerY: sky.r * 2.8; radiusX: sky.r * 2.8; radiusY: sky.r * 2.8; startAngle: 0; sweepAngle: 360 }
                }
            }
            // disc
            Shape {
                x: root.cx - sky.r; y: sky.cy - sky.r
                width: sky.r * 2; height: sky.r * 2
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeWidth: -1
                    fillGradient: RadialGradient {
                        centerX: sky.r; centerY: sky.r * 0.82; centerRadius: sky.r * 1.05
                        focalX: centerX; focalY: centerY
                        GradientStop { position: 0.0; color: sky.core }
                        GradientStop { position: 0.55; color: Qt.tint(sky.core, Qt.rgba(sky.rim.r, sky.rim.g, sky.rim.b, 0.55)) }
                        GradientStop { position: 1.0; color: sky.rim }
                    }
                    PathAngleArc { centerX: sky.r; centerY: sky.r; radiusX: sky.r; radiusY: sky.r; startAngle: 0; sweepAngle: 360 }
                }
            }
        }

        // ---- the horizon, in two halves around today's ring (they meet once today is done)
        Item {
            id: horizon
            readonly property real gap: root.lerp(root.gap0, 0, root.c01(gapClose.value))
            readonly property real swPos: Math.max(0, root.ct - root.tRel) * 1500    // the seam running out
            readonly property real swAmp: root.mode === "ontime" ? Math.exp(-Math.max(0, root.ct - root.tRel) * 1.1) : 0.4 * Math.exp(-Math.max(0, root.ct - root.tRel) * 1.6)
            visible: hand.value < 0.0005 && hand.target === 0
            opacity: 1

            Rectangle {
                x: root.edge
                y: root.hy
                width: Math.max(0, root.cx - horizon.gap - root.edge)
                height: root.lineH
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                    GradientStop { position: Math.min(0.99, root.fadeW / Math.max(1, root.cx - horizon.gap - root.edge)); color: Qt.rgba(1, 1, 1, root.lineA) }
                    GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, root.lineA) }
                }
            }
            Rectangle {
                x: root.cx + horizon.gap
                y: root.hy
                width: Math.max(0, root.width - root.edge - x)
                height: root.lineH
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, root.lineA) }
                    GradientStop { position: Math.max(0.01, 1 - root.fadeW / Math.max(1, root.width - root.edge - root.cx - horizon.gap)); color: Qt.rgba(1, 1, 1, root.lineA) }
                    GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
                }
            }
            // the time left: a warm stretch of the line, draining toward today's ring
            Rectangle {
                readonly property real len: Math.round(560 * root.remain)
                visible: !root.playing && len > 1
                x: root.cx + horizon.gap
                y: root.hy
                width: len
                height: root.lineH
                radius: 1
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(1, 0.80, 0.56, 0.85) }
                    GradientStop { position: 1.0; color: Qt.rgba(1, 0.70, 0.42, 0.30) }
                }
            }
            // the seam: two short bright runs leaving the centre on the press
            Repeater {
                model: root.playing ? 2 : 0
                Rectangle {
                    required property int index
                    readonly property int dir: index === 0 ? -1 : 1
                    width: 360
                    height: root.lineH
                    x: root.cx + dir * horizon.swPos - width / 2
                    y: root.hy
                    opacity: horizon.swAmp * root.c01((root.width / 2 - root.edge - horizon.swPos) / root.fadeW)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.rgba(1, 0.93, 0.80, 0) }
                        GradientStop { position: 0.5; color: Qt.rgba(1, 0.93, 0.80, 0.95) }
                        GradientStop { position: 1.0; color: Qt.rgba(1, 0.93, 0.80, 0) }
                    }
                }
            }
        }

        // ---- today's ring on the line (idle), tightening on the press, then gone into the sun
        Item {
            id: ringItem
            x: root.cx - root.ringR - 8
            y: root.hy + 1 - root.ringR - 8
            width: (root.ringR + 8) * 2
            height: width
            opacity: (root.c01(1 - sun.value * 4)) * (land.target > 0 ? 0 : 1)
            visible: opacity > 0.002
            readonly property real r: root.ringR - 3 * ant.value
            // a soft halo that breathes
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                opacity: root.late ? 0.25 : 0.35 + 0.35 * root.breathe
                ShapePath {
                    strokeWidth: -1
                    fillGradient: RadialGradient {
                        centerX: root.ringR + 8; centerY: root.ringR + 8; centerRadius: root.ringR + 8
                        focalX: centerX; focalY: centerY
                        GradientStop { position: 0.45; color: root.late ? Qt.rgba(0.85, 0.88, 0.95, 0.35) : Qt.rgba(1, 0.78, 0.50, 0.45) }
                        GradientStop { position: 1.0; color: Qt.rgba(1, 0.78, 0.50, 0) }
                    }
                    PathAngleArc { centerX: root.ringR + 8; centerY: root.ringR + 8; radiusX: root.ringR + 8; radiusY: root.ringR + 8; startAngle: 0; sweepAngle: 360 }
                }
            }
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: root.late ? Qt.rgba(0.88, 0.90, 0.95, 0.75) : Qt.rgba(1, 0.92, 0.80, 0.95)
                    strokeWidth: 2
                    fillColor: "transparent"
                    PathAngleArc {
                        centerX: root.ringR + 8; centerY: root.ringR + 8
                        radiusX: ringItem.r; radiusY: ringItem.r
                        startAngle: 0; sweepAngle: 360
                    }
                }
            }
        }

        // ---- the mornings: one dot per day under the line
        Item {
            id: row
            readonly property int n: root.hist.length
            readonly property int maxSlots: Math.max(0, Math.floor((root.cx - root.edge - 20) / root.sp))
            readonly property int v: Math.min(n, maxSlots)
            readonly property real dayMs: 86400000
            readonly property var today: root.clockDate

            Repeater {
                model: row.v
                Item {
                    id: slot
                    required property int index
                    readonly property int hi: row.n - row.v + index
                    readonly property int back: row.v - index                 // days before today
                    readonly property string ch: root.hist.charAt(hi)
                    readonly property int sx: root.cx - back * root.sp
                    readonly property var date: new Date(row.today.getFullYear(), row.today.getMonth(), row.today.getDate() - back)
                    readonly property real fade: root.c01((sx - root.edge) / root.fadeW)
                    // press: a ripple from the centre outward (on time only)
                    readonly property real rip: root.mode === "ontime" ? root.bump(root.ct - 0.2 - back * 0.022, 0.42) : 0
                    // handoff: the far ones first, each floating up into the line and gone
                    readonly property real ex: root.eio((root.ct - root.tExit - Math.max(0, 0.30 - back * 0.006)) / 0.42)
                    x: sx - 13
                    y: root.dotY - 13 - Math.round(ex * (root.dotY - root.hy - 1))
                    width: 26; height: 26
                    opacity: fade * (1 - ex)
                    visible: opacity > 0.003

                    DawnDot {
                        anchors.centerIn: parent
                        ch: slot.ch
                        d: root.dotD
                        lift: slot.rip
                        scale: 1 + 0.45 * slot.rip - 0.5 * slot.ex
                    }
                    Text {
                        visible: slot.date.getDate() === 1
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 34
                        text: Qt.formatDate(slot.date, "MMM").toUpperCase()
                        color: Qt.rgba(1, 1, 1, 0.34)
                        font { family: root.fText; pixelSize: 15; weight: Font.DemiBold; letterSpacing: 1.6 }
                    }
                }
            }

            // today: drops into the row when the sun has set
            Item {
                x: root.cx - 13
                y: root.dotY - 13 - Math.round(root.exitK(0.30) * (root.dotY - root.hy - 1))
                width: 26; height: 26
                visible: land.target > 0
                opacity: 1 - root.exitK(0.30)
                // a little ring that spreads where it lands
                Rectangle {
                    readonly property real k: root.c01((root.ct - root.tLand) / 0.6)
                    anchors.centerIn: parent
                    width: 12 + 34 * root.eout(k); height: width; radius: width / 2
                    color: "transparent"
                    border.width: 1.5
                    border.color: root.todayChar === "o" ? "#30D158" : Qt.rgba(1, 1, 1, 0.6)
                    opacity: (1 - k) * 0.7
                    visible: k < 1
                }
                DawnDot {
                    anchors.centerIn: parent
                    ch: root.todayChar
                    d: root.dotD
                    scale: Math.max(0, land.value)
                    // the sun's warmth fades out of it as it lands
                    lift: Math.max(0, 1 - root.c01((root.ct - root.tLand) / 0.5))
                }
            }
        }

        // ---- the run
        Item {
            id: run
            readonly property real k: root.exitK(0)
            readonly property bool changes: root.runAfter !== root.runBefore
            readonly property int dir: root.runAfter >= root.runBefore ? 1 : -1      // up on time, down on a reset
            opacity: 1 - k
            y: -Math.round(46 * k)
            width: root.width; height: root.height

            Text {
                id: oldNum
                readonly property real inkW: m1.tightBoundingRect.width
                readonly property real inkX: m1.tightBoundingRect.x
                x: Math.round(root.cx - inkW / 2 - inkX)
                y: Math.round(root.numBase - baselineOffset - (run.changes ? run.dir * 84 * root.c01(roll.value) : 0))
                text: root.runBefore
                color: Theme.text
                opacity: run.changes ? root.c01(1 - roll.value * 4.2) : 1
                renderType: Text.NativeRendering
                font { family: root.fDisplay; pixelSize: 300; weight: Font.DemiBold; letterSpacing: -9; features: { "tnum": 1 } }
                TextMetrics { id: m1; font: oldNum.font; text: oldNum.text }
            }
            Text {
                id: newNum
                readonly property real inkW: m2.tightBoundingRect.width
                readonly property real inkX: m2.tightBoundingRect.x
                visible: run.changes && roll.value > 0.24
                x: Math.round(root.cx - inkW / 2 - inkX)
                y: Math.round(root.numBase - baselineOffset + run.dir * 58 * (1 - roll.value))
                text: root.runAfter
                color: Theme.text
                opacity: root.c01((roll.value - 0.24) / 0.4)
                renderType: Text.NativeRendering
                font: oldNum.font
                TextMetrics { id: m2; font: newNum.font; text: newNum.text }
            }
        }

        // ---- the caption: what the number is, best run, banked freezes
        Item {
            id: caption
            readonly property real k: root.exitK(0.06)
            opacity: 1 - k
            y: -Math.round(46 * k)
            width: root.width; height: root.height
            readonly property real swap: roll.target > 0 ? root.c01(roll.value) : 0

            function words(r, after) {
                if (after && root.mode === "late" && !root.freezeUsed) return "A fresh run starts tomorrow";
                if (r === 0) return "A new run starts today";
                return r === 1 ? "morning in a row" : "mornings in a row";
            }
            DawnCaption {
                id: capA
                cx: root.cx; base: root.capBase; fontFamily: root.fText
                opacity: 1 - root.c01(caption.swap * 2)
                visible: opacity > 0.002
                words: caption.words(root.runBefore, false)
                best: (root.wake?.best ?? 0) > root.runBefore ? (root.wake?.best ?? 0) : 0
                flakes: root.freezesBefore
            }
            DawnCaption {
                id: capB
                cx: root.cx; base: root.capBase; fontFamily: root.fText
                opacity: root.c01(caption.swap * 2 - 1)
                visible: root.playing && opacity > 0.002
                words: caption.words(root.runAfter, true)
                best: root.bestShown > root.runAfter && !(root.mode === "late" && !root.freezeUsed) ? root.bestShown : 0
                // earned: lay the new flake out from the start so the line never shifts when it lands
                flakes: root.freezeEarned ? Math.min(2, root.freezesBefore + 1) : root.freezesShown
                lit: root.freezesShown
                popLast: root.freezeEarned
            }
        }

        // ---- a freeze in flight (earned: sun -> caption; used: caption -> today's dot)
        DawnFlake {
            readonly property real t: root.c01(flight.value)
            readonly property point p0: root.freezeEarned ? Qt.point(root.cx, root.hy - 40) : capA.lastFlake
            readonly property point p2: root.freezeEarned ? capB.nextFlake : Qt.point(root.cx, root.dotY)
            readonly property point p1: Qt.point((p0.x + p2.x) / 2 + (root.freezeEarned ? 160 : -160), Math.min(p0.y, p2.y) - 120)
            visible: flight.target > 0 && t < 0.985
            size: root.freezeEarned ? root.lerp(14, 22, t) : root.lerp(22, 14, t)
            color: "#A8DCFF"
            x: (1 - t) * (1 - t) * p0.x + 2 * (1 - t) * t * p1.x + t * t * p2.x - size / 2
            y: (1 - t) * (1 - t) * p0.y + 2 * (1 - t) * t * p1.y + t * t * p2.y - size / 2
            rotation: 160 * t
            opacity: root.c01(t * 8)
        }

        // ---- the cue: a key cap that becomes the check
        Item {
            id: cueRow
            readonly property real k: root.exitK(0.12)
            readonly property real m: Math.max(0, morph.value)
            readonly property real capW: root.lerp(172, 56, Math.min(1, m))
            readonly property real labW: root.lerp(labA.implicitWidth, labB.implicitWidth, root.c01(m))
            readonly property real rowW: capW + 22 + labW
            readonly property real x0: root.cx - rowW / 2
            opacity: 1 - k
            y: root.keyTop - Math.round(46 * k) + Math.round(3 * ant.value)
            width: root.width; height: 56

            Rectangle {
                id: cap
                x: Math.round(cueRow.x0)
                width: Math.round(cueRow.capW)
                height: 56
                radius: root.lerp(16, 28, root.c01(cueRow.m))
                readonly property color done: root.awarding ? Qt.color("#30D158") : Qt.rgba(1, 1, 1, 0.22)
                readonly property real idleA: 0.075 + 0.035 * root.breathe + 0.08 * ant.value
                color: Qt.rgba(root.lerp(1, done.r, root.c01(cueRow.m)), root.lerp(1, done.g, root.c01(cueRow.m)),
                               root.lerp(1, done.b, root.c01(cueRow.m)), root.lerp(idleA, done.a, root.c01(cueRow.m)))
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.10 * (1 - root.c01(cueRow.m)))
                Text {
                    anchors.centerIn: parent
                    text: "space"
                    opacity: root.c01(1 - cueRow.m * 2.5)
                    color: Qt.rgba(1, 1, 1, 0.84)
                    font { family: root.fText; pixelSize: 22; weight: Font.DemiBold; letterSpacing: 0.4 }
                }
                // the check, drawn stroke by stroke
                Shape {
                    id: check
                    anchors.centerIn: parent
                    width: 56; height: 56
                    visible: root.ct >= root.tCheck
                    preferredRendererType: Shape.CurveRenderer
                    readonly property real p: root.eout((root.ct - root.tCheck) / 0.34)
                    readonly property real p1: root.c01(p / 0.38)
                    readonly property real p2: root.c01((p - 0.38) / 0.62)
                    readonly property point a: Qt.point(17.5, 29)
                    readonly property point b: Qt.point(25, 36.5)
                    readonly property point c: Qt.point(39, 21.5)
                    ShapePath {
                        strokeColor: root.awarding ? "#06210F" : Qt.rgba(1, 1, 1, 0.92)
                        strokeWidth: 4.2
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        startX: check.a.x; startY: check.a.y
                        PathLine { x: root.lerp(check.a.x, check.b.x, check.p1); y: root.lerp(check.a.y, check.b.y, check.p1) }
                        PathLine { x: root.lerp(check.b.x, check.c.x, check.p2); y: root.lerp(check.b.y, check.c.y, check.p2) }
                    }
                }
                TapHandler { onTapped: root.tapped() }
            }
            Text {
                id: labA
                x: Math.round(cueRow.x0 + cueRow.capW + 22)
                anchors.verticalCenter: cap.verticalCenter
                text: root.late ? "to start the day" : "to greet the day"
                opacity: root.c01(1 - cueRow.m * 2)
                color: Qt.rgba(1, 1, 1, 0.62)
                font { family: root.fText; pixelSize: 28; weight: Font.Medium }
            }
            Text {
                id: labB
                x: Math.round(cueRow.x0 + cueRow.capW + 22)
                anchors.verticalCenter: cap.verticalCenter
                text: {
                    const at = Fmt.hhmm(root.result?.at) || Qt.formatTime(root.clockDate, "HH:mm");
                    return "Up at " + at;
                }
                opacity: root.c01(cueRow.m * 2 - 1)
                visible: root.playing
                color: Theme.text
                font { family: root.fText; pixelSize: 28; weight: Font.DemiBold; features: { "tnum": 1 } }
            }
        }

        // ---- one line of time
        Item {
            readonly property real k: root.exitK(0.16)
            readonly property real m: root.c01(morph.value * 2 - 0.6)
            opacity: (1 - k) * cue.value
            y: root.keyTop + 56 + 34 - Math.round(46 * k)
            width: root.width; height: 30
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                opacity: 1 - parent.m
                text: root.late ? "Past " + (root.wake?.deadline ?? "06:45") + ", still counts as up"
                                : Fmt.span(root.deadlineSecs) + " to " + (root.wake?.deadline ?? "06:45")
                color: Qt.rgba(1, 1, 1, 0.42)
                font { family: root.fText; pixelSize: 22; weight: Font.Medium; features: { "tnum": 1 } }
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                opacity: parent.m
                visible: root.playing
                text: root.awarding ? (root.freezeEarned ? "On time. A freeze for the bank"
                                                         : "On time, " + Fmt.span(root.deadlineSecs) + " to spare")
                    : root.freezeUsed ? "A freeze kept the run going"
                    : "Up is up. Tomorrow counts again"
                color: Qt.rgba(1, 1, 1, 0.42)
                font { family: root.fText; pixelSize: 22; weight: Font.Medium; features: { "tnum": 1 } }
            }
        }
    }

    // ------------------------------------------------------------ the line becoming the Morning track
    Item {
        id: track
        visible: hand.target > 0 || root.lingering
        readonly property real h: hand.value
        readonly property real hc: root.c01(h)
        readonly property var t: root.tgt
        readonly property real l0: root.edge
        readonly property real r0: root.width - root.edge
        readonly property real bl: t ? root.lerp(l0, t.x, h) : l0
        readonly property real br: t ? root.lerp(r0, t.x + t.w, h) : r0
        readonly property real yc: t ? root.lerp(root.hy + 1, t.y + t.h / 2, h) : root.hy + 1
        readonly property real th: t ? root.lerp(root.lineH, t.h, hc) : root.lineH
        readonly property real alpha: t ? root.lerp(root.lineA, 0.09, hc) : root.lineA * (1 - hc)
        readonly property real fadeF: root.lerp(root.fadeW / Math.max(1, r0 - l0), 0, hc)
        opacity: root.lingering ? 1 - root.c01(root.morningIn) : 1

        // one continuous bar (before the split)
        Rectangle {
            visible: split.value < 0.004
            x: track.bl
            y: track.yc - track.th / 2
            width: Math.max(0, track.br - track.bl)
            height: track.th
            radius: track.th / 2
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, track.alpha * track.hc) }
                GradientStop { position: Math.max(0.001, track.fadeF); color: Qt.rgba(1, 1, 1, track.alpha) }
                GradientStop { position: Math.min(0.999, 1 - track.fadeF); color: Qt.rgba(1, 1, 1, track.alpha) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, track.alpha * track.hc) }
            }
        }
        // the segments opening up (the Morning gate's PhaseProgress: one per item, 10 px gaps)
        Repeater {
            model: track.t && split.value >= 0.004 ? Math.max(1, track.t.total) : 0
            Item {
                id: seg
                required property int index
                readonly property int n: Math.max(1, track.t.total)
                readonly property real g: 10 * root.c01(split.value)
                readonly property real w: (track.br - track.bl - g * (n - 1)) / n
                x: track.bl + index * (w + g)
                y: track.yc - track.th / 2
                width: w
                height: track.th
                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    color: Qt.rgba(1, 1, 1, track.alpha)
                }
                Rectangle {
                    visible: seg.index < (track.t?.done ?? 0)
                    anchors.fill: parent
                    radius: height / 2
                    color: WallPalette.a
                    opacity: root.c01(split.value)
                }
            }
        }
    }
    Timer {
        // never hold the linger longer than this, whatever the Morning entrance does
        running: root.lingering
        interval: 1600 / Theme.motionTimeScale
        onTriggered: root.endLinger()
    }
    onMorningInChanged: if (root.lingering && root.morningIn >= 0.985) root.endLinger()
    function endLinger() {
        root.lingering = false;
        if (!root.playing) root.resetIdle();
    }
}
