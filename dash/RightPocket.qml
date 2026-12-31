pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Widgets
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import qs
import qs.services

// Bottom-right pocket: date + tray, media, volume/output, radios, state tiles.
//   hover the bottom-right corner, or Super+N;  qs -c verticalshell ipc call right toggle
Pocket {
    id: p
    corner: "br"
    name: "right"
    contentWidth: 356
    lightTint: Notifs.dnd ? Theme.focus : WallPalette.rawA
    onOpened: Sys.refresh()
    Binding { target: Sys; property: "watching"; value: p.open }

    content: ColumnLayout {
        spacing: 12
        readonly property bool drivesSize: controls.drivesSize

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumHeight: 30
            spacing: 10
            SystemClock { id: clock; precision: SystemClock.Minutes }
            Text {
                Layout.leftMargin: 4
                Layout.alignment: Qt.AlignVCenter
                text: Qt.locale("en_US").toString(clock.date, "dddd, d MMMM")
                color: Theme.textDim
                font { family: Theme.font; pixelSize: 13; weight: Font.Medium }
            }
            Item { Layout.fillWidth: true }
            Flow {
                Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
                Layout.maximumWidth: 200
                spacing: 4
                layoutDirection: Qt.RightToLeft
                Repeater {
                    model: SystemTray.items
                    Rectangle {
                        id: trayItem
                        required property SystemTrayItem modelData
                        width: 30; height: 30; radius: 15
                        color: trayMouse.containsMouse ? Theme.hover : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                        scale: trayPress.value
                        Press { id: trayPress; down: trayMouse.pressed; depth: 0.12 }
                        IconImage {
                            anchors.centerIn: parent
                            implicitSize: 17
                            source: trayItem.modelData.icon
                        }
                        QsMenuAnchor {
                            id: menuAnchor
                            menu: trayItem.modelData.menu
                            anchor.item: trayItem
                            anchor.edges: Edges.Top
                            anchor.gravity: Edges.Top
                            onOpened: p.hold(true)
                            onClosed: p.hold(false)
                        }
                        MouseArea {
                            id: trayMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: event => {
                                const item = trayItem.modelData;
                                if (event.button === Qt.MiddleButton) item.secondaryActivate();
                                else if (event.button === Qt.RightButton || item.onlyMenu) { if (item.hasMenu) menuAnchor.open(); }
                                else item.activate();
                            }
                        }
                    }
                }
            }
        }

        ControlsPage {
            id: controls
            Layout.fillWidth: true
            pocketOpen: p.open
            onCloseRequested: p.close()
        }
    }

    IpcHandler {
        target: "right"
        function toggle(): void { p.toggle() }
        function close(): void { p.close() }
        // why it's open: each flag that can keep the pocket up, plus pointer state
        function status(): string {
            return JSON.stringify({ open: p.open, pinned: p.pinned, hoverOpen: p.hoverOpen,
                                    peeking: p.peeking, keyDown: p._keyDown, forced: p.forced,
                                    holds: p.holds, hovered: p.hovered })
        }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "right"
        description: "Toggle the controls pocket (bottom-right)"
        onPressed: p.keyPressed()
        onReleased: p.keyReleased()
    }
}
