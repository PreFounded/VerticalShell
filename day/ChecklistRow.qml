pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// One phase item. The row looks its item up in DayPlan by id, so the delegate survives every poll
// (the snapshot array is replaced each time) and its springs can play.
// Click:
//   - not done: DayPlan.tick(id). Habit-backed rows write through the CLI (tracker outbox).
//     Todo rows ("todo:<id>") call DayPlan.todoDone(id, label): the CLI completes the todo via the backend
//     (life_action) and, only when confirmed, keeps the row on the board as a done row until
//     the day rolls over. There is no local tick for todos; the optimistic check rolls back on failure.
//   - done: untick only for local-only rows (DayConfig) and todo rows (reopen via the backend).
//     Habit-backed and fajr rows are never offered untick (the CLI rejects it).
// Done reads as an accent disc that swells in with a check, the label settling back.
Item {
    id: row

    required property string itemId
    property real textSize: 34
    property real disc: 42
    // The phase checklist and the phase-independent todo block share this row; each passes its own list.
    property var sourceList: DayPlan.items
    // Optional pre-indexed id -> item map for O(1) lookup across snapshot updates.
    property var sourceMap: null

    // Colours (defaults are the dark Gate look; the Board passes its light/night palette).
    property color ink: Theme.text                    // label
    property color wellColor: Qt.rgba(1, 1, 1, 0.07)  // the empty disc
    property color washColor: Qt.rgba(1, 1, 1, 0.055) // hover wash at full hover
    property color accent: WallPalette.a              // done disc
    property color checkInk: Theme.bg                 // the check on a done disc
    property string fontFamily: Theme.font
    // Optional inset tile behind the row (Board cards). pad = inner left/right padding; 0 = no tile.
    property real pad: 0
    property color tileColor: "transparent"

    readonly property var item: row.sourceMap !== null
        ? (row.sourceMap[row.itemId] ?? null)
        : (row.sourceList.find(x => x.id === row.itemId) ?? null)
    readonly property bool done: row.item?.done ?? false
    readonly property bool isTodo: (row.item?.source ?? "") === "todo"
    readonly property bool canUntick: row.isTodo ? row.done : DayConfig.untickable(row.itemId)
    readonly property bool interactive: row.item !== null && (!row.done || row.canUntick)

    function activate() {
        if (!row.item) return;
        if (row.isTodo) {
            // a todo is done only when the backend says so; a done row is tappable all day to undo it
            const label = row.item.label ?? row.item.title ?? "";
            if (row.done) DayPlan.todoUndo(row.itemId.slice(5), label);
            else DayPlan.todoDone(row.itemId.slice(5), label);
        } else if (!row.done) {
            DayPlan.tick(row.itemId);
        } else if (row.canUntick) {
            DayPlan.untick(row.itemId);
        }
    }

    implicitHeight: Math.max(row.disc + row.textSize * 0.9, label.implicitHeight + row.textSize * 0.8) + (row.pad > 0 ? 18 : 0)

    Spring { id: fill; target: row.done ? 1 : 0; omega: 15; damping: 0.55; kick: 0.35 }
    Spring { id: hov; target: area.containsMouse && row.interactive ? 1 : 0; omega: 18; damping: 1; kick: 0.3 }
    Spring { id: press; target: area.pressed && row.interactive ? 0.975 : 1; omega: 24; damping: 0.6; kick: 0.2 }
    readonly property real f: Math.max(0, Math.min(1, fill.value))

    // inset tile (only with pad > 0): the row's own rounded surface; the hover wash sits on it
    Rectangle {
        anchors { fill: parent; topMargin: 5; bottomMargin: 5 }
        visible: row.pad > 0
        radius: 26
        color: row.tileColor
        scale: press.value
    }

    // hover wash, rounded, no outline (bleeds past the row when there is no tile)
    Rectangle {
        readonly property real bleed: row.pad > 0 ? 0 : row.textSize * 0.55
        anchors { fill: parent; leftMargin: -bleed; rightMargin: -bleed; topMargin: row.pad > 0 ? 5 : 0; bottomMargin: row.pad > 0 ? 5 : 0 }
        radius: row.pad > 0 ? 26 : Math.min(height / 2, row.textSize * 0.8)
        color: Qt.rgba(row.washColor.r, row.washColor.g, row.washColor.b, row.washColor.a * hov.value)
        visible: hov.value > 0.01
        scale: press.value
    }

    Item {
        anchors { fill: parent; leftMargin: row.pad; rightMargin: row.pad }
        scale: press.value

        // the disc: a faint well that fills with the accent from its centre
        Item {
            id: discBox
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: row.disc
            height: row.disc
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Qt.rgba(row.wellColor.r, row.wellColor.g, row.wellColor.b,
                               row.wellColor.a * (1 + 1.15 * hov.value * (1 - row.f)))
            }
            Rectangle {
                anchors.centerIn: parent
                width: parent.width * fill.value
                height: width
                radius: width / 2
                color: row.accent
                visible: fill.value > 0.01
            }
            MaterialSymbol {
                anchors.centerIn: parent
                text: row.done && row.canUntick && hov.value > 0.5 ? "undo" : "check"
                iconSize: Math.round(row.disc * 0.62)
                fill: 1
                color: row.done ? row.checkInk : row.accent
                // done: the check rides in with the fill; hover on an open row: a faint preview
                opacity: row.done ? row.f : 0.55 * hov.value
                scale: row.done ? 0.6 + 0.4 * row.f : 1
            }
        }

        Text {
            id: label
            anchors {
                left: discBox.right; leftMargin: row.textSize * 0.65
                right: parent.right
                verticalCenter: parent.verticalCenter
            }
            text: row.item?.label ?? ""
            color: row.ink
            opacity: 1 - 0.5 * row.f
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font { family: row.fontFamily; pixelSize: row.textSize; weight: Font.Medium; strikeout: row.isTodo && row.done }
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: row.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: row.activate()
    }
}
