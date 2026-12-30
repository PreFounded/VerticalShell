pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import "../water"

// The Board's day strip, at the foot of the middle (above the prayer card):
//   habits  today's tracker habits, kept over the ones it lists (DayPlan.habitsToday; exempt left out)
//   water   the overlay's glasses (water/Glass.qml), scaled down; a click sets the count (Water.set, the same
//           CLI and count the water overlay uses, so the tracker's water habit follows too)
// `b` is the Board window: palette (cCard, cInk, cSub, cWell, cAcc2) and fonts (fText, fDisplay), pad.
BoardCard {
    id: strip

    required property var b
    height: b.todayH
    color: b.cCard
    shadow: !b.night

    readonly property var habits: DayPlan.habitsToday
    readonly property bool habitsOk: (habits?.total ?? 0) > 0
    readonly property int goal: Water.goal > 0 ? Water.goal : 7
    readonly property int glasses: Water.count
    readonly property real glassScale: 0.9    // Glass is 70 x 116 at full size; 0.9 fills the strip's height (glasses scale about their top left)

    // Water is lazy in the shell (it only reads the backend when something asks): ask while the board is up.
    Component.onCompleted: if (strip.b.seen && strip.visible) Water.refresh()
    onVisibleChanged: if (visible && strip.b.seen) Water.refresh()
    Connections {
        target: strip.b
        function onSeenChanged() { if (strip.b.seen && strip.visible) Water.refresh(); }
    }
    Timer {
        interval: 60000
        running: strip.b.seen && strip.visible && !BarState.perfMode
        repeat: true
        onTriggered: Water.refresh()
    }

    // ---- habits, left
    Column {
        x: strip.b.pad
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0
        Text {
            text: "Habits today"
            color: strip.b.cSub
            font { family: strip.b.fText; pixelSize: 24; weight: Font.DemiBold }
        }
        Text {
            text: strip.habitsOk ? strip.habits.kept + "/" + strip.habits.total : "—"
            color: strip.b.cInk
            font { family: strip.b.fDisplay; pixelSize: 56; weight: Font.DemiBold; letterSpacing: -1; features: { "tnum": 1 } }
        }
    }

    // ---- water, right: the overlay's glasses, scaled down
    Row {
        anchors { right: parent.right; rightMargin: strip.b.pad; verticalCenter: parent.verticalCenter }
        spacing: 10
        Repeater {
            model: strip.goal
            Item {
                id: slot
                required property int index
                width: Math.round(70 * strip.glassScale)
                height: Math.round(116 * strip.glassScale)

                Glass {
                    scale: strip.glassScale
                    transformOrigin: Item.TopLeft
                    filled: slot.index < strip.glasses
                    floorShadow: false   // no grey floor shadow under the strip's glasses
                    enabled: Water.ready
                    // same rule as the overlay: a click on glass i sets the count to i, and the last full glass steps back
                    onClicked: {
                        const n = slot.index + 1;
                        Water.set(n === strip.glasses ? n - 1 : n);
                    }
                }
            }
        }
    }
}
