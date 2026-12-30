pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs
import qs.services

// What the swelled notch (a live activity) shows: a leading group against its left edge and a
// trailing group against its right one, black in between. Only the current kind's pieces are
// visible, so implicitWidth is that kind's width and the notch sizes itself to it.
//   rec       ● REC            00:12 (pause) (stop)  (explicit buttons prevent accidental stop)
//             ● PAUSED         00:12 (play)  (dot holds still, timer frozen)
//   countdown ● Recording in          3    (3,2,1 before a recording starts; click cancels)
//   critical  ⚠            summary · body
//   claude    ✳            project  Waiting
//   state     icon              Focus On    (something switched, see NotchEvents)
//   media     cover       title · artist
//   lyrics    cover    the line being sung    (as wide as the song's longest line, so it holds still)
//   chrono    ring                24:59
//   osd       icon ▬▬▬▬▬── 64           (volume: one bar; brightness: the focused DDC panel)
Item {
    id: root
    property string kind: ""
    property var info: ({})
    property bool interactive: true     // the pause button takes clicks only while the pill is up
    property bool live: true            // false = on its way out: keeps showing what it last had

    readonly property int coverSize: kind === "lyrics" ? 16 : 22
    // black kept between the two groups when the pill is at its natural width
    readonly property int gap: kind === "osd" ? 10 : kind === "state" || kind === "chrono" ? 44
        : kind === "critical" || kind === "notebook" ? 18 : kind === "lyrics" ? 12 : 28
    implicitWidth: lead.implicitWidth + gap + trail.implicitWidth
    implicitHeight: 24

    // brightness of the blinking dot, so the light on the notch edge breathes with it
    readonly property real pulse: kind === "rec" ? recDot.opacity : chronoRingingVisible ? chronoRingDot.opacity : 1
    readonly property color tint: Theme[info?.tint ?? "text"] ?? Theme.text

    // a new activity took this layer: its symbol makes an entrance
    function arrive() {
        if (kind === "state") stateIcon.play();
        else if (kind === "critical") warnIcon.play();
    }

    // ---------------------------------------------------------- recording clock minus pauses
    // Status counts the recorder's wall time; time spent paused is taken off here.
    property int pausedTotal: 0
    property real pausedAt: 0
    Connections {
        target: Capture
        function onPausedChanged() {
            if (Capture.paused) root.pausedAt = Date.now();
            else if (root.pausedAt > 0) {
                root.pausedTotal += Math.round((Date.now() - root.pausedAt) / 1000);
                root.pausedAt = 0;
            }
        }
    }
    Connections {
        target: Status
        function onRecordingChanged() { if (!Status.recording) { root.pausedTotal = 0; root.pausedAt = 0; } }
    }
    readonly property int recSecs: Math.max(0, (Capture.paused && pausedAt > 0
        ? Math.floor((pausedAt - Status.recStart) / 1000) : Status.recSeconds) - pausedTotal)
    readonly property string recClock: {
        const s = recSecs;
        const mm = String(Math.floor(s / 60) % 60).padStart(2, "0");
        const ss = String(s % 60).padStart(2, "0");
        return s >= 3600 ? `${Math.floor(s / 3600)}:${mm}:${ss}` : `${mm}:${ss}`;
    }

    // ---------------------------------------------------------- countdown pop
    Spring { id: pop; omega: 18; damping: 0.55; kick: 0.3 }
    Connections {
        target: Capture
        function onCountdownChanged() {
            if (Capture.countdown <= 0) return;
            pop.value = 0; pop.velocity = 0; pop.target = 0; pop.target = 1;
        }
    }

    // The live timer, held at its last value once it no longer matches what this layer shows
    // (it was stopped, or started ringing), so the pill never blanks while it leaves.
    readonly property var _chronoLive: {
        const p = Chrono.activePill;
        return live && p && (p.kind === "ringing") === (kind === "chronoRinging") ? p : null;
    }
    property var _chronoLast: null
    on_ChronoLiveChanged: if (_chronoLive) _chronoLast = _chronoLive
    readonly property var chronoPill: _chronoLive ?? _chronoLast
    readonly property bool chronoVisible: root.kind === "chrono" && chronoPill !== null
    readonly property bool chronoIsTimer: chronoVisible && chronoPill.kind === "timer"
    readonly property bool chronoIsSw: chronoVisible && chronoPill.kind === "stopwatch"
    readonly property bool chronoRingingVisible: root.kind === "chronoRinging"

    // ---------------------------------------------------------- the line being sung
    readonly property string _lineLive: live && kind === "lyrics" ? Music.line : ""
    property string lyricLine: ""
    on_LineLiveChanged: if (_lineLive !== "") lyricLine = _lineLive
    readonly property string songArt: kind === "lyrics" && (Music.current?.art ?? "") !== "" ? "file://" + Music.current.art : ""
    FontMetrics { id: lyricMetrics; font { family: Theme.font; pixelSize: Theme.fontSize; weight: Font.Medium } }
    readonly property real lyricWidth: {
        if (kind !== "lyrics") return 0;
        let w = 120;
        for (const l of Music.lyrics) w = Math.max(w, lyricMetrics.advanceWidth(l[1]));
        return Math.min(370, Math.ceil(w) + 2);
    }

    readonly property bool osdBright: info?.kind === "brightness"
    readonly property bool osdBrightDdc: osdBright && info?.value === undefined && Brightness.active !== null
    readonly property real osdValue: osdBrightDdc ? (Brightness.active?.fraction ?? 0)
        : Math.max(0, Math.min(1, info?.value ?? Brightness.active?.fraction ?? 0))
    readonly property bool osdMuted: info?.muted ?? false
    readonly property string osdIcon: {
        if (info?.kind === "brightness")
            return osdValue < 0.34 ? "brightness_5" : osdValue < 0.67 ? "brightness_6" : "brightness_7";
        if (info?.kind === "music") return osdValue <= 0.001 ? "music_off" : "music_note";
        if (osdMuted || osdValue <= 0.001) return "volume_off";
        return osdValue < 0.5 ? "volume_down" : "volume_up";
    }

    Row {
        id: lead
        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
        spacing: 8

        // ---------------------------------------------------------- recording
        Rectangle {
            id: recDot
            visible: root.kind === "rec"
            anchors.verticalCenter: parent.verticalCenter
            width: 9; height: 9; radius: 4.5
            color: Theme.red
            SequentialAnimation on opacity {
                running: recDot.visible && root.live && Status.recording && !Capture.paused
                loops: Animation.Infinite
                NumberAnimation { to: 0.35; duration: 700; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1; duration: 700; easing.type: Easing.InOutSine }
                onRunningChanged: if (!running) recDot.opacity = 1
            }
        }
        MorphText {
            visible: root.kind === "rec"
            anchors.verticalCenter: parent.verticalCenter
            text: Capture.paused ? "PAUSED" : "REC"
            font { family: Theme.font; pixelSize: Theme.fontSize; weight: Font.Bold; letterSpacing: 0.6 }
        }

        // ---------------------------------------------------------- countdown
        Rectangle {
            visible: root.kind === "countdown"
            anchors.verticalCenter: parent.verticalCenter
            width: 9; height: 9; radius: 4.5
            color: Theme.red
            opacity: 0.55
        }
        ChipText {
            visible: root.kind === "countdown"
            text: Capture.countdown > 0 ? "Recording in" : "Starting"
            color: Theme.textDim
        }

        // ---------------------------------------------------------- timer & stopwatch
        Shape {
            id: chronoRing
            visible: root.chronoIsTimer
            anchors.verticalCenter: parent.verticalCenter
            width: 18; height: 18
            preferredRendererType: Shape.CurveRenderer

            readonly property real frac: (root.visible && root.chronoIsTimer) ? Math.max(0.01, Math.min(1, Number(root.chronoPill?.fraction ?? 0))) : 0.01
            readonly property bool paused: Boolean(root.chronoPill?.paused)

            ShapePath {
                strokeColor: chronoRing.paused ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 0.624, 0.039, 0.24)
                strokeWidth: 2.2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: chronoRing.width / 2
                    centerY: chronoRing.height / 2
                    radiusX: (chronoRing.width - 2.2) / 2
                    radiusY: radiusX
                    startAngle: -90
                    sweepAngle: 360
                }
            }
            ShapePath {
                strokeColor: chronoRing.paused ? Theme.textDim : Theme.orange
                strokeWidth: 2.2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: chronoRing.width / 2
                    centerY: chronoRing.height / 2
                    radiusX: (chronoRing.width - 2.2) / 2
                    radiusY: radiusX
                    startAngle: -90
                    sweepAngle: 360 * chronoRing.frac
                }
            }
        }
        Item {
            visible: root.chronoIsSw
            anchors.verticalCenter: parent.verticalCenter
            width: 11; height: 11

            Rectangle {
                anchors.centerIn: parent
                width: 11; height: 11; radius: 5.5
                color: Theme.orange
                opacity: Boolean(root.chronoPill?.paused) ? 0 : 0.22 * chronoSwDot.opacity
            }
            Rectangle {
                id: chronoSwDot
                anchors.centerIn: parent
                width: 7; height: 7; radius: 3.5
                color: Boolean(root.chronoPill?.paused) ? Theme.textDim : Theme.orange
                SequentialAnimation on opacity {
                    running: chronoSwDot.visible && root.live && root.chronoIsSw && Chrono.swState === "running"
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.4; duration: 850; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1; duration: 850; easing.type: Easing.InOutSine }
                    onRunningChanged: if (!running) chronoSwDot.opacity = 1
                }
            }
        }

        // ---------------------------------------------------------- ringing timer
        Rectangle {
            id: chronoRingDot
            visible: root.chronoRingingVisible
            anchors.verticalCenter: parent.verticalCenter
            width: 8; height: 8; radius: 4
            color: Theme.orange
            SequentialAnimation on opacity {
                running: chronoRingDot.visible && root.live && Chrono.hasRinging
                loops: Animation.Infinite
                NumberAnimation { to: 0.25; duration: 420; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1; duration: 420; easing.type: Easing.InOutSine }
                onRunningChanged: if (!running) chronoRingDot.opacity = 1
            }
        }
        ChipText {
            visible: root.chronoRingingVisible
            width: Math.min(implicitWidth, 110)
            elide: Text.ElideRight
            text: root.chronoPill?.label || "Timer"
            font.weight: Font.Bold
        }

        // ---------------------------------------------------------- critical, claude
        ActivityIcon {
            id: warnIcon
            visible: root.kind === "critical"
            anchors.verticalCenter: parent.verticalCenter
            icon: "warning"; effect: "wiggle"; size: 16
            color: Theme.red
        }
        ClaudeLogo {
            visible: root.kind === "claude"
            anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16
        }

        // ---------------------------------------------------------- state
        ActivityIcon {
            id: stateIcon
            visible: root.kind === "state"
            anchors.verticalCenter: parent.verticalCenter
            icon: root.kind === "state" ? root.info?.icon ?? "" : ""
            effect: root.info?.effect ?? "bounce"
            color: root.tint
        }

        // ---------------------------------------------------------- now playing
        RoundImage {
            id: cover
            visible: (root.kind === "media" || root.kind === "lyrics") && status === Image.Ready
            anchors.verticalCenter: parent.verticalCenter
            width: root.coverSize; height: width; radius: root.coverSize * 0.27
            source: root.kind === "media" ? root.info?.art ?? "" : root.songArt
            sourceSize: Qt.size(66, 66)
        }
        MaterialSymbol {
            visible: (root.kind === "media" || root.kind === "lyrics") && cover.status !== Image.Ready
            anchors.verticalCenter: parent.verticalCenter
            text: "music_note"
            fill: 1
            iconSize: 17
            color: WallPalette.a
        }

        // ---------------------------------------------------------- notebook
        // an image landed in the notebook out of sight: thumbnail + "Added to notebook";
        // or the book could not open (info.text says why, no thumbnail)
        RoundImage {
            visible: root.kind === "notebook" && (root.info?.thumb ?? "") !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: 30; height: 20; radius: 5
            source: root.kind === "notebook" && (root.info?.thumb ?? "") !== "" ? "file://" + root.info.thumb : ""
            sourceSize: Qt.size(60, 40)
            cache: false
        }
        MaterialSymbol {
            visible: root.kind === "notebook" && (root.info?.thumb ?? "") === ""
            anchors.verticalCenter: parent.verticalCenter
            text: root.info?.icon ?? "menu_book"
            iconSize: 15
            color: WallPalette.a
        }

        // ---------------------------------------------------------- osd
        MaterialSymbol {
            visible: root.kind === "osd"
            anchors.verticalCenter: parent.verticalCenter
            text: root.osdIcon
            fill: 1
            iconSize: 16
            color: Theme.text
        }
    }

    Row {
        id: trail
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        spacing: 8

        // ---------------------------------------------------------- recording
        ChipText {
            visible: root.kind === "rec"
            text: root.recClock
            color: Theme.textDim
        }
        Rectangle {
            visible: root.kind === "rec" && Status.gsr
            anchors.verticalCenter: parent.verticalCenter
            width: 24; height: 24; radius: 12
            color: pauseMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.2) : Qt.rgba(1, 1, 1, 0.1)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            MaterialSymbol {
                anchors.centerIn: parent
                text: Capture.paused ? "play_arrow" : "pause"
                fill: 1
                iconSize: 15
            }
            MouseArea {
                id: pauseMouse
                anchors.fill: parent
                enabled: root.interactive
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Capture.togglePause()
            }
        }
        Rectangle {
            visible: root.kind === "rec"
            anchors.verticalCenter: parent.verticalCenter
            width: 24; height: 24; radius: 12
            color: stopRecMouse.containsMouse ? Qt.rgba(1, 0.27, 0.23, 0.9) : Qt.rgba(1, 0.27, 0.23, 0.32)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            MaterialSymbol {
                anchors.centerIn: parent
                text: "stop"
                fill: 1
                iconSize: 15
                color: "white"
            }
            MouseArea {
                id: stopRecMouse
                anchors.fill: parent
                enabled: root.interactive
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Capture.stopRecording()
            }
        }

        // ---------------------------------------------------------- countdown
        Item {
            visible: root.kind === "countdown" && Capture.countdown > 0
            anchors.verticalCenter: parent.verticalCenter
            width: 14; height: 22
            Text {
                anchors.centerIn: parent
                text: Math.max(1, Capture.countdown)
                color: Theme.text
                font { family: Theme.font; pixelSize: 17; weight: Font.Bold; features: { "tnum": 1 } }
                scale: 0.35 + 0.65 * pop.value
                opacity: Math.min(1, pop.value * 2.5)
            }
        }

        // ---------------------------------------------------------- timer & stopwatch
        Row {
            visible: root.chronoIsTimer
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            ChipText {
                text: root.chronoPill?.clock ?? "00:00"
                font.family: Theme.fontMono
                font.weight: Font.Medium
                font.features: ({ "tnum": 1 })
                color: Boolean(root.chronoPill?.paused) ? Theme.textDim : Theme.orange
            }
            Rectangle {
                visible: (root.chronoPill?.extraCount ?? 0) > 0
                anchors.verticalCenter: parent.verticalCenter
                width: chronoExtraTxt.implicitWidth + 10; height: 17; radius: 8.5
                color: Qt.rgba(1, 1, 1, 0.12)
                Text {
                    id: chronoExtraTxt
                    anchors.centerIn: parent
                    text: "+" + (root.chronoPill?.extraCount ?? 0)
                    color: Theme.textDim
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                    renderType: Text.NativeRendering
                }
            }
        }
        ChipText {
            visible: root.chronoIsSw
            text: root.chronoPill?.clock ?? "00:00"
            font.family: Theme.fontMono
            font.weight: Font.Medium
            font.features: ({ "tnum": 1 })
            color: Boolean(root.chronoPill?.paused) ? Theme.textDim : Theme.text
        }

        // ---------------------------------------------------------- the line being sung
        Item {
            visible: root.kind === "lyrics"
            anchors.verticalCenter: parent.verticalCenter
            // as much room after the line as the cover takes before it: the words sit on the notch's middle
            width: root.lyricWidth + root.gap + root.coverSize; height: 20
            MorphText {
                anchors.verticalCenter: parent.verticalCenter
                x: (root.lyricWidth - width) / 2
                maxWidth: root.lyricWidth
                alignment: Text.AlignHCenter
                text: root.lyricLine
                color: Theme.text
                font: lyricMetrics.font
            }
        }

        // ---------------------------------------------------------- ringing timer
        ChipText {
            visible: root.chronoRingingVisible
            text: root.chronoPill?.overtime || "+00:00"
            font.family: Theme.fontMono
            font.weight: Font.Medium
            font.features: ({ "tnum": 1 })
            color: Theme.orange
        }
        Rectangle {
            visible: root.chronoRingingVisible
            anchors.verticalCenter: parent.verticalCenter
            width: chronoStopTxt.implicitWidth + 16; height: 22; radius: 11
            color: chronoStopMouse.containsMouse ? Qt.rgba(1, 0.624, 0.039, 0.34) : Qt.rgba(1, 0.624, 0.039, 0.22)
            border.width: 1
            border.color: Qt.rgba(1, 0.624, 0.039, 0.45)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            Text {
                id: chronoStopTxt
                anchors.centerIn: parent
                text: "Stop"
                color: Theme.orange
                font.family: Theme.font
                font.pixelSize: 11
                font.weight: Font.DemiBold
                renderType: Text.NativeRendering
            }
            MouseArea {
                id: chronoStopMouse
                anchors.fill: parent
                enabled: root.interactive
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => { mouse.accepted = true; Chrono.dismissRinging(root.chronoPill?.id ?? ""); }
            }
        }
        Rectangle {
            visible: root.chronoRingingVisible
            anchors.verticalCenter: parent.verticalCenter
            width: chronoPlusTxt.implicitWidth + 12; height: 22; radius: 11
            color: chronoPlusMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.11)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            Text {
                id: chronoPlusTxt
                anchors.centerIn: parent
                text: "+1m"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.weight: Font.Medium
                font.features: ({ "tnum": 1 })
                renderType: Text.NativeRendering
            }
            MouseArea {
                id: chronoPlusMouse
                anchors.fill: parent
                enabled: root.interactive
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => { mouse.accepted = true; Chrono.addTime(root.chronoPill?.id ?? "", 60000); }
            }
        }

        // ---------------------------------------------------------- critical, claude
        ChipText {
            visible: root.kind === "critical"
            width: Math.min(implicitWidth, 200)
            elide: Text.ElideRight
            text: (root.info?.summary || root.info?.body || root.info?.app || "Critical").replace(/\s+/g, " ")
        }
        ChipText {
            visible: root.kind === "critical" && !!root.info?.summary && !!root.info?.body
            width: Math.min(implicitWidth, 130)
            elide: Text.ElideRight
            text: "·  " + String(root.info?.body ?? "").replace(/\s+/g, " ")
            color: Theme.textDim
        }
        ChipText {
            visible: root.kind === "claude" && (root.info?.label ?? "") !== ""
            width: Math.min(implicitWidth, 190)
            elide: Text.ElideRight
            text: root.info?.label ?? ""
            color: Theme.textDim
        }
        ChipText {
            visible: root.kind === "claude"
            text: "Waiting"
            font.weight: Font.DemiBold
            color: Theme.claude
        }

        // ---------------------------------------------------------- state
        MorphText {
            visible: root.kind === "state"
            anchors.verticalCenter: parent.verticalCenter
            alignment: Text.AlignRight
            maxWidth: 260
            text: root.kind === "state" ? root.info?.text ?? "" : ""
            color: root.tint
            font { family: Theme.font; pixelSize: Theme.fontSize; weight: Font.DemiBold; features: { "tnum": 1 } }
        }

        // ---------------------------------------------------------- now playing
        ChipText {
            visible: root.kind === "media"
            width: Math.min(implicitWidth, 220)
            elide: Text.ElideRight
            text: root.info?.title ?? ""
        }
        ChipText {
            visible: root.kind === "media" && (root.info?.artist ?? "") !== ""
            width: Math.min(implicitWidth, 120)
            elide: Text.ElideRight
            text: root.info?.artist ?? ""
            color: Theme.textDim
        }

        // ---------------------------------------------------------- notebook
        ChipText {
            visible: root.kind === "notebook"
            width: Math.min(implicitWidth, 250)
            elide: Text.ElideRight
            text: root.info?.text ?? "Added to notebook"
        }

        // ---------------------------------------------------------- osd
        Item {
            visible: root.kind === "osd" && !root.osdBrightDdc
            anchors.verticalCenter: parent.verticalCenter
            width: 120; height: 5
            Rectangle { anchors.fill: parent; radius: 2.5; color: Qt.rgba(1, 1, 1, 0.14) }
            Rectangle {
                height: parent.height
                radius: 2.5
                width: Math.max(height, parent.width * volSpring.value)
                Spring {
                    id: volSpring
                    target: (root.kind === "osd" && !root.osdBrightDdc) ? root.osdValue : 0
                    omega: 24; damping: 0.8; epsilon: 0.002
                    onTargetChanged: if (!root.visible || root.kind !== "osd") snap()
                }
                Connections {
                    target: root
                    function onVisibleChanged() { if (!root.visible) volSpring.snap(); }
                    function onKindChanged() { if (root.kind !== "osd") volSpring.snap(); }
                }
                color: root.osdMuted ? Theme.textDim : Theme.text
                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            }
        }
        ChipText {
            visible: root.kind === "osd" && !root.osdBrightDdc
            width: 26
            horizontalAlignment: Text.AlignRight
            text: Math.round((root.osdBright ? root.osdValue : (root.info?.value ?? 0)) * 100)   // volume can sit above 100%
            color: Theme.textDim
        }
        Column {
            visible: root.kind === "osd" && root.osdBrightDdc
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Repeater {
                model: root.visible && root.kind === "osd" && root.osdBrightDdc ? [Brightness.active] : []
                delegate: Row {
                    id: level
                    required property var modelData
                    readonly property real want: modelData.ready ? modelData.fraction : 0
                    spacing: 8

                    Spring { id: levelSpring; target: level.want }
                    Item {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 120; height: 5
                        Rectangle { anchors.fill: parent; radius: 2.5; color: Qt.rgba(1, 1, 1, 0.14) }
                        Rectangle {
                            height: parent.height
                            radius: 2.5
                            width: Math.max(height, parent.width * levelSpring.value)
                            color: Theme.text
                        }
                    }
                    ChipText {
                        width: 26
                        horizontalAlignment: Text.AlignRight
                        font.pixelSize: 11
                        text: Math.round(level.want * 100)
                        color: Theme.textDim
                    }
                }
            }
        }
    }
}
