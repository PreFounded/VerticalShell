pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import qs.bar

// Claude + Antigravity in two lines: name, 5h session, week. Tap: the same tile grows into the
// full numbers (ClaudeTile / AgyTile) and back. Antigravity has two pools (Gemini, Claude · GPT);
// the short line shows whichever is fuller.
Tile {
    id: root
    property bool expanded: false
    readonly property bool moving: !grow.settled
    readonly property bool claudeOn: Config.modules.claudeUsage
    readonly property bool agyOn: Config.modules.agyUsage
    readonly property real t: Math.max(0, Math.min(1, grow.value))

    color: Qt.rgba(1, 1, 1, tap.containsMouse ? 0.095 : 0.07)
    Behavior on color { ColorAnimation { duration: Theme.durSmall } }
    implicitHeight: pad * 2 + brief.height + ((fullLoader.item?.height ?? brief.height) - brief.height) * grow.value
    clip: true

    Spring { id: grow; target: root.expanded ? 1 : 0; omega: Theme.springSize; damping: 1; kick: 0.3; epsilon: 0.0005 }

    component Meter: Item {
        id: m
        property string tag
        property color tint
        property bool ok
        property real pct
        property string when
        readonly property bool high: ok && pct >= 90
        width: (brief.width - brief.nameWidth - brief.gap * 2) / 2
        height: 24
        Text {
            id: num
            text: m.ok ? Math.round(m.pct) + "%" : "–"
            color: m.high ? Theme.orange : m.ok ? Theme.text : Theme.textDim
            font { family: Theme.font; pixelSize: 13; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
        Text {
            anchors { left: num.right; leftMargin: 4; baseline: num.baseline }
            text: m.tag
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 11 }
        }
        Text {
            anchors { right: parent.right; baseline: num.baseline }
            text: m.ok ? m.when : ""
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 11; features: { "tnum": 1 } }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width; height: 4; radius: 2
            color: Qt.rgba(m.tint.r, m.tint.g, m.tint.b, 0.18)
            Rectangle {
                height: parent.height; radius: parent.radius
                width: m.ok && m.pct > 0 ? Math.max(height, parent.width * Math.min(1, m.pct / 100)) : 0
                color: m.high ? Theme.orange : m.tint
                Behavior on width { Anim { duration: Theme.durSpatial } }
            }
        }
    }

    component Name: Item {
        id: n
        property string text
        property color tint
        property int running
        default property alias logo: logoBox.data
        width: brief.nameWidth
        height: 24
        Item { id: logoBox; width: 14; height: 14; anchors.verticalCenter: parent.verticalCenter }
        Text {
            id: nameText
            anchors { left: logoBox.right; leftMargin: 6; verticalCenter: parent.verticalCenter }
            text: n.text
            color: n.tint
            font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
        }
        // sessions running right now
        Rectangle {
            anchors { left: nameText.right; leftMargin: 6; verticalCenter: parent.verticalCenter }
            visible: n.running > 0
            width: 6; height: 6; radius: 3
            color: Theme.green
        }
    }

    Column {
        id: brief
        readonly property real nameWidth: 100
        readonly property real gap: 16
        width: parent.width
        spacing: 12
        opacity: Math.max(0, 1 - root.t * 2.6)
        visible: opacity > 0

        Row {
            visible: root.claudeOn
            spacing: brief.gap
            Name { text: "Claude"; tint: Theme.claude; running: ClaudeUsage.running; ClaudeLogo { anchors.fill: parent; color: Theme.claude } }
            Meter {
                tag: "5h"; tint: Theme.accent; ok: ClaudeUsage.limitsOk
                pct: ClaudeUsage.sessionPct; when: ClaudeUsage.untilText(ClaudeUsage.sessionReset)
            }
            Meter {
                tag: "wk"; tint: Theme.purple; ok: ClaudeUsage.limitsOk
                pct: ClaudeUsage.weeklyPct; when: ClaudeUsage.resetClock(ClaudeUsage.weeklyReset).replace(":00", "")
            }
        }
        Row {
            id: agy
            visible: root.agyOn
            spacing: brief.gap
            readonly property bool s3: AgyUsage.thirdPartySessionPct > AgyUsage.geminiSessionPct
            readonly property bool w3: AgyUsage.thirdPartyWeeklyPct > AgyUsage.geminiWeeklyPct
            Name { text: "Antigravity"; tint: Theme.gemini; running: AgyUsage.running; AgyLogo { anchors.fill: parent; color: Theme.gemini } }
            Meter {
                tag: agy.s3 ? "5h · 3P" : "5h"; tint: agy.s3 ? Theme.purple : Theme.gemini; ok: AgyUsage.limitsOk
                pct: Math.max(AgyUsage.geminiSessionPct, AgyUsage.thirdPartySessionPct)
                when: AgyUsage.untilText(agy.s3 ? AgyUsage.thirdPartySessionReset : AgyUsage.geminiSessionReset)
            }
            Meter {
                tag: agy.w3 ? "wk · 3P" : "wk"; tint: agy.w3 ? Theme.purple : Theme.gemini; ok: AgyUsage.limitsOk
                pct: Math.max(AgyUsage.geminiWeeklyPct, AgyUsage.thirdPartyWeeklyPct)
                when: AgyUsage.resetClock(agy.w3 ? AgyUsage.thirdPartyWeeklyReset : AgyUsage.geminiWeeklyReset).replace(":00", "")
            }
        }
    }

    Loader {
        id: fullLoader
        readonly property real soft: Theme.defocus(Math.max(0, root.t * 1.6 - 0.6))
        active: root.expanded || root.t > 0.01
        width: parent.width
        opacity: Theme.emerge(Math.max(0, root.t * 1.6 - 0.6))
        visible: root.t > 0.01
        layer.enabled: visible && opacity > 0.01 && soft > 0.01
        layer.effect: Defocus { amount: fullLoader.soft }
        sourceComponent: Column {
            width: fullLoader.width
            spacing: 16
            ClaudeTile { width: parent.width; pad: 0; color: "transparent"; visible: root.claudeOn }
            AgyTile { width: parent.width; pad: 0; color: "transparent"; visible: root.agyOn }
        }
    }

    MouseArea {
        id: tap
        anchors { fill: parent; margins: -root.pad }
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.expanded = !root.expanded
    }
}
