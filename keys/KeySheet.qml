pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import qs.light

// Quick keybinds cheatsheet overlay for VerticalShell.
//   Super + /  (verticalshell:keys): tap toggles pinned (with live search); hold peeks while held.
//   qs -c verticalshell ipc call keys toggle | open | close
// Zero idle cost: LazyLoader unmaps the surface completely when closed.
Scope {
    id: root

    property bool pinned: false
    property bool peeking: false
    readonly property bool open: pinned || peeking
    property string query: ""
    property var targetScreen: null

    // hold-to-peek vs tap-to-toggle (same ergonomics as Pocket.qml)
    property int tapMs: 250
    property bool _keyDown: false
    property bool _keyWasPinned: false
    property real _keyAt: 0

    function _resolveScreen() {
        const name = Hyprland.focusedMonitor?.name;
        return Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
    }
    function show() {
        targetScreen = _resolveScreen();
        query = "";
        pinned = true;
    }
    function close() {
        pinned = false;
        peeking = false;
        _keyDown = false;
        query = "";
    }
    function toggle() {
        if (open) close(); else show();
    }
    function keyPressed() {
        if (_keyDown) { toggle(); return; }
        _keyDown = true;
        _keyWasPinned = pinned;
        _keyAt = Date.now();
        if (!pinned) {
            targetScreen = _resolveScreen();
            query = "";
            peeking = true;
        }
    }
    function keyReleased() {
        if (!_keyDown) return;
        _keyDown = false;
        const tap = Date.now() - _keyAt < tapMs;
        if (tap) {
            if (_keyWasPinned) close();
            else pinned = true;
            peeking = false;
        } else {
            peeking = false;
        }
    }

    // Curated VerticalShell & Hyprland shortcuts (edit to match your Hyprland binds)
    readonly property var sections: baseSections.concat(Config.modules.music ? [musicSection] : [])
    readonly property var baseSections: [
        {
            title: "Shell & Pockets",
            icon: "dock_to_bottom",
            items: [
                { label: "Peek top notch", keys: ["Super", "hold"] },
                { label: "Pin / unpin notch", keys: ["Super", "J"] },
                { label: "Controls pocket (right)", keys: ["Super", "N"] },
                { label: "Todos / widgets pocket (left)", keys: ["Super", "A"] },
                { label: "Notification inbox", keys: ["Super", ","] },
                { label: "Keybinds sheet (tap / hold)", keys: ["Super", "/"] },
                { label: "Desktop menu", keys: ["Right-click"] }
            ]
        },
        {
            title: "Capture & Tools",
            icon: "screenshot_region",
            items: [
                { label: "Screenshot overlay", keys: ["Super", "⇧", "S"] },
                { label: "Screen record / stop", keys: ["Super", "⇧", "R"] },
                { label: "Instant screen shot", keys: ["Print"] },
                { label: "Floating notebook", keys: ["Super", "Alt", "B"] },
                { label: "Quick todo drop", keys: ["Super", "Alt", "T"] },
                { label: "Timer & stopwatch", keys: ["Super", "Alt", "C"] },
                { label: "Brightness up / down", keys: ["Fn", "Bri"] }
            ]
        },
        {
            title: "Windows & Workspaces",
            icon: "view_quilt",
            items: [
                { label: "Switch workspace 1–7", keys: ["Super", "1–7"] },
                { label: "Prev / next workspace", keys: ["Scroll", "Notch"] },
                { label: "Workspace dial", keys: ["Alt", "Tab"] },
                { label: "Close active window", keys: ["Super", "Q"] },
                { label: "Toggle fullscreen", keys: ["Super", "F"] },
                { label: "Toggle floating", keys: ["Super", "V"] }
            ]
        }
    ]
    // the binds are the ones docs/CUSTOMIZATION.md suggests
    readonly property var musicSection: ({
        title: "Music",
        icon: "music_note",
        items: [
            { label: "Flip through songs", keys: ["Super", "\\"] },
            { label: "Flip on, let go to play", keys: ["hold Super", "\\", "\\"] },
            { label: "Only songs, in the launcher", keys: ["\\"] },
            { label: "Music volume", keys: ["Ctrl", "Vol +/-"] },
            { label: "Play / pause music", keys: ["Ctrl", "Mute"] },
            { label: "Next / previous song", keys: ["Super", "Alt", "\u2190 \u2192"] }
        ]
    })

    readonly property var filteredSections: {
        const q = query.trim().toLowerCase();
        if (q === "") return sections;
        const out = [];
        for (const sec of sections) {
            const matched = sec.items.filter(it =>
                it.label.toLowerCase().includes(q)
                || sec.title.toLowerCase().includes(q)
                || it.keys.join(" ").toLowerCase().includes(q)
            );
            if (matched.length > 0)
                out.push({ title: sec.title, icon: sec.icon, items: matched });
        }
        return out;
    }

    Spring {
        id: spring
        target: root.open ? 1 : 0
        retract: true
        omega: 20
        damping: 0.84
        kick: 0.25
        closeOmega: 26
    }
    // contents: into focus section by section behind the card, out of focus ahead of it
    Spring {
        id: surface
        target: root.open && spring.value > 0.3 ? 1 : 0
        retract: true
        omega: 18
        damping: 1
        kick: 0.35
        closeOmega: 44
        epsilon: 0.002
    }
    function at(i) { return Math.max(0, Math.min(1, surface.value * 1.4 - i * 0.08)) }

    LazyLoader {
        active: root.open || spring.value > 0.01

        PanelWindow {
            id: win
            screen: root.targetScreen ?? Quickshell.screens[0]
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quickshell:verticalshell-keys"
            WlrLayershell.keyboardFocus: root.pinned ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }
            mask: root.open ? null : noInput
            Region { id: noInput }

            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, 0.46 * Math.min(1, spring.value))
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onClicked: root.close()
            }

            StyledRectangularShadow { target: card; opacity: card.opacity; cached: tall.settled }

            Rectangle {
                id: card
                anchors.centerIn: parent
                width: Math.min(880, win.width - Theme.frame * 2 - 40)
                // filtering glides the card to its new height (even px, so it stays centred on the grid)
                height: Math.round(tall.value / 2) * 2
                clip: true
                Spring {
                    id: tall
                    target: Math.min(col.implicitHeight + 36, win.height - Theme.frame * 2 - 56)
                    omega: Theme.springSize
                    damping: 1
                    epsilon: 0.35
                    // the first layout settles while the card opens: take that size at once
                    onTargetChanged: if (spring.value < 0.6) snap()
                }
                radius: Theme.rounding
                color: Theme.bg
                opacity: Math.max(0, Math.min(1, spring.value * 1.25))
                scale: 0.92 + 0.08 * spring.value

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    id: col
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
                    spacing: 14

                    RowLayout {
                        id: header
                        readonly property real soft: Theme.defocus(root.at(0))
                        opacity: Theme.emerge(root.at(0))
                        layer.enabled: visible && opacity > 0.01 && soft > 0.01
                        layer.effect: Defocus { amount: header.soft }
                        Layout.fillWidth: true
                        spacing: 12

                        MaterialSymbol {
                            text: "keyboard"
                            iconSize: 18
                            color: Theme.accent
                        }
                        Text {
                            text: "Keybinds"
                            color: Theme.text
                            font { family: Theme.font; pixelSize: Theme.textTitle; weight: Font.DemiBold }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.maximumWidth: 260
                            Layout.leftMargin: 6
                            implicitHeight: 30
                            radius: 15
                            color: Qt.rgba(1, 1, 1, searchInput.activeFocus ? 0.11 : 0.07)
                            border.width: searchInput.activeFocus ? 1 : 0
                            border.color: Qt.rgba(1, 1, 1, 0.28)
                            Behavior on color { ColorAnimation { duration: Theme.durSmall } }

                            MaterialSymbol {
                                id: searchIcon
                                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                                text: "search"
                                iconSize: 15
                                color: Theme.textDim
                            }
                            TextInput {
                                id: searchInput
                                anchors {
                                    left: searchIcon.right; leftMargin: 6
                                    right: clearBtn.visible ? clearBtn.left : parent.right; rightMargin: 10
                                    verticalCenter: parent.verticalCenter
                                }
                                text: root.query
                                onTextEdited: root.query = text
                                color: Theme.text
                                selectionColor: Theme.accent
                                clip: true
                                font { family: Theme.font; pixelSize: Theme.textSub }
                                focus: root.pinned
                                Connections {
                                    target: root
                                    function onPinnedChanged() {
                                        if (root.pinned) searchInput.forceActiveFocus();
                                    }
                                }
                                Keys.onEscapePressed: {
                                    if (root.query.length > 0) { root.query = ""; searchInput.text = ""; }
                                    else root.close();
                                }
                            }
                            Text {
                                anchors.fill: searchInput
                                verticalAlignment: Text.AlignVCenter
                                visible: searchInput.text.length === 0
                                text: root.pinned ? "Filter shortcuts…" : "Tap Super+/ to search"
                                color: Theme.textDim
                                font { family: Theme.font; pixelSize: Theme.textSub }
                            }
                            MaterialSymbol {
                                id: clearBtn
                                visible: root.query.length > 0
                                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                                text: "close"
                                iconSize: 14
                                color: Theme.textDim
                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { root.query = ""; searchInput.text = ""; }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: root.peeking ? "Release to close" : "Esc to close"
                            color: Theme.textDim
                            font { family: Theme.font; pixelSize: Theme.textCaption }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        opacity: root.at(0)
                        color: Theme.separator
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: card.width < 760 ? 2 : 3
                        columnSpacing: 16
                        rowSpacing: 14
                        visible: root.filteredSections.length > 0

                        Repeater {
                            model: root.filteredSections
                            delegate: Rectangle {
                                id: secCard
                                required property var modelData
                                required property int index
                                readonly property real reveal: root.at(index + 1)
                                readonly property real soft: Theme.defocus(reveal)
                                opacity: Theme.emerge(reveal)
                                scale: 0.96 + 0.04 * reveal
                                layer.enabled: visible && opacity > 0.01 && soft > 0.01
                                layer.effect: Defocus { amount: secCard.soft }
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignTop
                                implicitHeight: secCol.implicitHeight + 22
                                radius: 16
                                color: Qt.rgba(1, 1, 1, 0.045)
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, 0.05)

                                Column {
                                    id: secCol
                                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 11 }
                                    spacing: 6

                                    Row {
                                        spacing: 6
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: secCard.modelData.icon
                                            iconSize: 14
                                            color: Theme.accent
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: secCard.modelData.title
                                            color: Theme.text
                                            font { family: Theme.font; pixelSize: Theme.textSub; weight: Font.DemiBold }
                                        }
                                    }

                                    Item { width: 1; height: 1 }

                                    Repeater {
                                        model: secCard.modelData.items
                                        delegate: RowLayout {
                                            required property var modelData
                                            width: secCol.width
                                            spacing: 8

                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                elide: Text.ElideRight
                                                color: Theme.textDim
                                                font { family: Theme.font; pixelSize: Theme.textSub }
                                            }
                                            Row {
                                                spacing: 3
                                                Repeater {
                                                    model: modelData.keys
                                                    delegate: Rectangle {
                                                        required property string modelData
                                                        implicitWidth: kTxt.implicitWidth + 11
                                                        implicitHeight: 20
                                                        radius: 6
                                                        color: Qt.rgba(1, 1, 1, 0.10)
                                                        border.width: 1
                                                        border.color: Qt.rgba(1, 1, 1, 0.13)
                                                        Text {
                                                            id: kTxt
                                                            anchors.centerIn: parent
                                                            text: modelData
                                                            color: Theme.text
                                                            font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.Medium }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.topMargin: 24
                        Layout.bottomMargin: 24
                        visible: root.filteredSections.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        text: `No shortcuts matching "${root.query}"`
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: Theme.textBody }
                    }
                }
            }

            CardLight {
                target: card
                tint: WallPalette.rawA
                energy: root.open && spring.value > 0.7 ? 1 : 0
                speed: Math.abs(spring.velocity) * 200 + Math.abs(tall.velocity)
            }
        }
    }

    IpcHandler {
        target: "keys"
        function toggle(): void { root.toggle() }
        function open(): void { root.show() }
        function close(): void { root.close() }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "keys"
        description: "Keybinds cheatsheet: tap toggles, hold peeks"
        onPressed: root.keyPressed()
        onReleased: root.keyReleased()
    }
}
