pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services

// The capture overlay (front end of services/Capture.qml). One fullscreen layer surface per
// screen, mapped only while a capture is open (zero cost otherwise). Each shows its screen's
// frozen frame with a dim layer over it; the selection is a rounded cutout in the dim whose
// centre and size ride springs, so it glides between targets and never jumps.
//   open   : the cutout starts as the whole screen and irises in on the pointer (or the window
//            under it), so the dim closes in around where you are
//   close  : the cutout springs back out to the whole screen (straight, no bounce), input is
//            released at once, then the surface unmaps
// Kinds (Capture.kind):
//   region : drag to draw; then 8 handles, drag inside to move, drag outside to redraw.
//            Shift keeps it square, Space while drawing moves it, arrows nudge (Shift = 10px).
//            A click without a drag selects the window under the pointer as an editable region.
//   window : the cutout snaps to the front-most window under the pointer; click captures
//   screen : the hovered screen is the selection; click captures
// Keys: Esc cancel, Enter capture, S / R mode, 1 2 3 kind, Tab cycle kind, A audio (rec).
// Right click clears a region selection, or cancels when there is none.
Scope {
    id: ov

    // ------------------------------------------------------------ shared state
    property bool shown: false          // surfaces mapped (open, or still retracting)
    property bool closing: false        // retracting: input released, cutout springing out
    property string pointerScreen: ""   // screen under the pointer (pill + targets live here)
    property string selScreen: ""       // screen that owns the region selection
    property var sel: null              // region selection {x, y, w, h}, screen-local px
    property bool dragging: false
    property bool spaceHeld: false
    property var hover: null            // {screen, x, y, w, h}: window under the pointer, if any
    property int epoch: 0               // bumps per open

    readonly property bool live: Capture.active && !closing

    Connections {
        target: Capture
        function onActiveChanged() {
            if (Capture.active) {
                unmapTimer.stop();
                ov.epoch += 1;
                ov.closing = false;
                ov.sel = null;
                ov.selScreen = "";
                ov.dragging = false;
                ov.spaceHeld = false;
                ov.hover = null;
                ov.pointerScreen = Capture.pointerScreen || (Hyprland.focusedMonitor?.name ?? (Quickshell.screens[0]?.name ?? ""));
                ov.shown = true;
            } else if (ov.shown) {
                ov.closing = true;
                ov.dragging = false;
                unmapTimer.restart();
            }
        }
    }
    // the cutout's spring out takes ~350ms; unmap on a timer so it can never get stuck mapped
    Timer { id: unmapTimer; interval: 420; onTriggered: { ov.shown = false; ov.closing = false; } }

    function cycleKind(dir) {
        const ks = ["region", "window", "screen"];
        Capture.setKind(ks[(ks.indexOf(Capture.kind) + dir + 3) % 3]);
    }

    function commitNow() {
        if (!ov.live) return;
        const k = Capture.kind;
        if (k === "region" && ov.sel && ov.selScreen !== "") {
            Capture.commit(ov.selScreen, ov.sel.x, ov.sel.y, ov.sel.w, ov.sel.h);
            return;
        }
        if (k !== "screen" && ov.hover && ov.hover.screen === ov.pointerScreen) {
            Capture.commit(ov.hover.screen, ov.hover.x, ov.hover.y, ov.hover.w, ov.hover.h);
            return;
        }
        Capture.commitScreen(ov.pointerScreen);
    }

    // N: like Enter, but the finished screenshot goes to the notebook (CaptureCard routes it).
    // In rec mode N still means "a shot for the notebook": it switches to shot and takes it.
    function commitToNotebook() {
        if (Capture.mode !== "shot") Capture.setMode("shot");
        NotebookStore.captureToNotebook = true;
        ov.commitNow();
    }

    // one handler for every surface (only one of them holds the keyboard)
    function key(event) {
        const k = event.key;
        if (k === Qt.Key_Escape) { Capture.cancel(); event.accepted = true; return; }
        if (!ov.live) return;
        if (event.isAutoRepeat && k === Qt.Key_Space) { event.accepted = true; return; }
        event.accepted = true;
        switch (k) {
        case Qt.Key_Return: case Qt.Key_Enter: ov.commitNow(); break;
        case Qt.Key_S: Capture.setMode("shot"); break;
        case Qt.Key_R: Capture.setMode("rec"); break;
        case Qt.Key_1: Capture.setKind("region"); break;
        case Qt.Key_2: Capture.setKind("window"); break;
        case Qt.Key_3: Capture.setKind("screen"); break;
        case Qt.Key_Tab: ov.cycleKind(1); break;
        case Qt.Key_Backtab: ov.cycleKind(-1); break;
        case Qt.Key_A: if (Capture.mode === "rec") Capture.toggleAudio(); break;
        case Qt.Key_N: ov.commitToNotebook(); break;
        case Qt.Key_Space: ov.spaceHeld = true; break;
        case Qt.Key_Left: case Qt.Key_Right: case Qt.Key_Up: case Qt.Key_Down: {
            if (Capture.kind !== "region" || !ov.sel || ov.dragging) break;
            const st = (event.modifiers & Qt.ShiftModifier) ? 10 : 1;
            const dx = k === Qt.Key_Left ? -st : k === Qt.Key_Right ? st : 0;
            const dy = k === Qt.Key_Up ? -st : k === Qt.Key_Down ? st : 0;
            const s = Capture._screen(ov.selScreen);
            if (!s) break;
            ov.sel = {
                x: Math.max(0, Math.min(s.width - ov.sel.w, ov.sel.x + dx)),
                y: Math.max(0, Math.min(s.height - ov.sel.h, ov.sel.y + dy)),
                w: ov.sel.w, h: ov.sel.h
            };
            break;
        }
        default: event.accepted = false;
        }
    }
    function keyUp(event) {
        if (event.key === Qt.Key_Space && !event.isAutoRepeat) ov.spaceHeld = false;
    }

    LazyLoader {
        active: ov.shown

        Variants {
            model: Quickshell.screens

            PanelWindow {
                id: win
                required property ShellScreen modelData
                screen: modelData

                readonly property string name: modelData.name
                readonly property real sw: modelData.width
                readonly property real sh: modelData.height
                readonly property bool isPointer: ov.pointerScreen === name
                readonly property bool ownsSel: ov.sel !== null && ov.selScreen === name

                WlrLayershell.namespace: "quickshell:verticalshell-capture"
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.keyboardFocus: ov.live ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                exclusionMode: ExclusionMode.Ignore
                exclusiveZone: 0
                color: "transparent"
                anchors { top: true; bottom: true; left: true; right: true }

                // input goes away the moment it starts closing (the retract is visual only)
                mask: Region { item: inputZone }
                Item { id: inputZone; width: ov.live ? win.width : 0; height: ov.live ? win.height : 0 }

                // ------------------------------------------------------------ pointer
                property real mx: sw / 2
                property real my: sh / 2

                function winAt(px, py) {
                    const list = Capture.windows[name] ?? [];
                    for (const w of list) {
                        if (px >= w.x && px < w.x + w.w && py >= w.y && py < w.y + w.h) {
                            // clip to the screen (windows can hang off an edge)
                            const x0 = Math.max(0, w.x), y0 = Math.max(0, w.y);
                            const x1 = Math.min(sw, w.x + w.w), y1 = Math.min(sh, w.y + w.h);
                            return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
                        }
                    }
                    return null;
                }
                function updateHover() {
                    const w = winAt(mx, my);
                    ov.hover = w ? { screen: name, x: w.x, y: w.y, w: w.w, h: w.h } : null;
                }

                // ------------------------------------------------------------ cutout springs
                // centre + size (not x/y): an iris shrinking toward the pointer stays centred on it,
                // and a region dragged from a fixed corner keeps that corner exactly still
                Spring { id: cx }
                Spring { id: cy }
                Spring { id: cw }
                Spring { id: ch }
                readonly property real rx: cx.value - Math.max(0, cw.value) / 2
                readonly property real ry: cy.value - Math.max(0, ch.value) / 2
                readonly property real rw: Math.max(0, cw.value)
                readonly property real rh: Math.max(0, ch.value)

                function tune(s, omega, damping, kick) { s.omega = omega; s.damping = damping; s.kick = kick; }
                function drive(s, value, omega, damping, kick) { tune(s, omega, damping, kick); s.target = value; }

                // What the cutout should be right now. A binding, so any change in its inputs
                // retargets the springs (onWantChanged); `how` picks the spring feel.
                readonly property var want: {
                    if (!ov.shown) return { how: "none" };
                    if (ov.closing || !Capture.active) return { how: "out", x: 0, y: 0, w: sw, h: sh };
                    const k = Capture.kind;
                    if (k === "screen") return isPointer ? { how: "glide", x: 0, y: 0, w: sw, h: sh } : { how: "collapse" };
                    if (k === "window") {
                        if (!isPointer) return { how: "collapse" };
                        const w = winAt(mx, my);
                        return w ? { how: "glide", x: w.x, y: w.y, w: w.w, h: w.h }
                                 : { how: "glide", x: 0, y: 0, w: sw, h: sh };
                    }
                    if (ownsSel) return { how: ov.dragging ? "follow" : "glide", x: ov.sel.x, y: ov.sel.y, w: ov.sel.w, h: ov.sel.h };
                    // region, nothing drawn here yet: an empty cutout parked on the pointer
                    return { how: "point", x: mx, y: my, w: 0, h: 0 };
                }
                onWantChanged: apply(want)
                function apply(t) {
                    switch (t.how) {
                    case "none": return;
                    case "out": {
                        // straight back out to the whole screen, no bounce
                        const o = Theme.springCloseOmega, kk = Theme.springCloseKick;
                        drive(cx, t.x + t.w / 2, o, 1, kk); drive(cy, t.y + t.h / 2, o, 1, kk);
                        drive(cw, t.w, o, 1, kk); drive(ch, t.h, o, 1, kk);
                        return;
                    }
                    case "collapse": {
                        // shrink in place (about its current centre) when the pointer leaves
                        drive(cw, 0, 15, 1, 0.4); drive(ch, 0, 15, 1, 0.4);
                        return;
                    }
                    case "follow": {
                        // direct manipulation: tight and critically damped, reads as 1:1
                        drive(cx, t.x + t.w / 2, 42, 1, 0.8); drive(cy, t.y + t.h / 2, 42, 1, 0.8);
                        drive(cw, t.w, 42, 1, 0.8); drive(ch, t.h, 42, 1, 0.8);
                        return;
                    }
                    case "point": {
                        // the centre tracks the pointer; the size irises down on the open spring
                        drive(cx, t.x, 30, 1, 0.6); drive(cy, t.y, 30, 1, 0.6);
                        drive(cw, 0, Theme.springOmega, 0.9, Theme.springKick);
                        drive(ch, 0, Theme.springOmega, 0.9, Theme.springKick);
                        return;
                    }
                    default: {
                        // glide between targets: liquid, swells a hair past and settles
                        const o = Theme.springSize, z = 0.8, kk = 0.25;
                        drive(cx, t.x + t.w / 2, o, z, kk); drive(cy, t.y + t.h / 2, o, z, kk);
                        drive(cw, t.w, o, z, kk); drive(ch, t.h, o, z, kk);
                    }
                    }
                }
                // every open starts from the whole screen, then irises in
                Component.onCompleted: reset()
                onVisibleChanged: if (visible) reset()
                Connections {
                    target: Capture
                    function onActiveChanged() { if (Capture.active && win.visible) win.reset() }
                }
                function reset() {
                    for (const s of [cx, cy, cw, ch]) s.velocity = 0;
                    cx.target = sw / 2; cx.snap();
                    cy.target = sh / 2; cy.snap();
                    cw.target = sw; cw.snap();
                    ch.target = sh; ch.snap();
                    guideSpring.snap();
                    apply(want);
                }

                // ------------------------------------------------------------ frozen frame + dim
                Image {
                    id: frozen
                    anchors.fill: parent
                    // cleared while unmapped: frees it, and forces a reload next time (same path)
                    // (#epoch: a reopen while still retracting must not keep the previous frame)
                    source: ov.shown && Capture.frozen[win.name] ? Capture.frozen[win.name] + "#" + ov.epoch : ""
                    cache: false
                    asynchronous: true
                    smooth: true
                    // never leave a broken overlay up
                    onStatusChanged: if (status === Image.Error && Capture.active) {
                        console.warn("capture: frozen frame failed to load", source);
                        Capture.cancel();
                    }
                }

                Spring {
                    id: guideSpring
                    target: ov.live && win.isPointer && Capture.kind === "region" && !win.ownsSel && mouse.containsMouse ? 1 : 0
                    omega: 20; damping: 1; kick: 0.4
                }
                Spring {
                    id: glowSpring
                    target: ov.live && win.rw > 1 && !(Capture.kind === "screen") ? 1 : 0
                    omega: 14; damping: 1; kick: 0.3
                }

                Loader {
                    anchors.fill: parent
                    active: GraphicsInfo.api !== GraphicsInfo.Software
                    sourceComponent: ShaderEffect {
                        anchors.fill: parent
                        fragmentShader: Qt.resolvedUrl("shaders/dim-2.qsb")
                        blending: true
                        property vector4d sel: Qt.vector4d(win.rx, win.ry, win.rw, win.rh)
                        property color glow: WallPalette.a
                        property vector2d size: Qt.vector2d(width, height)
                        property vector2d cursor: Qt.vector2d(win.mx, win.my)
                        property real radius: 12
                        property real dim: win.isPointer ? 0.5 : 0.62
                        property real guides: guideSpring.value
                        property real glowAmt: glowSpring.value
                        Behavior on dim { Anim { duration: Theme.durSmall } }
                    }
                }

                // Software-renderer fallback: 4 crisp dim rects framing the selection (or full-screen dim)
                Item {
                    anchors.fill: parent
                    visible: GraphicsInfo.api === GraphicsInfo.Software
                    readonly property bool hasSel: win.rw > 1 && win.rh > 1
                    readonly property color dimColor: Qt.rgba(0, 0, 0, 0.45)

                    Rectangle {
                        anchors.fill: parent
                        color: parent.dimColor
                        visible: !parent.hasSel
                    }
                    Rectangle {
                        visible: parent.hasSel
                        x: 0; y: 0
                        width: parent.width
                        height: Math.max(0, win.ry)
                        color: parent.dimColor
                    }
                    Rectangle {
                        visible: parent.hasSel
                        x: 0; y: win.ry + win.rh
                        width: parent.width
                        height: Math.max(0, parent.height - (win.ry + win.rh))
                        color: parent.dimColor
                    }
                    Rectangle {
                        visible: parent.hasSel
                        x: 0; y: win.ry
                        width: Math.max(0, win.rx)
                        height: win.rh
                        color: parent.dimColor
                    }
                    Rectangle {
                        visible: parent.hasSel
                        x: win.rx + win.rw; y: win.ry
                        width: Math.max(0, parent.width - (win.rx + win.rw))
                        height: win.rh
                        color: parent.dimColor
                    }
                    Rectangle {
                        visible: parent.hasSel
                        x: win.rx; y: win.ry
                        width: win.rw; height: win.rh
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.65)
                    }
                }

                // ------------------------------------------------------------ region handles
                // filled dots on the corners, short pills on the edges; no outlines
                Item {
                    id: handles
                    readonly property bool on: ov.live && Capture.kind === "region" && win.ownsSel && win.rw > 8 && win.rh > 8
                    opacity: on ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { Anim { duration: Theme.durSmall } }
                    // corner dots sit on the rounded corner's arc, not the square corner
                    readonly property real inset: 12 * (1 - Math.SQRT1_2)
                    Repeater {
                        model: [[0, 0], [1, 0], [0, 1], [1, 1]]
                        Rectangle {
                            required property var modelData
                            width: 10; height: 10; radius: 5
                            color: Theme.text
                            x: win.rx + (modelData[0] ? win.rw - handles.inset : handles.inset) - 5
                            y: win.ry + (modelData[1] ? win.rh - handles.inset : handles.inset) - 5
                        }
                    }
                    Repeater {
                        model: [[0.5, 0], [0.5, 1], [0, 0.5], [1, 0.5]]
                        Rectangle {
                            required property var modelData
                            readonly property bool horiz: modelData[1] !== 0.5
                            width: horiz ? 22 : 5; height: horiz ? 5 : 22; radius: 2.5
                            color: Theme.text
                            x: win.rx + win.rw * modelData[0] - width / 2
                            y: win.ry + win.rh * modelData[1] - height / 2
                            visible: (horiz ? win.rw : win.rh) > 60
                        }
                    }
                }

                // ------------------------------------------------------------ readout chip
                CaptureReadout {
                    id: readout
                    selW: win.rw * (win.modelData.devicePixelRatio || 1)
                    selH: win.rh * (win.modelData.devicePixelRatio || 1)
                    readonly property bool on: ov.live && win.rw > 6 && win.rh > 6
                                               && (Capture.kind !== "region" || win.ownsSel)
                    opacity: on ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { Anim { duration: Theme.durSmall } }
                    // below-right of the selection, right edges aligned; flips inside near the
                    // bottom, and stays on screen
                    readonly property real gap: 10
                    readonly property real floor: win.sh - Theme.frame - 10
                    x: Math.max(Theme.frame + 6, Math.min(win.sw - Theme.frame - 6 - width, win.rx + win.rw - width))
                    y: {
                        const below = win.ry + win.rh + gap;
                        if (below + height <= floor) return below;
                        const inside = win.ry + win.rh - gap - height;
                        return Math.max(Theme.frame + 6, Math.min(floor - height, inside));
                    }
                }

                // ------------------------------------------------------------ input
                Item {
                    id: keyCatcher
                    anchors.fill: parent
                    focus: true
                    Keys.onPressed: event => ov.key(event)
                    Keys.onReleased: event => ov.keyUp(event)
                }

                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: ov.live
                    acceptedButtons: Qt.LeftButton | Qt.RightButton

                    property string op: ""        // "new" | "move" | handle ("tl", "r", ...)
                    property var start: null      // selection at press
                    property real px: 0
                    property real py: 0
                    property real ax: 0           // anchor while drawing
                    property real ay: 0
                    property real lastX: 0
                    property real lastY: 0

                    function handleAt(x, y) {
                        if (!win.ownsSel) return "";
                        const s = ov.sel, t = 12;
                        if (x < s.x - t || x > s.x + s.w + t || y < s.y - t || y > s.y + s.h + t) return "";
                        const v = Math.abs(y - s.y) < t ? "t" : Math.abs(y - (s.y + s.h)) < t ? "b" : "";
                        const h = Math.abs(x - s.x) < t ? "l" : Math.abs(x - (s.x + s.w)) < t ? "r" : "";
                        if (v + h !== "") return v + h;
                        return (x > s.x && x < s.x + s.w && y > s.y && y < s.y + s.h) ? "move" : "";
                    }
                    readonly property string under: Capture.kind === "region" ? handleAt(win.mx, win.my) : ""
                    cursorShape: {
                        if (Capture.kind !== "region") return Qt.PointingHandCursor;
                        const h = ov.dragging ? op : under;
                        if (h === "move") return ov.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor;
                        if (h === "tl" || h === "br") return Qt.SizeFDiagCursor;
                        if (h === "tr" || h === "bl") return Qt.SizeBDiagCursor;
                        if (h === "l" || h === "r") return Qt.SizeHorCursor;
                        if (h === "t" || h === "b") return Qt.SizeVerCursor;
                        return Qt.CrossCursor;
                    }

                    function clampX(v) { return Math.max(0, Math.min(win.sw, v)); }
                    function clampY(v) { return Math.max(0, Math.min(win.sh, v)); }

                    onEntered: ov.pointerScreen = win.name
                    onPositionChanged: m => {
                        win.mx = m.x; win.my = m.y;
                        if (ov.pointerScreen !== win.name) ov.pointerScreen = win.name;
                        if (!ov.dragging) { win.updateHover(); return; }
                        const shift = (m.modifiers & Qt.ShiftModifier) !== 0;
                        const x = clampX(m.x), y = clampY(m.y);
                        if (op === "new") {
                            if (ov.spaceHeld) {
                                // move the whole rectangle with the pointer
                                ax += x - lastX; ay += y - lastY;
                            }
                            let dx = x - ax, dy = y - ay;
                            if (shift) {
                                const s = Math.max(Math.abs(dx), Math.abs(dy));
                                dx = (dx < 0 ? -1 : 1) * s; dy = (dy < 0 ? -1 : 1) * s;
                            }
                            let x0 = Math.min(ax, ax + dx), y0 = Math.min(ay, ay + dy);
                            let w = Math.abs(dx), h = Math.abs(dy);
                            x0 = Math.max(0, Math.min(win.sw - w, x0)); y0 = Math.max(0, Math.min(win.sh - h, y0));
                            ov.sel = { x: x0, y: y0, w: Math.min(w, win.sw), h: Math.min(h, win.sh) };
                        } else if (op === "move") {
                            const s = start;
                            ov.sel = {
                                x: Math.max(0, Math.min(win.sw - s.w, s.x + x - px)),
                                y: Math.max(0, Math.min(win.sh - s.h, s.y + y - py)),
                                w: s.w, h: s.h
                            };
                        } else if (op !== "") {
                            const s = start, dx = x - px, dy = y - py;
                            let x0 = s.x, y0 = s.y, x1 = s.x + s.w, y1 = s.y + s.h;
                            if (op.includes("l")) x0 = clampX(x0 + dx);
                            if (op.includes("r")) x1 = clampX(x1 + dx);
                            if (op.includes("t")) y0 = clampY(y0 + dy);
                            if (op.includes("b")) y1 = clampY(y1 + dy);
                            let nx = Math.min(x0, x1), ny = Math.min(y0, y1);
                            let nw = Math.abs(x1 - x0), nh = Math.abs(y1 - y0);
                            if (shift && op.length === 2) {
                                // square, pinned to the opposite corner
                                const side = Math.max(nw, nh);
                                const fx = op.includes("l") ? s.x + s.w : s.x;
                                const fy = op.includes("t") ? s.y + s.h : s.y;
                                nx = op.includes("l") ? fx - side : fx;
                                ny = op.includes("t") ? fy - side : fy;
                                nw = side; nh = side;
                                nx = Math.max(0, Math.min(win.sw - nw, nx)); ny = Math.max(0, Math.min(win.sh - nh, ny));
                            }
                            ov.sel = { x: nx, y: ny, w: nw, h: nh };
                        }
                        lastX = x; lastY = y;
                    }
                    onPressed: m => {
                        win.mx = m.x; win.my = m.y;
                        ov.pointerScreen = win.name;
                        if (m.button === Qt.RightButton) {
                            if (Capture.kind === "region" && ov.sel) ov.sel = null;
                            else Capture.cancel();
                            return;
                        }
                        if (Capture.kind !== "region") return;
                        px = m.x; py = m.y; lastX = m.x; lastY = m.y;
                        const h = handleAt(m.x, m.y);
                        if (h !== "") {
                            op = h;
                            start = ov.sel;
                        } else {
                            op = "new";
                            ax = m.x; ay = m.y;
                            ov.selScreen = win.name;
                            ov.sel = { x: m.x, y: m.y, w: 0, h: 0 };
                            start = ov.sel;
                        }
                        ov.dragging = true;
                    }
                    onReleased: m => {
                        if (m.button !== Qt.LeftButton) return;
                        if (Capture.kind === "window") { if (ov.live) ov.commitNow(); return; }
                        if (Capture.kind === "screen") { if (ov.live) Capture.commitScreen(win.name); return; }
                        if (!ov.dragging) return;
                        ov.dragging = false;
                        if (op === "new" && ov.sel && ov.sel.w < 5 && ov.sel.h < 5) {
                            // a click, not a drag: take the window under it as an editable region
                            const w = win.winAt(m.x, m.y);
                            ov.sel = w ? { x: w.x, y: w.y, w: w.w, h: w.h } : null;
                        } else if (ov.sel && (ov.sel.w < 2 || ov.sel.h < 2)) {
                            ov.sel = null;
                        }
                        op = "";
                    }
                    onDoubleClicked: m => {
                        if (Capture.kind === "region" && win.ownsSel && handleAt(m.x, m.y) === "move") ov.commitNow();
                    }
                }

                // ------------------------------------------------------------ pill
                CapturePill {
                    id: pill
                    screenW: win.sw
                    screenH: win.sh
                    shown: ov.live && win.isPointer && !ov.dragging
                    onCaptureRequested: ov.commitNow()
                    onNotebookRequested: ov.commitToNotebook()
                }
            }
        }
    }

    // dev/test hooks (kept on purpose, harmless): drive a region selection without a pointer
    //   qs -c verticalshell ipc call captureDev region <output> 400 300 800 450
    IpcHandler {
        target: "captureDev"
        function region(screen: string, x: real, y: real, w: real, h: real): void {
            if (!Capture.active) return;
            Capture.setKind("region");
            ov.pointerScreen = screen;
            ov.selScreen = screen;
            ov.sel = { x: x, y: y, w: w, h: h };
        }
        function clear(): void { ov.sel = null }
        // fake window targets on a screen (test window snapping on an empty workspace)
        function fakeWindows(screen: string): void {
            if (!Capture.active) return;
            const w = Object.assign({}, Capture.windows);
            w[screen] = [
                { x: 200, y: 150, w: 900, h: 600, title: "a", cls: "fake", addr: "0x1" },
                { x: 1300, y: 300, w: 1000, h: 800, title: "b", cls: "fake", addr: "0x2" }
            ];
            Capture.windows = w;
        }
        function commit(): void { ov.commitNow() }
        function state(): string {
            return `active=${Capture.active} shown=${ov.shown} closing=${ov.closing} mode=${Capture.mode} kind=${Capture.kind}`
                + ` pointer=${ov.pointerScreen} sel=${ov.sel ? JSON.stringify(ov.sel) + "@" + ov.selScreen : "none"}`
                + ` hover=${ov.hover ? JSON.stringify(ov.hover) : "none"}`
                + ` countdown=${Capture.countdown} starting=${Capture.starting} recording=${Capture.recording} paused=${Capture.paused}`;
        }
    }
}
