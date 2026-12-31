pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.services
import qs.dash
import "../light/tints.js" as Tints

// Top-right pocket. New notifications force it open as popups; hovering the top-right
// corner (or ipc) opens the full inbox instead. VerticalShell owns org.freedesktop.Notifications.
//   qs -c verticalshell ipc call inbox toggle
// Motion: the pocket itself grows out of the frame (Pocket.qml); the first popup rides that
// edge out, later ones come into focus at the top while the rest glide down; popups
// pause while the pointer is over the pocket; the last popup leaves with the pocket.
Pocket {
    id: p
    corner: "tr"
    name: "notifs"
    contentWidth: 352
    pad: 10
    forced: Notifs.popups.length > 0
    // the edge says who: red for critical, else the colour the newest one's app is known by. With one
    // popup it also carries its time left; a repeat runs a glint round it.
    readonly property var newest: Notifs.popups.length > 0 ? Notifs.popups[0] : null
    readonly property string appTint: newest ? Tints.app(newest.appName, newest.desktopEntry, newest.summary) : ""
    lightTint: inbox ? (Notifs.dnd ? Theme.focus : WallPalette.rawA)
             : Notifs.popups.some(w => w.critical) ? Theme.red
             : appTint !== "" ? appTint : WallPalette.rawA
    lightEnergy: inbox ? 0.6 : 0.95
    lightCharge: inbox ? 1 : Notifs.popupLife
    onNewestChanged: if (newest && progress > 0.5) ping()
    Binding { target: Notifs; property: "ageActive"; value: p.open && p.inbox }

    // Which page is showing. Latched: it only changes while the pocket stays open, so closing
    // from the inbox doesn't flip to the (empty) popups page mid-retract, and the forced popups
    // page opening after an inbox session starts on popups.
    property bool inbox: false
    function syncMode() {
        const want = pinned || hoverOpen || peeking;
        if (want || forced) inbox = want;
    }
    onPinnedChanged: syncMode()
    onHoverOpenChanged: syncMode()
    onPeekingChanged: syncMode()
    onForcedChanged: syncMode()

    content: Item {
        // popups: held at full size while a card flies out (else the shrinking pocket clips it
        // mid-exit), then shrinks; arrivals grow it immediately
        implicitHeight: p.inbox ? ((inboxLoader.item?.implicitHeight ?? 0) + 6) : (popupLoader.item?.heldHeight ?? 0)

        // popups <-> inbox: one page loses focus as the other gains it
        Spring { id: page; target: p.inbox ? 1 : 0; omega: 18; damping: 1; kick: 0.35; epsilon: 0.002 }

        Loader {
            id: inboxLoader
            readonly property real soft: Theme.defocus(page.value)
            active: p.inbox || page.value > 0.01
            width: parent.width
            y: 6
            opacity: Math.max(0, page.value * 1.6 - 0.6)
            visible: opacity > 0
            layer.enabled: visible && soft > 0.01
            layer.effect: Defocus { amount: inboxLoader.soft }
            sourceComponent: InboxPage {
                width: inboxLoader.width
            }
        }

        Loader {
            id: popupLoader
            active: !p.inbox || page.value < 0.99
            width: parent.width
            height: 900            // unclipped; the pocket body clips. Tall so every card exists.
            opacity: Math.max(0, 1 - page.value * 2.4)
            visible: opacity > 0
            enabled: !p.inbox
            sourceComponent: NotifList {
                width: popupLoader.width
                height: 900
                cacheBuffer: 900
                interactive: false
                popup: true
                paused: p.hovered
                slideIn: p.progress > 0.5
                retractLast: true
                model: ScriptModel { values: Notifs.popupGroups }
            }
        }
    }

    IpcHandler {
        target: "inbox"
        function toggle(): void { p.toggle() }
        function close(): void { p.close() }
    }
    // Super+Comma (custom keybinds): tap = toggle the inbox pinned, hold = peek while held
    GlobalShortcut {
        appid: "verticalshell"
        name: "inbox"
        description: "Inbox pocket (top-right): tap toggles, hold peeks"
        onPressed: p.keyPressed()
        onReleased: p.keyReleased()
    }
}
