pragma ComponentBehavior: Bound
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.services
import qs.dash.right
import qs.light

// Desktop right-click menu. One black card, no submenus:
//   wallpapers   every image + live video in ~/Pictures/Wallpapers, current one ticked
//   actions      terminal, files, snip, colour pick, record
//   widgets      visualizer / day / todos / habits / signals switches (DesktopState, persisted)
// Grows out of the click point on a spring, retracts on close. Esc, click outside or picking
// something closes it.   qs -c verticalshell ipc call desktop menu   (centred on the focused screen)
Scope {
    id: root

    readonly property string wallDir: Config.expandPath(Config.wallpaper.dir || "~/Pictures/Wallpapers")
    // Optional thumbnail cache for video wallpapers (missing thumbnails fail gracefully).
    readonly property string thumbDir: Quickshell.env("HOME") + "/.cache/verticalshell/video-thumbs"
    property string _pickedWall: ""
    readonly property string currentWall: _pickedWall || WallPalette.wallpaper
    Connections {
        target: WallPalette
        function onWallpaperChanged() { root._pickedWall = ""; }
    }

    function isVideo(p) { return /\.(mp4|webm|mkv|avi|mov)$/i.test(p) }
    function thumbFor(p) {
        if (!isVideo(p)) return "file://" + p;
        return "file://" + thumbDir + "/" + p.substring(p.lastIndexOf("/") + 1) + ".jpg";
    }
    property var _deferredAction: null
    Timer {
        id: deferAction
        interval: 220
        onTriggered: {
            const fn = root._deferredAction;
            root._deferredAction = null;
            if (fn) fn();
        }
    }
    function run(cmd) {
        DesktopState.closeMenu();
        // after the card is gone, so snips and pickers don't catch it;
        // systemd-run puts the app in its own transient unit with a clean user env
        Quickshell.execDetached(["systemd-run", "--user", "--collect", "--quiet", "--", "bash", "-c", "sleep 0.2; " + cmd]);
    }
    function runAction(fn) {
        DesktopState.closeMenu();
        _deferredAction = fn;
        deferAction.restart();
    }

    // current wallpaper comes from WallPalette.wallpaper (Config -> ~/.cache/current-wallpaper -> optional fallback)

    FolderListModel {
        id: walls
        folder: (DesktopState.menuOpen || grow.value > 0.01) ? "file://" + root.wallDir : ""
        showDirs: false
        nameFilters: ["*.jpg", "*.jpeg", "*.png", "*.webp", "*.mp4", "*.webm", "*.mkv"]
        sortField: FolderListModel.Name
    }

    Spring {
        id: grow
        target: DesktopState.menuOpen ? 1 : 0
        retract: true
    }
    // the card unfolds like a drop landing: it spreads across first (grow), and its height
    // follows on a softer, slightly springier spring. It really changes size (nothing inside is
    // squashed); the sections come into focus one after another once there is room for them, and
    // lose focus together before the card retracts
    Spring {
        id: unfold
        target: DesktopState.menuOpen ? 1 : 0
        retract: true
        omega: 12.5
        damping: 0.7
        kick: 0.15
        closeOmega: 20
    }
    Spring {
        id: surface
        target: DesktopState.menuOpen && unfold.value > 0.35 ? 1 : 0
        retract: true
        omega: 17
        damping: 1
        kick: 0.35
        closeOmega: 42
        epsilon: 0.002
    }
    function at(i) { return Math.max(0, Math.min(1, surface.value * 1.3 - i * 0.15)) }

    LazyLoader {
        active: DesktopState.menuOpen || grow.value > 0.01

        PanelWindow {
            id: win
            screen: DesktopState.menuScreen ?? Quickshell.screens[0]
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quickshell:verticalshell-menu"
            WlrLayershell.keyboardFocus: DesktopState.menuOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }
            // click-through while retracting
            mask: DesktopState.menuOpen ? null : noInput
            Region { id: noInput }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onClicked: DesktopState.closeMenu()
            }

            Item {
                anchors.fill: parent
                focus: true
                Keys.onEscapePressed: DesktopState.closeMenu()
            }

            StyledRectangularShadow { target: card; opacity: card.opacity }

            Rectangle {
                id: card
                readonly property real margin: Theme.frame + 8
                readonly property bool flipX: !DesktopState.menuCentred && DesktopState.menuX + fullW + margin > win.width
                readonly property bool flipY: !DesktopState.menuCentred && DesktopState.menuY + fullH + margin > win.height
                readonly property real fullW: 344
                readonly property real fullH: col.implicitHeight + pad * 2
                width: fullW * (0.8 + 0.2 * grow.value)
                height: fullH * (0.4 + 0.6 * unfold.value)
                clip: true
                // where in the card it grows from (the click point)
                readonly property real fx: DesktopState.menuCentred ? 0.5 : flipX ? 1 : 0
                readonly property real fy: DesktopState.menuCentred ? 0.5 : flipY ? 1 : 0
                readonly property real pad: 12
                radius: Theme.rounding
                color: Theme.bg

                readonly property real fullX: Math.max(margin, Math.min(DesktopState.menuX - fullW * fx, win.width - fullW - margin))
                readonly property real fullY: Math.max(Theme.barHeight + 8, Math.min(DesktopState.menuY - fullH * fy, win.height - fullH - margin))
                x: fullX + (fullW - width) * fx
                y: fullY + (fullH - height) * fy
                opacity: Math.max(0, Math.min(1, grow.value * 1.8))

                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }   // eat clicks

                Column {
                    id: col
                    // keeps its inset from the top corners at every size (the thumbnails would
                    // square them off); the bottom edge uncovers the rest
                    x: card.pad; y: card.pad
                    width: card.width - card.pad * 2
                    spacing: 14

                    // -------------------------------------------------- wallpapers
                    ListView {
                        id: strip
                        width: parent.width
                        height: 84
                        orientation: ListView.Horizontal
                        spacing: 8
                        clip: true
                        readonly property real soft: Theme.defocus(root.at(0))
                        opacity: Theme.emerge(root.at(0))
                        layer.enabled: soft > 0.01
                        layer.effect: Defocus { amount: strip.soft }
                        model: walls
                        boundsBehavior: Flickable.StopAtBounds
                        function centerCurrent() {
                            for (let i = 0; i < walls.count; i++)
                                if (walls.get(i, "filePath") === root.currentWall) { positionViewAtIndex(i, ListView.Center); break; }
                        }
                        Component.onCompleted: centerCurrent()
                        Connections {
                            target: walls
                            function onStatusChanged() {
                                if (walls.status === FolderListModel.Ready) strip.centerCurrent();
                            }
                        }
                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: e => {
                                const d = e.angleDelta.y !== 0 ? e.angleDelta.y : e.angleDelta.x;
                                strip.contentX = Math.max(0, Math.min(strip.contentWidth - strip.width, strip.contentX - d));
                            }
                        }

                        delegate: Item {
                            id: tile
                            required property string filePath
                            required property string fileName
                            readonly property bool current: filePath === root.currentWall
                            readonly property bool video: root.isVideo(filePath)
                            width: 132
                            height: strip.height

                            RoundImage {
                                anchors.fill: parent
                                radius: Theme.rounding - card.pad
                                color: Qt.rgba(1, 1, 1, 0.06)
                                scale: tilePress.value
                                Spring { id: tilePress; target: tm.pressed ? 0.95 : tm.containsMouse ? 1.03 : 1; omega: Theme.pressOmega; damping: Theme.pressDamping; epsilon: 0.001 }
                                source: root.thumbFor(tile.filePath)
                                sourceSize: Qt.size(264, 168)
                                cache: true
                            }

                            // live wallpaper badge
                            Rectangle {
                                visible: tile.video
                                anchors { left: parent.left; bottom: parent.bottom; margins: 6 }
                                width: 22; height: 22; radius: 11
                                color: Qt.rgba(0, 0, 0, 0.6)
                                MaterialSymbol { anchors.centerIn: parent; text: "play_arrow"; iconSize: 15; fill: 1 }
                            }
                            // current
                            Rectangle {
                                visible: tile.current
                                anchors.centerIn: parent
                                width: 30; height: 30; radius: 15
                                color: WallPalette.a
                                MaterialSymbol { anchors.centerIn: parent; text: "check"; iconSize: 19; color: "black" }
                            }

                            MouseArea {
                                id: tm
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root._pickedWall = tile.filePath;
                                    DesktopState.applyWallpaper(tile.filePath);
                                    DesktopState.closeMenu();
                                }
                            }
                        }
                    }

                    // -------------------------------------------------- actions
                    Row {
                        id: actions
                        width: parent.width
                        readonly property real cell: (width - spacing * 4) / 5
                        spacing: 4
                        readonly property real soft: Theme.defocus(root.at(1))
                        opacity: Theme.emerge(root.at(1))
                        layer.enabled: soft > 0.01
                        layer.effect: Defocus { amount: actions.soft }

                        component Action: Item {
                            id: act
                            property string icon
                            property string label
                            property string cmd
                            property var action: null
                            width: actions.cell
                            height: 66
                            activeFocusOnTab: true
                            Keys.onEscapePressed: DesktopState.closeMenu()
                            Keys.onSpacePressed: act.action ? root.runAction(act.action) : root.run(act.cmd)
                            Keys.onReturnPressed: act.action ? root.runAction(act.action) : root.run(act.cmd)
                            Rectangle {
                                id: disc
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 44; height: 44; radius: 22
                                color: Qt.rgba(1, 1, 1, (am.containsMouse || act.activeFocus) ? 0.16 : 0.08)
                                border.width: act.activeFocus ? 1.5 : 0
                                border.color: Qt.rgba(1, 1, 1, 0.45)
                                scale: discPress.value
                                Touch { id: discPress; down: am.pressed; depth: 0.1 }
                                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                                MaterialSymbol { anchors.centerIn: parent; text: act.icon; iconSize: 21 }
                            }
                            Text {
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                                text: act.label
                                color: Theme.textDim
                                font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
                            }
                            MouseArea {
                                id: am
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: act.action ? root.runAction(act.action) : root.run(act.cmd)
                            }
                        }

                        Action { icon: "terminal"; label: "Terminal"
                            cmd: Config.commands.terminal || "kitty" }
                        Action { icon: "folder"; label: "Files"
                            action: () => Quickshell.execDetached(["systemd-run", "--user", "--collect", "--quiet", "--", "xdg-open", Quickshell.env("HOME")]) }
                        Action { icon: "screenshot_region"; label: "Snip"
                            action: () => Capture.open("shot") }
                        Action { icon: "colorize"; label: "Color"
                            cmd: "hyprpicker -a" }
                        Action { icon: "radio_button_checked"; label: "Record"
                            action: () => Capture.recording ? Capture.stopRecording() : Capture.open("rec") }
                    }

                    // -------------------------------------------------- widgets
                    Column {
                        id: widgets
                        width: parent.width
                        spacing: 2
                        readonly property real soft: Theme.defocus(root.at(2))
                        opacity: Theme.emerge(root.at(2))
                        layer.enabled: soft > 0.01
                        layer.effect: Defocus { amount: widgets.soft }

                        component WidgetRow: Item {
                            id: wr
                            property string icon
                            property string label
                            property string key
                            readonly property bool on: DesktopState[key] ?? false
                            width: parent.width
                            height: 40
                            activeFocusOnTab: true
                            scale: rowPress.value
                            Touch { id: rowPress; down: wm.pressed; depth: 0.025 }
                            Keys.onEscapePressed: DesktopState.closeMenu()
                            Keys.onSpacePressed: DesktopState.toggle(wr.key)
                            Keys.onReturnPressed: DesktopState.toggle(wr.key)
                            Rectangle {
                                anchors.fill: parent
                                radius: height / 2
                                color: (wm.containsMouse || wr.activeFocus) ? Theme.hover : "transparent"
                                border.width: wr.activeFocus ? 1 : 0
                                border.color: Qt.rgba(1, 1, 1, 0.35)
                                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                            }
                            MaterialSymbol {
                                anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                                text: wr.icon; iconSize: 19
                                color: wr.on ? Theme.text : Theme.textDim
                            }
                            Text {
                                anchors { left: parent.left; leftMargin: 44; verticalCenter: parent.verticalCenter }
                                text: wr.label
                                color: wr.on ? Theme.text : Theme.textDim
                                font { family: Theme.font; pixelSize: Theme.fontSize + 1; weight: Font.Medium }
                            }
                            MouseArea {
                                id: wm
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DesktopState.toggle(wr.key)
                            }
                            Switch {
                                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                checked: wr.on
                                onToggled: DesktopState.toggle(wr.key)
                            }
                        }

                        WidgetRow { icon: "graphic_eq"; label: "Visualizer"; key: "visualizer" }
                    }
                }
            }

            // the light starts at the click point the card grows from
            CardLight {
                target: card
                fromX: card.fx
                fromY: DesktopState.menuCentred ? 0 : card.fy
                tint: WallPalette.rawA
                energy: DesktopState.menuOpen && unfold.value > 0.6 ? 0.75 : 0
                speed: (Math.abs(grow.velocity) + Math.abs(unfold.velocity)) * 160
            }
        }
    }
}
