pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// The prayer ladder's actions for one prayer entry (snapshot row):
//   [after this]  only while the CLI offers a snooze (snoozeOffered); asks "what is this?" first
//   [praying]     while the prayer is due, snoozed or taken over (never Fajr: it has no praying timer)
//   [prayed]      same states: already prayed, mark it now (DayPlan.prayed, the tracker is written)
//   Bypass        optional (the Gate), while there is something to bypass; asks for a reason
// While asking, the row of actions gives way to a BypassDialog. `asking` tells the window to
// take keyboard focus.
Item {
    id: pa

    property var prayer: null
    property bool bypassable: false
    property real size: 26
    property color tint: WallPalette.a   // fill of the [praying] pill
    property string fontFamily: Theme.font

    property string ask: ""   // "", "snooze", "bypass"
    readonly property bool asking: ask !== ""

    readonly property string name: prayer?.name ?? ""
    readonly property string status: prayer?.status ?? ""
    readonly property bool laddered: name !== "" && name !== "Fajr"
    readonly property bool canSnooze: laddered && (prayer?.snoozeOffered ?? false)
    // [praying] and [prayed] stay available during a snooze: starting the timer or marking it ends the snooze
    readonly property bool canPray: laddered && (status === "due" || status === "takeover" || status === "snoozed")
    readonly property bool canMark: canPray
    readonly property bool canBypass: bypassable && laddered
                                      && (status === "due" || status === "takeover" || status === "snoozed")
    readonly property bool hasAny: canSnooze || canPray || canMark || canBypass

    function startAsk(kind) {
        const wasAsking = pa.asking;
        pa.ask = kind;
        if (wasAsking && dialogLoader.item) dialogLoader.item.open();
    }

    // the offer can lapse while the field is open (takeover, window end): close it
    onCanSnoozeChanged: if (!canSnooze && ask === "snooze") ask = ""
    onCanBypassChanged: if (!canBypass && ask === "bypass") ask = ""
    onNameChanged: ask = ""

    implicitWidth: asking ? (dialogLoader.item?.implicitWidth ?? 560) : actions.implicitWidth
    implicitHeight: asking ? (dialogLoader.item?.implicitHeight ?? 0) : (hasAny ? actions.implicitHeight : 0)

    Row {
        id: actions
        visible: !pa.asking
        spacing: Math.round(pa.size * 0.6)
        PillButton {
            visible: pa.canPray
            text: "praying"
            primary: true
            tint: pa.tint
            size: pa.size
            fontFamily: pa.fontFamily
            onClicked: DayPlan.praying(pa.name)
        }
        PillButton {
            visible: pa.canMark
            text: "prayed"
            size: pa.size
            fontFamily: pa.fontFamily
            onClicked: DayPlan.prayed(pa.name, "prayed")
        }
        PillButton {
            visible: pa.canSnooze
            text: "after this"
            size: pa.size
            fontFamily: pa.fontFamily
            onClicked: pa.startAsk("snooze")
        }
        PillButton {
            visible: pa.canBypass
            text: "bypass"
            quiet: true
            size: pa.size
            fontFamily: pa.fontFamily
            onClicked: pa.startAsk("bypass")
        }
    }

    Loader {
        id: dialogLoader
        active: pa.asking
        width: Math.max(560, pa.width)
        onLoaded: item.open()
        sourceComponent: BypassDialog {
            width: dialogLoader.width
            size: pa.size
            fontFamily: pa.fontFamily
            prompt: pa.ask === "snooze" ? "What is this?" : "Why not " + pa.name + " now?"
            placeholder: pa.ask === "snooze" ? "the thing you are finishing" : "a reason, it goes in the log"
            confirmText: pa.ask === "snooze" ? "15 minutes" : "Bypass"
            onConfirmed: text => {
                const kind = pa.ask;
                pa.ask = "";
                if (kind === "snooze") DayPlan.snooze(pa.name, text);
                else if (kind === "bypass") DayPlan.bypass("prayer:" + pa.name, text);
            }
            onCancelled: pa.ask = ""
        }
    }
}
