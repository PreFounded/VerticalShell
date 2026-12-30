pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import qs.bar

// Antigravity usage: single full-width Gemini layout (matching ClaudeTile) when 3P is untouched;
// expands into two-pool layout (Gemini | Claude · GPT) once 3P has usage.
Tile {
    id: root
    pad: 13
    implicitHeight: pad * 2 + head.height + (root.has3p ? 7 + pools.height : 8 + singleStats.height)

    readonly property bool ok: AgyUsage.limitsOk
    readonly property bool has3p: AgyUsage.thirdPartySessionPct > 0
                               || AgyUsage.thirdPartyWeeklyPct > 0
                               || AgyUsage.thirdPartySessionReset !== ""
                               || AgyUsage.thirdPartyWeeklyReset !== ""
    readonly property color cBrand: Theme.gemini
    readonly property color cGemini: Theme.gemini
    readonly property color c3p: Theme.purple
    readonly property string pace: ok ? AgyUsage.headlinePace() : ""
    readonly property bool hot: pace.startsWith("At this pace") || pace === "Limit reached"
    readonly property string paceShort: {
        if (!ok) return AgyUsage.error ? "Usage unavailable" : "";
        if (pace.startsWith("At this pace, maxed in ")) return pace.replace("At this pace, maxed in ", "Maxed in ");
        return pace;
    }

    Item {
        id: head
        width: parent.width
        height: 16
        Row {
            id: leftHead
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            AgyLogo {
                anchors.verticalCenter: parent.verticalCenter
                width: 14; height: 14
                color: root.cBrand
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Antigravity"
                color: root.cBrand
                font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: AgyUsage.running > 0
                width: runText.implicitWidth + 12; height: 16; radius: 8
                color: Qt.rgba(0.19, 0.82, 0.35, 0.14)
                Text {
                    id: runText
                    anchors.centerIn: parent
                    text: AgyUsage.running + " live"
                    color: Theme.green
                    font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.DemiBold }
                }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.ok && AgyUsage.isStale
                width: staleText.implicitWidth + 10; height: 15; radius: 7.5
                color: Qt.rgba(1, 1, 1, 0.08)
                Text {
                    id: staleText
                    anchors.centerIn: parent
                    text: "Stale"
                    color: Theme.textDim
                    font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.Medium }
                }
            }
        }
        Text {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: Math.min(implicitWidth, Math.max(0, parent.width - leftHead.implicitWidth - 10))
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            text: root.paceShort
            color: root.hot ? Theme.orange : Theme.textDim
            font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
        }
    }

    component Stat: Column {
        id: st
        property string label
        property color tint
        property real pct
        property string sub
        readonly property bool high: root.ok && pct >= 90
        spacing: 0
        Row {
            spacing: 1
            Text {
                id: num
                text: root.ok ? Math.round(st.pct) : "–"
                color: st.high ? Theme.orange : root.ok ? Theme.text : Theme.textDim
                font { family: Theme.font; pixelSize: 30; weight: Font.Normal; features: { "tnum": 1 } }
            }
            Text {
                anchors.baseline: num.baseline
                visible: root.ok
                text: "%"
                color: st.high ? Theme.orange : Theme.textDim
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
                color: st.high ? Theme.orange : st.tint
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

    component MiniStat: Column {
        id: ms
        property string tag
        property color tint
        property real pct
        property string sub
        readonly property bool high: root.ok && pct >= 90
        spacing: 0

        Row {
            spacing: 1
            Text {
                id: mnum
                text: root.ok ? Math.round(ms.pct) : "–"
                color: ms.high ? Theme.orange : root.ok ? Theme.text : Theme.textDim
                font { family: Theme.font; pixelSize: 20; weight: Font.Normal; features: { "tnum": 1 } }
            }
            Text {
                anchors.baseline: mnum.baseline
                visible: root.ok
                text: "%"
                color: ms.high ? Theme.orange : Theme.textDim
                font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
            }
            Item { width: 3; height: 1 }
            Text {
                anchors.baseline: mnum.baseline
                text: ms.tag
                color: Theme.textDim
                font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
            }
        }
        Item { width: 1; height: 3 }
        Rectangle {
            width: parent.width; height: 4; radius: 2
            color: Qt.rgba(ms.tint.r, ms.tint.g, ms.tint.b, 0.18)
            Rectangle {
                height: parent.height; radius: parent.radius
                width: Math.max(root.ok && ms.pct > 0 ? height : 0, parent.width * Math.min(1, (root.ok ? ms.pct : 0) / 100))
                color: ms.high ? Theme.orange : ms.tint
                Behavior on width { Anim { duration: Theme.durSpatial } }
            }
        }
        Item { width: 1; height: 4 }
        Text {
            width: parent.width
            elide: Text.ElideRight
            text: root.ok ? ms.sub : ""
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 11; features: { "tnum": 1 } }
        }
    }

    component Pool: Column {
        id: pl
        property string title
        property color tint
        property real sessionPct
        property string sessionSub
        property real weeklyPct
        property string weeklySub
        spacing: 0

        Text {
            text: pl.title
            color: Qt.rgba(0.96, 0.96, 0.97, 0.72)
            font { family: Theme.font; pixelSize: 11; weight: Font.DemiBold }
        }
        Item { width: 1; height: 2 }
        Row {
            width: parent.width
            spacing: 12
            MiniStat {
                width: (parent.width - parent.spacing) / 2
                tag: "5h"
                tint: pl.tint
                pct: pl.sessionPct
                sub: pl.sessionSub
            }
            MiniStat {
                width: (parent.width - parent.spacing) / 2
                tag: "wk"
                tint: pl.tint
                pct: pl.weeklyPct
                sub: pl.weeklySub
            }
        }
    }

    // Full-width Gemini layout matching ClaudeTile.qml when Claude · GPT is untouched
    Row {
        id: singleStats
        visible: !root.has3p
        anchors { top: head.bottom; topMargin: 8 }
        width: parent.width
        spacing: 16

        Stat {
            width: (singleStats.width - singleStats.spacing) / 2
            label: "Session"
            tint: root.cGemini
            pct: AgyUsage.geminiSessionPct
            sub: root.ok ? "· " + AgyUsage.untilText(AgyUsage.geminiSessionReset) : ""
        }
        Stat {
            width: (singleStats.width - singleStats.spacing) / 2
            label: "Week"
            tint: root.cGemini
            pct: AgyUsage.geminiWeeklyPct
            sub: root.ok ? "· " + AgyUsage.resetClock(AgyUsage.geminiWeeklyReset).replace(":00", "") : ""
        }
    }

    // Compact two-pool layout once Claude · GPT has usage
    Row {
        id: pools
        visible: root.has3p
        anchors { top: head.bottom; topMargin: 7 }
        width: parent.width
        spacing: 16

        Pool {
            width: (pools.width - pools.spacing) / 2
            title: "Gemini"
            tint: root.cGemini
            sessionPct: AgyUsage.geminiSessionPct
            sessionSub: AgyUsage.untilText(AgyUsage.geminiSessionReset)
            weeklyPct: AgyUsage.geminiWeeklyPct
            weeklySub: AgyUsage.resetClock(AgyUsage.geminiWeeklyReset).replace(":00", "")
        }
        Pool {
            width: (pools.width - pools.spacing) / 2
            title: "Claude · GPT"
            tint: root.c3p
            sessionPct: AgyUsage.thirdPartySessionPct
            sessionSub: AgyUsage.untilText(AgyUsage.thirdPartySessionReset)
            weeklyPct: AgyUsage.thirdPartyWeeklyPct
            weeklySub: AgyUsage.resetClock(AgyUsage.thirdPartyWeeklyReset).replace(":00", "")
        }
    }
}
