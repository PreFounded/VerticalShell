pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import "DayFmt.js" as Fmt

// The phase board: the portrait monitor (any screen taller than wide, never matched by name) as a
// calm, always-there page read from the chair. Bottom layer, under every window, never takes the
// keyboard except while a snooze reason is being typed. Never locks anything.
//
// Cards on a soft ground, one job each (light by day; the same layout in soft dark from winddown
// until fajr, so the panel never glares at night):
//   time     the clock and date; wake target and when he was up as two small tiles
//   phase    name, one line of why, a progress ring, the checklist as inset rows
//   todos    a quieter card (smaller head, smaller rows) holding every open todo, scrolling in the
//            room that is left; a one-line card when there is no room
//   prayer   bottom, dark: the prayer that is up now with its actions, or the next one
// Everything is keyed off the snapshot (gate.mode for locks, never prayer status alone).
Scope {
    id: root

    // Layer is a knob only for the throwaway test harness (lifts the board over the kiosk).
    property int layer: WlrLayer.Bottom

    // Under DAY_FAKE_NOW (harness only, the live shell has no such env) the clock follows the
    // snapshot so screenshots are coherent with the forced day.
    readonly property bool fakeClock: (Quickshell.env("DAY_FAKE_NOW") ?? "") !== ""

    // Seconds from "now" to an ISO time. Anchored on the snapshot's own now plus the time since it
    // arrived, so it is right with the real clock and with DAY_FAKE_NOW alike.
    function secsTo(iso) {
        const t = Date.parse(iso ?? "");
        if (isNaN(t)) return 0;
        const base = Date.parse(DayPlan.snap?.now ?? "");
        if (isNaN(base)) return DayPlan.secondsUntil(iso);
        return Math.max(0, Math.ceil((t - base - (DayPlan.nowMs - DayPlan.lastUpdate)) / 1000));
    }

    readonly property var activePrayer: DayPlan.prayers.find(p => p.status === "due" || p.status === "snoozed"
                                                                  || p.status === "takeover" || p.status === "praying") ?? null

    Variants {
        model: Config.monitors.board !== ""
            ? Quickshell.screens.filter(s => s.name === Config.monitors.board)
            : Quickshell.screens.filter(s => s.height > s.width)

        PanelWindow {
            id: win
            required property ShellScreen modelData
            screen: modelData

            readonly property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)
            // actually on screen: nothing tiled over it on that monitor
            readonly property bool seen: (monitor?.activeWorkspace?.toplevels?.values.length ?? 0) === 0
            readonly property bool asking: prayerActions.asking

            color: win.cBg
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: root.layer
            WlrLayershell.namespace: "quickshell:verticalshell-board"
            // no keyboard, except while typing a snooze reason (then grab it, released on close)
            WlrLayershell.keyboardFocus: asking ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }

            HyprlandFocusGrab {
                active: win.asking
                windows: [win]
                onCleared: prayerActions.ask = ""
            }

            // 30 s polls only while the board can be seen. No 15 s poll and no 1 s clock from the board:
            // DayPlan keeps those for a live gate or a snoozed/praying prayer.
            Binding { target: DayPlan; property: "boardVisible"; value: win.seen }

            // ------------------------------------------------------------ clock
            SystemClock { id: sysClock; precision: SystemClock.Minutes }
            readonly property var clockDate: {
                if (root.fakeClock && DayPlan.snap) {
                    const b = Date.parse(DayPlan.snap.now);
                    if (!isNaN(b)) return new Date(b + (DayPlan.nowMs - DayPlan.lastUpdate));
                }
                return sysClock.date;
            }

            // ------------------------------------------------------------ palette
            // Night: winddown, or 21:00 until 05:00. Same structure, soft dark (never pure black:
            // the panel's blacks are grey anyway, and a near-black ground with lifted cards reads better).
            readonly property int hour: win.clockDate.getHours()
            readonly property bool night: DayPlan.phase === "winddown" || hour >= 21 || hour < 5

            // Wallpaper theming: every surface takes the hue of the wallpaper's dominant colour (a), the
            // todo card the second one (b). WallPalette's colours are lifted to glow on black, so they are
            // re-derived here at lightnesses that read on a light ground. A grey wallpaper falls back to blue.
            function hueOf(c) { return c.hslSaturation < 0.12 || c.hslHue < 0 ? 0.62 : c.hslHue; }
            function satOf(c) { return c.hslSaturation < 0.12 ? 0.55 : Math.max(0.6, c.hslSaturation); }
            readonly property real hA: hueOf(WallPalette.a)
            readonly property real hB: hueOf(WallPalette.b)
            readonly property real sA: satOf(WallPalette.a)
            readonly property real sB: satOf(WallPalette.b)

            property color cBg:     night ? Qt.hsla(hA, 0.22, 0.075, 1) : Qt.hsla(hA, 0.28, 0.915, 1)
            property color cBgLow:  night ? Qt.hsla(hB, 0.30, 0.11, 1)  : Qt.hsla(hB, 0.38, 0.865, 1)   // ground, bottom of the gradient
            property color cCard:   night ? Qt.hsla(hA, 0.16, 0.13, 1)  : "#FFFFFF"
            property color cInset:  night ? Qt.hsla(hA, 0.16, 0.175, 1) : Qt.hsla(hA, 0.45, 0.962, 1)
            property color cInk:    night ? Qt.hsla(hA, 0.20, 0.95, 1)  : Qt.hsla(hA, 0.30, 0.09, 1)
            property color cSub:    night ? Qt.hsla(hA, 0.10, 0.60, 1)  : Qt.hsla(hA, 0.10, 0.50, 1)
            property color cWell:   night ? Qt.rgba(1, 1, 1, 0.09) : Qt.hsla(hA, 0.35, 0.30, 0.10)
            property color cWash:   night ? Qt.rgba(1, 1, 1, 0.05) : Qt.hsla(hA, 0.50, 0.40, 0.06)
            property color cHero:   night ? Qt.hsla(hA, 0.32, 0.20, 1)  : Qt.hsla(hA, 0.48, 0.14, 1)    // the prayer card
            property color cGreen:  night ? Qt.hsla(hA, sA, 0.68, 1)    : Qt.hsla(hA, sA, 0.55, 1)      // accent (name kept: "done")
            property color cAcc2:   night ? Qt.hsla(hB, sB, 0.72, 1)    : Qt.hsla(hB, sB, 0.60, 1)      // todo accent
            property color cHeroAcc: Qt.hsla(hA, sA, 0.74, 1)                                           // accent on the prayer card
            readonly property color cAmber: "#FF9F0A"
            Behavior on cBg { ColorAnimation { duration: 1200 } }
            Behavior on cBgLow { ColorAnimation { duration: 1200 } }
            Behavior on cCard { ColorAnimation { duration: 1200 } }
            Behavior on cInset { ColorAnimation { duration: 1200 } }
            Behavior on cInk { ColorAnimation { duration: 1200 } }
            Behavior on cSub { ColorAnimation { duration: 1200 } }
            Behavior on cHero { ColorAnimation { duration: 1200 } }
            Behavior on cGreen { ColorAnimation { duration: 1200 } }
            Behavior on cAcc2 { ColorAnimation { duration: 1200 } }

            // the ground: hue of the wallpaper, a second hue pooling at the bottom
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: win.cBg }
                    GradientStop { position: 0.45; color: win.cBg }
                    GradientStop { position: 1.0; color: win.cBgLow }
                }
            }

            // ------------------------------------------------------------ geometry
            // Inter Display for the big numbers and names, Inter for everything small (falls back to the
            // shell font if Inter is not installed: ~/.local/share/fonts/Inter)
            readonly property string fDisplay: Qt.fontFamilies().indexOf("Inter Display") >= 0 ? "Inter Display" : Theme.font
            readonly property string fText: Qt.fontFamilies().indexOf("Inter") >= 0 ? "Inter" : Theme.font

            readonly property real m: 46          // outer margin (inside the shell frame)
            readonly property real gap: 26        // between cards
            readonly property real pad: 44        // inside a card
            readonly property real radius: 46
            readonly property real cardW: width - m * 2
            readonly property real innerW: cardW - pad * 2


            // ---- prayer state
            readonly property var ap: root.activePrayer
            readonly property var np: DayPlan.nextPrayer
            readonly property string apSt: ap?.status ?? ""
            readonly property bool laddered: ap !== null && ap.name !== "Fajr"
            readonly property bool takeover: apSt === "takeover"
            readonly property color tone: takeover ? cAmber : cHeroAcc   // on the prayer card

            // ---- space: the middle (phase + todos) sits between the time card and the prayer card.
            // When it would not fit, the time card gives up only the missing height (up to 110px), so a
            // small overflow keeps the stat tiles (they scale down) instead of the full compact layout.
            // Only heights that do not depend on the squeeze feed this, so there is no loop.
            readonly property real middleTop: m + timeCard.fullH + gap
            readonly property real middleRoom: prayerCard.y - gap - middleTop
            readonly property real middleNeed: phaseCard.height + (DayPlan.todoItems.length > 0 ? gap + todoCard.wantH : 0)
                                               + (DayPlan.ready ? gap + todayH : 0)
            readonly property real todayH: 140    // the today strip (TodayStrip.qml), at the foot of the middle
            readonly property real deficit: Math.max(0, middleNeed - middleRoom)
            Spring { id: compSpring; target: Math.min(1, Math.ceil(win.deficit) / 110); omega: 14; damping: 1; kick: 0.3 }

            // ============================================================ time card
            BoardTop {
                id: timeCard
                b: win
                comp: compSpring.value
                x: win.m; width: win.cardW
                y: win.m
            }

            // ============================================================ middle
            readonly property string phase: DayPlan.phase
            readonly property int total: DayPlan.progress?.total ?? 0
            readonly property int doneCount: DayPlan.progress?.done ?? 0
            readonly property bool allDone: total > 0 && doneCount >= total
            readonly property bool gated: DayPlan.gateMode === "morning" || DayPlan.gateMode === "winddown"

            // a phase change lifts the section in from a little below
            Spring { id: enter; target: 1; omega: 12; damping: 0.85; kick: 0.2 }
            onPhaseChanged: { enter.target = 0; enter.snap(); enter.target = 1; }

            Item {
                id: middle
                x: 0
                y: timeCard.y + timeCard.height + win.gap
                width: win.width
                height: Math.max(0, prayerCard.y - win.gap - y)
                // the cards' shadows need a little room; clip only the overflow case
                clip: win.middleNeed > height

                // ---------------------------------------------- phase card
                BoardCard {
                    id: phaseCard
                    x: win.m; width: win.cardW; color: win.cCard; shadow: !win.night
                    y: (1 - enter.value) * 30
                    opacity: Math.max(0, Math.min(1, enter.value))
                    visible: DayPlan.ready
                    height: phaseCol.implicitHeight + win.pad * 2

                    Column {
                        id: phaseCol
                        x: win.pad
                        y: win.pad
                        width: win.innerW
                        spacing: 0

                        Item {
                            width: parent.width
                            height: Math.max(phaseHead.implicitHeight, ring.visible ? ring.height : 0)
                            Column {
                                id: phaseHead
                                width: parent.width - (ring.visible ? ring.width + 30 : 0)
                                anchors.verticalCenter: parent.verticalCenter
                                Text {
                                    text: DayPlan.restdayOn ? "Rest day" : (DayPlan.phaseLabel || "Free")
                                    color: win.cInk
                                    font { family: win.fDisplay; pixelSize: 60; weight: Font.DemiBold; letterSpacing: -1.2 }
                                }
                                Text {
                                    width: parent.width
                                    topPadding: 4
                                    wrapMode: Text.WordWrap
                                    color: win.gated && !win.allDone ? win.cGreen : win.cSub
                                    font { family: win.fText; pixelSize: 28; weight: Font.Medium }
                                    text: {
                                        if (DayPlan.restdayOn) return DayPlan.prayers.length > 0 ? "Nothing to tick today. Prayers only." : "Nothing to tick today.";
                                        switch (win.phase) {
                                        case "morning":
                                            if (DayPlan.gateMode === "morning") return "The main screen waits for this list.";
                                            if (DayPlan.gateMissing) return "The main screen should be locked. Logged for a look.";
                                            return DayPlan.gateReason === "before fajr" ? "The main screen locks at Fajr." : "Start the day with this list.";
                                        case "work": return win.allDone ? "Done. The rest of the day is yours." : "Then the rest of the day is yours.";
                                        case "winddown": {
                                            const end = Config.theme.dayEnd || "22:00";
                                            return win.allDone ? `All done. Asleep by ${end}.` : `Laptop day is over. Asleep by ${end}.`;
                                        }
                                        default: return DayPlan.prayers.length > 0 ? "Free time. Nothing to tick, only prayers." : "Free time. Nothing to tick.";
                                        }
                                    }
                                }
                            }
                            ProgressRing {
                                id: ring
                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                width: 124; height: 124
                                stroke: 12
                                total: win.total
                                done: win.doneCount
                                track: win.cWell
                                fillColor: win.cGreen
                                ink: win.cInk
                                sub: win.cSub
                                fontFamily: win.fDisplay
                            }
                        }

                        Item { width: 1; height: 30; visible: DayPlan.items.length > 0 }

                        Column {
                            width: parent.width
                            spacing: 6
                            Repeater {
                                model: ScriptModel { values: DayPlan.items.map(i => i.id) }
                                ChecklistRow {
                                    required property string modelData
                                    itemId: modelData
                                    width: phaseCol.width
                                    textSize: 32
                                    disc: 40
                                    pad: 26
                                    tileColor: win.cInset
                                    ink: win.cInk
                                    wellColor: win.cWell
                                    washColor: win.cWash
                                    accent: win.cGreen
                                    checkInk: "#FFFFFF"
                                    fontFamily: win.fText
                                }
                            }
                        }

                        Text {
                            visible: DayPlan.moreCount > 0
                            leftPadding: 26
                            topPadding: 14
                            text: "+" + DayPlan.moreCount + " more"
                            color: win.cSub
                            font { family: win.fText; pixelSize: 24; weight: Font.DemiBold }
                        }
                    }
                }

                // ---------------------------------------------- todos card
                // The card takes the room left under the phase card and the list scrolls inside it. With no
                // room for even a couple of rows, a one-line card says they are there instead.
                readonly property real todoY: phaseCard.y + phaseCard.height + win.gap
                readonly property bool todoFits: height - todoY >= todoCard.minH
                readonly property int todoOpen: DayPlan.todoBlock.count ?? 0
                BoardCard {
                    id: todoCard
                    x: win.m; width: win.cardW; color: win.cCard; shadow: !win.night
                    y: middle.todoY
                    // everything but the rows
                    readonly property real chromeH: todoHeader.height + 18 + win.pad * 2 - 8
                    readonly property real fullH: chromeH + todoList.implicitHeight
                    readonly property real minH: Math.min(fullH, chromeH + 170)   // two rows
                    // what the time card squeezes to protect: three rows, the rest scrolls
                    readonly property real wantH: Math.min(fullH, chromeH + 250)
                    // leave the today strip its place whenever the list still has two rows without it
                    readonly property real roomAll: middle.height - middle.todoY
                    readonly property real roomOverStrip: roomAll - win.gap - win.todayH
                    height: Math.min(fullH, roomOverStrip >= minH ? roomOverStrip : roomAll)
                    visible: DayPlan.ready && DayPlan.todoItems.length > 0 && middle.todoFits

                    Item {
                        id: todoHeader
                        x: win.pad
                        y: win.pad - 4
                        width: win.innerW
                        height: todoHead.implicitHeight
                        Text {
                            id: todoHead
                            text: "Todos"
                            color: win.cInk
                            font { family: win.fDisplay; pixelSize: 36; weight: Font.DemiBold; letterSpacing: -0.5 }
                        }
                        Text {
                            anchors { right: parent.right; baseline: todoHead.baseline }
                            text: middle.todoOpen === 0 ? "All done" : middle.todoOpen + " open"
                            color: middle.todoOpen === 0 ? win.cAcc2 : win.cSub
                            font { family: win.fText; pixelSize: 24; weight: Font.DemiBold; features: { "tnum": 1 } }
                        }
                    }

                    Flickable {
                        id: todoFlick
                        x: win.pad
                        y: todoHeader.y + todoHeader.height + 18
                        width: win.innerW
                        height: Math.max(0, todoCard.height - todoCard.chromeH)
                        contentWidth: width
                        contentHeight: todoList.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: todoList
                            width: todoFlick.width
                            spacing: 6
                            Repeater {
                                model: ScriptModel { values: DayPlan.todoItems.map(i => i.id) }
                                ChecklistRow {
                                    required property string modelData
                                    itemId: modelData
                                    sourceList: DayPlan.todoItems
                                    width: todoList.width
                                    textSize: 28
                                    disc: 34
                                    pad: 24
                                    tileColor: win.cInset
                                    ink: win.cInk
                                    wellColor: win.cWell
                                    washColor: win.cWash
                                    accent: win.cAcc2
                                    checkInk: "#FFFFFF"
                                    fontFamily: win.fText
                                }
                            }
                        }
                    }
                    // the list runs on below: fade its last row into the card
                    Rectangle {
                        x: todoFlick.x
                        y: todoFlick.y + todoFlick.height - height
                        width: todoFlick.width
                        height: 56
                        visible: todoFlick.contentHeight - todoFlick.contentY > todoFlick.height + 1
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: Qt.rgba(win.cCard.r, win.cCard.g, win.cCard.b, 0) }
                            GradientStop { position: 1.0; color: win.cCard }
                        }
                    }
                }
                BoardCard {
                    id: todoLine
                    x: win.m; width: win.cardW; color: win.cCard; shadow: !win.night
                    y: middle.todoY
                    height: 96
                    visible: DayPlan.ready && middle.todoOpen > 0 && !middle.todoFits && y + height <= middle.height
                    Text {
                        x: win.pad
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Todos"
                        color: win.cInk
                        font { family: win.fText; pixelSize: 30; weight: Font.DemiBold }
                    }
                    Text {
                        anchors { right: parent.right; rightMargin: win.pad; verticalCenter: parent.verticalCenter }
                        text: middle.todoOpen + " open"
                        color: win.cSub
                        font { family: win.fText; pixelSize: 24; weight: Font.DemiBold; features: { "tnum": 1 } }
                    }
                }

                // a phase list cut by the prayer card fades into the ground instead of slicing a row
                Rectangle {
                    visible: phaseCard.y + phaseCard.height > middle.height
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: 110
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(win.cBg.r, win.cBg.g, win.cBg.b, 0) }
                        GradientStop { position: 1.0; color: win.cBg }
                    }
                }

                // ---------------------------------------------- today strip (habits kept, water glasses)
                // Foot of the middle, above the prayer card. Hidden when the cards above leave no room for it.
                readonly property real contentBottom: todoCard.visible ? todoCard.y + todoCard.height
                                                      : todoLine.visible ? todoLine.y + todoLine.height
                                                      : phaseCard.y + phaseCard.height
                readonly property bool todayFits: contentBottom + win.gap + win.todayH <= height
                TodayStrip {
                    id: todayCard
                    b: win
                    x: win.m; width: win.cardW
                    y: middle.height - win.todayH
                    visible: DayPlan.ready && middle.todayFits
                }
            }

            Text {
                x: win.m + win.pad
                y: middle.y + win.pad
                visible: !DayPlan.ready
                text: "Loading the day"
                color: win.cSub
                font { family: win.fText; pixelSize: 30; weight: Font.Medium }
            }

            // ============================================================ prayer card
            // Dark by day (the one dark card on the page: it is where attention goes). Green marks a
            // prayer that is up, amber a takeover.
            BoardCard {
                id: prayerCard
                x: win.m; width: win.cardW; shadow: !win.night
                anchors { bottom: errLine.top; bottomMargin: win.gap - 6 }
                height: prCol.implicitHeight + win.pad * 2
                color: win.cHero
                visible: DayPlan.ready && (win.ap !== null || win.np !== null)
                readonly property color pInk: "#F5F5F7"
                readonly property color pSub: Qt.rgba(1, 1, 1, 0.55)

                Column {
                    id: prCol
                    x: win.pad
                    y: win.pad
                    width: win.innerW
                    spacing: 0

                    Item {
                        width: parent.width
                        height: eyebrow.implicitHeight
                        Row {
                            id: eyebrow
                            spacing: 12
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: win.ap !== null
                                width: 12; height: 12; radius: 6
                                color: win.tone
                            }
                            Text {
                                text: (win.ap === null ? "Next prayer"
                                    : win.apSt === "praying" ? "Praying"
                                    : win.apSt === "snoozed" ? "After this, then pray"
                                    : win.takeover ? "On the main screen"
                                    : win.ap.name === "Fajr" ? "Fajr window"
                                    : "Time to pray").toUpperCase()
                                color: win.ap !== null ? win.tone : prayerCard.pSub
                                font { family: win.fText; pixelSize: 23; weight: Font.Bold; letterSpacing: 2.4 }
                            }
                        }
                        Row {
                            anchors { right: parent.right; verticalCenter: eyebrow.verticalCenter }
                            visible: win.laddered && win.apSt !== "praying"
                            spacing: 14
                            readonly property int nLeft: win.ap?.snoozesLeft ?? 0
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: parent.nLeft === 0 ? "No snoozes left" : parent.nLeft === 1 ? "1 snooze left" : parent.nLeft + " snoozes left"
                                color: prayerCard.pSub
                                font { family: win.fText; pixelSize: 23; weight: Font.DemiBold }
                            }
                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8
                                Repeater {
                                    model: 2
                                    Rectangle {
                                        required property int index
                                        width: 14; height: 14; radius: 7
                                        color: index < (win.ap?.snoozesLeft ?? 0) ? prayerCard.pInk : Qt.rgba(1, 1, 1, 0.18)
                                        Behavior on color { ColorAnimation { duration: 400 } }
                                    }
                                }
                            }
                        }
                    }

                    Item { width: 1; height: 10 }

                    Item {
                        width: parent.width
                        height: prName.implicitHeight
                        Text {
                            id: prName
                            text: win.ap?.name ?? win.np?.name ?? ""
                            color: prayerCard.pInk
                            font { family: win.fDisplay; pixelSize: 92; weight: Font.DemiBold; letterSpacing: -2 }
                        }
                        Text {
                            anchors { right: parent.right; baseline: prName.baseline }
                            text: win.ap === null ? "in " + Fmt.span(root.secsTo(win.np?.at))
                                : win.apSt === "praying" ? Fmt.mmss(win.ap?.prayingUntil ? root.secsTo(win.ap.prayingUntil) : 600)
                                : win.apSt === "snoozed" ? Fmt.mmss(root.secsTo(win.ap?.snoozeUntil))
                                : Fmt.span(root.secsTo(win.ap?.windowEnd)) + " left"
                            color: win.takeover ? win.cAmber : prayerCard.pInk
                            font { family: win.fDisplay; pixelSize: 58; weight: Font.Medium; letterSpacing: -1; features: { "tnum": 1 } }
                        }
                    }

                    Text {
                        width: parent.width
                        topPadding: 2
                        wrapMode: Text.WordWrap
                        readonly property string ends: Fmt.hhmm(win.ap?.windowEnd)
                        text: win.ap === null ? "at " + Fmt.hhmm(win.np?.at)
                            : win.apSt === "praying" ? "The main screen comes back by itself."
                            : win.apSt === "snoozed" ? "Then the main screen asks again. Window until " + ends + "."
                            : win.takeover ? "Pray to get the main screen back. Window until " + ends + "."
                            : win.ap.name === "Fajr" ? "Until sunrise, " + ends + "."
                            : "Window until " + ends + "."
                        color: prayerCard.pSub
                        font { family: win.fText; pixelSize: 28; weight: Font.Medium; features: { "tnum": 1 } }
                    }

                    Item { width: 1; height: 30; visible: prayerActions.implicitHeight > 0 }
                    PrayerActions {
                        id: prayerActions
                        width: parent.width
                        prayer: win.ap
                        tint: win.takeover ? win.cAmber : "#FFFFFF"
                        fontFamily: win.fText
                        size: 30
                    }

                }
            }

            // last rejected action (e.g. a tick the CLI refused); empty most of the time
            Text {
                id: errLine
                x: win.m + win.pad
                width: win.innerW
                anchors { bottom: parent.bottom; bottomMargin: win.m }
                height: DayPlan.lastError !== "" ? implicitHeight + 8 : 0
                visible: DayPlan.lastError !== ""
                text: DayPlan.lastError
                elide: Text.ElideRight
                color: win.cSub
                font { family: win.fText; pixelSize: 24; weight: Font.Medium }
            }
        }
    }
}
