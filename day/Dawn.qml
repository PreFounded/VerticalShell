pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell
import qs
import qs.services
import "DayFmt.js" as Fmt

// The dawn: the gate's pre-morning state (Gate.qml, mode "dawn"). A pre-dawn sky over a hill, the sunrise tree
// (one leaf per on-time morning), the run, and a calm "space" cue with the time left to the deadline. The sky
// lifts a little as the deadline nears.
//
// play("ontime" | "late", result) runs the ceremony on one clock `ct` (seconds, scaled like the springs):
//   0.00  light sweep from the horizon, the sun starts up, chime
//   0.80  the new leaf springs on (on time) / the tree sags a little (late)
//   1.05  the run rolls to its new value; the line above it says when he was up
//   3.30  the sky settles into the gate's black and `finished` fires (Gate then shows the morning list)
// `result` is the CLI's wake reply (or the Gate's prediction until it lands): outcome, run, total, best,
// freezes, freezeUsed, vigour, history. A late morning: the sun rises muted, no leaf, the run resets unless a
// freeze covers it. No shame copy.
Item {
    id: root

    property var live: null              // DayPlan.wake (snapshot block)
    // what the scene shows: the live block, frozen at the press while the ceremony plays (the poll after the
    // press already has today's leaf in it; the ceremony animates from before to `result`)
    property var before: null
    readonly property var wake: playing && before ? before : live
    property var clockDate: new Date()
    property real deadlineSecs: 0        // seconds to the deadline (Gate works it out against the fake clock)
    property real windowSecs: 900        // screen-on .. deadline
    property string fDisplay: Theme.font
    property string fText: Theme.font

    // ceremony
    property string mode: ""             // "" idle, "ontime", "late"
    property var result: null
    property real ct: 0
    readonly property bool playing: mode !== ""
    readonly property real outAt: 3.3
    signal finished()

    function play(m, res) {
        root.before = root.live ? JSON.parse(JSON.stringify(root.live)) : null;
        root.result = res;
        root.ct = 0;
        root.chimed = false;
        for (const s of [roll, award, chip]) {
            s.target = 0;
            s.snap();
        }
        vig.target = root.wake?.vigour ?? 1;
        vig.snap();
        root.mode = m;
        clock.running = true;
    }
    function stop() {
        clock.running = false;
        root.mode = "";
        root.ct = 0;
    }

    // ------------------------------------------------------------ numbers
    readonly property int runBefore: wake?.run ?? 0
    readonly property int runAfter: result?.run ?? runBefore
    readonly property string histBefore: wake?.history ?? ""
    readonly property bool awarding: mode === "ontime" && (result?.outcome ?? "ontime") === "ontime"
    readonly property bool freezeEarned: awarding && runAfter > 0 && runAfter % 7 === 0
    readonly property bool freezeUsed: mode === "late" && (result?.freezeUsed ?? false)

    // ------------------------------------------------------------ the clock
    property bool chimed: false
    FrameAnimation {
        id: clock
        running: false
        onTriggered: {
            root.ct += Math.min(Math.max(frameTime, 0), 0.05) * Theme.motionTimeScale;
            if (!root.chimed && root.ct >= 0.02) {
                root.chimed = true;
                root.chime();
            }
            if (root.ct >= 0.8 && root.awarding && award.target === 0) award.target = 1;
            if (root.ct >= 0.9) vig.target = root.result?.vigour ?? vig.target;
            if (root.ct >= 1.05 && roll.target === 0) roll.target = 1;
            if (root.ct >= 1.4 && chip.target === 0) chip.target = 1;
            if (root.ct >= root.outAt + 0.9) {
                clock.running = false;
                root.finished();
            }
        }
    }
    signal chime()

    // idle: the sky lifts slowly as the deadline nears (a countdown you feel, not read)
    readonly property real nearness: wake?.late ? 1 : Math.max(0, Math.min(1, 1 - deadlineSecs / Math.max(1, windowSecs)))
    readonly property real riseIdle: 0.02 + 0.10 * nearness
    readonly property real rise: mode === "ontime" ? riseIdle + (1 - riseIdle) * (1 - Math.exp(-ct * 1.45))
                               : mode === "late" ? riseIdle + (0.66 - riseIdle) * (1 - Math.exp(-ct * 1.1))
                               : riseIdle
    readonly property real settle: Math.max(0, Math.min(1, (ct - outAt) / 0.8))
    readonly property real light: Math.max(0, Math.min(1, (rise - 0.18) / 0.55))
    // ink: light on the night sky, deep navy on the sunrise
    readonly property real dayInk: Math.max(0, Math.min(1, (rise - 0.3) / 0.35))
    readonly property color ink: Qt.rgba(0.93 - 0.81 * dayInk, 0.92 - 0.79 * dayInk, 0.96 - 0.72 * dayInk, 1)
    readonly property color sub: Qt.rgba(ink.r, ink.g, ink.b, 0.62)
    readonly property color warm: dayInk > 0.5 ? "#9A3F12" : "#FFC98A"

    Spring { id: roll; target: 0; omega: 9; damping: 0.72; kick: 0.3 }
    Spring { id: award; target: 0; omega: 10; damping: 0.38; kick: 0.15 }
    Spring { id: chip; target: 0; omega: 12; damping: 0.6; kick: 0.25 }
    Spring { id: vig; target: root.wake?.vigour ?? 1; omega: 4; damping: 1; kick: 0.1 }
    Spring { id: cue; target: root.playing ? 0 : 1; omega: 14; damping: 1; kick: 0.3 }

    // ------------------------------------------------------------ scene geometry
    readonly property real horizon: 0.80
    readonly property real treeX: 0.645
    readonly property real mound: 0.034
    // just right of the trunk, so the trunk and the low fork cross the disc as a silhouette
    readonly property real sunX: treeX + 0.012
    // the sun centre in px (same formula as sky.frag)
    readonly property real sunPx: sunX * width
    readonly property real sunPy: (horizon + 0.07 - rise * 0.33) * height
    function groundY(x) {
        const aspect = width / Math.max(1, height);
        const m = (x - treeX) * aspect / 0.42;
        return horizon + 0.010 * Math.sin(x * 5.3 + 1.1) + 0.014 * Math.sin(x * 2.1 + 0.4) - mound * Math.exp(-m * m);
    }
    readonly property real baseY: groundY(treeX) * height

    // slow time for stars and rays
    property real drift: 0
    FrameAnimation {
        running: root.visible && (root.playing || (root.live?.screenWake ?? true))
        onTriggered: root.drift += frameTime
    }

    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            fragmentShader: Qt.resolvedUrl("shaders/sky-8.qsb")
            property vector2d size: Qt.vector2d(width, height)
            property real rise: root.rise
            property real mute: root.mode === "late" ? 1 - Math.exp(-root.ct * 3) : 0
            property real t: root.drift
            property real sweep: Math.min(1.2, root.ct * 0.75)
            property real bloom: root.mode === "ontime" ? Math.exp(-root.ct * 1.1) * (1 - Math.exp(-root.ct * 12))
                               : root.mode === "late" ? 0.3 * Math.exp(-root.ct * 1.4) * (1 - Math.exp(-root.ct * 12)) : 0
            property real settle: root.settle
            property real sunX: root.sunX
            property real horizon: root.horizon
            property real treeX: root.treeX
            property real mound: root.mound
        }
    }

    // everything but the sky fades as it settles
    Item {
        id: scene
        anchors.fill: parent
        opacity: Math.max(0, 1 - root.settle * 1.25)

        // motes: warm specks lifting off the hill around the sun (on time only)
        Repeater {
            model: root.mode === "ontime" ? 46 : 0
            Rectangle {
                required property int index
                readonly property real h1: ((index * 7919) % 1000) / 1000
                readonly property real h2: ((index * 104729) % 1000) / 1000
                readonly property real h3: ((index * 1299709) % 1000) / 1000
                readonly property real age: root.ct - 0.25 - h1 * 1.1
                readonly property real life: 1.8 + h2 * 1.4
                readonly property real u: age / life
                width: 3 + h3 * 5; height: width; radius: width / 2
                x: root.width * root.sunX + (h2 - 0.5) * root.width * 0.42 + Math.sin(age * (1 + h3) + index) * 18 - width / 2
                y: root.baseY - 10 - age * (70 + h1 * 110) - height / 2
                color: h3 > 0.6 ? "#FFF3D6" : "#FFCE8A"
                opacity: u > 0 && u < 1 ? Math.sin(Math.PI * u) * (0.45 + h1 * 0.5) : 0
            }
        }

        SunriseTree {
            id: tree
            readonly property real boxH: root.baseY * 0.86
            width: root.width * 0.44
            height: boxH / 0.95
            x: root.width * root.treeX - width / 2
            y: root.baseY - (height - Math.round(height * 0.05))
            history: root.histBefore
            vigour: vig.value
            light: root.light
            awarding: root.awarding
            award: award.value
            pop: Math.max(0, Math.min(1, (root.ct - 0.8) / 1.1))
        }

        // light wrap: the sun bleeds over the trunk and branches that cross it, so they read rim-lit against
        // the disc instead of cut out on top of it
        Shape {
            id: wrap
            readonly property real r: root.height * 0.047 * 2.4
            x: root.sunPx - r; y: root.sunPy - r
            width: r * 2; height: r * 2
            visible: root.light > 0.01
            opacity: root.light * (root.mode === "late" ? 0.5 : 0.85)
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: wrap.r; centerY: wrap.r; centerRadius: wrap.r
                    focalX: centerX; focalY: centerY
                    GradientStop { position: 0.0; color: Qt.rgba(1, 0.97, 0.88, 0.42) }
                    GradientStop { position: 0.38; color: Qt.rgba(1, 0.90, 0.68, 0.30) }
                    GradientStop { position: 0.5; color: Qt.rgba(1, 0.84, 0.56, 0.08) }
                    GradientStop { position: 1.0; color: Qt.rgba(1, 0.80, 0.50, 0) }
                }
                PathAngleArc { centerX: wrap.r; centerY: wrap.r; radiusX: wrap.r; radiusY: wrap.r; startAngle: 0; sweepAngle: 360 }
            }
        }

        // ---------------------------------------------------------------- the run (left column)
        // Left edges share one line by ink: the day line, the run digits and the captions.
        Column {
            id: col
            x: Math.round(root.width * 0.105)
            // a fixed top: the note chip below must never shift the run while it rolls
            y: Math.round(root.height * 0.42 - 250)
            spacing: 0

            Text {
                id: dayLine
                text: {
                    if (root.playing && roll.target > 0) {
                        const at = Fmt.hhmm(root.result?.at);
                        return at ? "Up at " + at : "Up";
                    }
                    return Qt.formatDate(root.clockDate, "dddd d MMMM");
                }
                color: root.playing && roll.target > 0 ? root.warm : root.sub
                font { family: root.fText; pixelSize: 34; weight: Font.DemiBold; letterSpacing: 0.2; features: { "tnum": 1 } }
            }

            // the run, from before to after: no clipping slot (it cut glyphs into fragments). The outgoing number
            // lifts a short way, shrinks a touch and is gone by mid-roll; the incoming one rises from below on
            // the spring and fades in from a third of the way. Both fade fully before they could overlap.
            Item {
                id: digits
                width: Math.max(oldNum.implicitWidth, newNum.implicitWidth)
                height: oldNum.implicitHeight * 0.86
                readonly property bool changes: root.runAfter !== root.runBefore
                readonly property real travel: height * 0.34
                Text {
                    id: oldNum
                    x: -metrics.tightBoundingRect.x
                    y: -implicitHeight * 0.08 - (digits.changes ? Math.min(1, roll.value) * digits.travel : 0)
                    transformOrigin: Item.BottomLeft
                    scale: digits.changes ? 1 - 0.07 * Math.min(1, roll.value) : 1
                    text: root.runBefore
                    color: root.ink
                    opacity: digits.changes ? Math.max(0, 1 - roll.value * 2.4) : 1
                    font { family: root.fDisplay; pixelSize: 300; weight: Font.DemiBold; letterSpacing: -10; features: { "tnum": 1 } }
                    TextMetrics { id: metrics; font: oldNum.font; text: oldNum.text }
                }
                Text {
                    id: newNum
                    visible: digits.changes && roll.value > 0.3
                    x: -metrics2.tightBoundingRect.x
                    y: -implicitHeight * 0.08 + (1 - roll.value) * digits.travel
                    transformOrigin: Item.BottomLeft
                    scale: 1.05 - 0.05 * roll.value
                    text: root.runAfter
                    color: root.ink
                    opacity: Math.max(0, Math.min(1, (roll.value - 0.3) / 0.5))
                    font: oldNum.font
                    TextMetrics { id: metrics2; font: newNum.font; text: newNum.text }
                }
            }

            Text {
                id: caption
                topPadding: 2
                text: {
                    const r = root.playing && roll.target > 0 ? root.runAfter : root.runBefore;
                    if (root.mode === "late" && !root.freezeUsed && roll.target > 0) return "A fresh run starts tomorrow";
                    if (r === 0) return "A new run starts today";
                    return r === 1 ? "morning in a row" : "mornings in a row";
                }
                color: root.ink
                font { family: root.fText; pixelSize: 40; weight: Font.Medium; letterSpacing: -0.3 }
            }

            Item { width: 1; height: 34 }

            // totals: on-time mornings (never goes down), best run, banked freezes
            Row {
                spacing: 26
                readonly property var r: root.playing && roll.target > 0 && root.result ? root.result : root.wake
                Text {
                    text: (parent.r?.total ?? 0) + " on time"
                    color: root.sub
                    font { family: root.fText; pixelSize: 28; weight: Font.DemiBold; features: { "tnum": 1 } }
                }
                Text {
                    text: "best " + (parent.r?.best ?? 0)
                    color: root.sub
                    font { family: root.fText; pixelSize: 28; weight: Font.DemiBold; features: { "tnum": 1 } }
                }
                Row {
                    spacing: 4
                    visible: (parent.r?.freezes ?? 0) > 0
                    anchors.verticalCenter: parent.verticalCenter
                    Repeater {
                        model: parent.parent.r?.freezes ?? 0
                        MaterialSymbol {
                            text: "ac_unit"
                            iconSize: 28
                            fill: 1
                            color: root.dayInk > 0.5 ? "#2F6FA8" : "#A9D4FF"
                        }
                    }
                }
            }

            Item { width: 1; height: 26 }

            // the moment's note: +1 leaf / freeze earned / freeze used
            Rectangle {
                id: note
                visible: root.playing && chip.value > 0.01 && noteText.text !== ""
                width: noteText.implicitWidth + 44
                height: 58
                radius: 29
                color: root.dayInk > 0.5 ? Qt.rgba(1, 1, 1, 0.42) : Qt.rgba(1, 1, 1, 0.12)
                scale: 0.6 + 0.4 * chip.value
                transformOrigin: Item.Left
                opacity: Math.min(1, chip.value * 1.4)
                Text {
                    id: noteText
                    anchors.centerIn: parent
                    text: root.freezeEarned ? "Freeze earned" : root.awarding ? "+1 leaf"
                        : root.freezeUsed ? "Freeze used, run kept" : ""
                    color: root.ink
                    font { family: root.fText; pixelSize: 26; weight: Font.DemiBold }
                }
            }
        }

        // ---------------------------------------------------------------- the cue (on the dark hill)
        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.round(root.height * 0.885) + (1 - cue.value) * 20
            opacity: cue.value
            spacing: 18

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 18
                Rectangle {
                    id: key
                    anchors.verticalCenter: parent.verticalCenter
                    width: 200; height: 54; radius: 16
                    color: Qt.rgba(1, 1, 1, 0.10 + 0.05 * breathe.v)
                    Text {
                        anchors.centerIn: parent
                        text: "space"
                        color: Qt.rgba(1, 1, 1, 0.86)
                        font { family: root.fText; pixelSize: 24; weight: Font.DemiBold; letterSpacing: 0.6 }
                    }
                    TapHandler { onTapped: root.tapped() }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.wake?.late ? "to start the day" : "to greet the sun"
                    color: Qt.rgba(1, 1, 1, 0.62)
                    font { family: root.fText; pixelSize: 28; weight: Font.Medium }
                }
            }
            // the deadline: a thin line that drains, and the time it ends
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 420
                height: dl.implicitHeight + 16
                visible: !(root.wake?.late ?? false)
                Rectangle {
                    width: parent.width; height: 3; radius: 1.5
                    color: Qt.rgba(1, 1, 1, 0.10)
                    Rectangle {
                        width: parent.width * Math.max(0, Math.min(1, root.deadlineSecs / Math.max(1, root.windowSecs)))
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 3; radius: 1.5
                        color: "#FFC98A"
                        opacity: 0.75
                    }
                }
                Text {
                    id: dl
                    y: 16
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatTime(root.clockDate, "HH:mm") + "  ·  " + Fmt.span(root.deadlineSecs) + " to " + (root.wake?.deadline ?? "06:45")
                    color: Qt.rgba(1, 1, 1, 0.45)
                    font { family: root.fText; pixelSize: 22; weight: Font.Medium; features: { "tnum": 1 } }
                }
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.wake?.late ?? false
                text: Qt.formatTime(root.clockDate, "HH:mm") + "  ·  still counts as up, just not on time"
                color: Qt.rgba(1, 1, 1, 0.45)
                font { family: root.fText; pixelSize: 22; weight: Font.Medium; features: { "tnum": 1 } }
            }
        }
    }
    signal tapped()

    // a slow breath on the key, never a blink
    QtObject {
        id: breathe
        property real v: 0.5 + 0.5 * Math.sin(root.drift * 1.3)
    }
}
