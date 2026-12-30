import QtQuick
import QtQuick.Shapes

// One band of water: everything above a wavy edge at y = 0 (the item's own y is the surface line).
// The edge is periodic over `tile`, so the path is built once, one tile wider than the screen, and
// motion is only a sideways slide (`shift`): nothing is re-tessellated per frame.
Shape {
    id: w

    property real tile: 1280
    property real span: 2560                 // screen width
    property real depth: 3200                // how far the body reaches up past the screen top
    // [harmonic (whole waves per tile), amplitude px, phase rad]
    property var waves: [[2, 9, 0], [3, 5, 1.3]]
    property color deep: "black"             // colour high up in the body
    property color edge: "black"             // colour just above the surface
    property real gradientSpan: 900          // px above the edge over which top fades to edge
    property color line: "transparent"       // a lighter rim along the surface
    property real lineWidth: 1.5
    property real shift: 0                   // any value, wraps to the tile

    width: span + tile
    height: 1
    x: -(((shift % tile) + tile) % tile)
    preferredRendererType: Shape.CurveRenderer

    readonly property var edgePts: {
        const out = [];
        const n = Math.ceil((span + tile) / tile * 72);
        const step = (span + tile) / n;
        for (let i = 0; i <= n; i++) {
            const px = i * step;
            let py = 0;
            for (const v of waves) py += v[1] * Math.sin(2 * Math.PI * v[0] * px / tile + v[2]);
            out.push(Qt.point(px, py));
        }
        return out;
    }
    readonly property var bodyPts: [Qt.point(0, -depth)].concat(edgePts, [Qt.point(span + tile, -depth)])

    ShapePath {
        strokeWidth: -1
        strokeColor: "transparent"
        fillGradient: LinearGradient {
            x1: 0; y1: -w.gradientSpan
            x2: 0; y2: 0
            GradientStop { position: 0; color: w.deep }
            GradientStop { position: 1; color: w.edge }
        }
        PathPolyline { path: w.bodyPts }
    }
    ShapePath {
        fillColor: "transparent"
        strokeColor: w.line
        strokeWidth: w.line.a > 0 ? w.lineWidth : -1
        capStyle: ShapePath.FlatCap
        PathPolyline { path: w.edgePts }
    }
}
