pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs

// Small rounded chip. Children go in a centered row. The notch reveals its content as one
// piece; chips themselves only tint on hover and dip when pressed. (`order` is legacy, unused.)
Rectangle {
    id: chip
    default property alias content: row.data
    property alias mouse: mouseArea
    property alias spacing: row.spacing
    property real padding: 10
    property bool interactive: true
    property bool highlighted: false
    signal clicked()
    signal rightClicked()
    signal middleClicked()
    signal scrolled(int delta)

    readonly property bool barShown: QsWindow.window?.shown ?? false

    implicitWidth: row.implicitWidth + padding * 2
    implicitHeight: Theme.chipHeight
    radius: height / 2
    color: highlighted ? Theme.hover : (mouseArea.containsMouse && interactive ? Theme.hover : Theme.chip)
    Behavior on color { ColorAnimation { duration: Theme.durSmall } }
    Behavior on implicitWidth { enabled: chip.barShown; Anim {} }

    // the notch content fades as one; chips only dip a touch when pressed
    Press { id: dip; down: mouseArea.pressed && chip.interactive }
    scale: dip.value

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5
    }

    // under the content (z -1), so clickable children like workspace slots and tray icons get first dibs
    MouseArea {
        id: mouseArea
        z: -1
        anchors.fill: parent
        hoverEnabled: true
        enabled: chip.interactive
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        cursorShape: Qt.PointingHandCursor
        onClicked: event => {
            if (event.button === Qt.RightButton) chip.rightClicked();
            else if (event.button === Qt.MiddleButton) chip.middleClicked();
            else chip.clicked();
        }
        onWheel: event => chip.scrolled(event.angleDelta.y)
    }
}
