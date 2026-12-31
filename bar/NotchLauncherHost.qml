pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.services as Services
import "../launcher"

// Launcher host: mounts the detachable liquid-pill app launcher in its own dedicated
// PanelWindow while alive so Bar.qml never resizes its Wayland surface (zero notch blink
// on open/close/launch and zero idle memory when closed).
Item {
    id: root

    required property ShellScreen hostScreen
    required property bool isHost
    required property bool fullscreenActive
    required property bool mouthReady
    required property real notchX
    required property real notchY
    required property real notchW
    required property real notchH
    required property real screenW
    required property real screenH

    readonly property bool launcherActive: isHost && Services.Launcher.open && !fullscreenActive
    property bool launcherAlive: false
    property bool gulp: false
    property bool leaving: false        // on its way back in: the notch takes it dark

    readonly property var launcher: launcherWinLoader.item ? launcherWinLoader.item.launcherItem : null
    readonly property bool launcherMouth: launcherAlive && (launcher ? launcher.wantMouth : launcherActive)
    readonly property bool launcherKeys: launcherAlive && launcherActive && !fullscreenActive

    onLauncherActiveChanged: {
        leaving = !launcherActive && launcherAlive;
        if (leaving) leavingTimer.restart(); else leavingTimer.stop();
        if (launcherActive) {
            launcherAlive = true;
        }
    }

    onFullscreenActiveChanged: {
        if (fullscreenActive && isHost && Services.Launcher.open) {
            Services.Launcher.hide();
        }
    }

    function triggerGulp() {
        gulp = true;
        gulpTimer.restart();
    }

    function onLauncherSwallowed() {
        launcherAlive = false;
    }

    Timer { id: leavingTimer; interval: 900 / Math.max(0.05, Theme.motionTimeScale); onTriggered: root.leaving = false }
    Timer { id: gulpTimer; interval: 450; onTriggered: root.gulp = false }

    visible: false
    width: 0
    height: 0

    Loader {
        id: launcherWinLoader
        active: root.launcherAlive && !root.fullscreenActive
        asynchronous: false
        sourceComponent: PanelWindow {
            id: lwin
            readonly property var launcherItem: lc

            screen: root.hostScreen
            WlrLayershell.namespace: "quickshell:verticalshell-launcher"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: root.launcherKeys ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0
            color: "transparent"
            anchors { top: true; left: true; right: true; bottom: true }

            mask: Region { item: inputMask }
            Item {
                id: inputMask
                readonly property bool on: lc.takesInput
                x: on ? lc.inputRect.x : 0
                y: on ? lc.inputRect.y : 0
                width: on ? lc.inputRect.width : 0
                height: on ? lc.inputRect.height : 0
            }

            Launcher {
                id: lc
                active: root.launcherActive
                hidden: root.fullscreenActive
                mouthReady: root.mouthReady
                notchX: root.notchX
                notchY: root.notchY
                notchW: root.notchW
                notchH: root.notchH
                screenW: root.screenW
                screenH: root.screenH
                onGulpNow: root.triggerGulp()
                onSwallowed: root.onLauncherSwallowed()
            }
        }
    }
}
