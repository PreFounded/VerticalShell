import QtQuick
import QtQuick.Shapes
import qs

// Concave fillet filling the top-left corner of an r x r square. Rotate it for the other corners.
Shape {
    width: Theme.frameRadius
    height: Theme.frameRadius
    transformOrigin: Item.Center
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        fillColor: Theme.bg
        strokeWidth: -1
        // 1px lip past the top and left edges so it overlaps the frame strips (no AA seam)
        startX: -1; startY: -1
        PathLine { x: Theme.frameRadius; y: -1 }
        PathLine { x: Theme.frameRadius; y: 0 }
        PathArc { x: 0; y: Theme.frameRadius; radiusX: Theme.frameRadius; radiusY: Theme.frameRadius; direction: PathArc.Counterclockwise }
        PathLine { x: -1; y: Theme.frameRadius }
        PathLine { x: -1; y: -1 }
    }
}
