pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.notif

// Notification history, one card per app (repeats stack under a count badge). Click a card to
// act on it (default action, else focus the app), chevron to expand, swipe away, or clear all.
ColumnLayout {
    id: root
    spacing: 10

    RowLayout {
        Layout.fillWidth: true
        Text {
            text: Notifs.count ? `${Notifs.count} notification${Notifs.count === 1 ? "" : "s"}` : "Notifications"
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
        }
        Item { Layout.fillWidth: true }
        Rectangle {
            visible: Notifs.undoCount > 0 && Notifs.count === 0
            implicitWidth: undoText.implicitWidth + 20
            implicitHeight: 24
            radius: 12
            scale: undoPress.value
            Press { id: undoPress; down: undoMouse.pressed }
            color: undoMouse.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28) : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            Text {
                id: undoText
                anchors.centerIn: parent
                text: `Cleared ${Notifs.undoCount} · Undo`
                color: Theme.text
                font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.DemiBold }
            }
            MouseArea {
                id: undoMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Notifs.undoClear()
            }
        }
        Rectangle {
            visible: Notifs.count > 0
            implicitWidth: clearText.implicitWidth + 20
            implicitHeight: 24
            radius: 12
            scale: clearPress.value
            Press { id: clearPress; down: clearMouse.pressed }
            color: clearMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            Text {
                id: clearText
                anchors.centerIn: parent
                text: "Clear all"
                color: Theme.text
                font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.Medium }
            }
            MouseArea {
                id: clearMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Notifs.clearAll()
            }
        }
    }

    // sized from the cards' final heights (no lag behind the pocket), held tall while cards
    // fly out so they aren't clipped away; the gap closes after
    NotifList {
        id: list
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(heldHeight, 430)
        // always visible: an invisible ListView builds no delegates, so it could never measure
        clip: true
        cacheBuffer: 2000
        model: ScriptModel { values: Notifs.groups }
    }

    // empty state (waits for the last card to finish leaving)
    Column {
        id: empty
        // focuses in when the last card has gone; sharp from the start if it was already empty
        readonly property real soft: Theme.defocus(calm.value)
        Spring { id: calm; target: empty.visible ? 1 : 0; omega: 14; damping: 1; kick: 0.2; epsilon: 0.002 }
        opacity: Theme.emerge(calm.value)
        layer.enabled: visible && soft > 0.01
        layer.effect: Defocus { amount: empty.soft }
        Layout.fillWidth: true
        Layout.topMargin: 18
        Layout.bottomMargin: 18
        visible: Notifs.count === 0 && list.exiting === 0
        spacing: 8
        MaterialSymbol {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Notifs.dnd ? "do_not_disturb_on" : "notifications_paused"
            iconSize: 34
            color: Qt.rgba(1, 1, 1, 0.25)
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Notifs.dnd ? "Focus is on, popups are silenced" : "All caught up"
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 12 }
        }
    }
}
