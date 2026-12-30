pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// Notch Chrono host: fixed-size hardware timer & stopwatch card ("chrono").
Item {
    id: root
    anchors.fill: parent

    required property string mode
    required property real chronoReveal
    property bool alive: mode === "chrono" || chronoReveal > 0.01

    readonly property real cardImplicitHeight: 162
    readonly property real chronoW: 420
    readonly property real chronoH: Theme.frame + 162

    function focusField() { chronoLoader.item?.focusField(); }

    // Chrono card: laid out at the fixed 420x162 hardware size, anchored to the
    // notch bottom edge so it rides down smoothly with Bar.qml springs.
    Item {
        id: chronoLayer
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: root.chronoW
        height: root.chronoH
        opacity: Theme.emerge(root.chronoReveal)
        scale: 0.97 + 0.03 * root.chronoReveal
        transformOrigin: Item.Bottom
        visible: opacity > 0.01 || root.mode === "chrono"
        readonly property real soft: Theme.defocus(root.chronoReveal)
        layer.enabled: soft > 0.01 && opacity > 0.01
        layer.effect: Defocus { amount: chronoLayer.soft }

        Loader {
            id: chronoLoader
            y: Theme.frame
            width: root.chronoW
            height: root.cardImplicitHeight
            active: root.alive
            onLoaded: if (Chrono.open || root.mode === "chrono") item.focusField()
            sourceComponent: NotchChrono {
                width: implicitWidth
                height: implicitHeight
                active: root.mode === "chrono"
                reveal: root.chronoReveal
            }
        }
    }
}
