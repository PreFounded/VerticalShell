import QtQuick

// EdgeLight for a free card: name the card, say where on it the light comes from (0..1). A second
// pool follows the pointer along the edge. A sibling of the card, declared after it.
EdgeLight {
    id: root
    required property Rectangle target
    property real fromX: 0.5
    property real fromY: 0

    kind: EdgeLight.Card
    x: target.x - pad
    y: target.y - pad
    width: target.width + pad * 2
    height: target.height + pad * 2
    scale: target.scale
    fade: target.opacity
    geoA: Qt.vector4d(pad, pad, target.width, target.height)
    geoB: Qt.vector4d(target.radius, 0, pad + target.width * fromX, pad + target.height * fromY)
    lampOn: energy > 0 && hover.hovered
    lampAt: Qt.point(hover.point.position.x + pad, hover.point.position.y + pad)
    HoverHandler { id: hover; parent: root.target }
}
