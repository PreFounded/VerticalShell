pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower

// The desktop: right-click menu state + which desktop widgets are on (persisted).
//   qs -c verticalshell ipc call desktop menu            open the menu centred on the focused screen
//   qs -c verticalshell ipc call desktop toggle <name>   visualizer | day | todos | habits | signals
//   qs -c verticalshell ipc call desktop demo            dev tool: 12 s of synthetic levels on the visualizer
//   qs -c verticalshell ipc call desktop fake            dev tool: widgets on fake data, writes stay local
//   qs -c verticalshell ipc call desktop fakeSet <k> <v> see DeskData.qml
Singleton {
    id: root

    property bool menuOpen: false
    property var menuScreen: null
    property real menuX: 0
    property real menuY: 0
    property bool menuCentred: false   // opened by key: card centred on (menuX, menuY)

    function openMenu(screen, x, y, centred) {
        menuScreen = screen;
        menuX = x;
        menuY = y;
        menuCentred = centred === true;
        menuOpen = true;
    }
    function closeMenu() { menuOpen = false }
    // pockets live in their own Scopes; their IpcHandlers are the simplest shared handle
    function openPocket(name) { Quickshell.execDetached(["qs", "-c", "verticalshell", "ipc", "call", name, "toggle"]) }

    // on AC the visualizer also plays behind windows (shows through the glass); on battery it
    // only runs while the desktop itself is visible. UPower first, sysfs ACAD as the fallback.
    property bool _acadOnBattery: false
    readonly property bool onBattery: UPower.displayDevice?.ready ? UPower.onBattery : _acadOnBattery
    FileView {
        id: acad
        path: (UPower.displayDevice?.ready ?? false) ? "" : "/sys/class/power_supply/ACAD/online"
        printErrors: false
        blockLoading: false
        onLoaded: root._acadOnBattery = text().trim() === "0"
    }

    // dev tool, see DesktopVisualizer.qml
    property bool demo: false

    // widgets (on/off), saved to ~/.local/state/verticalshell/desktop.json
    readonly property bool visualizer: cfg.visualizer
    function toggle(name) {
        if (!(name in widgetNames)) return;
        cfg[name] = !cfg[name];
    }
    readonly property var widgetNames: ({ visualizer: 1 })

    FileView {
        id: file
        path: Quickshell.env("HOME") + "/.local/state/verticalshell/desktop.json"
        blockLoading: true
        watchChanges: false
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoadFailed: err => { if (err === FileViewError.FileNotFound) writeAdapter() }
        // the old clock/glance keys (2026-11 desktop) are dropped: rewrite once without them
        onLoaded: if (/"(clock|glance)"/.test(text())) Qt.callLater(writeAdapter)

        JsonAdapter {
            id: cfg
            property bool visualizer: !Config.performance.lowPower
        }
    }

    // wallpaper: delegated to commands.setWallpaper, or bundled scripts/set-wallpaper when empty.
    function applyWallpaper(path) {
        if (!path) return;
        const configured = Config.expandPath(Config.commands.setWallpaper);
        const cmd = configured !== "" ? configured : (Quickshell.shellDir + "/scripts/set-wallpaper");
        if (cmd !== "") Quickshell.execDetached([cmd, path]);
    }

    IpcHandler {
        target: "desktop"
        function menu(): void {
            if (root.menuOpen) { root.closeMenu(); return; }
            const name = Hyprland.focusedMonitor?.name;
            const s = Quickshell.screens.find(x => x.name === name) ?? Quickshell.screens[0];
            root.openMenu(s, s.width / 2, s.height / 2, true);
        }
        function close(): void { root.closeMenu() }
        function toggle(name: string): void { root.toggle(name) }
        function demo(): void { root.demo = false; root.demo = true }

    }
}
