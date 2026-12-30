import QtQuick
import qs
import qs.services
import qs.bar

// Claude usage: two big numbers over slim bars (session 5h, week), pace line in the header.
Tile {
    id: root
    implicitHeight: pad * 2 + head.height + 8 + stats.height

    readonly property bool ok: ClaudeUsage.limitsOk
    readonly property color cSession: Theme.accent
    readonly property color cWeek: Theme.purple
    readonly property string pace: ok ? ClaudeUsage.pace(ClaudeUsage.sessionPct, ClaudeUsage.sessionReset, 5) : ""
    readonly property bool hot: pace.startsWith("At this pace") || pace === "Limit reached"

    Item {
        id: head
        width: parent.width
        height: 16
        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            ClaudeLogo {
                anchors.verticalCenter: parent.verticalCenter
                width: 14; height: 14
                color: Theme.claude
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Claude"
                color: Theme.claude
                font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: ClaudeUsage.running > 0
                width: runText.implicitWidth + 12; height: 16; radius: 8
                color: Qt.rgba(0.19, 0.82, 0.35, 0.14)
                Text {
                    id: runText
                    anchors.centerIn: parent
                    text: ClaudeUsage.running + " live"
                    color: Theme.green
                    font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.DemiBold }
                }
            }
        }
        Text {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: Math.min(implicitWidth, parent.width - 150)
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideLeft
            text: root.ok ? root.pace.replace("At this pace, maxed", "Maxed") + (root.pace.startsWith("At this pace") ? " at this pace" : "")
                          : (ClaudeUsage.error ? "Usage unavailable" : "")
            color: root.hot ? Theme.orange : Theme.textDim
            font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
        }
    }

    Row {
        id: stats
        anchors { top: head.bottom; topMargin: 8 }
        width: parent.width
        spacing: 16

        component Stat: Column {
            id: st
            property string label
            property color tint
            property real pct
            property string sub
            width: (stats.width - stats.spacing) / 2
            spacing: 0
            Row {
                spacing: 1
                Text {
                    id: num
                    text: root.ok ? Math.round(st.pct) : "–"
                    color: root.ok ? Theme.text : Theme.textDim
                    font { family: Theme.font; pixelSize: 30; weight: Font.Normal; features: { "tnum": 1 } }
                }
                Text {
                    anchors.baseline: num.baseline
                    visible: root.ok
                    text: "%"
                    color: Theme.textDim
                    font { family: Theme.font; pixelSize: 15; weight: Font.Medium }
                }
            }
            Item { width: 1; height: 4 }
            Rectangle {
                width: parent.width; height: 5; radius: 2.5
                color: Qt.rgba(st.tint.r, st.tint.g, st.tint.b, 0.18)
                Rectangle {
                    height: parent.height; radius: parent.radius
                    width: Math.max(root.ok && st.pct > 0 ? height : 0, parent.width * Math.min(1, (root.ok ? st.pct : 0) / 100))
                    color: st.tint
                    Behavior on width { Anim { duration: Theme.durSpatial } }
                }
            }
            Item { width: 1; height: 6 }
            Row {
                spacing: 5
                Text {
                    text: st.label
                    color: Theme.text
                    font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
                }
                Text {
                    text: st.sub
                    color: Theme.textDim
                    font { family: Theme.font; pixelSize: 12 }
                }
            }
        }

        Stat {
            label: "Session"
            tint: root.cSession
            pct: ClaudeUsage.sessionPct
            sub: root.ok ? "· " + ClaudeUsage.untilText(ClaudeUsage.sessionReset) : ""
        }
        Stat {
            label: "Week"
            tint: root.cWeek
            pct: ClaudeUsage.weeklyPct
            sub: root.ok ? "· " + ClaudeUsage.resetClock(ClaudeUsage.weeklyReset).replace(":00", "") : ""
        }
    }
}
