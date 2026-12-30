pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

// A pocket: one corner of the black frame swells into a panel (Caelestia style).
//  - fixed width, grows along one axis only (height), out of the frame edge
//  - shape = frame + openness * size, both springs (Spring.qml): opens with a liquid swell
//    (Caelestia's expressive spatial feel, ~1.5% overshoot), retracts straight into the edge,
//    and reversing mid-flight keeps its velocity
//  - one ShapePath: corners keep their full radius along the frame and flatten only across it
//  - content rides the moving edge while opening/closing, and is anchored to the frame side
//    once open, so content that grows or shrinks while open is revealed by the edge instead
//    of jumping (new notification, inbox switch, media card appearing)
//  - content materialises: it comes into focus (and up from 95%) out of the frame corner once the
//    edge has made room, and on close it loses focus first, ahead of the retracting shape
//  - while the shape moves, its free corner catches a little light; gone the moment it rests
//  - content that animates its own height can say so (`readonly property bool drivesSize`): the
//    edge then follows it exactly instead of springing after it
//  - ears on both sides and the inner corner share one radius that flattens when small
// corner: "bl" (bottom-left), "br" (bottom-right), "tr" (top-right)
Scope {
    id: pocket

    property string corner: "bl"
    property string name: "pocket"
    property real contentWidth: 356
    property real pad: 16
    property Component content
    property bool hoverCorner: true     // hovering the frame corner peeks it
    property bool forced: false         // open regardless (e.g. notification popups)

    property bool pinned: false         // opened by key/ipc: stays until toggled, Esc or click outside
    property bool hoverOpen: false
    property bool peeking: false        // shortcut held down (hold-to-peek, see keyPressed)
    property int holds: 0               // menus etc. keep it open while > 0
    readonly property bool open: pinned || hoverOpen || forced || peeking
    // read-only mirrors of the window state, for content that wants to react to them
    property bool hovered: false        // pointer anywhere over the pocket
    property real progress: 0           // 0 closed .. 1 open (the shape spring)
    signal opened()

    function toggle() { if (pinned || hoverOpen || peeking) close(); else { pinned = true; opened(); } }
    function show() { if (!open) opened(); pinned = true }
    function close() { pinned = false; hoverOpen = false; peeking = false; _keyDown = false }
    function hold(on) { holds = Math.max(0, holds + (on ? 1 : -1)) }

    // ------------------------------------------------------------ hold-to-peek shortcut
    // Wire a GlobalShortcut's onPressed/onReleased here (Hyprland's `global` dispatcher sends
    // both, release matched against the mods held at press time, so letting go of Super first
    // still releases). Press opens at once (no keyboard grab while peeking). Release:
    //   tap (< tapMs)   -> toggle: pins it open, or closes it if it was already pinned
    //   held longer     -> peek over: closes on release (stays if the pointer is now on it,
    //                      or if it was pinned before the press)
    // A second press with no release in between (release lost) behaves like a plain toggle.
    property int tapMs: 250
    property bool _keyDown: false
    property bool _keyWasPinned: false
    property real _keyAt: 0
    function keyPressed() {
        if (_keyDown) { toggle(); return; }
        _keyDown = true;
        _keyWasPinned = pinned;
        _keyAt = Date.now();
        if (!pinned) {
            if (!open) opened();
            peeking = true;
        }
    }
    function keyReleased() {
        if (!_keyDown) return;
        _keyDown = false;
        const tap = Date.now() - _keyAt < tapMs;
        if (tap) {
            // pin before dropping the peek, so `open` never blips false in between
            if (_keyWasPinned) close();
            else pinned = true;
            peeking = false;
        } else {
            if (!_keyWasPinned && hovered) hoverOpen = true;
            peeking = false;
        }
    }

    // a tray menu (hold) closing with the pointer already gone must still let the pocket go
    onHoldsChanged: {
        if (holds === 0 && hoverOpen && !hovered) graceTimer.restart();
    }
    Timer { id: graceTimer; interval: 380; onTriggered: if (!pocket.hovered && pocket.holds === 0) pocket.hoverOpen = false }
    // watchdog: a hold whose release never arrives (tray menu that closed without reporting it)
    // would pin the pocket open for good. Pointer off the pocket with holds still up for a
    // while -> drop them and log it, so the leak shows in the journal.
    Timer {
        id: holdWatchdog
        interval: 2500
        running: pocket.holds > 0 && !pocket.hovered
        onTriggered: {
            console.warn("pocket", pocket.name, "holds stuck at", pocket.holds, "- reset");
            pocket.holds = 0;
            if (!pocket.hovered) pocket.hoverOpen = false;
        }
    }
    Variants {
        model: Quickshell.screens.filter(s => s.width >= s.height)

        Scope {
            id: perScreen
            required property ShellScreen modelData
            readonly property bool bottom: pocket.corner !== "tr"
            readonly property bool rightSide: pocket.corner !== "bl"
            readonly property bool fullscreenActive: Hyprland.monitorFor(modelData)?.activeWorkspace?.hasFullscreen ?? false
            readonly property bool open: pocket.open && !fullscreenActive

            // openness: liquid swell out (tiny overshoot), straight retract back in
            Spring { id: openness; target: perScreen.open ? 1 : 0; retract: true }
            Binding { target: pocket; property: "progress"; value: openness.value }
            // the content's own spring: waits for room on the way in, leaves first on the way out
            Spring {
                id: reveal
                target: perScreen.open && openness.value > 0.3 ? 1 : 0
                omega: 17; damping: 1; kick: 0.35; epsilon: 0.002
                retract: true; closeOmega: 34
            }

            // Corner hover events are emitted by Frame.qml so pockets need no extra sensor windows
            Connections {
                target: BarState
                function onCornerHover(screenName, corner) {
                    if (pocket.hoverCorner && screenName === perScreen.modelData.name
                            && corner === pocket.corner && !pocket.open && !perScreen.fullscreenActive) {
                        pocket.hoverOpen = true;
                        pocket.opened();
                    }
                }
            }

            LazyLoader {
                active: perScreen.open || openness.value > 0.005

                PanelWindow {
                    id: win
                    readonly property ShellScreen modelData: perScreen.modelData
                    screen: perScreen.modelData

                readonly property bool bottom: perScreen.bottom
                readonly property bool rightSide: perScreen.rightSide
                readonly property bool fullscreenActive: perScreen.fullscreenActive
                readonly property bool open: perScreen.open

            WlrLayershell.namespace: "quickshell:verticalshell-" + pocket.name
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: open && pocket.pinned ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0
            color: "transparent"
            anchors {
                top: !win.bottom
                bottom: win.bottom
                left: !win.rightSide
                right: win.rightSide
            }
            implicitWidth: bodyW + Theme.rounding + 8
            implicitHeight: (screen?.height ?? 1080) - Theme.barHeight - 24
            // hitZone covers the pocket body while open or retracting (closed-state corner hover
            // is handled by Frame.qml via BarState.cornerHover).
            mask: Region {
                item: hitZone
            }

            HyprlandFocusGrab {
                active: win.open && pocket.pinned
                windows: [win]
                onCleared: pocket.close()
            }

            readonly property real t: Theme.frame
            readonly property real effContentWidth: Math.min(
                pocket.contentWidth,
                Math.max(260, (screen?.width ?? 1280) - t - pocket.pad * 2 - Theme.rounding - 16)
            )
            readonly property real bodyW: t + effContentWidth + pocket.pad * 2
            // size = how far the pocket reaches past the frame when fully open
            readonly property real maxS: height - Theme.rounding - 8 - t
            readonly property real wantS: Math.min(loader.implicitHeight + pocket.pad * 2, maxS)

            // size: content-driven resizes while open, no bounce. Frozen while closing: content
            // that changes mid-retract (last popup leaving, inbox mode flipping) must not shrink
            // the shape a second time. Nothing (or almost nothing) showing: take the new size at
            // once, so a pocket opening because its content just appeared opens at the right size.
            readonly property bool drives: loader.item?.drivesSize ?? false
            Spring { id: size; omega: Theme.springSize; damping: 1; kick: 0.3; epsilon: 0.35 }
            function syncSize() {
                if (!win.open) return;
                const follow = win.drives && size.settled;
                size.target = win.wantS;
                if (follow || openness.value < 0.12) size.snap();
            }
            onWantSChanged: syncSize()
            onOpenChanged: syncSize()
            Component.onCompleted: { size.target = win.wantS; size.snap() }
            Component.onDestruction: { if (hover.hovered) pocket.hovered = false; }

            readonly property real p: openness.value
            readonly property real outH: Math.max(0, p * size.value)
            readonly property real h: t + outH
            // Corners flatten only across the growth axis (Caelestia): along the frame they always
            // keep the full radius, so from the first frame the pocket has its whole footprint on
            // the frame as a thin flat sliver and swells outward, instead of corners rising.
            readonly property real ry: Math.min(Theme.rounding, outH / 2)
            readonly property real r: ry   // (compat)
            readonly property bool visibleBody: outH > 0.5

            // ------------------------------------------------------------ hover
            // While opening, the hit area is already the final shape (pointer never falls out of
            // a still-growing body). While closing it follows the body down, so a pointer that
            // comes back catches it. Closed-state corner hover is emitted by Frame.qml.
            Item {
                id: hitZone
                readonly property real reach: win.open ? Math.max(win.outH, win.wantS) : win.outH
                readonly property bool live: reach > 0.5
                readonly property real slop: live ? Theme.rounding + 6 : 0
                width: live ? win.bodyW + slop : 0
                height: live ? win.t + reach + slop : 0
                x: win.rightSide ? win.width - width : 0
                y: win.bottom ? win.height - height : 0
            }
            // On the window root, not on hitZone: hitZone is a sibling *under* the content, and
            // any hover-enabled MouseArea in the content (tiles, sliders, buttons) blocks hover
            // from reaching siblings below it. Then the pocket thought the pointer left, started
            // closing, the tile slid away, hover came back, it reopened: an endless bounce.
            // Ancestors always get hover, and the mask already limits the window to hitZone.
            HoverHandler {
                id: hover
                onHoveredChanged: {
                    pocket.hovered = hovered;
                    if (hovered) {
                        leaveTimer.stop();
                        graceTimer.stop();
                    } else {
                        leaveTimer.restart();
                    }
                }
            }
            Timer {
                id: leaveTimer; interval: 380
                onTriggered: if (!hover.hovered && pocket.holds === 0) pocket.hoverOpen = false
            }

            // ------------------------------------------------------------ shape
            Loader {
                anchors.fill: body
                active: GraphicsInfo.api !== GraphicsInfo.Software
                sourceComponent: RectangularShadow {
                    anchors.fill: parent
                    radius: win.ry
                    blur: 24
                    offset: Qt.vector2d(0, win.bottom ? -3 : 3)
                    color: Qt.rgba(0, 0, 0, 0.4)
                    opacity: Math.min(1, win.outH / 48)    // fades with the shape, never pops
                    visible: win.outH > 1
                }
            }

            // Body + edge ear + inner corner + side ear as ONE path (no seams between pieces).
            // Drawn for the top-right corner and mirrored for the others. The side ear is the
            // frame's own rounded corner, carried along by the moving edge (full radius always:
            // at rest it sits exactly on the frame's corner fillet).
            Shape {
                id: shape
                anchors.fill: parent
                visible: win.visibleBody
                preferredRendererType: Shape.CurveRenderer
                transform: Scale {
                    origin.x: shape.width / 2
                    origin.y: shape.height / 2
                    xScale: win.rightSide ? 1 : -1
                    yScale: win.bottom ? -1 : 1
                }
                readonly property real ww: width
                readonly property real rr: Theme.rounding
                readonly property real bx: ww - win.bodyW
                readonly property real ry: Math.max(0.01, win.ry)
                ShapePath {
                    fillColor: Theme.bg
                    strokeColor: "transparent"
                    strokeWidth: -1
                    startX: shape.bx - shape.rr; startY: -1
                    // edge ear: concave, full radius along the frame, ry across it
                    PathLine { x: shape.bx - shape.rr; y: win.t }
                    PathArc { x: shape.bx; y: win.t + shape.ry; radiusX: shape.rr; radiusY: shape.ry }
                    // body side, inner corner (same flattening)
                    PathLine { x: shape.bx; y: win.h - shape.ry }
                    PathArc { x: shape.bx + shape.rr; y: win.h; radiusX: shape.rr; radiusY: shape.ry; direction: PathArc.Counterclockwise }
                    // moving edge, then the side ear on the perpendicular frame strip
                    PathLine { x: shape.ww - win.t - shape.rr; y: win.h }
                    PathArc { x: shape.ww - win.t; y: win.h + shape.rr; radiusX: shape.rr; radiusY: shape.rr }
                    // back over the frame (1px lip past the screen edges)
                    PathLine { x: shape.ww + 1; y: win.h + shape.rr }
                    PathLine { x: shape.ww + 1; y: -1 }
                    PathLine { x: shape.bx - shape.rr; y: -1 }
                }
            }

            // The light on the moving edge: a 1px sliver just inside the body side, inner corner and
            // moving edge, brightest at the free corner and faded out well before it reaches the
            // frame. Its strength is the shape's speed, so at rest there is no line at all.
            Shape {
                id: glint
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                transform: Scale {
                    origin.x: glint.width / 2
                    origin.y: glint.height / 2
                    xScale: win.rightSide ? 1 : -1
                    yScale: win.bottom ? -1 : 1
                }
                readonly property real speed: Math.abs(openness.velocity) / 5 + Math.abs(size.velocity) / 2600
                readonly property real level: Theme.reducedMotion || Theme.software ? 0
                    : 0.42 * Math.min(1, speed) * Math.max(0, Math.min(1, (win.outH - 40) / 80))
                visible: level > 0.004
                readonly property real rr: Theme.rounding
                readonly property real ry: Math.max(1.5, win.ry)
                readonly property real bx: width - win.bodyW
                readonly property real by: win.h
                readonly property real reach: Math.min(win.bodyW * 0.8, win.outH * 1.1)
                ShapePath {
                    strokeWidth: -1
                    strokeColor: "transparent"
                    fillGradient: RadialGradient {
                        centerX: glint.bx + glint.rr * 0.3; centerY: glint.by - glint.ry * 0.3
                        focalX: centerX; focalY: centerY
                        centerRadius: Math.max(1, glint.reach)
                        focalRadius: 0
                        GradientStop { position: 0; color: Qt.rgba(1, 1, 1, glint.level) }
                        GradientStop { position: 0.35; color: Qt.rgba(1, 1, 1, glint.level * 0.45) }
                        GradientStop { position: 0.9; color: Qt.rgba(1, 1, 1, 0) }
                        GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0) }
                    }
                    startX: glint.bx; startY: win.t + glint.ry
                    PathLine { x: glint.bx; y: glint.by - glint.ry }
                    PathArc { x: glint.bx + glint.rr; y: glint.by; radiusX: glint.rr; radiusY: glint.ry; direction: PathArc.Counterclockwise }
                    PathLine { x: glint.width - win.t - glint.rr; y: glint.by }
                    PathLine { x: glint.width - win.t - glint.rr; y: glint.by - 1 }
                    PathLine { x: glint.bx + glint.rr; y: glint.by - 1 }
                    PathArc { x: glint.bx + 1; y: glint.by - glint.ry; radiusX: glint.rr - 1; radiusY: glint.ry - 1; direction: PathArc.Clockwise }
                    PathLine { x: glint.bx + 1; y: win.t + glint.ry }
                    PathLine { x: glint.bx; y: win.t + glint.ry }
                }
            }

            // body: geometry for the shadow, and the content clip
            Item {
                id: body
                x: win.rightSide ? win.width - width : 0
                y: win.bottom ? win.height - height : 0
                width: win.bodyW
                height: win.h
                clip: true
                visible: win.visibleBody

                // Content offset from the frame side: anchored there when open, pushed back into
                // the frame by the part of the pocket that's still closed. That makes it ride the
                // moving edge during open/close, and stay put when only its own size changes.
                readonly property real tuck: (1 - win.p) * size.value
                readonly property real availH: Math.max(0, size.value - pocket.pad * 2)
                readonly property real viewH: Math.min(loader.implicitHeight, availH)
                Flickable {
                    id: scroller
                    x: win.rightSide ? pocket.pad : win.t + pocket.pad
                    y: win.bottom ? body.height - win.t - pocket.pad - height + body.tuck
                                  : win.t + pocket.pad - body.tuck
                    width: win.effContentWidth
                    height: body.viewH
                    contentWidth: width
                    contentHeight: loader.implicitHeight
                    clip: contentHeight > height
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    Connections {
                        target: pocket
                        function onOpenChanged() { if (!pocket.open) scroller.contentY = 0; }
                    }
                    Loader {
                        id: loader
                        focus: true
                        width: win.effContentWidth
                        sourceComponent: pocket.content
                        // materialise, scaled about the frame corner the pocket grows out of
                        // (software renderer: opacity alone, no text re-rasterised every frame)
                        readonly property real soft: Theme.defocus(reveal.value)
                        opacity: Theme.emerge(reveal.value)
                        visible: opacity > 0.005
                        scale: Theme.software ? 1 : 0.95 + 0.05 * reveal.value
                        transformOrigin: win.bottom ? (win.rightSide ? Item.BottomRight : Item.BottomLeft) : Item.TopRight
                        layer.enabled: visible && opacity > 0.01 && soft > 0.01
                        layer.effect: Defocus { amount: loader.soft }
                        Keys.onEscapePressed: pocket.close()
                    }
                }
            }
                }
            }
        }
    }
}
