pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import qs
import qs.services

// Dynamic-island notch silhouette: soft depth shadow, notebook mouth glow, and single-path
// concave ears + convex bottom corners.
Item {
    id: root

    required property real islandX
    required property real islandY
    required property real islandWidth
    required property real islandHeight
    required property var bend     // {sin, cos}: how far the ear and corner arcs turn, notch.js bend()
    required property real progress
    required property real mouthGlow

    // Shadows & glow require hardware shaders; skip cleanly in software renderer mode
    Loader {
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: Item {
            anchors.fill: parent

            // soft depth shadow under the notch, deepens with the shape
            RectangularShadow {
                x: root.islandX
                y: root.islandY
                width: root.islandWidth
                height: root.islandHeight
                radius: Theme.bottomRadius
                blur: 20
                spread: 0
                offset: Qt.vector2d(0, 5)
                color: Qt.rgba(0, 0, 0, 0.40)
                opacity: root.progress
                visible: opacity > 0.01
            }

            // Notebook mouth: wallpaper-coloured light spilling from under the lip (the black
            // shape covers its upper half, so only the underside glows)
            RectangularShadow {
                x: root.islandX + 34
                width: Math.max(0, root.islandWidth - 68)
                y: root.islandY + root.islandHeight - 10
                height: 10
                radius: 5
                blur: 34
                spread: 6
                color: Qt.lighter(WallPalette.a, 1.15)
                opacity: root.mouthGlow
                visible: opacity > 0.01
            }
            RectangularShadow {
                x: root.islandX + 60
                width: Math.max(0, root.islandWidth - 120)
                y: root.islandY + root.islandHeight - 4
                height: 4
                radius: 2
                blur: 9
                spread: 1
                color: Qt.lighter(WallPalette.a, 1.5)
                opacity: root.mouthGlow
                visible: opacity > 0.01
            }
        }
    }

    // notch + both ears as ONE path (no seams), 1px lip up into the screen edge
    Shape {
        id: notchShape
        x: 0
        y: root.islandY
        width: root.width
        height: root.islandHeight + Theme.earRadius
        preferredRendererType: Shape.CurveRenderer
        readonly property real x0: root.islandX
        readonly property real x1: root.islandX + root.islandWidth
        readonly property real t: Theme.frame
        readonly property real hh: root.islandHeight
        readonly property real er: Theme.earRadius
        readonly property real br: Math.min(Theme.bottomRadius, root.islandWidth / 2)

        // Ear and corner keep their true radius at any depth and simply turn less when the notch is
        // shallow, so the resting sliver is one smooth S instead of two flattened quarter circles.
        // They touch at x0 / x1; past er + br there is a straight side between them.
        readonly property real sn: root.bend.sin
        readonly property real drop: 1 - root.bend.cos
        readonly property real earY: t + er * drop
        readonly property real corY: hh - br * drop

        ShapePath {
            fillColor: Theme.bg
            strokeColor: "transparent"
            strokeWidth: -1
            startX: notchShape.x0 - notchShape.er * notchShape.sn; startY: -1
            PathLine { x: notchShape.x0 - notchShape.er * notchShape.sn; y: notchShape.t }
            // left ear (concave)
            PathArc { x: notchShape.x0; y: notchShape.earY; radiusX: notchShape.er; radiusY: notchShape.er }
            PathLine { x: notchShape.x0; y: notchShape.corY }
            // bottom corners (convex)
            PathArc { x: notchShape.x0 + notchShape.br * notchShape.sn; y: notchShape.hh; radiusX: notchShape.br; radiusY: notchShape.br; direction: PathArc.Counterclockwise }
            PathLine { x: notchShape.x1 - notchShape.br * notchShape.sn; y: notchShape.hh }
            PathArc { x: notchShape.x1; y: notchShape.corY; radiusX: notchShape.br; radiusY: notchShape.br; direction: PathArc.Counterclockwise }
            PathLine { x: notchShape.x1; y: notchShape.earY }
            // right ear (concave)
            PathArc { x: notchShape.x1 + notchShape.er * notchShape.sn; y: notchShape.t; radiusX: notchShape.er; radiusY: notchShape.er }
            PathLine { x: notchShape.x1 + notchShape.er * notchShape.sn; y: -1 }
            PathLine { x: notchShape.x0 - notchShape.er * notchShape.sn; y: -1 }
        }
    }
}
