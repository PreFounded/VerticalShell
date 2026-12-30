pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import qs
import qs.services

// Micro-glyphs that sit in the frame band at the top of the notch, only for state you can't
// otherwise see. Everything normal = empty (zero width), so the tucked notch is plain black.
//   Claude logo (+count)  agents waiting for input; click focuses the newest one's terminal
//   red dot               screen recording (hidden while the REC pill is showing); click stops
//   mic                   an app is capturing the default mic
//   moon                  do not disturb
//   dns                   homelab unreachable
//   battery               on battery under 25%, or still under 25% while charging
Row {
    id: root
    property bool hideRec: false
    property bool hideChrono: false
    property bool hideClaude: false
    property bool hideFocus: false
    spacing: 7
    height: 12
    // glyphs pop in with a bounce and their neighbours make room on the same physics
    add: Transition {
        NumberAnimation { property: "scale"; from: 0.2; to: 1; duration: Theme.durNormal; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.durSmall }
    }
    move: Transition { Anim { properties: "x"; duration: Theme.durNormal; easing.bezierCurve: Theme.curveSpatial } }

    Item {
        visible: Agents.count > 0 && !root.hideClaude
        implicitWidth: claudeRow.implicitWidth
        implicitHeight: root.height
        Row {
            id: claudeRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            ClaudeLogo {
                anchors.verticalCenter: parent.verticalCenter
                width: 11; height: 11
                implicitWidth: 11; implicitHeight: 11
            }
            Text {
                visible: Agents.count > 1
                anchors.verticalCenter: parent.verticalCenter
                text: Agents.count
                color: Theme.claude
                font.family: Theme.font
                font.pixelSize: Theme.textCaption
                font.weight: Font.DemiBold
                renderType: Text.NativeRendering
            }
        }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Agents.focus()
            ToolTip.visible: containsMouse
            ToolTip.delay: 350
            ToolTip.text: containsMouse ? (Agents.count > 1 ? `${Agents.count} Claude agents waiting` : "Claude waiting · click to focus") : ""
        }
    }

    Item {
        visible: Status.recording && !root.hideRec
        implicitWidth: 7; implicitHeight: root.height
        Rectangle {
            anchors.centerIn: parent
            width: 7; height: 7; radius: 3.5
            color: Theme.red
        }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: DesktopState.openPocket("right")
            ToolTip.visible: containsMouse
            ToolTip.delay: 350
            ToolTip.text: containsMouse ? `Recording ${Status.recText} · click for controls` : ""
        }
    }

    Item {
        visible: Chrono.hasActive && !root.hideChrono
        implicitWidth: 12; implicitHeight: root.height
        MaterialSymbol {
            anchors.centerIn: parent
            text: "timer"
            iconSize: 12
            fill: 1
            color: Chrono.hasRinging ? Theme.orange : Theme.textDim
        }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Chrono.show()
            ToolTip.visible: containsMouse
            ToolTip.delay: 350
            ToolTip.text: {
                if (!containsMouse) return "";
                const p = Chrono.activePill;
                if (Chrono.hasRinging) return `${p?.label || "Timer done"} ${p?.overtime || ""} · click to open`.trim();
                if (p?.kind === "stopwatch") return `Stopwatch ${p.clock || "00:00"} · click to open`;
                if (p?.kind === "timer") return `${p.label ? p.label + " " : "Timer "}${p.clock || "00:00"} · click to open`;
                return "Chrono active · click to open";
            }
        }
    }

    Glyph {
        visible: Audio.micInUse
        text: "mic"
        color: Theme.orange
        tip: Audio.micUsers.length > 0 ? `Mic live: ${Audio.micUsers.join(", ")}` : "Mic in use"
    }
    Glyph {
        visible: Notifs.dnd && !root.hideFocus
        text: "do_not_disturb_on"
        color: Theme.focus
        tip: "Focus on · notifications silenced"
    }
    Glyph {
        visible: Lab.enabled && Lab.known && !Lab.up
        text: "dns"
        color: Theme.red
        tip: `${Config.homelab.name || "Lab"} offline`
    }
    Glyph {
        visible: Status.batteryLow
        text: "battery_alert"
        color: Status.batLevel < 0.12 ? Theme.red : Theme.orange
        tip: `Battery low (${Math.round(Status.batLevel * 100)}%)`
    }
    Glyph {
        visible: Status.batteryRecovering
        text: "battery_charging_full"
        color: Theme.green
        tip: `Charging (${Math.round(Status.batLevel * 100)}%)`
    }

    component Glyph: MaterialSymbol {
        id: g
        property string tip: ""
        anchors.verticalCenter: parent?.verticalCenter
        iconSize: 12
        fill: 1
        MouseArea {
            anchors.fill: parent
            anchors.margins: -3
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            ToolTip.visible: g.tip !== "" && containsMouse
            ToolTip.delay: 350
            ToolTip.text: containsMouse ? g.tip : ""
        }
    }
}
