pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// The Board's top card: the time on the left; on the right two compact stat tiles,
//   sleep   last night (LifeStats.sleep): duration, score, the week as bars
//   habits  this month's habit progress (LifeStats.data.habits): today's %, 30-day rate, the week as bars
// A tile with no data is left out and the other centres; with neither the clock has the card.
// A squeezed card (Board short on room) scales the tiles down evenly; only a big squeeze hides them.
// `b` is the Board window: palette (cInk, cSub, cInset, ...), fonts and geometry come from it.
BoardCard {
    id: top

    required property var b
    property real comp: 0          // 0 full, 1 compact (the Board's overflow spring)

    readonly property real fullH: 330
    height: fullH - 110 * comp
    color: b.cCard
    shadow: !b.night

    readonly property var sleep: LifeStats.sleep
    readonly property bool sleepOk: sleep !== null && (sleep.totalMin ?? 0) > 0
    readonly property var habits: LifeStats.data?.habits ?? null
    readonly property bool habitsOk: habits !== null && (habits.total ?? 0) > 0

    // the tiles scale down evenly (never stretched) to fit a squeezed card; below 0.78 they fade
    // out and the clock takes the card
    readonly property real tilesNatH: (sleepOk ? 124 : 0) + (habitsOk ? 124 : 0) + (sleepOk && habitsOk ? 14 : 0)
    readonly property real tileScale: tilesNatH > 0 ? Math.min(1, (height - 68) / tilesNatH) : 0
    readonly property real tilesShown: Math.max(0, Math.min(1, (tileScale - 0.78) / 0.06))
    readonly property bool tilesOn: tilesShown > 0.02

    // ------------------------------------------------------------ time
    // the time in a bold display face (configurable via DayConfig.clockFont), fitted to the space left of the stat tiles.
    // Navy by day, soft white at night.
    readonly property string clockFont: DayConfig.clockFont || top.b.fDisplay
    // Optical layout, by ink (tight glyph bounds), never by line boxes:
    //   hours    left ink edge on the date row's left edge ("Sunday")
    //   minutes  right ink edge on the date row's right edge ("22 November")
    //   colon    centred in the gap between them, and centred on the digits' height
    // One even scale k for all three: the digits fill the box height (Chicle is naturally tall);
    // if they ever would not fit the width with a sensible gap, k drops to fit.
    Item {
        id: clockBox
        x: top.b.pad
        y: 32
        // beside the tiles: up to them. Without tiles: the clock's own width at full height with a
        // natural gap (never stretched across the whole card), at least as wide as the date row.
        readonly property real gapNat: height * 0.22
        readonly property real natW: Math.max(
            (hh.inkW + mm.inkW + colon.inkW) * height / digitsH + 2 * gapNat,
            dayText.implicitWidth + dateText.implicitWidth + 48)
        width: top.tilesShown * (stats.x + stats.w * (1 - stats.scale) - x - 34) +(1 - top.tilesShown) * Math.min(top.width - 2 * top.b.pad, natW)
        height: dateRow.y - y - 18

        readonly property color ink: top.b.night ? top.b.cInk : top.b.cHero
        readonly property real digitsH: Math.max(1, hh.inkH, mm.inkH)
        readonly property real minGap: height * 0.10
        readonly property real k: Math.min(height / digitsH,
                                           (width - 2 * minGap) / Math.max(1, hh.inkW + mm.inkW + colon.inkW))

        GlyphFit {
            id: hh
            text: Qt.formatTime(top.b.clockDate, "HH")
            family: top.clockFont; color: clockBox.ink; k: clockBox.k
            x: 0
            y: clockBox.height - height          // digits sit on one baseline: the box bottom
        }
        GlyphFit {
            id: mm
            text: Qt.formatTime(top.b.clockDate, "mm")
            family: top.clockFont; color: clockBox.ink; k: clockBox.k
            x: clockBox.width - width
            y: clockBox.height - height
        }
        GlyphFit {
            id: colon
            text: ":"
            family: top.clockFont; color: clockBox.ink; k: clockBox.k
            x: Math.round((hh.x + hh.width + mm.x) / 2 - width / 2)
            y: Math.round(clockBox.height - clockBox.digitsH * clockBox.k / 2 - height / 2)
        }
    }

    // the day and date under the clock, on the same left edge
    Item {
        id: dateRow
        x: top.b.pad
        width: clockBox.width
        height: dayText.implicitHeight
        anchors { bottom: parent.bottom; bottomMargin: top.b.pad - 6 }
        Text {
            id: dayText
            text: Qt.formatDate(top.b.clockDate, "dddd")
            color: top.b.cInk
            font { family: top.b.fText; pixelSize: 28; weight: Font.Bold; letterSpacing: -0.3 }
        }
        Text {
            id: dateText
            anchors { right: parent.right; baseline: dayText.baseline }
            text: Qt.formatDate(top.b.clockDate, "d MMMM")
            color: top.b.cSub
            font { family: top.b.fText; pixelSize: 28; weight: Font.DemiBold; features: { "tnum": 1 } }
        }
    }

    // ------------------------------------------------------------ stats
    Column {
        id: stats
        readonly property real w: 404
        x: parent.width - 30 - w
        anchors.verticalCenter: parent.verticalCenter
        width: w
        spacing: 14
        scale: Math.max(0.78, top.tileScale)
        transformOrigin: Item.Right
        opacity: top.tilesShown
        visible: top.tilesOn

        // ---- sleep
        Rectangle {
            visible: top.sleepOk
            width: parent.width
            height: 124
            radius: 30
            color: top.b.cInset

            readonly property int score: top.sleep?.score ?? 0
            readonly property color scoreColor: score >= 80 ? top.b.cGreen : score >= 60 ? top.b.cAcc2 : top.b.cAmber

            Text {
                x: 24; y: 18
                text: (top.sleep?.stale ?? false) ? "Sleep · " + (top.sleep?.dateLabel ?? "") : "Sleep"
                color: top.b.cSub
                font { family: top.b.fText; pixelSize: 21; weight: Font.DemiBold }
            }
            // score as a small dot + number, top right
            Row {
                anchors { right: parent.right; rightMargin: 24; top: parent.top; topMargin: 18 }
                spacing: 8
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: parent.parent.scoreColor }
                Text {
                    text: parent.parent.score
                    color: top.b.cInk
                    font { family: top.b.fText; pixelSize: 21; weight: Font.Bold; features: { "tnum": 1 } }
                }
            }
            Text {
                x: 24
                anchors { bottom: parent.bottom; bottomMargin: 16 }
                text: top.sleep?.duration ?? ""
                color: top.b.cInk
                font { family: top.b.fDisplay; pixelSize: 38; weight: Font.DemiBold; letterSpacing: -0.8; features: { "tnum": 1 } }
            }
            // the week, one bar per night (height = score); last night in the accent
            Row {
                anchors { right: parent.right; rightMargin: 24; bottom: parent.bottom; bottomMargin: 22 }
                spacing: 7
                Repeater {
                    model: (top.sleep?.history ?? []).length
                    Rectangle {
                        required property int index
                        readonly property var entry: (top.sleep?.history ?? [])[index]
                        anchors.bottom: parent.bottom
                        width: 11
                        height: 8 + 38 * Math.max(0, Math.min(1, ((entry?.score ?? 0) - 40) / 60))
                        radius: 5.5
                        color: entry?.isLast ? top.b.cGreen : top.b.cWell
                    }
                }
            }
        }

        // ---- habits: today's progress & 7-day trend
        Rectangle {
            id: habitsTile
            visible: top.habitsOk
            width: parent.width
            height: 124
            radius: 30
            color: top.b.cInset

            readonly property int pctVal: Math.round(top.habits?.pct ?? 0)
            readonly property var rate30: top.habits?.rate30 ?? null
            readonly property var weekPct: top.habits?.weekPct ?? []
            readonly property color pctColor: pctVal >= 80 ? top.b.cGreen : pctVal >= 60 ? top.b.cAcc2 : top.b.cAmber

            Text {
                x: 24; y: 18
                text: "Habits · " + Qt.formatDate(top.b.clockDate, "MMMM")
                color: top.b.cSub
                font { family: top.b.fText; pixelSize: 21; weight: Font.DemiBold }
            }
            Row {
                anchors { right: parent.right; rightMargin: 24; top: parent.top; topMargin: 18 }
                spacing: 8
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: habitsTile.pctColor }
                Text {
                    text: habitsTile.rate30 !== null ? (Math.round(habitsTile.rate30) + "% 30d") : ((top.habits?.kept ?? 0) + "/" + (top.habits?.total ?? 0))
                    color: top.b.cInk
                    font { family: top.b.fText; pixelSize: 21; weight: Font.Bold; features: { "tnum": 1 } }
                }
            }
            Text {
                x: 24
                anchors { bottom: parent.bottom; bottomMargin: 16 }
                text: habitsTile.pctVal + "%"
                color: top.b.cInk
                font { family: top.b.fDisplay; pixelSize: 38; weight: Font.DemiBold; letterSpacing: -0.8; features: { "tnum": 1 } }
            }
            // the week, one bar per day (height = completion %); today in the accent
            Row {
                anchors { right: parent.right; rightMargin: 24; bottom: parent.bottom; bottomMargin: 22 }
                spacing: 7
                Repeater {
                    model: habitsTile.weekPct.length
                    Rectangle {
                        required property int index
                        readonly property int val: Math.round(habitsTile.weekPct[index] ?? 0)
                        anchors.bottom: parent.bottom
                        width: 11
                        height: 8 + 38 * Math.max(0, Math.min(1, val / 100))
                        radius: 5.5
                        color: index === habitsTile.weekPct.length - 1 ? top.b.cGreen : top.b.cWell
                    }
                }
            }
        }
    }
}
