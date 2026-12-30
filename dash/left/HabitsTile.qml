pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services

// Today: optional prayer times in time order (next one highlighted with time + countdown), then the
// other habits as one segmented line that opens into chips, then last night's sleep.
// Tap a prayer or a chip to cycle its status. Prayer times are computed locally when configured.
Tile {
    id: root
    property bool expanded: false
    readonly property bool moving: !grow.settled
    readonly property real t: Math.max(0, Math.min(1, grow.value))
    readonly property bool hasPrayers: times !== null
    implicitHeight: pad * 2 + (hasPrayers ? head.height + 10 + prayerRow.height + 8 : 0) + lower.height + 4 + sleep.height
    Spring { id: grow; target: root.expanded ? 1 : 0; omega: Theme.springSize; damping: 1; kick: 0.3; epsilon: 0.0005 }

    readonly property var list: LifeStats.habits?.list ?? []
    readonly property bool ok: LifeStats.habitsOk
    readonly property bool offline: !ok && Object.keys(LifeStats.errors).length > 0
    readonly property var habits: list.filter(h => !h.prayer)
    readonly property int keptHabits: habits.filter(h => LifeStats.kept.includes(h.status)).length
    readonly property int streak: LifeStats.habits?.perfectStreak ?? 0
    readonly property var times: LifeStats.data.prayers ?? null

    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property real now: clock.date.getTime()

    // next prayer: first one still ahead today, else tomorrow's Fajr
    readonly property var next: {
        if (!times) return null;
        const up = times.list.find(p => p.at > root.now);
        return up ?? times.fajrTomorrow ?? null;
    }
    function countdown(ms) {
        const m = Math.max(0, Math.round((ms - root.now) / 60000));
        return m < 60 ? m + "m" : Math.floor(m / 60) + "h " + (m % 60) + "m";
    }
    function habitFor(name) { return root.list.find(h => h.name === name) ?? null }

    // ------------------------------------------------------------ heading
    Item {
        id: head
        visible: root.hasPrayers
        width: parent.width
        height: 16
        TileLabel {
            anchors.verticalCenter: parent.verticalCenter
            icon: "mosque"
            text: "Prayers"
            tint: Theme.cyan
        }
        Text {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            visible: root.next !== null
            text: root.next ? root.next.name + " " + root.next.time + "  ·  " + root.countdown(root.next.at) : ""
            color: Theme.text
            font { family: Theme.font; pixelSize: 12; weight: Font.Medium; features: { "tnum": 1 } }
        }
    }

    // ------------------------------------------------------------ prayers
    Row {
        id: prayerRow
        visible: root.hasPrayers
        anchors { top: head.bottom; topMargin: 10 }
        width: parent.width
        spacing: 6
        Repeater {
            model: root.times ? root.times.list : []
            Rectangle {
                id: pill
                required property var modelData
                readonly property var habit: root.habitFor(modelData.name)
                readonly property string st: habit?.status ?? "null"
                readonly property bool marked: st !== "null"
                readonly property bool isNext: root.next !== null && root.next.at === modelData.at
                readonly property color sc: LifeStats.statusColor(st)

                width: (prayerRow.width - prayerRow.spacing * 4) / 5
                height: 34
                radius: 12
                scale: pmPress.value
                Press { id: pmPress; down: pm.pressed }
                color: marked ? Qt.rgba(sc.r, sc.g, sc.b, 0.20) : (pm.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.05))
                border.width: isNext ? 1.5 : 0
                border.color: Theme.cyan
                Behavior on color { ColorAnimation { duration: Theme.durSmall; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.curveStandard } }

                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: pill.modelData.short
                        color: pill.marked ? pill.sc : pill.isNext ? Theme.cyan : Theme.text
                        font { family: Theme.font; pixelSize: 13; weight: Font.Bold }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: pill.modelData.time
                        color: pill.isNext ? Theme.text : Theme.textDim
                        font { family: Theme.font; pixelSize: 11; weight: Font.Medium; features: { "tnum": 1 } }
                    }
                }
                MouseArea {
                    id: pm
                    anchors.fill: parent
                    enabled: pill.habit !== null
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: LifeStats.setHabit(pill.habit, LifeStats.nextStatus(pill.habit))
                }
            }
        }
    }

    // ------------------------------------------------------------ habits
    Item {
        id: lower
        readonly property bool has: root.ok && root.habits.length > 0
        anchors { top: root.hasPrayers ? prayerRow.bottom : parent.top; topMargin: root.hasPrayers ? 8 : 0 }
        width: parent.width
        height: line.height + (has ? (chipsLoader.height + 8) * grow.value : 0)
        clip: grow.value < 1

        Row {
            visible: !lower.has
            height: line.height
            spacing: 5
            MaterialSymbol {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.offline
                text: "cloud_off"
                iconSize: 13
                color: Theme.textDim
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.offline ? "Tracker offline · statuses unavailable" : "No habits today"
                color: Theme.textDim
                font { family: Theme.font; pixelSize: 12 }
            }
        }

        // one segment per habit, in its status color
        Item {
            id: line
            width: parent.width
            height: 24
            Item {
                anchors.fill: parent
                visible: lower.has
                Text {
                    id: habitsLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Habits"
                    color: lm.containsMouse || root.expanded ? Theme.text : Qt.rgba(1, 1, 1, 0.78)
                    font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
                }
                Row {
                    id: segs
                    anchors { left: habitsLabel.right; leftMargin: 12; right: tally.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 3
                    Repeater {
                        model: root.habits.length
                        Rectangle {
                            required property int index
                            readonly property string st: root.habits[index]?.status ?? "null"
                            width: (segs.width - segs.spacing * (root.habits.length - 1)) / Math.max(1, root.habits.length)
                            height: 4; radius: 2
                            color: st === "null" ? Qt.rgba(1, 1, 1, 0.14) : LifeStats.statusColor(st)
                            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                        }
                    }
                }
                Row {
                    id: tally
                    anchors { right: parent.right; rightMargin: -3; verticalCenter: parent.verticalCenter }
                    spacing: 3
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.streak > 0
                        text: "local_fire_department"
                        iconSize: 13
                        fill: 1
                        color: Theme.orange
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: (root.streak > 0 ? root.streak + "d  " : "") + root.keptHabits + "/" + root.habits.length
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 11; weight: Font.Medium; features: { "tnum": 1 } }
                    }
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "expand_more"
                        iconSize: 16
                        color: Theme.textDim
                        rotation: 180 * Math.max(0, Math.min(1, grow.value))
                    }
                }
                MouseArea {
                    id: lm
                    anchors { fill: parent; leftMargin: -6; rightMargin: -6 }
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expanded = !root.expanded
                }
            }
        }

        Loader {
            id: chipsLoader
            readonly property real t: Math.max(0, Math.min(1, grow.value * 1.5 - 0.5))
            readonly property real soft: Theme.defocus(t)
            active: root.ok && root.habits.length > 0 && (root.expanded || root.t > 0.01)
            visible: active && grow.value > 0.01
            enabled: root.expanded
            y: line.height + 4
            width: parent.width
            opacity: Theme.emerge(t)
            layer.enabled: visible && opacity > 0.01 && soft > 0.01
            layer.effect: Defocus { amount: chipsLoader.soft }
            sourceComponent: Flow {
                id: chips
                width: chipsLoader.width
                spacing: 5
                Repeater {
                    model: root.habits
                    Rectangle {
                        id: chip
                        required property var modelData
                        readonly property string st: modelData.status
                        readonly property bool marked: st !== "null"
                        readonly property color sc: LifeStats.statusColor(st)
                        width: Math.min(chipRow.implicitWidth + 16, chips.width)
                        height: 26
                        radius: 13
                        scale: cmPress.value
                        Press { id: cmPress; down: cm.pressed }
                        color: marked ? Qt.rgba(sc.r, sc.g, sc.b, 0.18) : (cm.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.05))
                        Behavior on color { ColorAnimation { duration: Theme.durSmall; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.curveStandard } }
                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 6
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 7; height: 7; radius: 3.5
                                color: chip.marked ? chip.sc : "transparent"
                                border.width: chip.marked ? 0 : 1.2
                                border.color: Qt.rgba(1, 1, 1, 0.4)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: chip.modelData.name
                                color: chip.marked ? Theme.text : Qt.rgba(1, 1, 1, 0.78)
                                font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
                            }
                        }
                        MouseArea {
                            id: cm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: LifeStats.setHabit(chip.modelData, LifeStats.nextStatus(chip.modelData))
                        }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------ sleep
    SleepTile {
        id: sleep
        anchors { top: lower.bottom; topMargin: 4 }
        width: parent.width
        pad: 0
        implicitHeight: 20
        color: "transparent"
    }
}
