pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import qs
import qs.services
import qs.light

// Workspace switcher: the left frame strip swells into a panel with the main monitor's
// workspaces in number order, each drawn from its windows (the current one stays live).
// Same black, spring and ears as the pockets.
//   Alt+Tab tapped        goes to the suggested workspace, no panel
//   Alt held              shows the panel; Tab / Shift+Tab / arrows / jk / scroll move, letting go goes
//   Enter, click, 1-7     go at once      Esc or a click outside cancels
//   qs -c verticalshell ipc call wsdial toggle|open|close|next|prev|go|status   (stays until told)
//
// Keys come from Hyprland, not from keyboard focus: the "wsdial" submap (hypr custom/keybinds.lua)
// sends each one here as a global shortcut and swallows the rest. The window in front keeps its
// focus throughout, and it does not matter whether the panel is mapped yet when a key arrives.
Scope {
    id: root

    // "" closed | "armed" Alt+Tab is down, panel not shown yet | "open" | "jump" on its way out
    property string phase: ""
    readonly property bool shown: phase === "open" || phase === "jump"
    property bool altDown: false
    property bool held: false                    // opened with Alt down: letting go commits
    property var screen: null
    property var ids: []                         // workspaces listed
    property int sel: 0                          // index into ids
    property int here: 0                         // workspace it was opened from
    property int suggested: 0
    readonly property int tapMs: 160
    // touching the singleton starts the switch log at login, not at the first Alt+Tab
    readonly property string logDir: Switches.dir
    property var rec: null                       // log row of this opening, until it is decided

    Spring {
        id: openness
        target: root.shown ? 1 : 0
        retract: true
        omega: root.phase === "jump" ? 48 : Theme.springOmega
    }

    // ------------------------------------------------------------ open / close
    function begin(withAlt) {
        if (phase !== "" || Capture.active || DayPlan.gateMode !== "none") return;
        const scr = Quickshell.screens.find(s => s.name === Switches.mainScreen);
        if (!scr) return;
        Hyprland.refreshToplevels();
        screen = scr;
        here = Switches.mainWorkspace();
        ids = Hyprland.workspaces.values
            .filter(w => w.id > 0 && w.monitor?.name === Switches.mainScreen
                         && (w.id === here || Switches.windowsOn(w.id).length > 0))
            .map(w => w.id).sort((a, b) => a - b);
        suggested = Switches.recommend(ids)[0] ?? 0;
        sel = Math.max(0, ids.indexOf(suggested > 0 ? suggested : here));
        held = withAlt;
        BarState.leftEdge = "wsdial";
        submap("wsdial");
        phase = "armed";
        const t = Date.now();
        rec = Object.assign({ v: 1, e: "panel", t: t, here: { ws: here, app: Switches.appKey(Switches.frontWindow(here)) },
                              cands: ids.filter(ws => ws !== here)
                                  .map(ws => ({ ws: ws, apps: Switches.appsOn(ws), agoS: Switches.secondsSince(ws) })),
                              pre: suggested > 0 ? suggested : null, moves: 0 }, Switches.context(t));
        if (withAlt) tap.restart();
        else reveal();
    }
    // how: tap, alt, enter, digit, click, ipc; with no choice, what cancelled it
    function note(chosen, how) {
        if (!rec) return;
        rec.chosen = chosen;
        rec.how = how;
        rec.shown = phase === "open";
        rec.openMs = Date.now() - rec.t;
        Switches.write(rec);
        rec = null;
    }
    function reveal() {
        if (phase !== "armed") return;
        phase = "open";
        Sfx.play("dial_open");
    }
    Timer { id: tap; interval: root.tapMs; onTriggered: root.reveal() }

    function leave() {
        tap.stop();
        repeat.stop();
        held = false;
        submap("global");
    }
    function hide(silent, why) {
        if (phase === "") return;
        note(null, why ?? "other");
        const was = phase;
        leave();
        jumpGuard.stop();
        phase = "";
        if (BarState.leftEdge === "wsdial") BarState.leftEdge = "";
        if (was === "open" && silent !== true) Sfx.play("dial_close");
    }
    // gone between two frames, no retract
    function cut() {
        hide(true, "workspace-changed");
        openness.snap();
    }
    function toggle() { if (phase !== "") hide(false, "ipc"); else begin(false); }

    function stepBy(d) {
        if ((phase !== "open" && phase !== "armed") || ids.length < 2) return;
        sel = (sel + d + ids.length) % ids.length;
        if (rec) rec.moves++;
        if (phase === "open") Sfx.nb("dial_tick", 4, { vol: 0.7, gap: 22, cat: "dialtick", group: "wsdial" });
    }

    // ------------------------------------------------------------ jump
    // The Duo fold (optional hypr/duo compositor plugin) photographs the screen inside the workspace change, before
    // Hyprland reads anything else from us. So the panel stays up and fully out until the change is
    // announced, which puts it on the page that turns away, and is then unmapped at once so the new
    // page never has it. (hypr's rules.lua gives verticalshell layers no_anim: unmapping does not fade.)
    property int _dest: 0
    property bool _fired: false
    property string _how: ""
    function go(ws, how) {
        if ((phase !== "open" && phase !== "armed") || !(ws > 0)) return;
        _how = how === "alt" && phase === "armed" ? "tap" : how;
        note(ws, _how);
        if (ws === here) {
            const away = Hyprland.focusedMonitor?.name !== Switches.mainScreen;
            hide();
            if (away) Hyprland.dispatch("hl.dsp.focus({ workspace = " + ws + " })");
            return;
        }
        _dest = ws;
        _fired = false;
        Sfx.play("dial_pick");
        if (phase === "armed") {        // nothing on screen to wait for
            hide(true);
            fire();
            return;
        }
        leave();
        phase = "jump";
        jumpGuard.restart();        // the window fires, once it has drawn the panel whole
    }
    function fire() {
        _fired = true;
        Switches.jumped(_dest, _how === "tap" ? "tap" : "pick");
        Hyprland.dispatch("hl.dsp.focus({ workspace = " + _dest + " })");
    }
    Timer { id: jumpGuard; interval: 500; onTriggered: root.hide(true, "no-change") }    // the change never came

    // ------------------------------------------------------------ keys
    // While it is up Hyprland sits in the "wsdial" submap. A layer cannot ask for this itself:
    // Hyprland ignores its shortcut inhibitor.
    function submap(name) {
        if (name === "global") Hyprland.dispatch('hl.dsp.submap("reset")');
        else Hyprland.dispatch('hl.dsp.submap(' + JSON.stringify(name) + ')');
    }
    Component.onCompleted: submap("global")     // in case the shell died with the panel up

    function key(name) {
        if (name === "next") stepBy(1);
        else if (name === "prev") stepBy(-1);
        else if (name === "go") go(ids[sel] ?? 0, "enter");
        else if (name === "cancel") hide(false, "esc");
        else go(Number(name), "digit");
    }
    Timer {
        id: repeat
        property string name: ""
        interval: 380
        repeat: true
        onTriggered: { interval = 95; root.key(name); }
    }
    Variants {
        model: ["next", "prev", "go", "cancel", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
        Scope {
            id: k
            required property string modelData
            GlobalShortcut {
                appid: "verticalshell"
                name: "wsdial-" + k.modelData
                description: "Workspace switcher: " + k.modelData
                onPressed: {
                    root.key(k.modelData);
                    if (root.phase === "" || (k.modelData !== "next" && k.modelData !== "prev")) return;
                    repeat.name = k.modelData;
                    repeat.interval = 380;
                    repeat.restart();
                }
                onReleased: if (repeat.name === k.modelData) repeat.stop()
            }
        }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "wsdial"
        description: "Workspace switcher"
        onPressed: root.phase === "" ? root.begin(root.altDown) : root.stepBy(1)
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "wsdial-alt"
        description: "Workspace switcher: Alt held"
        onPressed: root.altDown = true
        onReleased: {
            root.altDown = false;
            if (root.held) root.go(root.ids[root.sel] ?? 0, "alt");
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(e) {
            // two submap calls that crossed on the way must not leave the keyboard in ours
            if (e.name === "submap" && e.data === "wsdial" && root.phase === "") root.submap("global");
            if (root.phase === "") return;
            // the jump has landed, or something else moved the monitor (a script, a gesture)
            if (e.name === "workspacev2") {
                const ws = parseInt(e.data);
                if (root.phase === "jump" ? ws === root._dest : ws !== root.here) root.cut();
            } else if (e.name === "focusedmonv2" && root.phase === "open"
                       && String(e.data).split(",")[0] !== Switches.mainScreen) root.hide(false, "other-monitor");
        }
    }
    // the wallpaper dial comes out of the same strip: whoever opens last has it
    Connections {
        target: BarState
        function onLeftEdgeChanged() { if (BarState.leftEdge !== "wsdial") root.hide(true, "edge-taken"); }
    }

    // ------------------------------------------------------------ content helpers
    // wallpaper behind the windows: the still the wallpaper dial cached for a video, else the image
    readonly property string backdrop: {
        const w = WallPalette.wallpaper;
        if (w === "") return "";
        if (/\.(mp4|webm|mkv|mov|m4v)$/i.test(w))
            return "file://" + Quickshell.env("HOME") + "/.cache/verticalshell/walls/" + Qt.md5(w) + ".jpg";
        return "file://" + w;
    }
    function classOf(t) { return String(t.wayland?.appId || t.lastIpcObject?.class || ""); }
    function iconFor(cls) {
        const names = [DesktopEntries.byId(cls)?.icon, DesktopEntries.byId(cls.toLowerCase())?.icon,
                       DesktopEntries.heuristicLookup(cls)?.icon, cls, cls.toLowerCase()];
        for (const name of names) {
            if (!name) continue;
            const p = Quickshell.iconPath(name, true);
            if (p.length > 0) return p;
        }
        return Quickshell.iconPath("application-x-executable", true);
    }

    // Quickshell 0.3.2 on Qt 6.12 crashes when a window is destroyed with a window preview still in it (the
    // texture is freed without a GL context). So once it is closed the previews are let go first, and the
    // empty window draws a few frames before it is unloaded.
    readonly property bool alive: shown || openness.value > 0.005
    property bool emptied: true
    onAliveChanged: if (alive) emptied = false

    LazyLoader {
        active: root.alive || !root.emptied

        PanelWindow {
            id: win
            screen: root.screen ?? Quickshell.screens[0]
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quickshell:verticalshell-wsdial"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            // the whole monitor, so a click beside the panel lands here and closes it
            anchors { left: true; top: true; right: true; bottom: true }
            mask: Region { item: root.phase === "open" ? everything : null }

            // ---- geometry, in units of a 1440 px tall screen
            readonly property real sh: win.screen?.height ?? 1440
            readonly property real sw: win.screen?.width ?? 2560
            readonly property real u: sh / 1440
            readonly property real t: Theme.frame
            readonly property real p: openness.value
            readonly property int pad: Math.round(16 * u)
            readonly property int gutter: Math.round(28 * u)       // number and app icons
            readonly property int gutterGap: Math.round(10 * u)
            readonly property int thumbW: Math.round(222 * u)
            readonly property int thumbH: Math.round(thumbW * sh / sw)
            readonly property int gap: Math.round(16 * u)
            readonly property int pitch: thumbH + gap
            readonly property int panelW: gutterGap + gutter + gutterGap + thumbW + pad
            readonly property int listH: root.ids.length * pitch - gap
            // clear of the frame's corner fillets and the panel's own ears; more than fits scrolls
            readonly property int viewH: Math.min(listH, sh - 2 * (t + Theme.frameRadius + Theme.rounding + pad))
            readonly property int bodyH: viewH + pad * 2
            readonly property int bodyY: Math.round((sh - bodyH) / 2)
            readonly property real out: Math.max(0, p * panelW)

            Item { id: everything; anchors.fill: parent }
            FrameAnimation {
                property int drawn: 0
                running: !root.alive && !root.emptied
                onRunningChanged: drawn = 0
                onTriggered: if (++drawn > 3) root.emptied = true
            }
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: root.hide(false, "click-outside") }

            Spring {
                id: scroll
                target: Math.max(0, Math.min(win.listH - win.viewH, root.sel * win.pitch + win.thumbH / 2 - win.viewH / 2))
                omega: Theme.glideOmega; damping: 1; epsilon: 0.35
            }
            // let go while it is still coming out, or the ring is still travelling: both finish first
            // (fast), and two frames later the finished picture is on screen for the fold to take
            FrameAnimation {
                property int whole: 0
                running: root.phase === "jump" && !root._fired
                onRunningChanged: { whole = 0; if (running) { ringY.snap(); scroll.snap(); } }
                onTriggered: {
                    if (win.p > 0.985 && reveal.value > 0.97 && ++whole > 2) root.fire();
                }
            }
            Spring { id: ringY; target: root.sel * win.pitch; omega: Theme.glideOmega; damping: Theme.glideDamping; epsilon: 0.05 }
            // the content's own spring, as in Pocket.qml: waits for room, leaves first
            Spring {
                id: reveal
                target: root.shown && win.p > 0.3 ? 1 : 0
                omega: root.phase === "jump" ? 60 : 17
                damping: 1; kick: 0.35; epsilon: 0.002
                retract: true; closeOmega: 34
            }

            // ---- body: Pocket.qml's shape, out of the middle of the left strip
            RectangularShadow {
                x: 0; y: win.bodyY
                width: win.t + win.out; height: win.bodyH
                radius: shape.rx
                blur: 24
                offset: Qt.vector2d(3, 0)
                color: Qt.rgba(0, 0, 0, 0.4)
                opacity: Math.min(1, win.out / 48)
                visible: win.out > 1
            }
            Shape {
                id: shape
                anchors.fill: parent
                visible: win.out > 0.5
                preferredRendererType: Shape.CurveRenderer
                readonly property real rr: Theme.rounding
                readonly property real rx: Math.max(0.01, Math.min(rr, win.out / 2))   // flattens across the growth only
                readonly property real edge: win.t + win.out
                readonly property real y0: win.bodyY
                readonly property real y1: win.bodyY + win.bodyH
                ShapePath {
                    fillColor: Theme.bg
                    strokeColor: "transparent"
                    strokeWidth: -1
                    startX: -1; startY: shape.y0 - shape.rr
                    PathLine { x: win.t; y: shape.y0 - shape.rr }
                    PathArc { x: win.t + shape.rx; y: shape.y0; radiusX: shape.rx; radiusY: shape.rr; direction: PathArc.Counterclockwise }
                    PathLine { x: shape.edge - shape.rx; y: shape.y0 }
                    PathArc { x: shape.edge; y: shape.y0 + shape.rr; radiusX: shape.rx; radiusY: shape.rr }
                    PathLine { x: shape.edge; y: shape.y1 - shape.rr }
                    PathArc { x: shape.edge - shape.rx; y: shape.y1; radiusX: shape.rx; radiusY: shape.rr }
                    PathLine { x: win.t + shape.rx; y: shape.y1 }
                    PathArc { x: win.t; y: shape.y1 + shape.rr; radiusX: shape.rx; radiusY: shape.rr; direction: PathArc.Counterclockwise }
                    PathLine { x: -1; y: shape.y1 + shape.rr }
                    PathLine { x: -1; y: shape.y0 - shape.rr }
                }
            }

            // ---- content: clipped to the body, riding its moving edge
            Item {
                id: body
                x: win.t; y: win.bodyY
                width: win.out; height: win.bodyH
                clip: true

                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }   // the black is not "outside"
                WheelHandler {
                    property real acc: 0
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: e => {
                        // with Alt down Qt reports a vertical wheel as horizontal
                        acc += e.angleDelta.y !== 0 ? e.angleDelta.y : e.angleDelta.x;
                        while (acc >= 120) { root.stepBy(-1); acc -= 120; }
                        while (acc <= -120) { root.stepBy(1); acc += 120; }
                    }
                }

                Item {
                    id: content
                    width: win.panelW; height: win.bodyH
                    x: win.out - win.panelW
                    readonly property real soft: Theme.defocus(reveal.value)
                    opacity: Theme.emerge(reveal.value)
                    layer.enabled: visible && opacity > 0.01 && soft > 0.01
                    layer.effect: Defocus { amount: content.soft }

                    Item {
                        id: list
                        y: win.pad - Math.round(scroll.value)
                        width: parent.width

                        Repeater {
                            model: root.ids
                            delegate: Item {
                                id: cell
                                required property int index
                                required property int modelData
                                readonly property int ws: modelData
                                readonly property bool isSel: index === root.sel
                                readonly property bool isHere: ws === root.here
                                readonly property bool isSuggested: ws === root.suggested
                                readonly property var windows: Switches.windowsOn(ws)
                                readonly property var icons: {
                                    const all = windows.map(t => root.iconFor(root.classOf(t)));
                                    return all.filter((a, i) => all.indexOf(a) === i);
                                }
                                y: index * win.pitch
                                width: win.panelW; height: win.thumbH

                                HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
                                TapHandler { id: press; onTapped: root.go(cell.ws, "click") }

                                // where you are: the notch's own workspace pill, stood on end
                                Rectangle {
                                    visible: cell.isHere
                                    x: win.gutterGap
                                    width: win.gutter; height: parent.height
                                    radius: width / 2
                                    color: Qt.rgba(1, 1, 1, 0.18)
                                }
                                Column {
                                    x: win.gutterGap
                                    width: win.gutter
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Math.round(6 * win.u)

                                    // sized to the digit's ink, so the stack is centred by eye
                                    Item {
                                        width: parent.width
                                        height: digit.tightBoundingRect.height
                                        Text {
                                            id: num
                                            x: (parent.width - digit.tightBoundingRect.width) / 2 - digit.tightBoundingRect.x
                                            y: parent.height - baselineOffset
                                            text: cell.ws
                                            color: cell.isSuggested ? WallPalette.a
                                                 : cell.isSel || cell.isHere ? Theme.text : Theme.textDim
                                            font.family: Theme.font
                                            font.pixelSize: Math.max(11, Math.round(15 * win.u))
                                            font.weight: Font.DemiBold
                                        }
                                        TextMetrics { id: digit; font: num.font; text: num.text }
                                    }
                                    Repeater {
                                        model: cell.icons.length > 4 ? cell.icons.slice(0, 3) : cell.icons
                                        delegate: Item {
                                            id: icoSlot
                                            required property string modelData
                                            anchors.horizontalCenter: parent?.horizontalCenter
                                            width: Math.round(18 * win.u)
                                            height: width
                                            IconImage {
                                                anchors.fill: parent
                                                visible: icoSlot.modelData.length > 0
                                                implicitSize: icoSlot.width
                                                source: icoSlot.modelData
                                                mipmap: true
                                            }
                                            MaterialSymbol {
                                                anchors.centerIn: parent
                                                visible: icoSlot.modelData.length === 0
                                                text: "apps"
                                                iconSize: Math.round(16 * win.u)
                                                color: Theme.textDim
                                            }
                                        }
                                    }
                                    Text {
                                        visible: cell.icons.length > 4
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: "+" + (cell.icons.length - 3)
                                        color: Theme.textDim
                                        font.family: Theme.font
                                        font.pixelSize: Theme.textCaption
                                    }
                                }

                                ClippingRectangle {
                                    id: snap
                                    x: win.gutterGap * 2 + win.gutter
                                    width: win.thumbW; height: win.thumbH
                                    radius: Math.round(10 * win.u)
                                    color: "#141416"
                                    scale: press.pressed ? 0.97 : 1

                                    // drawn at 4x and brought down through mipmaps: straight from 2560 px
                                    // to 222 the text on the windows breaks up
                                    Item {
                                        id: big
                                        width: win.thumbW * 4; height: win.thumbH * 4
                                        scale: 0.25
                                        transformOrigin: Item.TopLeft
                                        layer.enabled: !Theme.software
                                        layer.smooth: true
                                        layer.mipmap: true

                                        Image {
                                            anchors.fill: parent
                                            source: root.backdrop
                                            sourceSize.width: 960
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                        }
                                        Repeater {
                                            model: cell.windows
                                            delegate: Item {
                                                id: w
                                                required property var modelData
                                                readonly property var o: modelData.lastIpcObject
                                                readonly property real k: big.width / win.sw
                                                x: ((o?.at?.[0] ?? 0) - (win.screen?.x ?? 0)) * k
                                                y: ((o?.at?.[1] ?? 0) - (win.screen?.y ?? 0)) * k
                                                width: (o?.size?.[0] ?? 0) * k
                                                height: (o?.size?.[1] ?? 0) * k
                                                visible: !(o?.hidden ?? false)
                                                // fullscreen over floating over tiled, most recent on top. Stays
                                                // positive: a negative z would sink below the backdrop.
                                                z: ((o?.fullscreen ?? 0) > 0 ? 3000 : (o?.floating ? 2000 : 1000)) - (o?.focusHistoryID ?? 0)

                                                Rectangle { anchors.fill: parent; color: "#1C1C1F"; visible: !view.hasContent }
                                                Item {
                                                    id: winIco
                                                    anchors.centerIn: parent
                                                    width: Math.min(160 * win.u, parent.height * 0.5)
                                                    height: width
                                                    visible: !view.hasContent
                                                    readonly property string ico: root.iconFor(root.classOf(w.modelData))
                                                    IconImage {
                                                        anchors.fill: parent
                                                        visible: winIco.ico.length > 0
                                                        implicitSize: winIco.width
                                                        source: winIco.ico
                                                    }
                                                    MaterialSymbol {
                                                        anchors.centerIn: parent
                                                        visible: winIco.ico.length === 0
                                                        text: "apps"
                                                        iconSize: Math.round(winIco.width * 0.7)
                                                        color: Theme.textDim
                                                    }
                                                }
                                                ScreencopyView {
                                                    id: view
                                                    anchors.fill: parent
                                                    captureSource: root.alive ? w.modelData.wayland : null
                                                    live: cell.isHere && root.phase === "open"
                                                }
                                            }
                                        }
                                    }
                                    // the ones not picked sit back
                                    Rectangle {
                                        anchors.fill: parent
                                        color: "black"
                                        opacity: cell.isSel ? 0 : hov.hovered ? 0.08 : 0.28
                                        Behavior on opacity { Anim { duration: Theme.durSmall } }
                                    }
                                    // a dark window still ends somewhere on the black
                                    Rectangle {
                                        anchors.fill: parent
                                        radius: snap.radius
                                        color: "transparent"
                                        border.width: 1
                                        border.color: Theme.border
                                    }
                                }
                            }
                        }

                        // the pick: one ring that travels
                        Rectangle {
                            readonly property int off: Math.round(4 * win.u)
                            visible: root.ids.length > 0
                            x: win.gutterGap * 2 + win.gutter - off
                            y: ringY.value - off
                            width: win.thumbW + off * 2; height: win.thumbH + off * 2
                            radius: Math.round(10 * win.u) + off
                            color: "transparent"
                            border.width: 2
                            border.color: root.ids[root.sel] === root.suggested ? WallPalette.a : Theme.text
                            Behavior on border.color { ColorAnimation { duration: Theme.durSmall } }
                        }
                    }
                }

                // more above or below: the list sinks into the black there
                Repeater {
                    model: [true, false]
                    delegate: Rectangle {
                        id: fade
                        required property bool modelData
                        readonly property bool up: modelData
                        y: up ? 0 : body.height - height
                        width: win.panelW; height: Math.round(56 * win.u)
                        opacity: Math.max(0, Math.min(1, (up ? scroll.value : win.listH - win.viewH - scroll.value) / 40))
                        topRightRadius: up ? Theme.rounding : 0         // the body's own corner
                        bottomRightRadius: up ? 0 : Theme.rounding
                        gradient: Gradient {
                            GradientStop { position: fade.up ? 0.15 : 0.85; color: Theme.bg }
                            GradientStop { position: fade.up ? 1 : 0; color: Qt.rgba(0, 0, 0, 0) }
                        }
                    }
                }
            }

            // the light sits beside the pick and travels down the edge with the ring
            EdgeLight {
                kind: EdgeLight.Panel
                y: win.bodyY - Theme.rounding - pad
                width: Math.ceil(shape.edge) + pad
                height: win.bodyH + (Theme.rounding + pad) * 2
                geoA: Qt.vector4d(height / 2, win.bodyH / 2, win.t, shape.edge)
                geoB: Qt.vector4d(Theme.rounding, Math.max(1.5, shape.rx), 0, 0)
                low: 0.45
                tint: root.ids[root.sel] === root.suggested ? WallPalette.rawA : Theme.text
                energy: root.shown && win.p > 0.6 ? (root.ids[root.sel] === root.suggested ? 0.65 : 0.4) : 0
                speed: Math.abs(openness.velocity) * win.panelW * 0.6
                fade: Math.max(0, Math.min(1, (win.out - 6) / 60))
                lampOn: root.shown
                lampAt: Qt.point(shape.edge, win.bodyY - y + win.pad + ringY.value - scroll.value + win.thumbH / 2)
                lampReach: win.thumbH * 0.75
                lampPower: 0.8
            }
        }
    }

    IpcHandler {
        target: "wsdial"
        function toggle(): void { root.toggle() }
        function open(): void { root.begin(false) }
        function close(): void { root.hide(false, "ipc") }
        function next(): void { root.stepBy(1) }
        function prev(): void { root.stepBy(-1) }
        function go(): void { root.go(root.ids[root.sel] ?? 0, "ipc") }
        function status(): string {
            return JSON.stringify({ open: root.shown, phase: root.phase, held: root.held, alt: root.altDown,
                                    here: root.here, suggested: root.suggested, sel: root.ids[root.sel] ?? 0,
                                    ids: root.ids, progress: openness.value, settled: openness.settled });
        }
    }
}
