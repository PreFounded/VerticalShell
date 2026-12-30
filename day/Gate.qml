pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import "DayFmt.js" as Fmt

// The gate: on every landscape screen, a solid dark Overlay surface that leaves the checklist or
// the prayer as the only thing on the main screen. Friction, not force (design): bypass with a
// typed reason is always there; Escape does nothing; killing the shell fails open.
//   morning / winddown   the phase list (tick rows here) and a quiet Bypass
//   prayer               the prayer, [praying] (10 min timer, counted down here) and Bypass
// Safety:
//   - mapped only while DayPlan says gateMode != "none" from a trusted snapshot; no snapshot, an
//     ok:false reply (DISABLE failsafe) or two failed polls all read as "none" in DayPlan
//   - exclusive keyboard only while mapped; the surface unmaps the moment the gate lifts
//     (no exit animation that could hold it), which releases the keyboard
// Referencing DayPlan here also starts the lazy singleton's polling (Gate is always loaded).
//   dawn                 the wake dawn (Dawn.qml): Space always passes it and plays the sunrise, then the
//                        morning list takes over on the same surface. If `wake` fails the dawn still passes
//                        (DayPlan.dawnPassedDay) and the ceremony ends on its own clock (failsafe timer).
Scope {
    id: root

    // the sunrise ceremony holds the surface on its own for a few seconds after Space, whatever the poll says
    property string ceremony: ""          // "" | "ontime" | "late"
    property var ceremonyResult: null
    readonly property bool trustedUp: DayPlan.snap !== null && DayPlan.ready && DayPlan.gateMode !== "none"
    readonly property bool up: trustedUp || ceremony !== ""
    readonly property string mode: ceremony !== "" ? "dawn" : (up ? DayPlan.gateMode : "none")

    // harness only (a test instance on a headless output): one screen, no keyboard grab
    readonly property string onlyScreen: Quickshell.env("VERTICALSHELL_GATE_SCREEN") ?? ""
    readonly property bool noKeyboard: (Quickshell.env("VERTICALSHELL_GATE_NOKB") ?? "") !== ""

    signal ceremonyStarted()

    // Space on the dawn: play at once on a prediction, then take the CLI's numbers when they land.
    function press() {
        if (root.ceremony !== "" || root.mode !== "dawn") return;
        const w = DayPlan.wake ?? {};
        const late = (w.late ?? false) || root.secsTo(w.deadlineAt) <= 0;
        const p = JSON.parse(JSON.stringify(w));
        p.at = null;
        if (late) {
            p.outcome = "late";
            p.freezeUsed = (w.freezes ?? 0) > 0;
            if (p.freezeUsed) p.freezes = w.freezes - 1; else p.run = 0;
            p.vigour = Math.max(0.15, (w.vigour ?? 1) - 0.15);
        } else {
            p.outcome = "ontime";
            p.run = (w.run ?? 0) + 1;
            p.total = (w.total ?? 0) + 1;
            p.best = Math.max(w.best ?? 0, p.run);
            if (p.run % 7 === 0) p.freezes = Math.min(2, (w.freezes ?? 0) + 1);
            p.vigour = Math.min(1, (w.vigour ?? 1) + 0.25);
            p.history = (w.history ?? "") + "o";
        }
        root.ceremonyResult = p;
        root.ceremony = late ? "late" : "ontime";
        root.ceremonyStarted();
        failsafe.restart();
        DayPlan.wakePress((ok, res) => {
            if (ok && res && root.ceremony !== "") root.ceremonyResult = res;
        });
    }
    function endCeremony() {
        failsafe.stop();
        root.ceremony = "";
    }
    Timer {
        id: failsafe
        interval: 8000 / Theme.motionTimeScale
        onTriggered: root.endCeremony()
    }

    // Wake screen-on time: light the main panel once a day (DDC brightness, never DPMS). Not under a fake clock.
    property string litDay: ""
    readonly property bool wantLight: root.trustedUp && DayPlan.gateMode === "dawn" && (DayPlan.wake?.screenWake ?? false)
                                      && !root.fakeClock
    onWantLightChanged: lightUp()
    function lightUp() {
        const day = DayPlan.snap?.day ?? "";
        if (!root.wantLight || day === "" || root.litDay === day || screenProc.running || root.primaryScreen === "") return;
        root.litDay = day;
        screenProc.running = true;
    }
    readonly property string primaryScreen: Config.monitors.primary
        || (Hyprland.focusedMonitor?.name ?? "")
        || (Quickshell.screens.find(s => s.width >= s.height)?.name ?? "")
    Process {
        id: screenProc
        command: ["bash", Quickshell.shellPath("scripts/day/dawn_screen.sh"), root.primaryScreen]
    }

    // harness: drive the dawn without a keyboard (only answers under a fake clock)
    IpcHandler {
        target: "dawnDev"
        enabled: root.fakeClock
        function press(): void { root.press() }
        function state(): string {
            return `mode=${root.mode} ceremony=${root.ceremony} gate=${DayPlan.gateMode} wake=${JSON.stringify(DayPlan.wake)}`;
        }
    }

    function secsTo(iso) {
        const t = Date.parse(iso ?? "");
        if (isNaN(t)) return 0;
        const base = Date.parse(DayPlan.snap?.now ?? "");
        if (isNaN(base)) return DayPlan.secondsUntil(iso);
        return Math.max(0, Math.ceil((t - base - (DayPlan.nowMs - DayPlan.lastUpdate)) / 1000));
    }

    // the prayer holding the gate (takeover or a running praying timer; Fajr never gates)
    readonly property var gatePrayer: DayPlan.prayers.find(p => p.name !== "Fajr"
                                                                && (p.status === "takeover" || p.status === "praying")) ?? null

    readonly property bool fakeClock: (Quickshell.env("DAY_FAKE_NOW") ?? "") !== ""

    LazyLoader {
        active: root.up

        Variants {
            model: Quickshell.screens.filter(s => s.width >= s.height && (root.onlyScreen === "" || s.name === root.onlyScreen))

            PanelWindow {
                id: win
                required property ShellScreen modelData
                screen: modelData

                color: Theme.bg
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell:verticalshell-gate"
                WlrLayershell.keyboardFocus: root.up && !root.noKeyboard ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                anchors { top: true; bottom: true; left: true; right: true }

                // which ask is open: "" or "bypass" (the prayer view keeps its own in PrayerActions)
                property string ask: ""

                // The clean dawn hands over in place: its line has already become this list's progress track, so the
                // list fades in where it rests (the track does not move; the rest rises a little).
                property bool softEnter: false
                property string prevMode: ""
                function reset() {
                    win.softEnter = win.prevMode === "dawn" && DayConfig.dawnStyle !== "sunrise"
                                    && (root.mode === "morning" || root.mode === "winddown");
                    win.prevMode = root.mode;
                    win.ask = "";
                    prayerActions.ask = "";
                    keys.forceActiveFocus();
                    enter.target = 0;
                    enter.snap();
                    enter.target = 1;
                }
                Component.onCompleted: reset()
                onVisibleChanged: if (visible) reset()
                Connections {
                    target: root
                    function onModeChanged() { if (root.up) win.reset(); else win.prevMode = root.mode; }
                }

                // the content rises in; there is no exit motion (unmap is immediate)
                Spring { id: enter; target: 1; omega: 11; damping: 0.82; kick: 0.2 }

                // Swallows every key nothing else took: Escape (and the rest) never dismiss the gate.
                Item {
                    id: keys
                    anchors.fill: parent
                    focus: true
                    Keys.onPressed: event => {
                        event.accepted = true;
                        if (event.key === Qt.Key_Space && !event.isAutoRepeat) root.press();
                    }
                }

                // from screen-on the dawn must not be dimmed by hypridle before the user gets to it. Not before:
                // the dawn starts at the wake floor and the panel should stay blank until screen-on.
                IdleInhibitor {
                    window: win
                    enabled: root.ceremony !== "" || (root.mode === "dawn" && (DayPlan.wake?.screenWake ?? false))
                }

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.bg }
                        GradientStop { position: 0.5; color: Theme.bg }
                        GradientStop { position: 1.0; color: Qt.tint(Theme.bg, Qt.rgba(WallPalette.base.r, WallPalette.base.g, WallPalette.base.b, 0.8)) }
                    }
                }

                SystemClock { id: sysClock; precision: SystemClock.Minutes }
                readonly property var clockDate: {
                    if (root.fakeClock && DayPlan.snap) {
                        const b = Date.parse(DayPlan.snap.now);
                        if (!isNaN(b)) return new Date(b + (DayPlan.nowMs - DayPlan.lastUpdate));
                    }
                    return sysClock.date;
                }

                readonly property real cw: Math.min(900, width - 160)
                readonly property int total: DayPlan.progress?.total ?? 0
                readonly property int doneCount: DayPlan.progress?.done ?? 0
                readonly property bool allDone: total > 0 && doneCount >= total
                readonly property var gp: root.gatePrayer

                // ------------------------------------------------------------ dawn
                // Two looks behind one contract (live/clockDate/deadline in; play/stop; finished/tapped/chime out),
                // picked by DayConfig.dawnStyle (config "dawn_style"): "clean" = DawnClean.qml, "sunrise" = Dawn.qml.
                property bool dawnLingering: false
                Loader {
                    id: dawnLoader
                    anchors.fill: parent
                    // load only for dawn mode or while the clean dawn's track lingers over the Morning list
                    active: root.mode === "dawn" || win.dawnLingering
                    visible: active
                    sourceComponent: DayConfig.dawnStyle === "sunrise" ? sunriseDawn : cleanDawn
                    onActiveChanged: if (!active) win.dawnLingering = false
                }
                Connections {
                    target: dawnLoader.item
                    ignoreUnknownSignals: true
                    function onLingeringChanged() { win.dawnLingering = Boolean(dawnLoader.item?.lingering); }
                }
                property alias dawn: dawnLoader.item
                Connections {
                    target: root
                    function onCeremonyStarted() { win.dawn?.play(root.ceremony, root.ceremonyResult); }
                    function onCeremonyResultChanged() { if (win.dawn?.playing) win.dawn.result = root.ceremonyResult; }
                    function onCeremonyChanged() { if (root.ceremony === "") win.dawn?.stop(); }
                }
                function dawnChime() {
                    if (root.fakeClock && (Quickshell.env("VERTICALSHELL_DAWN_SOUND") ?? "") === "") return;
                    const late = win.dawn?.mode === "late";
                    if (DayConfig.dawnStyle === "sunrise") Sfx.play(late ? "dawn_soft" : "dawn_chime");
                    else Sfx.play(late ? "dawn_clean_soft" : "dawn_clean");
                }
                // where the Morning list's progress track sits (the clean dawn's line contracts into it), or null
                // when no list follows the dawn
                function barTarget() {
                    if (!(DayPlan.gateMode === "morning" || DayPlan.gateMode === "winddown") || win.total <= 0) return null;
                    const p = phaseBar.mapToItem(win.contentItem, 0, 0);
                    // listView sits at its resting place once the entrance has run (enter = 1 under the dawn)
                    return { x: Math.round(p.x), y: Math.round(p.y), w: Math.round(phaseBar.width), h: Math.round(phaseBar.height),
                             total: win.total, done: win.doneCount };
                }
                Component {
                    id: cleanDawn
                    DawnClean {
                        live: DayPlan.wake
                        clockDate: win.clockDate
                        deadlineSecs: root.secsTo(DayPlan.wake?.deadlineAt)
                        windowSecs: {
                            const a = Date.parse(DayPlan.wake?.screenOnAt ?? ""), b = Date.parse(DayPlan.wake?.deadlineAt ?? "");
                            return isNaN(a) || isNaN(b) || b <= a ? 900 : (b - a) / 1000;
                        }
                        fDisplay: DayConfig.fDisplay || Theme.font
                        fText: DayConfig.fText || Theme.font
                        targetFn: () => win.barTarget()
                        morningIn: win.softEnter ? enter.value : 1
                        onFinished: root.endCeremony()
                        onTapped: root.press()
                        onChime: win.dawnChime()
                    }
                }
                Component {
                    id: sunriseDawn
                Dawn {
                    id: dawn
                    live: DayPlan.wake
                    clockDate: win.clockDate
                    deadlineSecs: root.secsTo(DayPlan.wake?.deadlineAt)
                    windowSecs: {
                        const a = Date.parse(DayPlan.wake?.screenOnAt ?? ""), b = Date.parse(DayPlan.wake?.deadlineAt ?? "");
                        return isNaN(a) || isNaN(b) || b <= a ? 900 : (b - a) / 1000;
                    }
                    fDisplay: DayConfig.fDisplay || Theme.font
                    fText: DayConfig.fText || Theme.font
                    onFinished: root.endCeremony()
                    onTapped: root.press()
                    onChime: win.dawnChime()
                }
                }

                // quiet clock, top centre (the clean dawn keeps it, so it stays put through the handoff)
                Text {
                    visible: root.mode !== "dawn" || DayConfig.dawnStyle !== "sunrise"
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 72 }
                    text: Qt.formatTime(win.clockDate, "HH:mm") + "   " + Qt.formatDate(win.clockDate, "dddd")
                    color: Qt.rgba(1, 1, 1, 0.4)
                    font { family: Theme.font; pixelSize: 26; weight: Font.Medium; features: { "tnum": 1 } }
                }

                // ------------------------------------------------------------ morning / winddown
                Column {
                    id: listView
                    visible: root.mode === "morning" || root.mode === "winddown"
                    width: win.cw
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Math.max(150, (win.height - height) / 2 - 40) + (win.softEnter ? 0 : (1 - enter.value) * 48)
                    opacity: Math.max(0, Math.min(1, enter.value))
                    spacing: 0
                    // soft entrance: everything but the track rises the last few px (layout untouched)
                    readonly property real lift: win.softEnter ? (1 - enter.value) * 26 : 0
                    readonly property var itemMap: {
                        const m = Object.create(null);
                        for (const x of DayPlan.items) m[x.id] = x;
                        return m;
                    }

                    Item {
                        width: parent.width
                        height: title.implicitHeight
                        transform: Translate { y: listView.lift }
                        Text {
                            id: title
                            text: DayPlan.phaseLabel || (root.mode === "winddown" ? "Wind-down" : "Morning")
                            color: Theme.text
                            font { family: Theme.font; pixelSize: 120; weight: Font.DemiBold; letterSpacing: -3 }
                        }
                        Text {
                            anchors { right: parent.right; baseline: title.baseline }
                            visible: win.total > 0
                            text: win.doneCount + "/" + win.total
                            color: win.allDone ? WallPalette.a : Theme.textDim
                            font { family: Theme.font; pixelSize: 52; weight: Font.Medium; features: { "tnum": 1 } }
                        }
                    }
                    Text {
                        width: parent.width
                        topPadding: 4
                        transform: Translate { y: listView.lift }
                        wrapMode: Text.WordWrap
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 30; weight: Font.Medium }
                        text: {
                            const end = Config.theme.dayEnd || "22:00";
                            return root.mode === "winddown"
                                ? (win.allDone ? `All done. The screen stays dark tonight. Sleep by ${end}.` : `The laptop day is over. Do these, then sleep by ${end}.`)
                                : "Finish the list and the screen is yours.";
                        }
                    }
                    Item { width: 1; height: 44 }
                    PhaseProgress {
                        id: phaseBar
                        width: parent.width
                        total: win.total
                        done: win.doneCount
                    }
                    Item { width: 1; height: 30 }
                    Repeater {
                        // also laid out (unseen) under a dawn that a list follows, so the dawn knows where the track sits
                        model: ScriptModel {
                            values: root.mode === "morning" || root.mode === "winddown"
                                    || (root.mode === "dawn" && (DayPlan.gateMode === "morning" || DayPlan.gateMode === "winddown"))
                                    ? DayPlan.items.map(i => i.id) : []
                        }
                        ChecklistRow {
                            required property string modelData
                            transform: Translate { y: listView.lift }
                            itemId: modelData
                            sourceMap: listView.itemMap
                            width: listView.width
                            textSize: 36
                            disc: 46
                        }
                    }
                    Text {
                        visible: DayPlan.moreCount > 0
                        leftPadding: 46 + 36 * 0.65
                        topPadding: 10
                        text: "+" + DayPlan.moreCount + " more"
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 28; weight: Font.Medium }
                    }
                }

                // ------------------------------------------------------------ prayer
                Column {
                    id: prayerView
                    visible: root.mode === "prayer"
                    width: win.cw
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Math.max(150, (win.height - height) / 2 - 60) + (1 - enter.value) * 48
                    opacity: Math.max(0, Math.min(1, enter.value))
                    spacing: 0

                    readonly property string pname: win.gp?.name ?? DayPlan.gateReason.split(" ")[0]
                    readonly property bool praying: (win.gp?.status ?? "") === "praying"

                    Text {
                        text: prayerView.pname
                        color: Theme.text
                        font { family: Theme.font; pixelSize: 168; weight: Font.DemiBold; letterSpacing: -4 }
                    }
                    Text {
                        visible: prayerView.praying
                        text: Fmt.mmss(win.gp?.prayingUntil ? root.secsTo(win.gp.prayingUntil) : 600)
                        color: WallPalette.a
                        font { family: Theme.font; pixelSize: 132; weight: Font.Light; letterSpacing: -2; features: { "tnum": 1 } }
                    }
                    Text {
                        width: parent.width
                        topPadding: 6
                        wrapMode: Text.WordWrap
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 32; weight: Font.Medium }
                        text: prayerView.praying
                            ? "Go pray. The screen comes back by itself."
                            : "Time to pray. The window closes at " + Fmt.hhmm(win.gp?.windowEnd) + "."
                    }
                    Text {
                        visible: !prayerView.praying && win.gp !== null
                        topPadding: 4
                        text: Fmt.span(root.secsTo(win.gp?.windowEnd)) + " left"
                        color: WallPalette.a
                        font { family: Theme.font; pixelSize: 32; weight: Font.DemiBold; features: { "tnum": 1 } }
                    }
                    Item { width: 1; height: 56 }
                    PrayerActions {
                        id: prayerActions
                        width: parent.width
                        prayer: win.gp
                        bypassable: true
                        size: 32
                        onAskingChanged: if (!asking) keys.forceActiveFocus()
                    }
                }

                // ------------------------------------------------------------ bypass (list modes)
                Item {
                    id: bypassArea
                    visible: root.mode === "winddown" || (root.mode === "morning" && DayPlan.morningBypassesLeft > 0)
                    width: win.cw
                    height: win.ask === "bypass" ? dialog.implicitHeight : bypassBtn.implicitHeight
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 88 }

                    PillButton {
                        id: bypassBtn
                        visible: win.ask === ""
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Bypass"
                        quiet: true
                        size: 24
                        onClicked: { win.ask = "bypass"; dialog.open(); }
                    }
                    BypassDialog {
                        id: dialog
                        visible: win.ask === "bypass"
                        width: parent.width
                        size: 28
                        prompt: root.mode === "winddown"
                            ? "Why stay on? You get 30 minutes."
                            : "Why do you need the laptop? 5 minutes. " + DayPlan.morningBypassesLeft + " left today."
                        placeholder: "a reason, it goes in the log"
                        confirmText: "Bypass"
                        onConfirmed: text => {
                            const scope = root.mode;   // "morning" or "winddown"
                            win.ask = "";
                            keys.forceActiveFocus();
                            DayPlan.bypass(scope, text);
                        }
                        onCancelled: { win.ask = ""; keys.forceActiveFocus(); }
                    }
                }

                // a rejected action (bypass refused, tick failed) shows here, quietly
                Text {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 40 }
                    visible: DayPlan.lastError !== ""
                    text: DayPlan.lastError
                    color: Qt.rgba(1, 1, 1, 0.4)
                    font { family: Theme.font; pixelSize: 20 }
                }
            }
        }
    }
}
