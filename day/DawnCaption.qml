import QtQuick
import qs

// The clean dawn's caption under the run: "mornings in a row", the best run when it is higher, and the banked
// freezes as small flakes. Centred on `cx` by ink, sitting on the baseline `base`. Fills its parent's
// coordinates (x/y 0) so the flake points it reports are in the dawn's own coordinates.
Item {
    id: c

    property string words: ""
    property int best: 0                 // 0 = hidden
    property int flakes: 0               // flakes laid out (keeps the line still while one lands)
    property int lit: flakes             // flakes shown
    property bool popLast: false         // the last lit flake pops in (a freeze just landed)
    property real cx: 0
    property real base: 0
    property string fontFamily: Theme.font

    readonly property int flakeSize: 24
    readonly property int flakeGap: 12
    readonly property int lead: c.flakes > 0 ? 24 : 0
    readonly property real flakesW: c.flakes > 0 ? c.flakes * flakeSize + (c.flakes - 1) * flakeGap : 0
    readonly property real inkW: line.implicitWidth + c.lead + c.flakesW
    readonly property int x0: Math.round(c.cx - c.inkW / 2)
    // flakes sit on the middle of the capitals
    readonly property real flakeCy: c.base - fm.capitalHeight / 2

    function flakeAt(i) { return Qt.point(c.x0 + line.implicitWidth + c.lead + i * (flakeSize + flakeGap) + flakeSize / 2, c.flakeCy); }
    readonly property point lastFlake: flakeAt(Math.max(0, c.lit - 1))
    readonly property point nextFlake: flakeAt(Math.min(Math.max(0, c.flakes - 1), c.lit))

    FontMetrics { id: fm; font: line.font }

    Text {
        id: line
        x: c.x0
        y: Math.round(c.base - baselineOffset)
        textFormat: Text.StyledText
        text: c.words + (c.best > 0 ? "<font color='#5cffffff'>&nbsp;&nbsp;·&nbsp;&nbsp;best " + c.best + "</font>" : "")
        color: Qt.rgba(1, 1, 1, 0.66)
        font { family: c.fontFamily; pixelSize: 34; weight: Font.Medium; letterSpacing: -0.2; features: { "tnum": 1 } }
    }
    Repeater {
        model: c.flakes
        DawnFlake {
            id: fl
            required property int index
            readonly property bool isNew: c.popLast && index === c.lit - 1
            size: c.flakeSize
            color: "#A8DCFF"
            x: Math.round(c.flakeAt(index).x - size / 2)
            y: Math.round(c.flakeCy - size / 2)
            visible: index < c.lit
            scale: isNew ? pop.value : 1
            Spring { id: pop; target: fl.visible ? 1 : 0.4; omega: 14; damping: 0.42; kick: 0.3 }
        }
    }
}
