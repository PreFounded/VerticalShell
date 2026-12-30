import QtQuick
import QtQuick.Shapes
import "Tree.js" as Tree

// The sunrise tree (Tree.js), drawn twice: a pre-dawn silhouette and the sunlit tree over it (`light` fades
// one into the other, so the sunrise never repaints per frame). The base sits at (width / 2, height - ground):
// Dawn.qml puts that point on the hill.
//
// The leaf being awarded is not in the canvases: it is its own item at its slot, scaled by `award` (a spring,
// overshoot welcome) with a short glow and a ring of sparks (`pop` 0..1).
Item {
    id: root

    property string history: ""
    property real vigour: 1
    property real light: 0          // 0 silhouette .. 1 sunlit
    property bool awarding: false   // one leaf more than the history, drawn by the overlay
    property real award: 0          // overlay leaf scale (spring value)
    property real pop: 0            // 0..1 glow and sparks around the new leaf

    readonly property int extra: awarding ? 1 : 0
    readonly property real qVigour: Math.round(root.vigour * 40) / 40
    readonly property var lay: {
        if (width <= 0 || height <= 0) return null;
        const L = Tree.layout(history, width, height, qVigour, extra, Tree.counts(history).leaves + 1);
        if (awarding) Tree.hideFrom(L, L.n - 1);
        return L;
    }
    readonly property var newest: awarding && lay ? Tree.leafPx(lay, lay.n - 1) : null
    // base point in this item's coordinates
    readonly property real baseX: lay ? lay.ox : width / 2
    readonly property real baseY: lay ? lay.oy : height

    property bool darkDirty: true
    property bool litDirty: true

    function repaint() {
        if (dark.visible) {
            darkDirty = false;
            dark.requestPaint();
        } else {
            darkDirty = true;
        }
        if (lit.visible) {
            litDirty = false;
            lit.requestPaint();
        } else {
            litDirty = true;
        }
    }
    onLayChanged: repaint()

    Canvas {
        id: dark
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative
        visible: root.light < 0.999
        onVisibleChanged: if (visible && root.darkDirty) { root.darkDirty = false; requestPaint(); }
        onPaint: {
            root.darkDirty = false;
            const ctx = getContext("2d");
            ctx.reset();
            if (!root.lay) return;
            Tree.paint(ctx, root.lay, "dark");
        }
    }
    Canvas {
        id: lit
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative
        opacity: root.light
        visible: root.light > 0.001
        onVisibleChanged: if (visible && root.litDirty) { root.litDirty = false; requestPaint(); }
        onPaint: {
            root.litDirty = false;
            const ctx = getContext("2d");
            ctx.reset();
            if (!root.lay) return;
            Tree.paint(ctx, root.lay, "lit");
        }
    }

    // ------------------------------------------------------------ the awarded leaf
    Item {
        id: award
        visible: root.newest !== null && root.award > 0.001
        x: root.newest ? root.newest.x : 0
        y: root.newest ? root.newest.y : 0
        readonly property real s: root.newest ? root.newest.size : 10

        // warm glow behind it
        Shape {
            id: glow
            readonly property real r: award.s * 7
            x: -r + Math.sin(root.newest?.ang ?? 0) * award.s * 0.8
            y: -r - Math.cos(root.newest?.ang ?? 0) * award.s * 0.8
            width: r * 2; height: r * 2
            opacity: Math.sin(Math.PI * Math.min(1, root.pop)) * 0.95
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: glow.r; centerY: glow.r; centerRadius: glow.r
                    focalX: centerX; focalY: centerY
                    GradientStop { position: 0.0; color: Qt.rgba(1, 0.95, 0.70, 0.95) }
                    GradientStop { position: 0.3; color: Qt.rgba(1, 0.84, 0.48, 0.34) }
                    GradientStop { position: 1.0; color: Qt.rgba(1, 0.8, 0.4, 0) }
                }
                PathAngleArc { centerX: glow.r; centerY: glow.r; radiusX: glow.r; radiusY: glow.r; startAngle: 0; sweepAngle: 360 }
            }
        }

        // sparks flying out
        Repeater {
            model: 9
            Rectangle {
                required property int index
                readonly property real a: index / 9 * Math.PI * 2 + 0.3
                readonly property real dist: award.s * (1.2 + root.pop * 4.2)
                readonly property real c: Math.sin(root.newest?.ang ?? 0) * award.s * 0.8
                readonly property real d: -Math.cos(root.newest?.ang ?? 0) * award.s * 0.8
                width: Math.max(3, award.s * 0.22 * (1 - root.pop * 0.6)); height: width; radius: width / 2
                x: c + Math.cos(a) * dist - width / 2
                y: d + Math.sin(a) * dist - height / 2
                color: index % 3 === 0 ? "#FFF6D8" : "#FFD27A"
                opacity: root.pop > 0 && root.pop < 1 ? Math.pow(1 - root.pop, 1.3) : 0
            }
        }

        // the leaf: grows from its base along its angle
        Canvas {
            id: leaf
            readonly property real s: award.s
            width: s * 2.4; height: s * 2.4
            x: -width / 2; y: -height
            transformOrigin: Item.Bottom
            rotation: (root.newest?.ang ?? 0) * 180 / Math.PI
            scale: Math.max(0, root.award)
            onSChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.reset();
                Tree.paintLeaf(ctx, width / 2, height, 0, s, Tree.hsl(96, 0.62, 0.5), "rgba(255,255,230,0.3)");
            }
        }
    }
}
