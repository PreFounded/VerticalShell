pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.light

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
//  - the edge carries light like the notch's (light/EdgeLight.qml): it pools at the free corner and
//    is gone before the frame. Colour = what the pocket is saying (lightTint), or the wallpaper's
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

    // the light on the edge; ping() runs one glint round it
    property color lightTint: WallPalette.rawA
    property real lightEnergy: 0.6
    property real lightCharge: 1        // a value the edge carries: drains from the frame to the corner
    signal ping()

    // Bottom pockets rise from rest and glide to a stop, no launch kick and no overshoot
    // (theme.pockets: "classic" in config.json = the quick spring). Same shape either way.
    readonly property bool smooth: corner !== "tr" && Config.theme.pockets !== "classic" && !Theme.reducedMotion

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
            // smooth: waits until the window has drawn a frame, so building it never eats the start
            property bool staged: false
            Spring {
                id: openness
                target: perScreen.open && (perScreen.staged || !pocket.smooth) ? 1 : 0
                retract: true
                omega: pocket.smooth ? 12 : Theme.springOmega
                damping: pocket.smooth ? 1 : Theme.springOpenDamping
                kick: pocket.smooth ? 0 : Theme.springKick
                closeOmega: pocket.smooth ? 15 : Theme.springCloseOmega
                closeKick: pocket.smooth ? 0.12 : Theme.springCloseKick
                epsilon: pocket.smooth ? 0.001 : 0.01
                maxStep: pocket.smooth ? 0.02 : 0.05
            }
            Binding { target: pocket; property: "progress"; value: openness.value }
            // the content's own spring: waits for room on the way in, leaves first on the way out
            Spring {
                id: reveal
                target: perScreen.open && openness.value > (pocket.smooth ? 0.35 : 0.3) ? 1 : 0
                omega: pocket.smooth ? 12 : 17; damping: 1; kick: pocket.smooth ? 0 : 0.35; epsilon: 0.002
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
            implicitWidth: fullW + Theme.rounding + 8
            FrameAnimation {
                property int drawn: 0
                running: !perScreen.staged
                onTriggered: if (++drawn > 1) perScreen.staged = true
            }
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
            readonly property real fullW: bodyW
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
            Component.onDestruction: { perScreen.staged = false; if (hover.hovered) pocket.hovered = false; }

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
                width: live ? (win.open ? win.fullW : win.bodyW) + slop : 0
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
                readonly property real bx: ww - win.bodyW
                readonly property real ex: Theme.rounding
                readonly property real ey: Math.max(0.01, win.ry)
                readonly property real cx: Theme.rounding
                readonly property real cy: Math.max(0.01, win.ry)
                ShapePath {
                    fillColor: Theme.bg
                    strokeColor: "transparent"
                    strokeWidth: -1
                    startX: shape.bx - shape.ex; startY: -1
                    // edge ear: concave, full radius along the frame, ry across it
                    PathLine { x: shape.bx - shape.ex; y: win.t }
                    PathArc { x: shape.bx; y: win.t + shape.ey; radiusX: shape.ex; radiusY: shape.ey }
                    // body side, inner corner (same flattening)
                    PathLine { x: shape.bx; y: win.h - shape.cy }
                    PathArc { x: shape.bx + shape.cx; y: win.h; radiusX: shape.cx; radiusY: shape.cy; direction: PathArc.Counterclockwise }
                    // moving edge, then the side ear on the perpendicular frame strip
                    PathLine { x: shape.ww - win.t - Theme.rounding; y: win.h }
                    PathArc { x: shape.ww - win.t; y: win.h + Theme.rounding; radiusX: Theme.rounding; radiusY: Theme.rounding }
                    // back over the frame (1px lip past the screen edges)
                    PathLine { x: shape.ww + 1; y: win.h + Theme.rounding }
                    PathLine { x: shape.ww + 1; y: -1 }
                    PathLine { x: shape.bx - shape.ex; y: -1 }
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
                        scale: Theme.software ? 1 : pocket.smooth ? 0.97 + 0.03 * reveal.value : 0.95 + 0.05 * reveal.value
                        transformOrigin: win.bottom ? (win.rightSide ? Item.BottomRight : Item.BottomLeft) : Item.TopRight
                        layer.enabled: visible && opacity > 0.01 && soft > 0.01
                        layer.effect: Defocus { amount: loader.soft }
                        Keys.onEscapePressed: pocket.close()
                    }
                }
            }

            EdgeLight {
                id: light
                kind: EdgeLight.Pocket
                width: win.width
                height: Math.min(win.height, Math.ceil(win.h + Theme.rounding + pad))
                y: win.bottom ? win.height - height : 0
                flipX: !win.rightSide
                flipY: win.bottom
                geoA: Qt.vector4d(width - win.bodyW, win.h, win.t, width - win.t)
                geoB: Qt.vector4d(Theme.rounding, Math.max(1.5, win.ry), Theme.rounding, Math.max(1.5, win.ry))
                geoC: Qt.vector4d(Theme.rounding, Theme.rounding, 0, 0)
                tint: pocket.lightTint
                energy: win.open && lightRoom ? pocket.lightEnergy : 0
                readonly property bool lightRoom: openness.value > (pocket.smooth ? 0.94 : 0.6)
                charge: pocket.lightCharge
                speed: Math.abs(openness.velocity) * size.value * 0.6 + Math.abs(size.velocity)
                fade: Math.max(0, Math.min(1, (win.outH - 6) / 60))
                lampOn: win.open && hover.hovered
                lampAt: Qt.point(hover.point.position.x, hover.point.position.y - y)
                Connections { target: pocket; function onPing() { light.ping() } }
            }
                }
            }
        }
    }
}
