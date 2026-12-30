pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs

// Phase progress as a ring with "done/total" in the middle. The arc rides a spring, so a tick
// visibly lands. Colours come from the caller (Board palette).
Item {
    id: r

    property int total: 0
    property int done: 0
    property real stroke: 10
    property color track: Qt.rgba(0, 0, 0, 0.08)
    property color fillColor: "#34C759"
    property color ink: "#111113"
    property color sub: "#8A8A8F"
    property string fontFamily: Theme.font

    implicitWidth: 120
    implicitHeight: 120
    visible: total > 0

    Spring { id: s; target: r.total > 0 ? r.done / r.total : 0; omega: 12; damping: 0.85; kick: 0.25 }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: r.track
            strokeWidth: r.stroke
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: r.width / 2; centerY: r.height / 2
                radiusX: (r.width - r.stroke) / 2; radiusY: radiusX
                startAngle: -90; sweepAngle: 360
            }
        }
        ShapePath {
            strokeColor: r.fillColor
            strokeWidth: r.stroke
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: r.width / 2; centerY: r.height / 2
                radiusX: (r.width - r.stroke) / 2; radiusY: radiusX
                startAngle: -90
                sweepAngle: 360 * Math.max(0, Math.min(1, s.value))
            }
        }
    }

    Row {
        anchors.centerIn: parent
        Text {
            text: r.done
            color: r.ink
            font { family: r.fontFamily; pixelSize: r.width * 0.3; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
        Text {
            anchors.baseline: parent.children[0].baseline
            text: "/" + r.total
            color: r.sub
            font { family: r.fontFamily; pixelSize: r.width * 0.2; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
    }
}
