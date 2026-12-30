pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs

// The light on the notch's edge without a shader, for the software renderer: a few thin rings cut
// along the silhouette (hairline, a wash inside it, a little spill outside), all fading into the
// frame. Colours cross over instead of sweeping, and nothing here animates on its own: it is
// painted once per change and then costs nothing.
Item {
    id: root

    required property real islandX
    required property real islandWidth
    required property real islandHeight
    required property var bend
    property color tint: Theme.text
    property real energy: 0
    property real charge: 1

    readonly property real er: Theme.earRadius
    readonly property real br: Math.min(Theme.bottomRadius, islandWidth / 2)
    readonly property real t: Theme.frame
    readonly property real hh: islandHeight
    readonly property real sn: bend.sin
    readonly property real drop: 1 - bend.cos
    readonly property real pad: 6

    // charge counts along the edge from the middle of the lip; on something this flat that is
    // almost exactly a distance from the centre, so a centred clip shows the lit part
    readonly property real turn: Math.atan2(bend.sin, bend.cos)
    readonly property real total: islandWidth / 2 - br * sn + (br + er) * turn + Math.max(0, hh - t - (er + br) * drop)
    readonly property real litHalf: Math.min(islandWidth / 2 + er + pad, charge * total)
    readonly property bool whole: charge >= 0.999 || litHalf >= islandWidth / 2

    // one ring: the silhouette moved out by `a` minus the silhouette moved in by `b`
    component Ring: ShapePath {
        id: ring
        required property real a
        required property real b
        required property real strength
        required property real dx
        readonly property color c: Qt.rgba(root.tint.r, root.tint.g, root.tint.b, Math.min(1, root.energy * strength))
        readonly property color c0: Qt.rgba(root.tint.r, root.tint.g, root.tint.b, 0)
        strokeWidth: -1
        strokeColor: "transparent"
        fillGradient: LinearGradient {
            x1: 0; x2: 0; y1: root.t; y2: root.t + Math.max(3, Math.min(root.er, (root.hh - root.t) * 0.8))
            GradientStop { position: 0; color: ring.c0 }
            GradientStop { position: 1; color: ring.c }
        }
        // left and right touch points, and the arc centres, of the plain silhouette
        readonly property real x0: dx
        readonly property real x1: dx + root.islandWidth
        readonly property real ya: root.er - (root.er - a) * root.bend.cos + root.t
        readonly property real yb: root.er - (root.er + b) * root.bend.cos + root.t
        readonly property real xa: (root.er - a) * root.sn
        readonly property real xb: (root.er + b) * root.sn
        readonly property real ca: root.br + a
        readonly property real cb: Math.max(0.1, root.br - b)
        readonly property real cy: root.hh - root.br
        readonly property real eL: x0 - root.er * root.sn      // ear centres
        readonly property real eR: x1 + root.er * root.sn
        readonly property real cL: x0 + root.br * root.sn      // corner centres
        readonly property real cR: x1 - root.br * root.sn
        startX: eL; startY: root.t + a
        PathArc { x: ring.eL + ring.xa; y: ring.ya; radiusX: Math.max(0.1, root.er - ring.a); radiusY: radiusX }
        PathLine { x: ring.cL - ring.ca * root.sn; y: ring.cy + ring.ca * root.bend.cos }
        PathArc { x: ring.cL; y: root.hh + ring.a; radiusX: ring.ca; radiusY: ring.ca; direction: PathArc.Counterclockwise }
        PathLine { x: ring.cR; y: root.hh + ring.a }
        PathArc { x: ring.cR + ring.ca * root.sn; y: ring.cy + ring.ca * root.bend.cos; radiusX: ring.ca; radiusY: ring.ca; direction: PathArc.Counterclockwise }
        PathLine { x: ring.eR - ring.xa; y: ring.ya }
        PathArc { x: ring.eR; y: root.t + ring.a; radiusX: Math.max(0.1, root.er - ring.a); radiusY: radiusX }
        PathLine { x: ring.eR; y: root.t - ring.b }
        PathArc { x: ring.eR - ring.xb; y: ring.yb; radiusX: root.er + ring.b; radiusY: radiusX; direction: PathArc.Counterclockwise }
        PathLine { x: ring.cR + ring.cb * root.sn; y: ring.cy + ring.cb * root.bend.cos }
        PathArc { x: ring.cR; y: root.hh - ring.b; radiusX: ring.cb; radiusY: ring.cb }
        PathLine { x: ring.cL; y: root.hh - ring.b }
        PathArc { x: ring.cL - ring.cb * root.sn; y: ring.cy + ring.cb * root.bend.cos; radiusX: ring.cb; radiusY: ring.cb }
        PathLine { x: ring.eL + ring.xb; y: ring.yb }
        PathArc { x: ring.eL; y: root.t - ring.b; radiusX: root.er + ring.b; radiusY: radiusX; direction: PathArc.Counterclockwise }
        PathLine { x: ring.eL; y: root.t + ring.a }
    }
    component Rings: Shape {
        id: rings
        property real dx: 0
        Ring { dx: rings.dx; a: 5; b: 0; strength: 0.035 }
        Ring { dx: rings.dx; a: 2.5; b: 0; strength: 0.06 }
        Ring { dx: rings.dx; a: 0; b: 5; strength: 0.05 }
        Ring { dx: rings.dx; a: 0; b: 2.5; strength: 0.08 }
        Ring { dx: rings.dx; a: 0.2; b: 1.2; strength: 0.62 }
    }

    readonly property real reach: er + pad       // how far the drawing sticks out sideways
    Item {
        // the part the charge has left behind (or everything, when it is full)
        x: root.islandX - root.reach
        width: root.islandWidth + 2 * root.reach
        height: root.hh + root.pad
        opacity: root.whole ? 1 : 0.22
        Rings { anchors.fill: parent; dx: root.reach }
    }
    Item {
        visible: !root.whole
        clip: true
        width: 2 * Math.round(root.litHalf)
        x: root.islandX + root.islandWidth / 2 - width / 2
        height: root.hh + root.pad
        Rings { width: root.islandWidth + 2 * root.reach; height: parent.height; x: -(parent.x - root.islandX + root.reach); dx: root.reach }
    }
}
