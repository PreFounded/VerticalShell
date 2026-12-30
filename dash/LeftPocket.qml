pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.services
import qs.dash.left

// Bottom-left pocket: three tiles. Usage (Claude + Antigravity), today (prayers, habits, sleep), todos.
// Compact at rest: usage and habits open in place when tapped, the todos scroll.
//   hover the bottom-left corner, or Super+A;  qs -c verticalshell ipc call left toggle
Pocket {
    id: p
    corner: "bl"
    name: "left"
    contentWidth: 360
    Binding { target: ClaudeUsage; property: "watching"; value: p.open }
    Binding { target: AgyUsage; property: "watching"; value: p.open }
    Binding { target: LifeStats; property: "watching"; value: p.open }
    onOpened: {
        if (Config.modules.lifeStats || Config.modules.todos) LifeStats.refresh();
        if (Config.modules.claudeUsage) ClaudeUsage.refresh();
        if (Config.modules.agyUsage) AgyUsage.refresh();
    }

    content: Column {
        spacing: 10

        readonly property bool drivesSize: usage.moving || habits.moving || todos.moving

        UsageTile { id: usage; width: parent.width; visible: Config.modules.claudeUsage || Config.modules.agyUsage }
        HabitsTile { id: habits; width: parent.width; visible: Config.modules.lifeStats }

        TodosTile {
            id: todos
            width: parent.width
            // shown for local todos out of the box, or homelab todos when lifeStats reaches the server
            visible: (Config.modules.lifeStats && LifeStats.errors.todos === undefined && LifeStats.ready)
                || (Config.modules.todos && !Config.modules.lifeStats && LifeStats.todos !== null)
        }
    }

    IpcHandler {
        target: "left"
        function toggle(): void { p.toggle() }
        function close(): void { p.close() }
        function status(): string {
            return JSON.stringify({ open: p.open, pinned: p.pinned, hoverOpen: p.hoverOpen,
                                    peeking: p.peeking, keyDown: p._keyDown, forced: p.forced,
                                    holds: p.holds, hovered: p.hovered })
        }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "left"
        description: "Toggle the widgets pocket (bottom-left)"
        onPressed: p.keyPressed()
        onReleased: p.keyReleased()
    }
}
