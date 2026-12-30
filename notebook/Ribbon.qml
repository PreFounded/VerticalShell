import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import qs
import qs.services

// The ribbon bookmark. It marks today: on today's spread it comes out from under the head of the
// book and lies down the right page in the outer margin (where the dot grid has already faded,
// so it never sits on writing), folds over the bottom edge of the block and ends in a short
// swallowtail just past the board. On any other day only that tail shows, tucked in on the side
// where today is. Satin dyed in a wallpaper hue, pulled toward the boards' warm dark so it reads
// as cloth, not as light. The tail swings on a loose spring whenever the book moves (landing,
// turning, dragging): Book kicks `swing.velocity`.
Item {
    id: root
    property real bodyTop: 0            // where the ribbon starts (top of the page block)
    property real bodyBottom: 400       // book's bottom edge: the tail hangs from here
    property real bodyOpacity: 1        // 1 while it lies on the visible spread
    property real tailLength: 30
    property real ribbonW: 10
    readonly property color dye: {
        const h = WallPalette.b.hslHue < 0 ? 0.06 : WallPalette.b.hslHue;
        const c = Qt.hsla(h, Math.min(0.34, Math.max(0.2, WallPalette.b.hslSaturation)), 0.31, 1);
        return Qt.tint(c, Qt.rgba(0.30, 0.22, 0.16, 0.34));
    }
    readonly property color shade: Qt.darker(dye, 1.55)
    readonly property color lit: Qt.lighter(dye, 1.32)
    readonly property alias swing: swingSpring

    width: ribbonW
    Spring { id: swingSpring; target: 0; omega: 6.2; damping: 0.16; kick: 0 }

    // the length lying on the page: a soft contact shadow (hardware GL only), then the satin
    Loader {
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: RectangularShadow {
            x: 1; y: root.bodyTop + 3
            width: root.ribbonW; height: root.bodyBottom - root.bodyTop - 3
            blur: 5; radius: 1; spread: 0
            offset: Qt.vector2d(1.2, 1)
            color: Qt.rgba(0, 0, 0, 0.5)
            opacity: root.bodyOpacity
            visible: opacity > 0.01
        }
    }
    Item {
        y: root.bodyTop
        width: root.ribbonW
        height: root.bodyBottom - root.bodyTop
        opacity: root.bodyOpacity
        visible: opacity > 0.01
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: root.shade }
                GradientStop { position: 0.38; color: root.lit }
                GradientStop { position: 0.62; color: root.dye }
                GradientStop { position: 1; color: root.shade }
            }
        }
        // comes out from under the headband: in shadow for its first few px
        Rectangle {
            width: parent.width; height: 14
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.55) }
                GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0) }
            }
        }
        // where it folds over the bottom edge of the block and turns down out of the book
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width; height: 12
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0) }
                GradientStop { position: 0.75; color: Qt.rgba(0, 0, 0, 0.32) }
                GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.12) }
            }
        }
    }

    // the tail: hangs from the bottom edge, swallowtail-cut, swinging about its top
    Item {
        id: tail
        y: root.bodyBottom - 3
        width: root.ribbonW
        height: root.tailLength
        transformOrigin: Item.Top
        rotation: Math.max(-35, Math.min(35, swingSpring.value))
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: "transparent"
                strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: root.ribbonW; y2: 0
                    GradientStop { position: 0; color: root.shade }
                    GradientStop { position: 0.38; color: root.lit }
                    GradientStop { position: 0.62; color: root.dye }
                    GradientStop { position: 1; color: root.shade }
                }
                startX: 0; startY: 0
                PathLine { x: root.ribbonW; y: 0 }
                PathLine { x: root.ribbonW; y: root.tailLength }
                PathLine { x: root.ribbonW / 2; y: root.tailLength - root.ribbonW * 0.95 }
                PathLine { x: 0; y: root.tailLength }
                PathLine { x: 0; y: 0 }
            }
        }
        // turning out from under the board: darker at the top
        Rectangle {
            width: root.ribbonW; height: 8
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.45) }
                GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0) }
            }
        }
    }
}
