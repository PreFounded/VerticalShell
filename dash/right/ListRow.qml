pragma ComponentBehavior: Bound
import QtQuick
import qs

// One row in an inline list (networks, Bluetooth devices, audio outputs):
// glyph, name, optional detail, trailing glyph (check / lock / spinner text).
Item {
    id: root
    property string icon
    property string text
    property string detail: ""
    property string trailing: ""        // material symbol on the right
    property bool current: false
    property bool enabled: true
    signal clicked()

    implicitHeight: 36
    opacity: enabled ? 1 : 0.58
    activeFocusOnTab: enabled
    Keys.onSpacePressed: if (enabled) { press.tap(); clicked() }
    Keys.onReturnPressed: if (enabled) { press.tap(); clicked() }
    Keys.onEnterPressed: if (enabled) { press.tap(); clicked() }

    Touch { id: press; down: m.pressed; depth: 0.025 }

    // the face scales, the MouseArea doesn't: a click near the edge never slips off the row
    Item {
        anchors.fill: parent
        scale: press.value
        Rectangle {
            anchors.fill: parent
            radius: 12
            color: (m.containsMouse || root.activeFocus) && root.enabled ? Qt.rgba(1, 1, 1, m.pressed ? 0.14 : 0.09) : "transparent"
            border.width: root.activeFocus ? 1 : 0
            border.color: Qt.rgba(1, 1, 1, 0.35)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
        }
        SwapSymbol {
            id: glyph
            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: root.icon
            iconSize: 17
            fill: root.current ? 1 : 0
            color: root.current ? Theme.text : Theme.textDim
        }
        Text {
            anchors { left: glyph.right; leftMargin: 10; right: det.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            text: root.text
            elide: Text.ElideRight
            color: Theme.text
            font { family: Theme.font; pixelSize: Theme.textBody; weight: root.current ? Font.DemiBold : Font.Normal }
        }
        Text {
            id: det
            anchors { right: tr.visible ? tr.left : parent.right; rightMargin: tr.visible ? 8 : 10; verticalCenter: parent.verticalCenter }
            text: root.detail
            color: Theme.textDim
            font { family: Theme.font; pixelSize: Theme.textCaption; features: { "tnum": 1 } }
        }
        SwapSymbol {
            id: tr
            visible: root.trailing.length > 0
            anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
            text: root.trailing
            iconSize: 16
            fill: 1
            color: root.current ? Theme.green : Theme.textDim
        }
    }
    MouseArea {
        id: m
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
