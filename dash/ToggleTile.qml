pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.dash.right

// State tile: icon, label, sub line. Calm glass when things are normal; `alert` tints it
// (soft wash + coloured glyph and sub) so only the abnormal states stand out.
// `active` just fills the glyph (on, but nothing to worry about).
// `wide`: icon on the left, text beside it, room on the right for an accessory
// (put it in `accessory`, e.g. a Switch); the body click is still `clicked()`.
Item {
    id: root
    property string icon
    property string label
    property string sub: ""
    property bool active: false
    property bool alert: false
    property color tint: Theme.orange
    property bool wide: false
    property bool expanded: false       // wide tiles that own an inline list
    default property alias accessory: acc.data
    signal clicked()

    implicitWidth: wide ? 180 : 110
    implicitHeight: wide ? 58 : 64
    activeFocusOnTab: true
    Keys.onSpacePressed: { press.tap(); clicked() }
    Keys.onReturnPressed: { press.tap(); clicked() }
    Keys.onEnterPressed: { press.tap(); clicked() }

    readonly property color glyphColor: alert ? tint : Theme.text
    readonly property color subColor: alert ? Qt.rgba(tint.r, tint.g, tint.b, 0.9) : Theme.textDim

    // Everything visible sinks as one piece; the MouseArea keeps its size, so a click near the
    // edge never slips off a tile that just shrank away from the pointer.
    Touch { id: press; down: mouse.pressed; depth: root.wide ? 0.035 : 0.05 }

    Rectangle {
        id: tile
        anchors.fill: parent
        radius: 18
        color: root.alert ? Qt.rgba(root.tint.r, root.tint.g, root.tint.b, mouse.containsMouse ? 0.22 : 0.16)
             : root.expanded ? Qt.rgba(1, 1, 1, 0.13)
             : mouse.containsMouse ? Qt.rgba(1, 1, 1, 0.11) : Qt.rgba(1, 1, 1, 0.07)
        border.width: root.activeFocus ? 1.5 : 0
        border.color: Qt.rgba(1, 1, 1, 0.45)
        scale: press.value
        Behavior on color { ColorAnimation { duration: Theme.durNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.curveStandard } }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    // compact: glyph on top, label + sub under it
    Column {
        id: compact
        visible: !root.wide
        anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
        spacing: 2
        transform: Scale { origin.x: root.width / 2 - compact.x; origin.y: root.height / 2 - compact.y; xScale: press.value; yScale: press.value }
        SwapSymbol {
            text: root.icon
            iconSize: 20
            fill: root.active || root.alert ? 1 : 0
            color: root.glyphColor
            Behavior on color { ColorAnimation { duration: Theme.durNormal } }
        }
        Text {
            width: parent.width
            text: root.label
            elide: Text.ElideRight
            color: Theme.text
            font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
        }
        Item {
            visible: root.sub.length > 0
            width: parent.width
            height: sub1.implicitHeight
            MorphText {
                id: sub1
                maxWidth: parent.width
                text: root.sub
                color: root.subColor
                font { family: Theme.font; pixelSize: 11 }
                Behavior on color { ColorAnimation { duration: Theme.durNormal } }
            }
        }
    }

    // wide: glyph disc on the left, two lines, accessory on the right
    Row {
        id: wideRow
        visible: root.wide
        anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
        spacing: 9
        transform: Scale { origin.x: root.width / 2 - wideRow.x; origin.y: root.height / 2 - wideRow.y; xScale: press.value; yScale: press.value }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 34; height: 34; radius: 17
            color: root.alert ? Qt.rgba(root.tint.r, root.tint.g, root.tint.b, 0.2) : Qt.rgba(1, 1, 1, root.active ? 0.14 : 0.07)
            Behavior on color { ColorAnimation { duration: Theme.durNormal } }
            SwapSymbol {
                anchors.centerIn: parent
                text: root.icon
                iconSize: 18
                fill: root.active || root.alert ? 1 : 0
                color: root.glyphColor
                Behavior on color { ColorAnimation { duration: Theme.durNormal } }
            }
        }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: root.width - 10 - 34 - 9 - acc.width - 14
            spacing: 1
            Text {
                width: parent.width
                text: root.label
                elide: Text.ElideRight
                color: Theme.text
                font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
            }
            Item {
                visible: root.sub.length > 0
                width: parent.width
                height: sub2.implicitHeight
                MorphText {
                    id: sub2
                    maxWidth: parent.width
                    text: root.sub
                    color: root.subColor
                    font { family: Theme.font; pixelSize: 11 }
                    Behavior on color { ColorAnimation { duration: Theme.durNormal } }
                }
            }
        }
    }
    Item {
        id: acc
        visible: root.wide
        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
        width: childrenRect.width
        height: childrenRect.height
        transform: Scale { origin.x: root.width / 2 - acc.x; origin.y: root.height / 2 - acc.y; xScale: press.value; yScale: press.value }
    }
}
