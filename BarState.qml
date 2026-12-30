pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Singleton {
    id: root

    // Performance mode: some monitor is showing a fullscreen app (game, video). While on, verticalshell
    // gets out of the way: visualizers stop (cava killed, no shader frames), background polling
    // (lab probe, Claude usage, life stats) pauses and refreshes once when it ends, the
    // recording probe slows down. Pockets/notch already stay closed over fullscreen.
    // Only landscape (main) screens count so a fullscreen dashboard on a portrait monitor
    // does not pause verticalshell.
    readonly property var mainScreens: Quickshell.screens.filter(s => s.width >= s.height).map(s => s.name)
    readonly property bool perfMode: Hyprland.monitors.values.some(m =>
        mainScreens.includes(m.name) && (m.activeWorkspace?.hasFullscreen ?? false))
    // stays visible while true (Super+J / ipc)
    property bool pinned: false
    // stays visible while > 0: popups and menus bump this while they are open
    property int holds: 0
    signal peekRequested()
    signal notchDemo(string name)      // preview a notch activity (bar/NotchEvents.qml)
    signal cornerHover(string screenName, string corner)

    property string leftEdge: ""    // which dial has the left frame strip: "walls", "wsdial" or none

    property bool caffeine: false  // idle inhibitor (controls pocket "Awake"), held by the frame window

    function hold(on) { holds = Math.max(0, holds + (on ? 1 : -1)) }

    // qs -c verticalshell ipc call verticalshell state   -> live perf/visualizer gate values (debugging)
    IpcHandler {
        target: "verticalshell"
        function state(): string {
            return JSON.stringify({
                perfMode: root.perfMode,
                mainScreens: root.mainScreens,
                screens: Quickshell.screens.map(s => `${s.name} ${s.width}x${s.height}`),
                monitors: Hyprland.monitors.values.map(m => `${m.name} ws${m.activeWorkspace?.id} fs=${m.activeWorkspace?.hasFullscreen}`),
                onBattery: DesktopState.onBattery,
                visualizer: DesktopState.visualizer
            });
        }
    }
}
