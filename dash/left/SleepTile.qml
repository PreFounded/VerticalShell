import QtQuick
import qs
import qs.services

// One slim line. Fresh: duration · score · body battery. Stale: says so, in orange, no old numbers.
Tile {
    id: root
    implicitHeight: 44
    pad: 14

    readonly property var s: LifeStats.sleep
    readonly property bool has: s !== null && s !== undefined && (s.totalMin ?? 0) > 0
    readonly property bool stale: has && ((s.ageDays ?? 0) > 0)
    readonly property color tint: Theme.sleep

    TileLabel {
        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
        icon: "bedtime"
        text: "Sleep"
        tint: root.tint
    }

    // fresh
    Row {
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        visible: root.has && !root.stale
        spacing: 6
        component Dot: Text { text: "·"; color: Theme.textDim; font { family: Theme.font; pixelSize: 13 } }
        Text {
            text: root.has ? Math.floor(root.s.totalMin / 60) + "h " + (root.s.totalMin % 60) + "m" : ""
            color: Theme.text
            font { family: Theme.font; pixelSize: 13; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
        Dot {}
        Text {
            text: root.has ? "Score " + (root.s.score ?? "–") : ""
            color: root.has ? LifeStats.sleepColor(root.s.score) : Theme.textDim
            font { family: Theme.font; pixelSize: 13; weight: Font.Medium; features: { "tnum": 1 } }
        }
        Dot { visible: root.has && root.s.bbCharged !== null && root.s.bbCharged !== undefined }
        Text {
            visible: root.has && root.s.bbCharged !== null && root.s.bbCharged !== undefined
            text: root.has ? "Battery +" + root.s.bbCharged : ""
            color: Theme.textDim
            font { family: Theme.font; pixelSize: 13; features: { "tnum": 1 } }
        }
    }

    // stale or missing
    Row {
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        visible: !root.has || root.stale
        spacing: 5
        MaterialSymbol {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.stale
            text: "sync_problem"
            iconSize: 14
            color: Theme.orange
        }
        Text {
            text: root.stale ? "Sleep sync " + root.s.ageDays + "d stale" : "No sleep data"
            color: root.stale ? Theme.orange : Theme.textDim
            font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
        }
    }
}
