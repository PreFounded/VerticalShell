import QtQuick
import QtQuick.Shapes

// A small six-spoke snowflake drawn as strokes (the clean dawn's freeze mark). Crisper than an icon font at
// the sizes it is used (14..26 px) and it scales without hinting jumps while it flies.
Item {
    id: f

    property real size: 18
    property color color: "#9ED8FF"
    property real stroke: Math.max(1.4, size * 0.095)

    width: size
    height: size

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: f.color
            strokeWidth: f.stroke
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            // six spokes, each with a little V branch a bit past halfway out
            PathSvg {
                path: {
                    const c = f.size / 2, r = f.size / 2 - f.stroke, b = r * 0.56, bl = r * 0.36;
                    let d = "";
                    for (let k = 0; k < 6; k++) {
                        const a = Math.PI / 2 + k * Math.PI / 3;
                        const ux = Math.cos(a), uy = -Math.sin(a);
                        d += `M ${c} ${c} L ${c + ux * r} ${c + uy * r} `;
                        const bx = c + ux * b, by = c + uy * b;
                        for (const s of [-1, 1]) {
                            const a2 = a + s * Math.PI / 4;
                            d += `M ${bx} ${by} L ${bx + Math.cos(a2) * bl} ${by - Math.sin(a2) * bl} `;
                        }
                    }
                    return d;
                }
            }
        }
    }
}
