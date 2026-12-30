pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import qs
import qs.services
import qs.dash.right

// Media, volume + output picker, and state tiles. A tile is here because it shows the state
// of something; one-off actions with a keybind (snip, lock, power) live on the keyboard.
// Calm glass when everything's normal; only abnormal states get tinted.
ColumnLayout {
    id: root
    spacing: 10
    signal closeRequested()

    property bool pocketOpen: false
    property string expanded: ""        // "" | "music" | "out" | "wifi" | "bt": one inline list at a time
    // An open list stays as it is while the pocket retracts (the page is rebuilt on the next open).
    // While a list opens or closes the pocket's edge is driven by this page's height, 1:1.
    readonly property bool drivesSize: outList.moving || wifiList.moving || btList.moving || media.moving
    function expand(which) {
        expanded = expanded === which ? "" : which;
        if (expanded === "wifi") Sys.scanWifi();
        if (expanded === "music") Music.refresh();
    }

    readonly property var bt: Bluetooth.defaultAdapter
    readonly property bool btOn: bt?.enabled ?? false
    readonly property var btConnected: (bt?.devices?.values ?? []).filter(d => (d.paired || d.bonded) && d.connected)
    readonly property bool btShown: btList.open || btList.moving
    readonly property var btPaired: {
        if (!btShown) return [];
        return (bt?.devices?.values ?? []).filter(d => d.paired || d.bonded)
            .sort((a, b) => (b.connected - a.connected) || a.name.localeCompare(b.name));
    }

    function btIcon(d) {
        const i = (d?.icon ?? "").toLowerCase();
        if (i.includes("head")) return "headphones";
        if (i.includes("keyboard")) return "keyboard";
        if (i.includes("mouse")) return "mouse";
        if (i.includes("phone")) return "smartphone";
        if (i.includes("audio") || i.includes("speaker")) return "speaker";
        return "bluetooth";
    }
    function wifiIcon(sig) {
        return sig >= 75 ? "signal_wifi_4_bar" : sig >= 50 ? "network_wifi_3_bar" : sig >= 25 ? "network_wifi_2_bar" : "network_wifi_1_bar";
    }
    function hm(d) { return Qt.locale("en_US").toString(d, "H:mm") }

    // ------------------------------------------------------------ recording (only while it runs)
    Rectangle {
        Layout.fillWidth: true
        visible: Status.recording
        implicitHeight: visible ? 40 : 0
        radius: 20
        color: Qt.rgba(1, 0.27, 0.23, 0.16)
        Rectangle {
            id: recDot
            anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
            width: 8; height: 8; radius: 4
            color: Theme.red
            SequentialAnimation on opacity {
                running: Status.recording && recDot.visible
                loops: Animation.Infinite
                NumberAnimation { to: 0.35; duration: 900; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1; duration: 900; easing.type: Easing.InOutSine }
            }
        }
        Text {
            anchors { left: recDot.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: `Recording  ${Status.recText}`
            color: Theme.text
            font { family: Theme.font; pixelSize: 13; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
        Rectangle {
            anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
            width: stopTxt.implicitWidth + 28; height: 28; radius: 14
            scale: stopPress.value
            Touch { id: stopPress; down: stopMouse.pressed }
            color: stopMouse.containsMouse ? Qt.rgba(1, 0.27, 0.23, 0.9) : Theme.red
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            Text {
                id: stopTxt
                anchors.centerIn: parent
                text: "Stop"
                color: "white"
                font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
            }
            MouseArea { id: stopMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Capture.stopRecording() }
        }
    }

    MediaCard {
        id: media
        Layout.fillWidth: true
        open: root.expanded === "music"
        onExpandRequested: root.expand("music")
    }

    // ------------------------------------------------------------ volume + output
    PillSlider {
        Layout.fillWidth: true
        icon: Audio.muted ? "volume_off" : Audio.volume < 0.35 ? "volume_down" : "volume_up"
        value: Audio.volume
        muted: Audio.muted
        chevron: true
        expanded: root.expanded === "out"
        onMoved: v => Audio.setVolume(v)
        onIconClicked: Audio.toggleMute()
        onChevronClicked: root.expand("out")
    }
    Expander {
        id: outList
        Layout.fillWidth: true
        Layout.topMargin: -root.spacing * (1 - openness)     // its gap opens with it
        open: root.expanded === "out"
        title: "Output"
        Repeater {
            model: (outList.open || outList.moving) ? Audio.sinks : []
            ListRow {
                required property var modelData
                width: parent?.width ?? 0
                icon: Audio.sinkIcon(modelData)
                text: Audio.sinkName(modelData)
                current: modelData === Audio.sink
                trailing: current ? "check" : ""
                onClicked: Audio.setSink(modelData)
            }
        }
    }

    // ------------------------------------------------------------ radios
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 2
        spacing: 8
        ToggleTile {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            wide: true
            icon: Sys.wifiOn ? (Sys.ssid ? "wifi" : "wifi_find") : "wifi_off"
            label: "Wi-Fi"
            sub: Sys.wifiOn ? (Sys.ssid || "Not connected") : "Off"
            active: Sys.wifiOn && Sys.ssid.length > 0
            alert: !Sys.wifiOn || !Sys.ssid
            tint: Theme.orange
            expanded: root.expanded === "wifi"
            onClicked: root.expand("wifi")
            Switch { checked: Sys.wifiOn; onToggled: Sys.setWifi(!Sys.wifiOn) }
        }
        ToggleTile {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            wide: true
            icon: !root.btOn ? "bluetooth_disabled" : root.btConnected.length ? "bluetooth_connected" : "bluetooth"
            label: "Bluetooth"
            sub: !root.btOn ? "Off" : root.btConnected.length ? root.btConnected.map(d => d.name).join(", ") : "No device"
            active: root.btConnected.length > 0
            expanded: root.expanded === "bt"
            onClicked: root.expand("bt")
            Switch { checked: root.btOn; onToggled: if (root.bt) root.bt.enabled = !root.bt.enabled }
        }
    }
    Expander {
        id: wifiList
        Layout.fillWidth: true
        Layout.topMargin: -root.spacing * (1 - openness)     // its gap opens with it
        open: root.expanded === "wifi"
        title: "Networks"
        note: Sys.scanning ? "Scanning…" : ""
        ListRow {
            visible: !Sys.wifiOn
            width: parent?.width ?? 0
            icon: "wifi_off"
            text: "Wi-Fi is off"
            enabled: false
        }
        Repeater {
            model: (Sys.wifiOn && (wifiList.open || wifiList.moving)) ? Sys.networks.slice(0, 7) : []
            ListRow {
                required property var modelData
                width: parent?.width ?? 0
                icon: root.wifiIcon(modelData.signal)
                text: modelData.ssid
                current: modelData.active
                detail: modelData.active ? "" : modelData.known ? "Saved" : (modelData.secure ? "Password" : "Open")
                trailing: modelData.active ? "check" : (modelData.secure && !modelData.known ? "lock" : "")
                // unknown secured networks need a password: not handled inline
                enabled: modelData.active || modelData.known || !modelData.secure
                onClicked: Sys.connectWifi(modelData)
            }
        }
    }
    Expander {
        id: btList
        Layout.fillWidth: true
        Layout.topMargin: -root.spacing * (1 - openness)     // its gap opens with it
        open: root.expanded === "bt"
        title: "Devices"
        ListRow {
            visible: !root.btOn || (root.btShown && root.btPaired.length === 0)
            width: parent?.width ?? 0
            icon: root.btOn ? "bluetooth_searching" : "bluetooth_disabled"
            text: root.btOn ? "No paired devices" : "Bluetooth is off"
            enabled: false
        }
        Repeater {
            model: (root.btOn && root.btShown) ? root.btPaired : []
            ListRow {
                id: btRow
                required property var modelData
                width: parent?.width ?? 0
                icon: root.btIcon(modelData)
                text: modelData.name
                current: modelData.connected
                readonly property bool busy: modelData.state === BluetoothDeviceState.Connecting || modelData.state === BluetoothDeviceState.Disconnecting
                detail: busy ? "…" : (modelData.connected && modelData.batteryAvailable ? `${Math.round(modelData.battery * 100)}%` : "")
                trailing: modelData.connected ? "check" : ""
                onClicked: modelData.connected ? modelData.disconnect() : modelData.connect()
            }
        }
    }

    // ------------------------------------------------------------ state tiles
    GridLayout {
        Layout.fillWidth: true
        columns: 3
        rowSpacing: 8
        columnSpacing: 8

        ToggleTile {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            icon: Audio.micMuted ? "mic_off" : "mic"
            label: "Mic"
            sub: {
                const who = Audio.micUsers.join(", ");
                if (Audio.micMuted) return who ? `Muted · ${who}` : "Muted";
                return who ? `Live · ${who}` : "Idle";
            }
            active: Audio.micInUse
            alert: Audio.micInUse && !Audio.micMuted
            tint: Theme.orange
            onClicked: Audio.toggleMic()
        }
        ToggleTile {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            icon: Notifs.dnd ? "do_not_disturb_on" : "do_not_disturb_off"
            label: "Focus"
            sub: Notifs.dnd ? "Silenced" : "Off"
            alert: Notifs.dnd
            tint: Theme.accent
            onClicked: Notifs.dnd = !Notifs.dnd
        }
        ToggleTile {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            icon: Sys.nightOn ? "nightlight" : "light_mode"
            label: "Night light"
            sub: !Sys.hasLocation ? (Sys.nightOn ? "On" : "Off")
               : Sys.nightOverride ? `Manual · till ${root.hm(Sys.nextSunChange)}`
               : Sys.nightAuto ? `Till ${root.hm(Sys.nextSunChange)}` : `From ${root.hm(Sys.nextSunChange)}`
            active: Sys.nightOn
            onClicked: Sys.setNight(!Sys.nightOn)
        }
        ToggleTile {
            visible: Lab.enabled
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            icon: "dns"
            label: "Lab"
            sub: Lab.up ? "Online" : Lab.waking ? "Waking…" : !Lab.known ? "Checking…" : "Asleep · wake"
            active: Lab.up
            alert: Lab.known && !Lab.up
            tint: Theme.orange
            onClicked: Lab.up ? Lab.refresh() : Lab.wake()
        }
        ToggleTile {
            visible: Sys.atlasAvailable
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            icon: "mouse"
            label: "Atlas"
            sub: Sys.atlasOn ? "Sharing input" : "Local"
            alert: Sys.atlasOn
            tint: Theme.accent
            onClicked: Sys.toggleAtlas()
        }
        ToggleTile {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            icon: "coffee"
            label: "Keep Awake"
            sub: BarState.caffeine ? "Screen stays on" : "Off"
            alert: BarState.caffeine
            tint: Theme.accent
            onClicked: BarState.caffeine = !BarState.caffeine
        }
    }
}
