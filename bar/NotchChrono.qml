pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs
import qs.services

// Notch Chrono hardware card: fixed 420x162 pitch-black instrument with two cross-fading views:
//   1. Hardware Dial View  (tactile horizontal tick-ruler + instant power-user input)
//   2. Expanded Live View  (exact rounded-rect perimeter progress track + 3-column hero controls)
// State & persistence live in services/Chrono.qml.
Item {
    id: card

    property real reveal: 0
    property bool active: false

    // Fixed hardware card geometry: NEVER changes while open so Bar.qml springs stay silky.
    implicitWidth: 420
    implicitHeight: 162

    // ---- View Mode & Focus ---------------------------------------------------------------
    readonly property bool _wantLive: Chrono.hasActive
        && (Chrono.viewMode === "live" || Chrono.viewMode === "auto")
    property bool _latchedLive: false
    on_WantLiveChanged: if (card.active) card._latchedLive = card._wantLive
    readonly property bool showLive: card.active ? card._wantLive : card._latchedLive
    readonly property bool showDial: !showLive

    property string dialMode: "timer"      // "timer" | "stopwatch"
    property real dialTarget: Math.max(1, Math.min(180, Chrono.dialMinutes))
    property bool dialDragging: false
    property int _lastDetentMin: Math.max(1, Math.min(180, Chrono.dialMinutes))

    property string focusedId: ""
    property bool copiedNotice: false

    function focusField() {
        if (card.showDial) {
            if (!field.activeFocus) field.forceActiveFocus();
        } else {
            if (!liveView.activeFocus) liveView.forceActiveFocus();
        }
    }

    function _syncDialFromService() {
        const m = Math.max(1, Math.min(180, Math.round(Chrono.dialMinutes)));
        card._lastDetentMin = m;
        card.dialTarget = m;
        dialSpring.snap();
    }

    function stepDial(deltaMin) {
        const next = Math.max(1, Math.min(180, Math.round(card.dialTarget) + deltaMin));
        if (next === Math.round(card.dialTarget)) return;
        // If user had typed an explicit duration, clear it so the dial owns the duration;
        // preserve plain text labels.
        if (card.parsedInput.isDuration) {
            field.text = "";
            Chrono.setInput("");
        }
        card.dialTarget = next;
    }

    function triggerStart() {
        const raw = field.text.trim();
        const p = card.parsedInput;

        if (p.isStopwatch || (card.dialMode === "stopwatch" && !p.isDuration)) {
            card._latchedLive = false;
            Chrono.setInput("");
            field.text = "";
            Chrono.hide();
            Chrono.viewMode = "auto";
            Chrono.swStart();
            return;
        }

        if (p.isDuration && p.durationMs > 0) {
            card._latchedLive = false;
            const mins = Math.max(1, Math.min(180, Math.round(p.durationMs / 60000)));
            Chrono.dialMinutes = mins;
            Chrono.setInput("");
            field.text = "";
            Chrono.hide();
            Chrono.viewMode = "auto";
            Chrono.startTimer(p.durationMs, p.label);
            return;
        }

        card._latchedLive = false;
        const mins = Math.max(1, Math.min(180, Math.round(card.dialTarget)));
        Chrono.dialMinutes = mins;
        Chrono.setInput("");
        field.text = "";
        Chrono.hide();
        Chrono.viewMode = "auto";
        Chrono.startTimer(mins * 60000, raw);
    }

    // Drive high-precision stopwatch ticks only while the Live View is open & showing running stopwatch.
    readonly property bool wantHighPrecision: card.active && card.showLive
        && card.isStopwatchFocused && Chrono.swState === "running"
    onWantHighPrecisionChanged: Chrono.highPrecision = wantHighPrecision
    Component.onCompleted: {
        card._latchedLive = card._wantLive;
        card._syncDialFromService();
        if (field.text !== Chrono.inputText) field.text = Chrono.inputText;
        Chrono.highPrecision = wantHighPrecision;
    }
    Component.onDestruction: {
        if (Chrono.highPrecision) Chrono.highPrecision = false;
    }

    onActiveChanged: {
        if (active) {
            card._latchedLive = card._wantLive;
            card._syncDialFromService();
            if (field.text !== Chrono.inputText) field.text = Chrono.inputText;
        } else {
            card.dialDragging = false;
            card.copiedNotice = false;
        }
    }

    onShowDialChanged: {
        if (card.active) {
            if (showDial) {
                card._syncDialFromService();
                field.forceActiveFocus();
            } else {
                liveView.forceActiveFocus();
            }
        }
    }

    Connections {
        target: Chrono
        function onOpened() {
            card._syncDialFromService();
            if (field.text !== Chrono.inputText) field.text = Chrono.inputText;
            card.focusField();
        }
        function onHasActiveChanged() {
            if (!Chrono.hasActive && Chrono.viewMode === "live") {
                Chrono.viewMode = "auto";
            }
        }
        function onNudge() {
            errPulse.restart();
        }
    }

    // ---- Dial Spring & Detent Tick -------------------------------------------------------
    Spring {
        id: dialSpring
        target: card.dialTarget
        omega: 24
        damping: 0.86
        kick: 0.25
        epsilon: 0.005
        onValueChanged: {
            const rounded = Math.max(1, Math.min(180, Math.round(value)));
            if (rounded !== card._lastDetentMin) {
                card._lastDetentMin = rounded;
                if (card.active && card.showDial && card.dialMode === "timer") {
                    if (Chrono.dialMinutes !== rounded) Chrono.dialMinutes = rounded;
                    Chrono.playDialTick();
                }
            }
        }
    }

    // ---- Input Parsing (Power-User Typing) -----------------------------------------------
    readonly property var parsedInput: {
        const txt = Chrono.inputText.trim();
        if (txt === "") {
            return { isDuration: false, isStopwatch: false, durationMs: 0, label: "", summary: "" };
        }
        const raw = Chrono.parseInput(txt);
        if (raw && raw.valid) {
            if (raw.kind === "stopwatch") {
                return { isDuration: false, isStopwatch: true, durationMs: 0, label: "", summary: "Stopwatch" };
            }
            if (raw.kind === "timer" && Number(raw.durationMs) > 0) {
                return {
                    isDuration: true,
                    isStopwatch: false,
                    durationMs: Number(raw.durationMs),
                    label: String(raw.label || ""),
                    summary: String(raw.summary || "")
                };
            }
        }
        return { isDuration: false, isStopwatch: false, durationMs: 0, label: txt, summary: "" };
    }

    readonly property string dialHeroClock: {
        if (card.dialMode === "stopwatch" && !card.parsedInput.isDuration) return "00:00";
        if (card.parsedInput.isDuration && card.parsedInput.durationMs > 0) {
            return Chrono.formatMs(card.parsedInput.durationMs, false);
        }
        const mins = Math.max(1, Math.min(180, Math.round(dialSpring.value)));
        return Chrono.formatMs(mins * 60000, false);
    }

    // ---- Live View Item Resolution -------------------------------------------------------
    readonly property var liveItems: {
        const list = [];
        const ts = Chrono.timers || [];
        // Priority order: ringing -> running -> paused
        for (let i = 0; i < ts.length; i++) {
            if (ts[i].state === "ringing") list.push({ kind: "timer", id: ts[i].id, timer: ts[i] });
        }
        for (let i = 0; i < ts.length; i++) {
            if (ts[i].state === "running") list.push({ kind: "timer", id: ts[i].id, timer: ts[i] });
        }
        for (let i = 0; i < ts.length; i++) {
            if (ts[i].state === "paused") list.push({ kind: "timer", id: ts[i].id, timer: ts[i] });
        }
        if (Chrono.swState !== "idle") {
            list.push({ kind: "stopwatch", id: "stopwatch", timer: null });
        }
        return list;
    }

    readonly property var focusedItem: {
        const items = card.liveItems;
        if (items.length === 0) return null;
        // Ringing timer always takes focus immediately
        if (Chrono.primaryRinging !== null) {
            for (let i = 0; i < items.length; i++) {
                if (items[i].id === Chrono.primaryRinging.id) return items[i];
            }
        }
        if (card.focusedId !== "") {
            for (let i = 0; i < items.length; i++) {
                if (items[i].id === card.focusedId) return items[i];
            }
        }
        return items[0];
    }

    readonly property var focusedTimer: focusedItem && focusedItem.kind === "timer" ? focusedItem.timer : null
    readonly property bool isStopwatchFocused: focusedItem !== null && focusedItem.kind === "stopwatch"
    readonly property bool isRinging: focusedTimer !== null && focusedTimer.state === "ringing"
    readonly property bool isPaused: focusedTimer !== null
        ? focusedTimer.state === "paused"
        : (isStopwatchFocused && Chrono.swState === "paused")

    readonly property real focusedRemainingMs: {
        if (!card.focusedTimer) return 0;
        const _tick = Chrono.nowMs;
        return Chrono.timerRemainingMs(card.focusedTimer);
    }

    readonly property real progressFraction: {
        if (card.isRinging) return 1.0;
        if (card.focusedTimer) {
            const dur = card.focusedTimer.durationMs;
            return dur > 0 ? Math.max(0, Math.min(1, card.focusedRemainingMs / dur)) : 0;
        }
        if (card.isStopwatchFocused) {
            return (Chrono.swElapsedMs % 60000) / 60000;
        }
        return 0;
    }

    readonly property string liveHeroDigits: {
        if (card.isRinging && card.focusedTimer) {
            const overMs = Math.max(0, Chrono.nowMs - card.focusedTimer.endAtMs);
            return "+" + Chrono.formatMs(overMs, false);
        }
        if (card.focusedTimer) {
            const rem = Math.max(0, card.focusedRemainingMs);
            const dispMs = card.focusedTimer.state === "running"
                ? (rem > 0 ? Math.ceil(rem / 1000) * 1000 : 0)
                : rem;
            return Chrono.formatMs(dispMs, false);
        }
        if (card.isStopwatchFocused) {
            return Chrono.formatMs(Chrono.swElapsedMs, true);
        }
        return "00:00";
    }

    readonly property string liveMetaText: {
        if (card.isRinging) return "Done";
        if (card.focusedTimer) {
            if (card.focusedTimer.state === "paused") return "Paused";
            return Chrono.formatClockTime(card.focusedTimer.endAtMs);
        }
        if (card.isStopwatchFocused) {
            const laps = Chrono.swLaps || [];
            if (laps.length === 0) return "Stopwatch";
            const last = laps[laps.length - 1];
            return "Lap " + (laps.length + 1) + " · +" + Chrono.formatMs(last.splitMs, false);
        }
        return "";
    }

    readonly property string liveSubtitle: {
        if (card.focusedTimer) {
            return card.focusedTimer.label !== "" ? card.focusedTimer.label : "Timer";
        }
        if (card.isStopwatchFocused) {
            return Chrono.swState === "running" ? "Running" : "Paused";
        }
        return "";
    }

    // ---- Helper Animations ---------------------------------------------------------------
    property real ringPulse: 1.0
    SequentialAnimation {
        running: card.active && card.showLive && card.isRinging
        loops: Animation.Infinite
        onRunningChanged: if (!running) card.ringPulse = 1.0
        NumberAnimation { target: card; property: "ringPulse"; to: 0.42; duration: 540; easing.type: Easing.InOutSine }
        NumberAnimation { target: card; property: "ringPulse"; to: 1.0; duration: 540; easing.type: Easing.InOutSine }
    }

    QtObject { id: errShake; property real x: 0 }
    SequentialAnimation {
        id: errPulse
        NumberAnimation { target: errShake; property: "x"; to: 4; duration: 65; easing.type: Easing.OutCubic }
        NumberAnimation { target: errShake; property: "x"; to: -3; duration: 65; easing.type: Easing.OutCubic }
        NumberAnimation { target: errShake; property: "x"; to: 0; duration: 120; easing.type: Easing.OutCubic }
    }

    Timer {
        id: copyNoticeTimer
        interval: 1500
        onTriggered: card.copiedNotice = false
    }

    // ======================================================================================
    // VIEW 1: THE HARDWARE DIAL VIEW (Apple / Braun Horizontal Tick Ruler)
    // ======================================================================================
    Item {
        id: dialView
        anchors.fill: parent
        opacity: card.showDial ? 1 : 0
        scale: 0.98 + 0.02 * opacity
        visible: opacity > 0.01
        Behavior on opacity { Anim { duration: Theme.durSmall } }

        // 1. Top Micro-Bar (y: 8, height: 22)
        Item {
            id: topBar
            x: 0
            y: 8
            width: parent.width
            height: 22

            // Left: back to Live View when an item is already active
            Rectangle {
                id: backPill
                visible: Chrono.hasActive
                anchors.left: parent.left
                anchors.leftMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                height: 20
                width: backRow.implicitWidth + 14
                radius: 10
                color: backMa.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07)
                Behavior on color { ColorAnimation { duration: 140 } }

                Row {
                    id: backRow
                    anchors.centerIn: parent
                    spacing: 3
                    MaterialSymbol {
                        text: "arrow_back"
                        iconSize: 11
                        color: Theme.textDim
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: "Active"
                        font.family: Theme.font
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: Theme.textDim
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: backMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Chrono.viewMode = "live"
                }
            }

            // Center: ultra-clean Timer · Stopwatch switch with gliding amber bar
            Item {
                id: modeSwitch
                anchors.centerIn: parent
                width: modeRow.implicitWidth
                height: 22

                Row {
                    id: modeRow
                    anchors.top: parent.top
                    spacing: 14

                    Item {
                        id: timerTab
                        width: timerTabText.implicitWidth
                        height: 18
                        Text {
                            id: timerTabText
                            anchors.centerIn: parent
                            text: "Timer"
                            font.family: Theme.font
                            font.pixelSize: 12
                            font.weight: card.dialMode === "timer" ? Font.DemiBold : Font.Medium
                            color: card.dialMode === "timer"
                                ? Theme.orange
                                : (timerTabMa.containsMouse ? Theme.text : Theme.textDim)
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }
                        MouseArea {
                            id: timerTabMa
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.dialMode = "timer"
                        }
                    }

                    Item {
                        id: swTab
                        width: swTabText.implicitWidth
                        height: 18
                        Text {
                            id: swTabText
                            anchors.centerIn: parent
                            text: "Stopwatch"
                            font.family: Theme.font
                            font.pixelSize: 12
                            font.weight: card.dialMode === "stopwatch" ? Font.DemiBold : Font.Medium
                            color: card.dialMode === "stopwatch"
                                ? Theme.orange
                                : (swTabMa.containsMouse ? Theme.text : Theme.textDim)
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }
                        MouseArea {
                            id: swTabMa
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.dialMode = "stopwatch"
                        }
                    }
                }

                // Gliding 16x2 amber indicator bar underneath active tab
                Rectangle {
                    y: 19
                    width: 16
                    height: 2
                    radius: 1
                    color: Theme.orange
                    x: card.dialMode === "timer"
                        ? timerTab.x + (timerTab.width - width) * 0.5
                        : swTab.x + (swTab.width - width) * 0.5
                    Behavior on x { Anim { duration: Theme.durSmall } }
                }
            }

            // Right: subtle label/parsed tag when user types
            Rectangle {
                id: tagPill
                readonly property string tagText: {
                    if (card.parsedInput.isDuration) {
                        return card.parsedInput.label !== "" ? card.parsedInput.label : card.parsedInput.summary;
                    }
                    return field.text.trim();
                }
                visible: tagText !== ""
                anchors.right: parent.right
                anchors.rightMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                height: 18
                width: Math.min(96, tagTextItem.implicitWidth + 12)
                radius: 9
                color: Qt.rgba(1, 0.624, 0.039, 0.14)

                Text {
                    id: tagTextItem
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - 10)
                    text: tagPill.tagText
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                    font.family: Theme.font
                    font.pixelSize: 10
                    font.weight: Font.Medium
                    color: Theme.orange
                }
            }
        }

        // 2. Middle Slot (y: 34, height: 68): Tactile Tick-Ruler Dial vs Stopwatch Ready
        Item {
            id: middleSlot
            x: 0
            y: 34
            width: parent.width
            height: 68

            // 2a. GPU-Accelerated Tactile Tick-Ruler Dial
            Item {
                id: dialArea
                anchors.fill: parent
                clip: true
                opacity: card.dialMode === "timer" ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { Anim { duration: Theme.durSmall } }

                readonly property real tickPx: 12.0
                readonly property real dialPos: dialSpring.value
                readonly property int baseMin: Math.floor(dialPos)
                readonly property real centerX: width * 0.5

                Repeater {
                    model: 41

                    Item {
                        id: tickDelegate
                        required property int index
                        readonly property int minute: dialArea.baseMin + (index - 20)
                        readonly property bool inRange: minute >= 0 && minute <= 180
                        readonly property bool isMajor: minute % 5 === 0
                        readonly property real dist: Math.abs(minute - dialArea.dialPos)
                        readonly property bool isFilled: minute <= dialArea.dialPos + 0.05

                        visible: inRange
                        width: 28
                        height: dialArea.height
                        x: dialArea.centerX + (minute - dialArea.dialPos) * dialArea.tickPx - width * 0.5
                        y: 0

                        // Major minute number above every 5th tick
                        Text {
                            visible: tickDelegate.isMajor
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 2
                            text: String(tickDelegate.minute)
                            font.family: Theme.font
                            font.pixelSize: 12
                            font.weight: tickDelegate.dist < 2.2 ? Font.DemiBold : Font.Normal
                            font.features: ({ "tnum": 1 })
                            color: tickDelegate.dist < 2.2
                                ? Theme.orange
                                : (tickDelegate.isFilled
                                    ? Qt.rgba(1, 0.624, 0.039, 0.58)
                                    : Qt.rgba(1, 1, 1, 0.34))
                        }

                        // Vertical rounded tick mark (GPU Rectangle)
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 2.5
                            height: tickDelegate.isMajor ? 26 : 20
                            y: 52 - height
                            radius: 1.25
                            color: tickDelegate.isFilled
                                ? Theme.orange
                                : Qt.rgba(1, 0.624, 0.039, 0.22)
                            opacity: tickDelegate.isFilled
                                ? (tickDelegate.dist < 0.6 ? 1.0 : 0.86)
                                : 1.0
                        }
                    }
                }

                // Left & Right pitch-black edge vignette masks
                Rectangle {
                    x: 0
                    y: 0
                    width: 68
                    height: parent.height
                    z: 2
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "#000000" }
                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0) }
                    }
                }
                Rectangle {
                    anchors.right: parent.right
                    y: 0
                    width: 68
                    height: parent.height
                    z: 2
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0) }
                        GradientStop { position: 1.0; color: "#000000" }
                    }
                }

                // Crisp amber upward triangle pointer below center line
                Shape {
                    width: 10
                    height: 6
                    x: (parent.width - width) * 0.5
                    y: 57
                    z: 3
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        fillColor: Theme.orange
                        strokeColor: "transparent"
                        strokeWidth: 0
                        PathSvg { path: "M 5 0 L 10 6 L 0 6 Z" }
                    }
                }

                // Drag + Wheel interaction
                MouseArea {
                    id: dialMa
                    anchors.fill: parent
                    z: 4
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    property real startX: 0
                    property real startPos: 15

                    onPressed: function(mouse) {
                        startX = mouse.x;
                        startPos = card.dialTarget;
                        card.dialDragging = true;
                        if (card.parsedInput.isDuration) {
                            field.text = "";
                            Chrono.setInput("");
                        }
                    }
                    onPositionChanged: function(mouse) {
                        if (!pressed) return;
                        const deltaMin = -(mouse.x - startX) / dialArea.tickPx;
                        card.dialTarget = Math.max(1, Math.min(180, startPos + deltaMin));
                        dialSpring.snap();
                    }
                    onReleased: {
                        card.dialDragging = false;
                        card.dialTarget = Math.max(1, Math.min(180, Math.round(card.dialTarget)));
                    }
                    onCanceled: {
                        card.dialDragging = false;
                        card.dialTarget = Math.max(1, Math.min(180, Math.round(card.dialTarget)));
                    }
                    onWheel: function(wheel) {
                        const step = (wheel.modifiers & Qt.ShiftModifier) ? 5 : 1;
                        const delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : -wheel.angleDelta.x;
                        const dir = delta > 0 ? 1 : (delta < 0 ? -1 : 0);
                        if (dir !== 0) card.stepDial(dir * step);
                        wheel.accepted = true;
                    }
                }
            }

            // 2b. Stopwatch Ready State
            Column {
                anchors.centerIn: parent
                spacing: 2
                opacity: card.dialMode === "stopwatch" ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { Anim { duration: Theme.durSmall } }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "00:00.0"
                    font.family: Theme.font
                    font.pixelSize: 32
                    font.weight: Font.Light
                    font.features: ({ "tnum": 1 })
                    color: Theme.textDim
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Press Enter or Start to begin"
                    font.family: Theme.font
                    font.pixelSize: 11
                    color: Qt.rgba(1, 1, 1, 0.34)
                }
            }
        }

        // 3. Bottom Action Bar (y: 110, height: 42, horizontal margins 20px)
        Item {
            id: bottomBar
            x: 20 + errShake.x
            y: 110
            width: parent.width - 40
            height: 42

            // Left: Tactile warm amber Start pill
            Rectangle {
                id: startBtn
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                height: 36
                width: startLabel.implicitWidth + 32
                radius: 18
                color: startMa.pressed
                    ? Qt.rgba(1, 0.624, 0.039, 0.34)
                    : (startMa.containsMouse
                        ? Qt.rgba(1, 0.624, 0.039, 0.26)
                        : Qt.rgba(1, 0.624, 0.039, 0.16))
                scale: startMa.pressed ? 0.97 : 1.0
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { Anim { duration: 120 } }

                Text {
                    id: startLabel
                    anchors.centerIn: parent
                    text: (card.dialMode === "stopwatch" && !card.parsedInput.isDuration)
                        ? "Start Stopwatch"
                        : "Start Timer"
                    font.family: Theme.font
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    color: Theme.orange
                }

                MouseArea {
                    id: startMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.triggerStart()
                }
            }

            // Right: Hero Tabular Readout
            Text {
                id: heroReadout
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: card.dialHeroClock
                font.family: Theme.font
                font.pixelSize: 30
                font.weight: Font.Light
                font.features: ({ "tnum": 1 })
                color: (card.dialMode === "stopwatch" && !card.parsedInput.isDuration)
                    ? Theme.textDim
                    : Theme.orange
            }

            // Center: Borderless instant power-user TextInput
            Item {
                anchors.left: startBtn.right
                anchors.leftMargin: 12
                anchors.right: heroReadout.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                height: 28
                clip: true

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    visible: field.text === ""
                    text: "label or 25m · @17:00"
                    elide: Text.ElideRight
                    font.family: Theme.font
                    font.pixelSize: 12
                    color: Qt.rgba(1, 1, 1, 0.28)
                }

                TextInput {
                    id: field
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    color: Theme.text
                    selectionColor: Qt.rgba(1, 0.624, 0.039, 0.35)
                    selectedTextColor: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12
                    selectByMouse: true
                    activeFocusOnTab: true

                    onTextEdited: {
                        Chrono.setInput(text);
                        const p = card.parsedInput;
                        if (p.isDuration && p.durationMs > 0) {
                            card.dialMode = "timer";
                            const mins = Math.max(1, Math.min(180, Math.round(p.durationMs / 60000)));
                            card.dialTarget = mins;
                        } else if (p.isStopwatch) {
                            card.dialMode = "stopwatch";
                        }
                    }

                    Keys.onPressed: function(event) {
                        if (event.key === Qt.Key_Escape) {
                            Chrono.hide();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                            card.dialMode = (card.dialMode === "timer") ? "stopwatch" : "timer";
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            card.triggerStart();
                            event.accepted = true;
                        } else if (text === "" && card.dialMode === "timer"
                            && (event.key === Qt.Key_Left || event.key === Qt.Key_Right)) {
                            const step = (event.modifiers & Qt.ShiftModifier) ? 5 : 1;
                            card.stepDial(event.key === Qt.Key_Right ? step : -step);
                            event.accepted = true;
                        }
                    }
                }
            }
        }
    }

    // ======================================================================================
    // VIEW 2: THE EXPANDED LIVE VIEW (Borderless Hardware-Bezel + Live Depleting Tick-Bar)
    // ======================================================================================
    Item {
        id: liveView
        anchors.fill: parent
        focus: card.active && card.showLive
        opacity: card.showLive ? 1 : 0
        scale: 0.98 + 0.02 * opacity
        visible: opacity > 0.01
        Behavior on opacity { Anim { duration: Theme.durSmall } }

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                Chrono.hide();
                event.accepted = true;
            } else if (event.key === Qt.Key_Space) {
                if (card.isRinging && card.focusedTimer) {
                    Chrono.dismissRinging(card.focusedTimer.id);
                } else if (card.focusedTimer) {
                    Chrono.toggleTimer(card.focusedTimer.id);
                } else if (card.isStopwatchFocused) {
                    Chrono.swToggle();
                }
                event.accepted = true;
            } else if (event.key === Qt.Key_L && card.isStopwatchFocused && Chrono.swState === "running") {
                Chrono.swLap();
                event.accepted = true;
            } else if ((event.key === Qt.Key_Plus || event.key === Qt.Key_Equal) && card.focusedTimer) {
                Chrono.addTime(card.focusedTimer.id, 60000);
                event.accepted = true;
            } else if (event.key === Qt.Key_T && (event.modifiers & Qt.ControlModifier)) {
                Chrono.toggleTuck();
                event.accepted = true;
            }
        }

        // 1. Top Meta Row: Label + Finish Time / Lap Info (left) · Tuck + Add (right)
        Item {
            id: liveTopRow
            x: 22
            y: 12
            width: parent.width - 44
            height: 24

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: card.isStopwatchFocused
                        ? "Stopwatch"
                        : (card.liveSubtitle !== "" ? card.liveSubtitle : "Timer")
                    font.family: Theme.font
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    color: card.isRinging ? Theme.orange : Theme.text
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, 130)
                    renderType: Text.NativeRendering
                }

                // Finish bell + HH:MM (or Lap meta for stopwatch)
                Row {
                    visible: card.liveMetaText !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "·"
                        font.family: Theme.font
                        font.pixelSize: 12
                        color: Qt.rgba(1, 1, 1, 0.28)
                    }
                    MaterialSymbol {
                        visible: !card.isStopwatchFocused && !card.isRinging
                        anchors.verticalCenter: parent.verticalCenter
                        text: "notifications"
                        fill: 1
                        iconSize: 12
                        color: Theme.textDim
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.liveMetaText
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        font.features: ({ "tnum": 1 })
                        color: card.isRinging ? Theme.orange : Theme.textDim
                        renderType: Text.NativeRendering
                    }
                }

                // Multi-item switcher dots
                Row {
                    visible: card.liveItems.length > 1
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 5
                    leftPadding: 4

                    Repeater {
                        model: card.liveItems
                        delegate: Item {
                            id: liveDot
                            required property var modelData
                            readonly property bool isSel: card.focusedItem !== null
                                && card.focusedItem.id === modelData.id
                            readonly property bool isRing: modelData.kind === "timer"
                                && modelData.timer.state === "ringing"
                            width: isSel ? 14 : 6
                            height: 6
                            Behavior on width { Anim { duration: 180 } }

                            Rectangle {
                                anchors.fill: parent
                                radius: 3
                                color: liveDot.isRing
                                    ? Theme.orange
                                    : (liveDot.isSel ? Theme.orange : Qt.rgba(1, 1, 1, 0.24))
                            }
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -5
                                cursorShape: Qt.PointingHandCursor
                                onClicked: card.focusedId = liveDot.modelData.id
                            }
                        }
                    }
                }
            }

            // Right utility icons: Tuck (relaxed mode) & + New
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                // Copy laps chip (stopwatch with laps only)
                Rectangle {
                    visible: card.isStopwatchFocused && Chrono.swLaps.length > 0
                    height: 24
                    width: copyLapRow.implicitWidth + 14
                    radius: 12
                    color: copyLapMa.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06)
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: copyLapRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: card.copiedNotice ? "check" : "content_copy"
                            iconSize: 12
                            color: card.copiedNotice ? Theme.green : Theme.textDim
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: card.copiedNotice ? "Copied" : (Chrono.swLaps.length === 1 ? "1 lap" : `${Chrono.swLaps.length} laps`)
                            font.family: Theme.font
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: card.copiedNotice ? Theme.green : Theme.textDim
                        }
                    }
                    MouseArea {
                        id: copyLapMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Chrono.copyLaps();
                            card.copiedNotice = true;
                            copyNoticeTimer.restart();
                        }
                    }
                }

                // Relaxed / Tuck toggle pill
                Rectangle {
                    height: 24
                    width: tuckRow.implicitWidth + 14
                    radius: 12
                    color: Chrono.tucked
                        ? Qt.rgba(Theme.orange.r, Theme.orange.g, Theme.orange.b, tuckMa.containsMouse ? 0.22 : 0.14)
                        : (tuckMa.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06))
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        id: tuckRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Chrono.tucked ? "visibility" : "visibility_off"
                            iconSize: 12
                            color: Chrono.tucked ? Theme.orange : (tuckMa.containsMouse ? Theme.text : Theme.textDim)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Chrono.tucked ? "Tucked" : "Tuck"
                            font.family: Theme.font
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Chrono.tucked ? Theme.orange : (tuckMa.containsMouse ? Theme.text : Theme.textDim)
                        }
                    }
                    MouseArea {
                        id: tuckMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Chrono.toggleTuck()
                    }
                }

                // + New timer / switch to dial
                Rectangle {
                    width: 24
                    height: 24
                    radius: 12
                    color: addNewMa.containsMouse ? Qt.rgba(1, 1, 1, 0.15) : Qt.rgba(1, 1, 1, 0.06)
                    Behavior on color { ColorAnimation { duration: 120 } }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "add"
                        iconSize: 15
                        color: addNewMa.containsMouse ? Theme.text : Theme.textDim
                    }
                    MouseArea {
                        id: addNewMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            card.dialMode = "timer";
                            Chrono.viewMode = "dial";
                        }
                    }
                }
            }
        }

        // 2. Center Hero Row: Giant Tabular Readout (left) · Tactile Controls (right)
        Item {
            id: liveHeroRow
            x: 22
            y: 44
            width: parent.width - 44
            height: 62

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: card.liveHeroDigits
                font.family: Theme.font
                font.pixelSize: card.liveHeroDigits.length > 6 ? 38 : 46
                font.weight: Font.Light
                font.letterSpacing: -0.8
                font.features: ({ "tnum": 1 })
                color: card.isRinging
                    ? Theme.orange
                    : (card.isPaused ? Theme.textDim : Theme.text)
                opacity: card.isRinging ? (0.55 + 0.45 * card.ringPulse) : 1.0
                renderType: Text.NativeRendering
            }

            // Right-side tactile controls
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                // +1m pill (for timers, including ringing snooze)
                Rectangle {
                    visible: card.focusedTimer !== null
                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    height: 38
                    radius: 19
                    color: plus1Ma.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07)
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Text {
                        anchors.centerIn: parent
                        text: "+1m"
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        font.features: ({ "tnum": 1 })
                        color: plus1Ma.containsMouse ? Theme.text : Theme.textDim
                    }
                    MouseArea {
                        id: plus1Ma
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (card.focusedTimer) Chrono.addTime(card.focusedTimer.id, 60000);
                        }
                    }
                }

                // Primary action: Pause / Play (or Repeat when ringing)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 38
                    height: 38
                    radius: 19
                    color: card.isRinging
                        ? Qt.rgba(Theme.orange.r, Theme.orange.g, Theme.orange.b, primaryMa.containsMouse ? 0.30 : 0.18)
                        : (card.isPaused
                            ? Qt.rgba(Theme.orange.r, Theme.orange.g, Theme.orange.b, primaryMa.containsMouse ? 0.28 : 0.16)
                            : (primaryMa.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(1, 1, 1, 0.10)))
                    Behavior on color { ColorAnimation { duration: 120 } }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: card.isRinging ? "replay" : (card.isPaused ? "play_arrow" : "pause")
                        fill: 1
                        iconSize: 20
                        color: (card.isRinging || card.isPaused) ? Theme.orange : Theme.text
                    }
                    MouseArea {
                        id: primaryMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (card.isRinging && card.focusedTimer) {
                                Chrono.restartTimer(card.focusedTimer.id);
                            } else if (card.focusedTimer) {
                                Chrono.toggleTimer(card.focusedTimer.id);
                            } else if (card.isStopwatchFocused) {
                                Chrono.swToggle();
                            }
                        }
                    }
                }

                // Lap button (stopwatch running)
                Rectangle {
                    visible: card.isStopwatchFocused && Chrono.swState === "running"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 38
                    height: 38
                    radius: 19
                    color: Qt.rgba(Theme.orange.r, Theme.orange.g, Theme.orange.b, lapBtnMa.containsMouse ? 0.28 : 0.16)
                    Behavior on color { ColorAnimation { duration: 120 } }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "flag"
                        fill: 1
                        iconSize: 18
                        color: Theme.orange
                    }
                    MouseArea {
                        id: lapBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Chrono.swLap()
                    }
                }

                // Secondary action: Dismiss (ringing) or Cancel / Reset
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: card.isRinging ? 66 : 38
                    height: 38
                    radius: 19
                    color: card.isRinging
                        ? Qt.rgba(Theme.orange.r, Theme.orange.g, Theme.orange.b, stopMa.containsMouse ? 1.0 : 0.90)
                        : Qt.rgba(Theme.red.r, Theme.red.g, Theme.red.b, stopMa.containsMouse ? 0.28 : 0.14)
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Text {
                        visible: card.isRinging
                        anchors.centerIn: parent
                        text: "Stop"
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: Theme.inkOnLight
                    }
                    MaterialSymbol {
                        visible: !card.isRinging
                        anchors.centerIn: parent
                        text: "close"
                        iconSize: 19
                        color: Theme.red
                    }
                    MouseArea {
                        id: stopMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (card.isRinging && card.focusedTimer) {
                                Chrono.dismissRinging(card.focusedTimer.id);
                            } else if (card.focusedTimer) {
                                Chrono.removeTimer(card.focusedTimer.id);
                            } else if (card.isStopwatchFocused) {
                                Chrono.swReset();
                            }
                        }
                    }
                }
            }
        }

        // 3. Bottom Live Precision Tick-Bar (echoes the Dial View's amber tick craft, zero box borders!)
        Item {
            id: liveTickBar
            x: 22
            y: 118
            width: parent.width - 44
            height: 28

            readonly property int tickCount: 47
            readonly property real stepX: width / (tickCount - 1)
            readonly property real activeFrac: card.isRinging ? 1.0 : card.progressFraction

            Repeater {
                model: liveTickBar.tickCount
                delegate: Rectangle {
                    required property int index
                    readonly property real pos: index / (liveTickBar.tickCount - 1)
                    readonly property bool isMajor: index % 5 === 0
                    readonly property bool isFilled: pos <= liveTickBar.activeFrac + 0.005
                    readonly property bool isHead: Math.abs(pos - liveTickBar.activeFrac) < (0.6 / (liveTickBar.tickCount - 1))

                    x: Math.round(index * liveTickBar.stepX - width / 2)
                    anchors.verticalCenter: parent.verticalCenter
                    width: isHead ? 3 : 2.2
                    height: isHead ? 22 : (isMajor ? 18 : 12)
                    radius: width / 2

                    color: card.isRinging
                        ? Theme.orange
                        : (card.isPaused
                            ? (isFilled ? Qt.rgba(1, 1, 1, 0.36) : Qt.rgba(1, 1, 1, 0.10))
                            : (isFilled
                                ? Theme.orange
                                : Qt.rgba(Theme.orange.r, Theme.orange.g, Theme.orange.b, 0.17)))
                    opacity: card.isRinging ? (0.45 + 0.55 * card.ringPulse) : 1.0

                    Behavior on height { Anim { duration: 140 } }
                    Behavior on color { ColorAnimation { duration: 140 } }
                }
            }
        }
    }
}
