pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland
import qs
import qs.services

// External reveal triggers for a bar window: Super-key hold and workspace-switch peek.
Item {
    id: root
    visible: false
    width: 0
    height: 0

    required property HyprlandMonitor hyprMonitor
    required property bool fullscreenActive
    property bool suppressed: false

    property bool superShow: false
    property bool peeking: false
    property int lastWorkspaceId: -1

    onSuppressedChanged: {
        if (suppressed) {
            superTimer.stop();
            root.superShow = false;
            peekTimer.stop();
            root.peeking = false;
        }
    }

    // Hold Super ~150ms: show (quick Super taps for keybinds don't flash it)
    Timer { id: superTimer; interval: 150; onTriggered: if (!root.suppressed) root.superShow = true }
    GlobalShortcut {
        appid: "verticalshell"
        name: "super"
        description: "Show the bar while held (bound transparently to Super)"
        onPressed: if (!root.suppressed) superTimer.restart()
        onReleased: { superTimer.stop(); root.superShow = false; MusicShelf.superReleased(); }
    }

    // Switching workspace peeks the bar for a moment, so you see where you landed
    Timer { id: peekTimer; interval: 1100; onTriggered: root.peeking = false }
    function peek() {
        if (root.fullscreenActive || root.suppressed) return;
        root.peeking = true;
        peekTimer.restart();
    }

    Connections {
        target: root.hyprMonitor
        function onActiveWorkspaceChanged() {
            const id = root.hyprMonitor?.activeWorkspace?.id ?? -1;
            if (id !== root.lastWorkspaceId && root.lastWorkspaceId !== -1) root.peek();
            root.lastWorkspaceId = id;
        }
    }
    Connections {
        target: BarState
        function onPeekRequested() { root.peek(); }
    }

    Component.onCompleted: lastWorkspaceId = hyprMonitor?.activeWorkspace?.id ?? -1
}
