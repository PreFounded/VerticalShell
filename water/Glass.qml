import QtQuick
import QtQuick.Shapes
import qs

// One drinking glass, chunky sticker style: a rounded tapered tumbler with a thick dark outline,
// a darker 3D bottom edge and a soft floor shadow, a shine stroke, and blue water inside.
// The water level rides a springy fill; hover lifts the glass; pulse() pops and wobbles it once
// (the overlay calls it on the glass that was just filled).
Item {
    id: g

    property bool filled: false
    property bool floorShadow: true     // the soft shadow under the glass; the Board's strip turns it off (set false there)
    signal clicked()

    readonly property color surfaceBlue: "#1CB0F6"
    readonly property color deepBlue: "#1475D6"
    readonly property color bandBlue: "#8BDDFF"
    readonly property color ink: "#0B1E33"   // the thick outline

    readonly property bool hovered: mouse.containsMouse
    readonly property real gw: 70
    readonly property real gh: 94
    readonly property real taper: 0.13       // bottom inset per side, as a fraction of gw
    readonly property real stroke: 6
    readonly property real inset: 6          // water sits this far inside the outline
    readonly property real liftRoom: 12

    width: gw
    height: gh + liftRoom + 10

    // outline x at height y (left side); the right side mirrors it
    function xo(y) { return gw * taper * (y / gh); }
    function xi(y) { return xo(y) + inset; }

    // polygon with rounded corners (radius per vertex, 0 = sharp), as a polyline
    function roundPoly(pts, rs) {
        const out = [];
        const n = pts.length;
        for (let i = 0; i < n; i++) {
            const p1 = pts[i], r = rs[i];
            if (r <= 0) { out.push(p1); continue; }
            const p0 = pts[(i - 1 + n) % n], p2 = pts[(i + 1) % n];
            const d0 = Math.hypot(p0.x - p1.x, p0.y - p1.y), d2 = Math.hypot(p2.x - p1.x, p2.y - p1.y);
            const r0 = Math.min(r, d0 / 2), r2 = Math.min(r, d2 / 2);
            const a = Qt.point(p1.x + (p0.x - p1.x) / d0 * r0, p1.y + (p0.y - p1.y) / d0 * r0);
            const b = Qt.point(p1.x + (p2.x - p1.x) / d2 * r2, p1.y + (p2.y - p1.y) / d2 * r2);
            for (let k = 0; k <= 6; k++) {
                const t = k / 6, u = 1 - t;
                out.push(Qt.point(u * u * a.x + 2 * u * t * p1.x + t * t * b.x, u * u * a.y + 2 * u * t * p1.y + t * t * b.y));
            }
        }
        out.push(out[0]);
        return out;
    }

    readonly property var bodyPts: roundPoly([Qt.point(0, 0), Qt.point(xo(gh), gh), Qt.point(gw - xo(gh), gh), Qt.point(gw, 0)],
                                             [5, 16, 16, 5])

    // springs: fill (sloshes past full and settles), hover lift, pop + wobble on pulse
    Spring { id: fill; target: g.filled ? 1 : 0; omega: 10; damping: 0.5; kick: 0.3 }
    Spring { id: lift; target: g.hovered ? 1 : 0; omega: 20; damping: 0.7; kick: 0.3 }
    Spring { id: pop; target: 1; omega: 16; damping: 0.32 }
    Spring { id: wob; target: 0; omega: 15; damping: 0.22 }
    function pulse() {
        pop.velocity = 3.4; pop.settled = false;
        wob.velocity = (Math.random() < 0.5 ? -1 : 1) * 120; wob.settled = false;
    }

    // water geometry
    readonly property real yBottom: gh - inset
    readonly property real yFull: 16
    readonly property real f: Math.max(0, Math.min(1.08, fill.value))
    readonly property real yTop: yBottom - f * (yBottom - yFull)

    // soft floor shadow (stays on the floor while the glass lifts)
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: g.liftRoom + g.gh + 3
        width: g.gw * (0.78 - 0.12 * lift.value)
        height: 9
        radius: 4.5
        visible: g.floorShadow
        color: Qt.rgba(0, 0, 0, 0.38 - 0.12 * lift.value)
    }

    Item {
        id: body
        width: g.gw
        height: g.gh
        y: g.liftRoom - 9 * lift.value
        transform: [
            Rotation { origin.x: g.gw / 2; origin.y: g.gh; angle: wob.value },
            Scale { origin.x: g.gw / 2; origin.y: g.gh; xScale: pop.value; yScale: pop.value }
        ]

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer

            // 3D bottom edge: the outline shape again, a few px lower, in the ink colour
            ShapePath {
                strokeColor: g.ink
                strokeWidth: g.stroke
                joinStyle: ShapePath.RoundJoin
                fillColor: g.ink
                PathPolyline { path: g.bodyPts.map(p => Qt.point(p.x, p.y + 5)) }
            }
            // glass body: frosted, lighter when hovered
            ShapePath {
                strokeWidth: -1
                strokeColor: "transparent"
                // opaque, so the ink 3D edge underneath only shows below the glass
                fillColor: g.hovered ? "#E4F6FF" : "#CDEBFA"
                PathPolyline { path: g.bodyPts }
            }
            // water
            ShapePath {
                strokeWidth: -1
                strokeColor: "transparent"
                fillGradient: LinearGradient {
                    x1: 0; y1: g.yTop
                    x2: 0; y2: g.yBottom
                    GradientStop { position: 0; color: g.surfaceBlue }
                    GradientStop { position: 1; color: g.deepBlue }
                }
                PathPolyline {
                    path: g.f < 0.01 ? [] : g.roundPoly([Qt.point(g.xi(g.yTop), g.yTop), Qt.point(g.xi(g.yBottom), g.yBottom),
                                                         Qt.point(g.gw - g.xi(g.yBottom), g.yBottom), Qt.point(g.gw - g.xi(g.yTop), g.yTop)],
                                                        [0, 10, 10, 0])
                }
            }
            // light band on the water surface
            ShapePath {
                fillColor: "transparent"
                strokeColor: g.bandBlue
                strokeWidth: g.f < 0.04 ? -1 : 4
                capStyle: ShapePath.RoundCap
                PathPolyline { path: [Qt.point(g.xi(g.yTop) + 3, g.yTop + 2), Qt.point(g.gw - g.xi(g.yTop) - 3, g.yTop + 2)] }
            }
            // shine: a rounded white stroke down the upper left of the glass
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.rgba(1, 1, 1, 0.85)
                strokeWidth: 6
                capStyle: ShapePath.RoundCap
                PathPolyline { path: [Qt.point(g.xo(14) + 13, 14), Qt.point(g.xo(46) + 13, 46)] }
            }
            // thick outline, rim included
            ShapePath {
                fillColor: "transparent"
                strokeColor: g.ink
                strokeWidth: g.stroke
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.RoundCap
                PathPolyline { path: g.bodyPts }
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.margins: -10
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: g.clicked()
    }
}
