pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// Notch Drop host: capture card ("todo") and result pill ("todoPill").
Item {
    id: root
    anchors.fill: parent

    required property string mode
    required property real todoReveal
    required property real todoPillReveal

    readonly property real cardImplicitHeight: 108
    readonly property real todoW: 560
    readonly property real todoH: Theme.frame + 108
    readonly property real todoPillW: 2 * Math.round(Math.max(190, Math.min(400, (todoPillLoader.item?.implicitWidth ?? 150) + 40)) / 2)
    readonly property real todoPillH: Theme.frame + 30

    function focusField() { todoLoader.item?.focusField(); }

    // Notch Drop card: laid out at the card's final size, anchored to the notch's
    // bottom edge so it rides down with it, revealed off the shape like the others
    Item {
        id: todoLayer
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: root.todoW
        height: root.todoH
        opacity: Theme.emerge(root.todoReveal)
        scale: 0.94 + 0.06 * root.todoReveal
        transformOrigin: Item.Top
        visible: opacity > 0.01 || root.mode === "todo"
        readonly property real soft: Theme.defocus(root.todoReveal)
        layer.enabled: soft > 0.01 && opacity > 0.01
        layer.effect: Defocus { amount: todoLayer.soft }

        Loader {
            id: todoLoader
            y: Theme.frame
            width: root.todoW
            height: root.cardImplicitHeight
            active: root.mode === "todo" || root.todoReveal > 0.01
            onLoaded: {
                if (root.mode === "todo") {
                    item.syncText();
                    item.focusField();
                }
            }
            sourceComponent: NotchTodo {
                width: implicitWidth
                height: implicitHeight
                active: root.mode === "todo"
                reveal: root.todoReveal
            }
        }
    }

    // Notch Drop pill: busy dot, tick, or amber + pending (click reopens the card)
    Item {
        id: todoPillLayer
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: root.todoPillW
        height: root.todoPillH
        opacity: Theme.emerge(root.todoPillReveal)
        scale: 0.92 + 0.08 * root.todoPillReveal
        visible: opacity > 0.01
        readonly property real soft: Theme.defocus(root.todoPillReveal)
        layer.enabled: soft > 0.01 && visible
        layer.effect: Defocus { amount: todoPillLayer.soft }

        MouseArea {
            anchors.fill: parent
            enabled: root.mode === "todoPill" && TodoDrop.phase === "fail"
            cursorShape: Qt.PointingHandCursor
            onClicked: TodoDrop.show()
        }
        Loader {
            id: todoPillLoader
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: Theme.frame / 2
            active: root.mode === "todoPill" || root.todoPillReveal > 0.01
            sourceComponent: NotchTodoPill {}
        }
    }
}
