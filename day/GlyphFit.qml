import QtQuick

// A run of display glyphs measured by its ink (tight bounds), not its line box, and scaled evenly
// by `k`. The item's own box is exactly the ink: x/y/width/height place the visible shape, so
// callers can align ink edges to other ink edges (optical alignment).
Item {
    id: g

    property string text: ""
    property string family: ""
    property color color: "black"
    property real k: 1

    readonly property rect tight: m.tightBoundingRect
    readonly property real inkW: tight.width
    readonly property real inkH: tight.height

    width: inkW * k
    height: inkH * k

    TextMetrics {
        id: m
        text: g.text
        font { family: g.family; pixelSize: 200; features: { "tnum": 1 } }
    }
    Text {
        id: t
        text: g.text
        color: g.color
        font: m.font
        // tight box's top-left to (0,0), then scale about that point
        x: -g.tight.x
        y: -(t.baselineOffset + g.tight.y)
        transform: Scale {
            origin.x: g.tight.x
            origin.y: t.baselineOffset + g.tight.y
            xScale: g.k
            yScale: g.k
        }
    }
}
