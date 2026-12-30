pragma ComponentBehavior: Bound
import QtQuick
import qs

// The turning leaf (shaders/curl.frag). Spans the whole spread; the leaf's front and back are
// captured from two hidden Pages. Progress p (0 = lying on its own side, 1 = landed on the other)
// is a Spring value from Book, so a turn can stop and fall back mid-way.
// The curl keeps the outer edge travelling like a rigid page would (W cos(pi p)), while the
// cylinder radius swells and shrinks with the lift; c is solved from those two each frame.
Item {
    id: root
    property real p: 0
    property int dir: 1                 // +1 right leaf turns left (forward), -1 back
    property real pw: 300
    property real ph: 400
    property string frontDay: ""
    property string frontHalf: "right"
    property string frontKind: "day"
    property string backDay: ""
    property string backHalf: "left"
    property string backKind: "day"

    width: 2 * pw
    height: ph

    readonly property bool softwareRenderer: GraphicsInfo.api === GraphicsInfo.Software

    Page {
        id: frontPage
        x: root.softwareRenderer ? (root.dir > 0 ? root.pw : 0) : 0
        width: root.pw; height: root.ph
        day: root.frontDay; half: root.frontHalf; kind: root.frontKind
        visible: !root.softwareRenderer || root.p < 0.5
    }
    Page {
        id: backPage
        x: root.softwareRenderer ? (root.dir > 0 ? 0 : root.pw) : 0
        width: root.pw; height: root.ph
        day: root.backDay; half: root.backHalf; kind: root.backKind
        visible: !root.softwareRenderer || root.p >= 0.5
    }

    readonly property var curl: {
        const W = pw;
        const t = Math.max(0, Math.min(1, p));
        const lift = Math.sin(Math.PI * t);
        const r = 0.27 * W * lift;
        const e = W * Math.cos(Math.PI * t);
        const pr = Math.PI * r;
        let c = (e + W - pr) / 2;              // outer edge lies on the flat, flipped flap
        if (c > W - pr && r > 0.001) {         // ...or still on the cylinder: solve e = c + r sin((W-c)/r)
            let lo = W - pr, hi = W;
            for (let i = 0; i < 22; i++) {
                const m = (lo + hi) / 2;
                if (m + r * Math.sin((W - m) / r) < e) lo = m; else hi = m;
            }
            c = (lo + hi) / 2;
        }
        const edgeD = (W - c > pr) ? -(W - c - pr) : (r > 0.001 ? r * Math.sin((W - c) / r) : W - c);
        return { c: c, r: r, edgeD: edgeD, amt: lift, ang: 0.11 * lift };
    }

    Loader {
        anchors.fill: parent
        active: !root.softwareRenderer
        sourceComponent: Item {
            anchors.fill: parent
            ShaderEffectSource { id: frontSrc; sourceItem: frontPage; hideSource: true; live: true; visible: false }
            ShaderEffectSource { id: backSrc; sourceItem: backPage; hideSource: true; live: true; visible: false }
            ShaderEffect {
                anchors.fill: parent
                property var frontTex: frontSrc
                property var backTex: backSrc
                readonly property vector2d size: Qt.vector2d(width, height)
                readonly property real c: root.curl.c
                readonly property real r: root.curl.r
                readonly property real ang: root.curl.ang
                readonly property real dir: root.dir
                readonly property real edgeD: root.curl.edgeD
                readonly property real amt: root.curl.amt
                fragmentShader: Qt.resolvedUrl("shaders/curl-2.qsb")
            }
        }
    }
}
