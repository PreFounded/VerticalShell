pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services

// Water tracker overlay: blue water floods down from the top edge of the main (first landscape)
// screen, its wavy surface settles at a level that follows today's count, and 7 chunky glasses sit
// in the middle. Click glass i to set the count to i (the last full glass steps back one), + / -
// nudge. Closing drains the water back up (smooth, no bounce), then unmaps.
//
// Two ways in:
//   manual    Super+Alt+W (toggle) or `show`: Escape, a click on the dark area, Close or `hide` close it
//   reminder  `remind` (haven's water timer): sticky. Escape, outside clicks and `hide` do nothing;
//             it closes by itself once a glass is logged after it opened, or with Bypass + a typed
//             reason (haven water bypass, max 3 a day; with none left only a glass closes it)
// IPC (always put `--` before the target: qs 0.3.2 eats a bare `call water show`):
//   qs -c verticalshell ipc call -- water show|remind|hide|toggle|set N
// Data: services/Water.qml (Haven CLI). Mapped only while open or draining; input only while open.
// Sound (services/Sfx.qml): flood_in / flood_out, bubble_fill / bubble_undo on count changes while
// open, goal_chime when the count reaches the goal.
Scope {
    id: root

    property bool open: false
    property bool sticky: false               // opened by the reminder and not yet satisfied
    property int baseline: -1                 // count when the reminder opened; -1 until a fresh status
    property bool asking: false               // the bypass reason field is showing
    property real flood: 0                    // 0 = dry, 1 = fully flooded
    readonly property bool shown: open || flood > 0.001
    property bool eyesShown: false
    property bool reminderPending: false

    onEyesShownChanged: {
        if (!eyesShown && reminderPending) {
            reminderPending = false;
            remind();
        }
    }

    // never over a live day gate (both are Overlay; the gate keeps the screen and the keyboard)
    function show() {
        if (DayPlan.gateMode !== "none") return;
        if (open) { Water.refresh(); return; }
        sticky = false;
        asking = false;
        open = true;
    }
    function remind() {
        if (DayPlan.gateMode !== "none") return;
        if (eyesShown) { reminderPending = true; return; }
        if (!sticky) baseline = -1;           // a fresh status reply sets it (onReplied)
        sticky = true;
        asking = false;
        if (open) Water.refresh(); else open = true;
    }
    function hide() { if (!sticky) open = false; }
    function toggle() { if (open) hide(); else show(); }
    function tap(i) {
        if (sticky && baseline < 0) baseline = Water.count;
        Water.set(i === Water.count ? i - 1 : i);
    }
    function nudge(d) {
        if (sticky && baseline < 0) baseline = Water.count;
        Water.set(Water.count + d);
    }
    function bypassWith(reason) {
        Water.bypass(reason, ok => {
            if (!ok) return;                  // Water.lastError says why; the field stays
            root.asking = false;
            root.sticky = false;
            root.open = false;
        });
    }
    // a glass logged since the reminder opened: let the pulse play, then drain
    function checkRelease() {
        if (sticky && baseline >= 0 && Water.count >= baseline + 1) releaseTimer.restart();
    }
    Timer {
        id: releaseTimer
        interval: 900
        onTriggered: {
            if (root.sticky && root.baseline >= 0 && Water.count >= root.baseline + 1) {
                root.sticky = false;
                root.asking = false;
                root.open = false;
            }
        }
    }

    onOpenChanged: {
        Water.active = open;
        floodAnim.stop();
        floodAnim.to = open ? 1 : 0;
        // same 700 ms both ways; a reversal mid-flight only covers the distance left
        floodAnim.duration = Math.max(160, 700 * Math.abs(floodAnim.to - flood));
        floodAnim.easing.type = open ? Easing.OutCubic : Easing.InCubic;
        floodAnim.start();
        Sfx.play(open ? "flood_in" : "flood_out");
        if (open) root.opened();
    }
    Anim { id: floodAnim; target: root; property: "flood" }

    // a count that went up while open pulses the newest full glass; reaching the goal rings once
    signal opened()
    signal countBumped()
    signal pulseGlass(int i)
    signal goalRing()
    property int prevCount: 0
    Connections {
        target: Water
        function onCountChanged() {
            const c = Water.count;
            if (root.open && root.flood > 0.95) {
                root.countBumped();
                if (c > root.prevCount) Sfx.play("bubble_fill");
                else if (c < root.prevCount) Sfx.play("bubble_undo");
                if (c > root.prevCount && c <= Water.goal) root.pulseGlass(c - 1);
                if (c >= Water.goal && root.prevCount < Water.goal) { root.goalRing(); Sfx.play("goal_chime"); }
            }
            root.prevCount = c;
            root.checkRelease();
        }
        function onReplied(what) {
            if (root.sticky && root.baseline < 0 && what === "status") root.baseline = Water.count;
            root.checkRelease();
        }
    }

    LazyLoader {
        active: root.shown

        Variants {
            model: {
                const primary = Config.monitors.primary !== ""
                    ? Quickshell.screens.find(s => s.name === Config.monitors.primary && s.width >= s.height)
                    : null;
                const chosen = primary ?? Quickshell.screens.find(s => s.width >= s.height);
                return chosen ? [chosen] : [];
            }

            PanelWindow {
                id: win
                required property ShellScreen modelData
                screen: modelData

                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell:verticalshell-water"
                WlrLayershell.keyboardFocus: root.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                anchors { top: true; bottom: true; left: true; right: true }

                // input goes away the moment the drain starts (the drain is visual only)
                mask: Region { item: inputZone }
                Item { id: inputZone; width: root.open ? win.width : 0; height: root.open ? win.height : 0 }

                // palette: bright blue + white on the dark; yellow only for the goal ring
                readonly property color surfaceBlue: "#1CB0F6"
                readonly property color deepBlue: "#1475D6"
                readonly property color lightBlue: "#8BDDFF"
                readonly property color goalYellow: "#FFC800"
                function tone(c, a) { return Qt.rgba(c.r, c.g, c.b, a); }

                // surface level: 58% of the screen at 0 glasses, 92% at the goal; bumps on a loose spring
                readonly property real frac: Math.min(1, Water.count / Math.max(1, Water.goal))
                Spring { id: lvl; target: win.frac; omega: 7; damping: 0.45; kick: 0.35 }
                readonly property real surface: root.flood * height * (0.58 + 0.34 * lvl.value)
                // content fades in over the second half of the flood (and out over the first half of the drain)
                readonly property real reveal: Math.max(0, Math.min(1, (root.flood - 0.45) / 0.55))

                // wave clock: runs only while mapped
                property real t: 0
                FrameAnimation { running: win.visible; onTriggered: win.t += Math.min(Math.max(frameTime, 0), 0.05) }

                Component.onCompleted: { lvl.snap(); keys.forceActiveFocus(); }
                onVisibleChanged: if (visible) { lvl.snap(); keys.forceActiveFocus(); }

                // the number: bouncy entrance on open, a bounce on every change
                Spring { id: numPop; target: 1; omega: 14; damping: 0.4 }
                Connections {
                    target: root
                    function onOpened() { numPop.value = 0.55; numPop.velocity = 0; numPop.settled = false; keys.forceActiveFocus(); }
                    function onCountBumped() { numPop.velocity = 3.2; numPop.settled = false; }
                }

                // ------------------------------------------------------------ keys
                Item {
                    id: keys
                    anchors.fill: parent
                    focus: true
                    Keys.onPressed: event => {
                        const k = event.key;
                        if (k === Qt.Key_Escape) { if (!root.sticky) root.hide(); }
                        else if (k === Qt.Key_Plus || k === Qt.Key_Equal) root.nudge(1);
                        else if (k === Qt.Key_Minus || k === Qt.Key_Underscore) root.nudge(-1);
                        else { event.accepted = false; return; }
                        event.accepted = true;
                    }
                }

                // ------------------------------------------------------------ the dark below the water
                Rectangle {
                    anchors.fill: parent
                    color: Theme.bg
                    opacity: 0.8 * Math.min(1, root.flood * 1.4)
                }
                MouseArea { anchors.fill: parent; onClicked: root.hide() }

                // ------------------------------------------------------------ water, back to front
                Item {
                    anchors.fill: parent
                    clip: true

                    Wave {
                        y: win.surface + 24 * root.flood
                        span: win.width
                        tile: 1600
                        waves: [[2, 15, 0.4], [3, 6, 2.0]]
                        deep: win.tone(win.surfaceBlue, 0)
                        edge: win.tone(win.surfaceBlue, 0.38)
                        gradientSpan: 260
                        shift: -win.t * 21
                    }
                    Wave {
                        y: win.surface + 11 * root.flood
                        span: win.width
                        tile: 1280
                        waves: [[2, 11, 1.1], [5, 3.5, 0.3]]
                        deep: win.tone(win.deepBlue, 0)
                        edge: win.tone(win.surfaceBlue, 0.55)
                        gradientSpan: 320
                        shift: win.t * 33
                    }
                    Wave {
                        y: win.surface
                        span: win.width
                        tile: 1440
                        waves: [[2, 9, 0], [3, 5, 1.7], [7, 1.5, 0.9]]
                        deep: win.tone(win.deepBlue, 0.34)
                        edge: win.tone(win.surfaceBlue, 0.86)
                        gradientSpan: win.height * 0.75
                        line: win.tone(win.lightBlue, 0.95)
                        lineWidth: 4
                        shift: -win.t * 46
                    }
                }

                // ------------------------------------------------------------ count, glasses, actions
                Item {
                    id: box
                    width: Math.max(col.width, 600) + 96
                    height: col.height + 72
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -20 + (1 - win.reveal) * 36
                    opacity: win.reveal

                    // clicks between the glasses, on the numbers and around the buttons do not close
                    MouseArea { anchors.fill: parent }

                    // one soft yellow ring when the goal is reached
                    Rectangle {
                        id: ring
                        property real d: 0
                        width: d
                        height: d
                        radius: d / 2
                        x: col.x + row.x + row.width / 2 - d / 2
                        y: col.y + row.y + row.height / 2 - d / 2
                        color: "transparent"
                        border.width: 6
                        border.color: win.goalYellow
                        opacity: 0
                        antialiasing: true
                        ParallelAnimation {
                            id: ringAnim
                            Anim { target: ring; property: "d"; from: 80; to: 1100; duration: 1600; easing.bezierCurve: Theme.curveEmphasizedDecel }
                            SequentialAnimation {
                                Anim { target: ring; property: "opacity"; from: 0; to: 0.7; duration: 180 }
                                Anim { target: ring; property: "opacity"; to: 0; duration: 1420 }
                            }
                        }
                    }

                    Column {
                        id: col
                        anchors.centerIn: parent
                        spacing: 0

                        // line 1: the big number, line 2: what's left
                        Row {
                            id: numRow
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 6
                            transform: Scale { origin.x: numRow.width / 2; origin.y: numRow.height * 0.8; xScale: numPop.value; yScale: numPop.value }
                            Text {
                                id: countText
                                text: Water.ready ? String(Water.count) : "–"
                                color: "#FFFFFF"
                                font { family: Theme.font; pixelSize: 132; weight: Font.Black; letterSpacing: 2; features: { "tnum": 1 } }
                            }
                            Text {
                                anchors.baseline: countText.baseline
                                text: "/" + Water.goal
                                color: win.surfaceBlue
                                font { family: Theme.font; pixelSize: 132; weight: Font.Black; letterSpacing: 2; features: { "tnum": 1 } }
                            }
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            topPadding: 0
                            text: (Water.count >= Water.goal ? "Goal done" : (Water.goal - Water.count) + " to go").toUpperCase()
                            color: win.lightBlue
                            font { family: Theme.font; pixelSize: 26; weight: Font.Black; letterSpacing: 2.5; features: { "tnum": 1 } }
                        }
                        Item { width: 1; height: 50 }
                        Row {
                            id: row
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 30
                            Repeater {
                                id: glasses
                                model: Water.goal
                                Glass {
                                    required property int index
                                    filled: index < Water.count
                                    onClicked: root.tap(index + 1)
                                }
                            }
                        }
                        Item { width: 1; height: 40 }

                        // sticky hint
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: root.sticky
                            bottomPadding: 16
                            text: Water.bypassesLeft > 0 ? "Log a glass to close, or bypass." : "Log a glass to close."
                            color: Qt.rgba(1, 1, 1, 0.55)
                            font { family: Theme.font; pixelSize: 20; weight: Font.Bold; letterSpacing: 0.5 }
                        }

                        // buttons: Close (manual) or Bypass (sticky, while any are left)
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: !root.asking
                            spacing: 14
                            DuoButton {
                                visible: !root.sticky
                                text: "Close"
                                face: "#2A3B4D"
                                edge: "#16212C"
                                onClicked: root.hide()
                            }
                            DuoButton {
                                visible: root.sticky
                                text: Water.bypassesLeft > 0 ? ("Bypass · " + Water.bypassesLeft + " left") : "Bypass"
                                face: "#2A3B4D"
                                edge: "#16212C"
                                label: win.lightBlue
                                onClicked: { root.asking = true; field.text = ""; field.forceActiveFocus(); }
                            }
                        }

                        // bypass reason: Enter confirms (never empty), Escape backs out of the field only
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: root.asking
                            spacing: 12
                            Rectangle {
                                width: 420
                                height: 52
                                radius: 26
                                color: Qt.rgba(1, 1, 1, field.activeFocus ? 0.12 : 0.08)
                                border.width: 3
                                border.color: field.activeFocus ? win.surfaceBlue : Qt.rgba(1, 1, 1, 0.14)
                                TextInput {
                                    id: field
                                    anchors { fill: parent; leftMargin: 22; rightMargin: 22 }
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: "#FFFFFF"
                                    selectionColor: win.surfaceBlue
                                    cursorVisible: activeFocus
                                    maximumLength: 200
                                    clip: true
                                    font { family: Theme.font; pixelSize: 20; weight: Font.Bold }
                                    function confirm() { if (text.trim() !== "" && !Water.bypassBusy) root.bypassWith(text.trim()); }
                                    Keys.onReturnPressed: confirm()
                                    Keys.onEnterPressed: confirm()
                                    Keys.onEscapePressed: { root.asking = false; keys.forceActiveFocus(); }
                                }
                                Text {
                                    anchors.fill: field
                                    verticalAlignment: Text.AlignVCenter
                                    visible: field.text.length === 0
                                    text: "why skip this one?"
                                    color: Qt.rgba(1, 1, 1, 0.35)
                                    font { family: Theme.font; pixelSize: 20; weight: Font.Bold }
                                }
                            }
                            DuoButton {
                                text: "Bypass"
                                active: field.text.trim() !== "" && !Water.bypassBusy
                                onClicked: field.confirm()
                            }
                            DuoButton {
                                text: "Cancel"
                                face: "#2A3B4D"
                                edge: "#16212C"
                                onClicked: { root.asking = false; keys.forceActiveFocus(); }
                            }
                        }
                    }

                    Connections {
                        target: root
                        function onPulseGlass(i) { const gl = glasses.itemAt(i); if (gl) gl.pulse(); }
                        function onGoalRing() { ringAnim.restart(); }
                    }
                }

                // a failed haven call, quietly
                Text {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 48 }
                    visible: Water.lastError !== ""
                    opacity: win.reveal
                    text: Water.lastError
                    color: Qt.rgba(1, 1, 1, 0.45)
                    font { family: Theme.font; pixelSize: 18; weight: Font.Bold }
                }
            }
        }
    }

    IpcHandler {
        target: "water"
        function show(): void { root.show() }       // manual open
        function remind(): void { root.remind() }   // sticky open (haven water remind)
        function hide(): void { root.hide() }       // ignored while sticky
        function toggle(): void { root.toggle() }   // Super+Alt+W
        function set(n: int): void { root.nudge(n - Water.count) }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "water"
        description: "Water tracker overlay"
        onPressed: root.toggle()
    }
}
