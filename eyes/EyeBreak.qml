pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import "../bar"

// 20-20-20 eye break: every 20 minutes (haven eyes, 08:00-23:00), 20 seconds looking 6 m away.
//
// Entrance (1.4 s, main = first landscape screen): the overlay maps showing exactly the shell frame
// (Theme.frame strips + rounded inner corners), then that black ink comes alive. From each of the
// four corners a liquid body swells inward (polar blob: the water overlay's wave maths wrapped
// around the corner, plus tendril spikes; back tint, smoke and black layers turning against each
// other) while the four strips thicken on wavy edges (the water's Wave edge). It is all ONE field
// (shaders/ink.frag): bodies join with a smooth union whose blend radius grows over the last
// stretch, so where they meet a neck forms and thickens and the front becomes one continuous edge,
// like goo merging into one body. One thin glossy highlight rides that outer edge while it moves.
// Slow start, fluid middle, long gentle settle; the screen ends flat #000.
// Only once settled: "20" fades in, the label and the bypass link appear, the countdown and the
// thin accent bar along the bottom start.
// At 0: eye_end chime, "Back" for 700 ms, then the ink retracts into the corners (0.9 s, the
// entrance mirrored) and the window unmaps.
//   bypass link or Escape: closes at once (same retract), sounds stop. No reason, no sticky mode.
//   Never over a live day gate; while the water overlay is shown the break waits (one pending max)
//   and opens once the water has drained.
// IPC (put `--` before the target): qs -c verticalshell ipc call -- eyes show|hide|toggle
Scope {
    id: root

    // the water overlay's state, wired in shell.qml
    property bool waterShown: false

    readonly property real total: 20
    readonly property int openMs: 1400
    readonly property int closeMs: 900
    property bool open: false
    property bool pending: false
    property bool ready: false                // ink settled: countdown running, text shown
    property bool back: false                 // reached 0: "Back" for 700 ms
    property real startMs: 0
    property real elapsed: 0                  // seconds since the ink settled, 0..total
    property real ink: 0                      // 0 = just the frame, 1 = the whole screen black
    readonly property bool shown: open || ink > 0.001

    function show() {
        if (DayPlan.gateMode !== "none") return;
        if (open) return;
        if (waterShown) { pending = true; return; }
        start();
    }
    function hide() {                           // bypass / Escape / ipc: retract now, silence
        pending = false;
        backHold.stop();
        if (!open) return;
        Sfx.stop("eyes");
        close();
    }
    function toggle() { if (open) hide(); else show(); }

    function start() {
        pending = false;
        ready = false;
        back = false;
        elapsed = 0;
        open = true;
        inkAnim.stop();
        inkAnim.to = 1;
        inkAnim.easing.bezierCurve = [0.7, 0, 0.2, 1, 1, 1];      // slow start, fluid, long settle
        inkAnim.duration = Math.max(300, root.openMs * (1 - ink));
        inkAnim.start();
        Sfx.play("eye_start", "eyes");
    }
    function settled() {                        // the countdown starts here, not at show()
        if (!open) return;
        startMs = Date.now();
        elapsed = 0;
        ready = true;
    }
    function close() {
        open = false;
        ready = false;
        inkAnim.stop();
        inkAnim.to = 0;
        inkAnim.easing.bezierCurve = [0.8, 0, 0.3, 1, 1, 1];      // the entrance curve, time-reversed
        inkAnim.duration = Math.max(250, root.closeMs * ink);
        inkAnim.start();
    }

    NumberAnimation {
        id: inkAnim
        target: root
        property: "ink"
        easing.type: Easing.BezierSpline
        onFinished: if (root.open && root.ink >= 0.999) root.settled()
    }

    // the queued break opens after the water overlay has drained
    readonly property bool canRunPending: pending && !waterShown && DayPlan.gateMode === "none"
    onCanRunPendingChanged: if (canRunPending) queued.restart()
    Timer { id: queued; interval: 600; onTriggered: if (root.canRunPending && !root.open) root.start() }

    Timer { id: backHold; interval: 700; onTriggered: if (root.open) root.close() }

    // clock: wall time from the moment the ink settled, so dropped frames never stretch the 20 s
    FrameAnimation {
        running: root.open && root.ready && !root.back
        onTriggered: {
            root.elapsed = Math.min(root.total, (Date.now() - root.startMs) / 1000);
            if (root.elapsed >= root.total) {
                root.back = true;
                Sfx.play("eye_end", "eyes");
                backHold.restart();
            }
        }
    }

    // Precomputed smallest radius of a corner's front body (base 1000 px), same r(th) as shaders/ink.frag:
    //   r(th) = 1000 * (1 + sum a*sin(h*th + ph) + sum A*max(0, sin(n*th + ph))^p)
    //   waves: [[2, 0.05, c + 0.6], [5, 0.03, c * 1.9 + 1.3], [13, 0.01, c]]
    //   spikes: [[5, 0.13, c * 1.1 + 1.6, 14], [9, 0.07, c * 0.7 + 0.2, 9]]
    // Sampled at 1440 steps around [0, 2pi) for c in [0.4, 1.9, 3.1, 4.6]:
    // so the scale at ink = 1 is exactly enough for every corner to clear the screen centre.
    readonly property var cornerMinR: [910.4973, 911.0046, 925.8765, 925.1728]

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
                WlrLayershell.namespace: "quickshell:verticalshell-eyes"
                WlrLayershell.keyboardFocus: root.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                anchors { top: true; bottom: true; left: true; right: true }

                // input only while open; the retract is visual only
                mask: Region { item: inputZone }
                Item { id: inputZone; width: root.open ? win.width : 0; height: root.open ? win.height : 0 }

                readonly property real remaining: Math.max(0, root.total - root.elapsed)
                readonly property real p: Math.max(0, Math.min(1, root.ink))
                readonly property bool solid: root.ink >= 0.999
                // the fronts writhe hardest mid-flight and calm toward the settle
                readonly property real wobble: Math.sin(Math.PI * p)
                // glossy rim on the outer front: there while moving, gone once black
                readonly property real gloss: Math.pow(Math.max(0, Math.sin(Math.PI * Math.min(1, p * 1.15))), 0.7)

                // corner to centre; every corner's body must clear it (front min radius) at ink = 1
                readonly property real halfDiag: Math.sqrt(width * width + height * height) / 2
                readonly property real reachEnd: halfDiag * 1.05

                // motion clock: runs only while the ink is moving in hardware mode (hidden under flat black otherwise)
                property real t: 0
                FrameAnimation { running: win.visible && !win.solid && inkLayer.GraphicsInfo.api !== GraphicsInfo.Software; onTriggered: win.t += Math.min(Math.max(frameTime, 0), 0.05) }

                Component.onCompleted: keys.forceActiveFocus()
                onVisibleChanged: if (visible) keys.forceActiveFocus()

                Item {
                    id: keys
                    anchors.fill: parent
                    focus: true
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) { root.hide(); event.accepted = true; }
                    }
                }
                MouseArea { anchors.fill: parent }   // swallow clicks; only bypass/Escape close

                // ------------------------------------------------------------ the ink
                Item {
                    id: inkLayer
                    anchors.fill: parent
                    visible: !win.solid

                    // at ink = 0 this is exactly the shell frame, so the map is seamless
                    Rectangle { x: 0; y: 0; width: parent.width; height: Theme.frame; color: Theme.bg }
                    Rectangle { x: 0; y: parent.height - Theme.frame; width: parent.width; height: Theme.frame; color: Theme.bg }
                    Rectangle { x: 0; y: 0; width: Theme.frame; height: parent.height; color: Theme.bg }
                    Rectangle { x: parent.width - Theme.frame; y: 0; width: Theme.frame; height: parent.height; color: Theme.bg }
                    FrameCorner { x: Theme.frame; y: Theme.frame; rotation: 0 }
                    FrameCorner { x: win.width - Theme.frame - Theme.frameRadius; y: Theme.frame; rotation: 90 }
                    FrameCorner { x: win.width - Theme.frame - Theme.frameRadius; y: win.height - Theme.frame - Theme.frameRadius; rotation: 180 }
                    FrameCorner { x: Theme.frame; y: win.height - Theme.frame - Theme.frameRadius; rotation: 270 }

                    // the bodies and strips as one smooth-unioned field (hardware GL only)
                    Loader {
                        anchors.fill: parent
                        active: GraphicsInfo.api !== GraphicsInfo.Software && win.p > 0.002
                        sourceComponent: ShaderEffect {
                            anchors.fill: parent
                            fragmentShader: Qt.resolvedUrl("shaders/ink-2.qsb")
                            property vector2d size: Qt.vector2d(width, height)
                            // growth: the same as the fill up to 0.4 (the entrance), then slowed so the
                            // bodies meet, neck and close only over the last stretch (closed by ~0.95)
                            property real p: win.p - 0.694 * Math.pow(Math.max(0, win.p - 0.4), 2)
                            property real t: win.t
                            property real wobble: win.wobble
                            property real gloss: win.gloss
                            // strip edge: from the frame line to a fifth of the short side
                            property real reach: Theme.frame + Math.pow(p, 1.4) * 0.2 * Math.min(win.width, win.height)
                            // blend radius: a small fillet early, the joining necks grow from 0.5 to 0.95
                            readonly property real join: Math.max(0, Math.min(1, (win.p - 0.5) / 0.45))
                            property real k: 14 + 300 * join * join * (3 - 2 * join)
                            property vector4d sEnd: Qt.vector4d(win.reachEnd / root.cornerMinR[0], win.reachEnd / root.cornerMinR[1],
                                                                win.reachEnd / root.cornerMinR[2], win.reachEnd / root.cornerMinR[3])
                            property color accent: Theme.accent
                        }
                    }

                    // Software-renderer fallback: smooth black curtain
                    Rectangle {
                        visible: GraphicsInfo.api === GraphicsInfo.Software && win.p > 0.002
                        anchors { left: parent.left; right: parent.right; top: parent.top }
                        height: win.height * win.p
                        color: "#000000"
                    }
                }

                // settled: one flat black, the ink stops drawing
                Rectangle {
                    anchors.fill: parent
                    color: "#000000"
                    visible: win.solid
                }

                // ------------------------------------------------------------ text (after the ink settles)
                Column {
                    id: content
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -10
                    spacing: 0
                    opacity: root.open && (root.ready || root.back) ? 1 : 0
                    scale: root.ready || root.back ? 1 : 0.96
                    Behavior on opacity { NumberAnimation { duration: root.open ? 420 : 180; easing.type: Easing.OutCubic } }
                    Behavior on scale { NumberAnimation { duration: 520; easing.type: Easing.OutCubic } }

                    Text {
                        id: num
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.back ? "Back" : String(Math.max(0, Math.ceil(win.remaining - 0.0001)))
                        color: Theme.text
                        renderType: Text.QtRendering
                        font {
                            family: Theme.font
                            pixelSize: 240
                            weight: Font.Black
                            letterSpacing: -8
                            features: { "tnum": 1 }
                            // Google Sans Flex is variable: drive the weight axis directly
                            variableAxes: { "wght": 1000 }
                        }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        topPadding: 0
                        text: "Look 6 m away"
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 15; weight: Font.Medium; letterSpacing: 3 }
                    }
                    Item { width: 1; height: 26 }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "bypass"
                        opacity: root.back ? 0 : 1
                        color: bypassMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.8) : Qt.rgba(1, 1, 1, 0.3)
                        font { family: Theme.font; pixelSize: 14; weight: Font.Normal; letterSpacing: 0.8; underline: bypassMouse.containsMouse }
                        MouseArea {
                            id: bypassMouse
                            anchors.fill: parent
                            anchors.margins: -10
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: root.open && !root.back
                            onClicked: root.hide()
                        }
                    }
                }

                // the timer: 3 px accent bar along the bottom, shrinking left every frame
                Rectangle {
                    readonly property real full: win.width - 2 * Theme.frame
                    x: Theme.frame
                    y: win.height - Theme.frame - height
                    width: full * (root.ready ? win.remaining / root.total : 1)
                    height: 3
                    color: Theme.accent
                    opacity: root.open && root.ready && !root.back ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                }
            }
        }
    }

    IpcHandler {
        target: "eyes"
        function show(): void { root.show() }
        function hide(): void { root.hide() }
        function toggle(): void { root.toggle() }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "eyes"
        description: "20-20-20 eye break overlay"
        onPressed: root.toggle()
    }
}
