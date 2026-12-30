pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import qs

// The desktop layer: one transparent Bottom-layer surface per screen, above the wallpaper,
// under every window. Right-click opens VerticalShell's desktop menu. Widgets go on landscape screens
// only (portrait monitors are left clear).
//  - day arc, todos, habit week, signals: only while the screen's workspace is empty
//  - visualizer: on AC it also plays behind windows (shows through the glass and the gaps);
//    on battery only while the desktop is visible. Always only while something plays.
//  - the visualizer has its own small click-through surface along the bottom edge, so while it
//    animates only a 300px strip repaints, not the whole 2560x1440 desktop surface
Variants {
    model: Quickshell.screens

    Scope {
        id: perScreen
        required property ShellScreen modelData
        readonly property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)
        readonly property bool empty: (monitor?.activeWorkspace?.toplevels?.values?.length ?? 1) === 0
        readonly property bool landscape: (modelData?.width ?? 1) >= (modelData?.height ?? 0)
        // perfMode (a fullscreen app on any monitor): Tide stops everywhere
        readonly property bool vizOn: landscape && DesktopState.visualizer && !BarState.perfMode
                                      && (empty || !DesktopState.onBattery)
        readonly property bool playing: Mpris.players.values.some(p => p.isPlaying)
        property bool vizAlive: false
        readonly property bool vizWant: vizOn && (playing || DesktopState.demo || vizAlive)

        // Landscape only: on the portrait screen this full-screen click catcher would sit above
        // the day Board (same Bottom layer, mapped later) and swallow every tick.
        // When performance.desktopWhenOccupied is false (default), tear down whenever the monitor's
        // active workspace has any window open, freeing the GL context + shared GPU RAM per display.
        LazyLoader {
            active: perScreen.landscape && (Config.performance.desktopWhenOccupied || perScreen.empty)

            PanelWindow {
                id: win
                readonly property ShellScreen modelData: perScreen.modelData
                screen: modelData

                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Bottom
                WlrLayershell.namespace: "quickshell:verticalshell-desktop"
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                anchors { top: true; bottom: true; left: true; right: true }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton) DesktopState.openMenu(win.modelData, mouse.x, mouse.y);
                        else DesktopState.closeMenu();
                    }
                }
            }
        }

        // ---------------------------------------------------------------- bottom edge: visualizer
        // Spans the bottom frame between its corner fillets and includes the frame strip itself:
        // the swell is drawn as part of the frame (black body from the screen edge up).
        LazyLoader {
            active: perScreen.vizWant

            PanelWindow {
                screen: perScreen.modelData
                visible: viz.needed
                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Bottom
                WlrLayershell.namespace: "quickshell:verticalshell-tide"
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                anchors { bottom: true; left: true; right: true }
                implicitHeight: 300
                mask: Region {}

                DesktopVisualizer {
                    id: viz
                    anchors {
                        fill: parent
                        leftMargin: Theme.frame + Theme.frameRadius
                        rightMargin: Theme.frame + Theme.frameRadius
                    }
                    base: Theme.frame
                    active: perScreen.vizOn
                    onNeededChanged: perScreen.vizAlive = needed
                    Component.onCompleted: perScreen.vizAlive = needed
                    Component.onDestruction: perScreen.vizAlive = false
                }
            }
        }
    }
}
