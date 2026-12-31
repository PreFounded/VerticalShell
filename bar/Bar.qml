pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import "notch.js" as Notch

// The top bar, dynamic-island style. Tucked away it's a small black sliver hiding in the top
// edge (a few px peek out). Touch the edge above it (or hold Super, or switch workspace) and it
// grows out of the frame, symmetric about the centre, on a critically damped spring; the content
// rides down with the edge and fades in over the second half. Closing is the same motion reversed.
//   Super+J                      pin / unpin
//   qs -c verticalshell ipc call bar togglePin | pin | unpin | peek | osd true|false | dnd | status
Scope {
    id: bar


    readonly property var primaryScreen: (Config.monitors.primary !== ""
        ? Quickshell.screens.find(s => s.name === Config.monitors.primary && s.width >= s.height)
        : null) ?? Quickshell.screens.find(s => s.width >= s.height) ?? null

    property string launcherScreen: ""
    property var mainNotch: null         // the main screen's notch, for `ipc call notch state`
    readonly property bool launcherBlocked: Capture.active || DayPlan.gateMode !== "none"
    onLauncherBlockedChanged: if (launcherBlocked && Launcher.open) Launcher.hide()

    Connections {
        target: Launcher
        function onOpenChanged() {
            if (!Launcher.open) return;
            if (bar.launcherBlocked) { Launcher.hide(); return; }
            if (TodoDrop.open) TodoDrop.hide();
            if (Chrono.open) Chrono.hide();
            if (MusicShelf.open) MusicShelf.hide();
            const screens = Quickshell.screens.filter(screen => screen.width >= screen.height);
            const screen = screens.find(screen => screen.name === Hyprland.focusedMonitor?.name) ?? screens[0];
            bar.launcherScreen = screen ? screen.name : "";
        }
    }

    Connections {
        target: Chrono
        function onOpenChanged() {
            if (!Chrono.open) return;
            if (TodoDrop.open) TodoDrop.hide();
            if (Launcher.open) Launcher.hide();
            if (MusicShelf.open) MusicShelf.hide();
        }
    }

    Connections {
        target: MusicShelf
        function onOpenChanged() {
            if (!MusicShelf.open) return;
            if (bar.launcherBlocked) { MusicShelf.hide(); return; }
            if (TodoDrop.open) TodoDrop.hide();
            if (Chrono.open) Chrono.hide();
            if (Launcher.open) Launcher.hide();
        }
    }

    Connections {
        target: TodoDrop
        function onOpenChanged() {
            if (TodoDrop.open && Chrono.open) Chrono.hide();
            if (TodoDrop.open && MusicShelf.open) MusicShelf.hide();
        }
    }

    Connections {
        target: Quickshell
        function onScreensChanged() {
            if (bar.launcherScreen !== "" && !Quickshell.screens.some(screen => screen.name === bar.launcherScreen))
                bar.launcherScreen = "";
        }
    }

    Variants {
        model: Quickshell.screens.filter(s => s.width >= s.height)

        PanelWindow {
            id: win
            required property ShellScreen modelData
            screen: modelData

            readonly property HyprlandMonitor hyprMonitor: Hyprland.monitorFor(screen)
            readonly property bool fullscreenActive: hyprMonitor?.activeWorkspace?.hasFullscreen ?? false
            readonly property bool isMain: screen === bar.primaryScreen

            // ------------------------------------------------------------ state
            readonly property bool isLauncherHost: bar.launcherScreen !== "" ? (bar.launcherScreen === screen?.name) : isMain
            readonly property bool hovered: !launcherHost.launcherAlive && hoverArea.containsMouse
            readonly property bool forced: !launcherHost.launcherAlive && !hoverArea.chronoAlive && !hoverArea.shelfAlive && !chronoCooldown.running && (triggers.superShow || triggers.peeking || BarState.pinned || BarState.holds > 0)
            readonly property bool wantShow: hovered || forced
            property bool open: false
            readonly property bool shown: open
            Component.onCompleted: if (isMain) bar.mainNotch = hoverArea
            onIsMainChanged: if (isMain) bar.mainNotch = hoverArea

            readonly property string todoMode: !isMain ? "" : TodoDrop.mode === "card" ? "todo" : TodoDrop.mode === "pill" ? "todoPill" : ""
            readonly property string chronoMode: !isMain ? "" : Chrono.open ? "chrono" : ""
            readonly property string shelfMode: isMain && MusicShelf.open ? "shelf" : ""

            readonly property string mode: bookHost.bookMouth ? "book"
                : launcherHost.launcherMouth ? "launcher"
                : todoMode !== "" ? todoMode
                : chronoMode !== "" ? chronoMode
                : shelfMode !== "" ? shelfMode : open ? "open" : (events.swell ? "swell" : "tucked")
            onTodoModeChanged: if (todoMode === "todo" && todoHostLoader.item) todoHostLoader.item.focusField()
            onChronoModeChanged: if (chronoMode === "chrono" && chronoHostLoader.item) chronoHostLoader.item.focusField()

            NotchTriggers {
                id: triggers
                hyprMonitor: win.hyprMonitor
                fullscreenActive: win.fullscreenActive
                suppressed: launcherHost.launcherAlive || Launcher.open || Chrono.open || hoverArea.chronoAlive || hoverArea.shelfAlive || chronoCooldown.running
            }
            Connections {
                target: launcherHost
                function onLauncherAliveChanged() {
                    if (launcherHost.launcherAlive) {
                        revealTimer.stop();
                        hideTimer.stop();
                        win.open = false;
                    } else {
                        win.update(140);
                    }
                }
            }
            Timer { id: chronoCooldown; interval: 380 }
            Connections {
                target: Chrono
                function onOpenChanged() {
                    revealTimer.stop();
                    hideTimer.stop();
                    win.open = false;
                    if (!Chrono.open) chronoCooldown.restart();
                    else chronoCooldown.stop();
                }
            }

            Connections {
                target: MusicShelf
                enabled: win.isMain
                function onOpenChanged() {
                    revealTimer.stop();
                    hideTimer.stop();
                    win.open = false;
                    if (!MusicShelf.open) chronoCooldown.restart();
                    else chronoCooldown.stop();
                }
            }
            NotchEvents {
                id: events
                isMain: win.isMain
                fullscreenActive: win.fullscreenActive
                bookActive: bookHost.bookActive
            }

            // one decision point; hover leaves get a grace period, forced releases close promptly
            function update(leaveDelay) {
                if (hovered || forced) {
                    hideTimer.stop();
                    if (open) return;
                    if (forced) { revealTimer.stop(); open = true; }
                    else if (events.swell && (events.activity === "chrono" || events.activity === "chronoRinging")) {
                        revealTimer.stop();
                    } else if (!revealTimer.running) {
                        // on a live-activity pill, dwell before opening so the pill can be clicked
                        revealTimer.interval = events.swell ? 650 : Theme.revealDelay;
                        revealTimer.restart();
                    }
                } else {
                    revealTimer.stop();
                    if (!open) return;
                    hideTimer.interval = leaveDelay;
                    hideTimer.restart();
                }
            }
            onHoveredChanged: update(Theme.hideDelay)
            onForcedChanged: update(140)
            Timer {
                id: revealTimer
                interval: Theme.revealDelay
                onTriggered: if (win.wantShow && (win.forced || !(events.swell && (events.activity === "chrono" || events.activity === "chronoRinging")))) win.open = true
            }
            Timer { id: hideTimer; interval: Theme.hideDelay; onTriggered: if (!win.wantShow) win.open = false }

            // ------------------------------------------------------------ window & input mask
            WlrLayershell.namespace: "quickshell:verticalshell"
            // over a game the shelf has to rise above the fullscreen window
            WlrLayershell.layer: fullscreenActive && (shelfMode !== "" || hoverArea.shelfAlive) ? WlrLayer.Overlay : WlrLayer.Top
            WlrLayershell.keyboardFocus: (todoMode === "todo" || chronoMode === "chrono" || shelfMode !== "" || (isMain && MusicShelf.handover)) ? WlrKeyboardFocus.Exclusive
                : WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0
            color: "transparent"
            anchors { top: true }
            implicitWidth: Math.min(screen.width, 1024)
            implicitHeight: win.isMain ? Math.max(Theme.barHeight + 16, Theme.frame + 162 + 30)
                : Theme.barHeight + 16

            mask: Region {
                item: inputZone
                Region { item: pillZone }
                Region { item: todoZone }
                Region { item: chronoZone }
                Region { item: shelfZone }
            }
            Item {
                id: todoZone
                readonly property bool card: win.mode === "todo"
                readonly property bool pill: win.mode === "todoPill" && TodoDrop.phase === "fail"
                width: card ? (todoHostLoader.item?.todoW ?? 0) : pill ? (todoHostLoader.item?.todoPillW ?? 0) : 0
                height: card ? (todoHostLoader.item?.todoH ?? 0) : pill ? (todoHostLoader.item?.todoPillH ?? 0) : 0
                x: Math.round((win.width - width) / 2)
            }
            Item {
                id: chronoZone
                readonly property bool card: win.mode === "chrono"
                width: card ? (chronoHostLoader.item?.chronoW ?? 0) : 0
                height: card ? (chronoHostLoader.item?.chronoH ?? 0) : 0
                x: Math.round((win.width - width) / 2)
            }
            Item {
                id: shelfZone
                readonly property bool on: win.mode === "shelf"
                width: on ? (shelfHostLoader.item?.shelfW ?? 0) : 0
                height: on ? (shelfHostLoader.item?.shelfH ?? 0) : 0
                x: Math.round((win.width - width) / 2)
            }
            Item {
                id: inputZone
                readonly property real w: win.open ? Math.min(win.width, hoverArea.openW + 48)
                    : Math.min(win.width, Math.max(Theme.notchWidth + 120, hoverArea.tuckedW + 120))
                x: Math.round((win.width - w) / 2)
                width: w
                height: win.open ? Theme.barHeight + 8 : (win.fullscreenActive ? 0 : Theme.frame)
            }
            Item {
                id: pillZone
                readonly property bool on: win.mode === "swell" && !pillHost.quiet
                width: on ? pillHost.pillW + 16 : 0
                height: on ? pillHost.pillH + 4 : 0
                x: Math.round((win.width - width) / 2)
            }

            MouseArea {
                id: hoverArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton

                // ---------------------------------------------------------- notch geometry & springs
                readonly property real openW: Math.max(340, notchContent.contentWidth + Theme.padding * 2 + 12)
                readonly property real openH: Theme.islandHeight + Theme.frame
                readonly property real tuckedW: 2 * Math.round(Math.max(150, statusRow.implicitWidth + 2 * Theme.bottomRadius + 12) / 2)
                readonly property real tuckedH: Theme.frame + 6
                readonly property real mouthW: 2 * Math.round(Math.max(620, (bookHost.book ? bookHost.book.passW : 480) + 110) / 2)
                readonly property real mouthH: Theme.frame + (bookHost.bookReturning ? 17 : 10)
                readonly property bool mouthReady: win.mode === "book" && near(mouthW, mouthH) > 0.8
                readonly property real launchMouthW: 224
                readonly property real launchMouthH: Theme.frame + 16
                readonly property bool launcherMouthReady: win.mode === "launcher" && near(launchMouthW, launchMouthH) > 0.72

                readonly property real below: Math.max(0, island.height - Theme.frame)
                // how far the ear and the bottom corner turn (notch.js): both keep their true radius
                readonly property var bend: Notch.bend(below, Theme.earRadius, Math.min(Theme.bottomRadius, island.width / 2))

                readonly property real targetW: win.mode === "open" ? openW : win.mode === "swell" ? pillHost.pillW
                                              : win.mode === "todo" ? (todoHostLoader.item?.todoW ?? 0) : win.mode === "todoPill" ? (todoHostLoader.item?.todoPillW ?? 0)
                                              : win.mode === "chrono" ? (chronoHostLoader.item?.chronoW ?? 0)
                                              : win.mode === "shelf" ? (shelfHostLoader.item?.shelfW ?? 0)
                                              : win.mode === "book" ? mouthW
                                              : win.mode === "launcher" ? launchMouthW : tuckedW
                readonly property real targetH: win.mode === "open" ? openH : win.mode === "swell" ? pillHost.pillH
                                              : win.mode === "todo" ? (todoHostLoader.item?.todoH ?? 0) : win.mode === "todoPill" ? (todoHostLoader.item?.todoPillH ?? 0)
                                              : win.mode === "chrono" ? (chronoHostLoader.item?.chronoH ?? 0)
                                              : win.mode === "shelf" ? (shelfHostLoader.item?.shelfH ?? 0)
                                              : win.mode === "book" ? mouthH
                                              : win.mode === "launcher" ? launchMouthH : tuckedH

                // small islands are livelier than big cards, and width leads height by a hair, so the
                // notch spreads along the frame before it drops (the phone's island does the same)
                readonly property bool small: win.mode === "swell" || win.mode === "todoPill"
                Spring { id: wSpring; target: hoverArea.targetW; retract: true; epsilon: 0.35; omega: hoverArea.small ? 18.5 : Theme.springOmega; damping: hoverArea.small ? 0.68 : 0.74; closeDamping: (bookHost.gulp || launcherHost.gulp) ? 0.6 : 1 }
                Spring { id: hSpring; target: hoverArea.targetH; retract: true; epsilon: 0.35; omega: hoverArea.small ? 16 : Theme.springOmega; damping: hoverArea.small ? 0.7 : 0.74; closeDamping: (bookHost.gulp || launcherHost.gulp) ? 0.6 : 1 }

                Connections {
                    target: wSpring
                    function onValueChanged() {
                        if (bookHost.book && bookHost.book.seatPending && win.mode !== "book" && bookHost.bookActive
                            && Math.abs(wSpring.value - wSpring.target) < 6) bookHost.book.seatNotch();
                    }
                }

                readonly property real progress: Math.max(0, Math.min(1, (hSpring.value - tuckedH) / (openH - tuckedH)))
                function near(wL, hL) {
                    const dw = Math.abs(wL - tuckedW), dh = Math.abs(hL - tuckedH);
                    const ew = dw > 0.5 ? Math.abs(wSpring.value - wL) / dw : 0;
                    const eh = dh > 0.5 ? Math.abs(hSpring.value - hL) / dh : 0;
                    return Math.max(0, 1 - Math.max(ew, eh));
                }
                // small pills: height alone. Width changes with every update of the content and must
                // never dim it.
                function nearH(hL) {
                    const dh = Math.abs(hL - tuckedH);
                    return dh > 0.5 ? Math.max(0, 1 - Math.abs(hSpring.value - hL) / dh) : 0;
                }
                function ramp(p) { return Math.max(0, Math.min(1, (p - 0.35) / 0.6)) }

                property string lastNonTuckedMode: ""
                Connections {
                    target: win
                    function onModeChanged() {
                        if (win.mode !== "tucked") hoverArea.lastNonTuckedMode = win.mode;
                    }
                }
                Spring { id: fullGate; target: win.mode === "open" || (win.mode === "tucked" && hoverArea.lastNonTuckedMode === "open") ? 1 : 0; damping: 1; omega: 26; kick: 0.5 }
                Spring { id: pillGate; target: win.mode === "swell" || (win.mode === "tucked" && hoverArea.lastNonTuckedMode === "swell") ? 1 : 0; damping: 1; omega: 24; kick: 0.5 }
                Spring { id: todoGate; target: win.mode === "todo" || (win.mode === "tucked" && hoverArea.lastNonTuckedMode === "todo") ? 1 : 0; damping: 1; omega: 24; kick: 0.5 }
                Spring { id: todoPillGate; target: win.mode === "todoPill" || (win.mode === "tucked" && hoverArea.lastNonTuckedMode === "todoPill") ? 1 : 0; damping: 1; omega: 24; kick: 0.5 }
                Spring { id: chronoGate; target: win.mode === "chrono" ? 1 : 0; retract: true; damping: 1; omega: 24; closeDamping: 1; closeOmega: 42; kick: 0.4 }
                property bool chronoRetracting: false
                readonly property bool chronoAlive: win.chronoMode !== "" || chronoRetracting || chronoGate.value > 0.01
                Connections {
                    target: win
                    function onChronoModeChanged() {
                        if (win.chronoMode === "chrono") hoverArea.chronoRetracting = true;
                        else if (hSpring.value <= Theme.barHeight + 2 && chronoGate.value <= 0.01) hoverArea.chronoRetracting = false;
                    }
                }
                Connections {
                    target: hSpring
                    function onValueChanged() {
                        if (hoverArea.chronoRetracting && win.chronoMode === "" && hSpring.value <= Theme.barHeight + 2 && chronoGate.value <= 0.01)
                            hoverArea.chronoRetracting = false;
                    }
                }
                Connections {
                    target: chronoGate
                    function onValueChanged() {
                        if (hoverArea.chronoRetracting && win.chronoMode === "" && hSpring.value <= Theme.barHeight + 2 && chronoGate.value <= 0.01)
                            hoverArea.chronoRetracting = false;
                    }
                }
                Spring { id: shelfGate; target: win.mode === "shelf" ? 1 : 0; retract: true; damping: 1; omega: 24; closeDamping: 1; closeOmega: 42; kick: 0.4 }
                // kept a little longer than its words: a picked cover is still on its way to the pill
                readonly property bool shelfAlive: win.shelfMode !== "" || shelfGate.value > 0.01 || shelfLinger.running
                Timer { id: shelfLinger; interval: 700 / Math.max(0.05, Theme.motionTimeScale) }
                Connections { target: win; function onShelfModeChanged() { if (win.shelfMode === "") shelfLinger.restart(); } }
                Spring { id: bookGate; target: win.mode === "book" ? 1 : 0; damping: 1; omega: 14; kick: 0.4 }
                Spring { id: launcherGate; target: win.mode === "launcher" ? 1 : 0; damping: 1; omega: 16; kick: 0.35 }

                readonly property real fullReveal: ramp(near(openW, openH)) * fullGate.value
                readonly property real pillReveal: Math.min(1, Math.max(0, (nearH(pillHost.pillH) - 0.2) / 0.7)) * pillGate.value
                readonly property real todoReveal: ramp(near(todoHostLoader.item?.todoW ?? 0, todoHostLoader.item?.todoH ?? 0)) * todoGate.value
                readonly property real todoPillReveal: ramp(near(todoHostLoader.item?.todoPillW ?? 0, todoHostLoader.item?.todoPillH ?? 0)) * todoPillGate.value
                readonly property real chronoReveal: Math.max(0, Math.min(1, (near(chronoHostLoader.item?.chronoW ?? 0, chronoHostLoader.item?.chronoH ?? 0) - 0.62) / 0.34)) * chronoGate.value
                readonly property real shelfReveal: Math.max(0, Math.min(1, (near(shelfHostLoader.item?.shelfW ?? 0, shelfHostLoader.item?.shelfH ?? 0) - 0.5) / 0.44)) * shelfGate.value
                readonly property real mouthGlow: Math.max(near(mouthW, mouthH) * bookGate.value, launcherHost.leaving ? 0 : near(launchMouthW, launchMouthH) * launcherGate.value * 0.75)

                // ---------------------------------------------------------- light on the edge
                // Pills light it in their own colour. Tucked or showing workspaces, only a live mic,
                // a dying battery or a waiting agent may leave a light on.
                readonly property var rim: win.mode === "swell" ? events.rim
                    : win.mode === "todoPill" ? Notch.dropRim(TodoDrop.phase)
                    : win.mode === "shelf" ? Notch.rim("shelf", 0.62)
                    : win.mode === "tucked" || win.mode === "open" ? Notch.ambientRim({
                        mic: Audio.micInUse,
                        batteryCritical: Status.hasBattery && Status.onBattery && Status.batLevel < 0.1,
                        claude: Agents.count > 0
                    }) : Notch.rim("text", 0)
                // the end stop of a level: the island gives a little and comes back
                Connections {
                    target: events
                    function onBump() {
                        if (win.mode !== "swell" || Theme.reducedMotion) return;
                        wSpring.velocity += 210; wSpring.settled = false;
                        hSpring.velocity -= 38; hSpring.settled = false;
                    }
                }
                function probe() {
                    return {
                        mode: win.mode, activity: events.activity, kind: events.pillKind, key: events.current.key,
                        text: String(events.current.info?.text ?? events.current.info?.title ?? ""),
                        w: Math.round(island.width), h: Math.round(island.height), reveal: +pillReveal.toFixed(3),
                        tint: rim.tint, energy: rim.energy, charge: +rim.charge.toFixed(3),
                        level: +edge.level.toFixed(3), color: String(edge.tint), lit: edge.lit,
                        settled: wSpring.settled && hSpring.settled
                    };
                }

                // A click anywhere else closes the shelf. While a layer has the keyboard exclusively,
                // Hyprland hands it every click, also those outside its window: hence sized to the screen.
                MouseArea {
                    x: -Math.round((win.screen.width - parent.width) / 2)
                    width: win.screen.width
                    height: win.screen.height
                    enabled: win.shelfMode !== ""
                    visible: enabled
                    acceptedButtons: Qt.AllButtons
                    onPressed: MusicShelf.hide()
                }

                NotchShape {
                    anchors.fill: parent
                    islandX: island.x
                    islandY: island.y
                    islandWidth: island.width
                    islandHeight: island.height
                    bend: hoverArea.bend
                    progress: hoverArea.progress
                    mouthGlow: hoverArea.mouthGlow
                }

                Item {
                    id: island
                    width: 2 * Math.round(wSpring.value / 2)
                    height: hSpring.value
                    x: (win.width - width) / 2
                    y: win.fullscreenActive && !win.open && win.todoMode === "" && win.chronoMode === "" && !hoverArea.shelfAlive ? -height - 2 : 0
                    clip: true
                    Behavior on y { Anim {} }

                    NotchContent {
                        id: notchContent
                        openW: hoverArea.openW
                        reveal: hoverArea.fullReveal
                        progress: hoverArea.progress
                    }

                    NotchPillHost {
                        id: pillHost
                        mode: win.mode
                        current: events.current
                        liveW: island.width
                        pillReveal: hoverArea.pillReveal
                        onClicked: events.pillClicked()
                    }



                    Loader {
                        id: todoHostLoader
                        anchors.fill: parent
                        active: win.isMain
                        sourceComponent: NotchTodoHost {
                            mode: win.mode
                            todoReveal: hoverArea.todoReveal
                            todoPillReveal: hoverArea.todoPillReveal
                        }
                    }

                    Loader {
                        id: chronoHostLoader
                        anchors.fill: parent
                        active: win.isMain
                        sourceComponent: NotchChronoHost {
                            mode: win.mode
                            chronoReveal: hoverArea.chronoReveal
                            alive: hoverArea.chronoAlive
                        }
                    }

                    Loader {
                        id: shelfHostLoader
                        anchors.fill: parent
                        active: win.isMain && Config.modules.music
                        sourceComponent: NotchShelfHost {
                            mode: win.mode
                            shelfReveal: hoverArea.shelfReveal
                            alive: hoverArea.shelfAlive
                            pillH: pillHost.pillH
                            pillReveal: hoverArea.pillReveal
                        }
                    }

                    NotchStatus {
                        id: statusRow
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: Theme.frame / 2 + 1 - height / 2
                        hideRec: win.mode === "swell" && events.pillKind === "rec"
                        hideClaude: win.mode === "swell" && events.pillKind === "claude"
                        hideFocus: win.mode === "swell" && events.current.key === "state:focus"
                        hideChrono: win.mode === "chrono" || (win.mode === "swell" && (events.pillKind === "chrono" || events.pillKind === "chronoRinging"))
                    }
                }

                NotchRim {
                    id: edge
                    anchors.fill: parent
                    islandX: island.x
                    islandY: island.y
                    islandWidth: island.width
                    islandHeight: island.height
                    bend: hoverArea.bend
                    tint: hoverArea.rim.tint === "wall" ? WallPalette.a
                        : hoverArea.rim.tint === "art" ? events.artTint
                        : hoverArea.rim.tint === "shelf" ? shelfHostLoader.item?.tint ?? Theme.text
                        : Theme[hoverArea.rim.tint] ?? Theme.text
                    energy: win.fullscreenActive && island.y < 0 ? 0 : hoverArea.rim.energy
                    charge: hoverArea.rim.charge
                    pulse: win.mode === "swell" ? pillHost.pulse : 1
                    speed: {
                        if ((win.fullscreenActive && island.y < 0) || launcherHost.leaving) return 0;
                        const s = Math.max(Math.abs(wSpring.velocity) * 0.5, Math.abs(hSpring.velocity) * 2);
                        return s < 40 ? 0 : s;
                    }
                    gain: Math.max(0, Math.min(1.5, Number(Config.notch.glow)))
                }

                NotchBookHost {
                    id: bookHost
                    hostScreen: win.screen
                    isMain: win.isMain
                    fullscreenActive: win.fullscreenActive
                    mouthReady: hoverArea.mouthReady
                    islandBottom: island.y + island.height
                    screenW: win.screen.width
                    screenH: win.screen.height
                }

                NotchLauncherHost {
                    id: launcherHost
                    hostScreen: win.screen
                    isHost: win.isLauncherHost
                    fullscreenActive: win.fullscreenActive
                    mouthReady: hoverArea.launcherMouthReady
                    notchX: (win.screen.width - island.width) / 2
                    notchY: island.y
                    notchW: island.width
                    notchH: island.height
                    screenW: win.screen.width
                    screenH: win.screen.height
                }
            }
        }
    }


    IpcHandler {
        target: "notch"
        // preview an activity: focus focusoff charge unplug low output micoff micon laboff labon
        // volume volumemax mute critical claude notebook media
        function demo(name: string): void { BarState.notchDemo(name) }
        function state(): string { return JSON.stringify(bar.mainNotch?.probe() ?? {}) }
    }
    IpcHandler {
        target: "bar"
        function togglePin(): void { BarState.pinned = !BarState.pinned }
        function pin(): void { BarState.pinned = true }
        function unpin(): void { BarState.pinned = false }
        function peek(): void { BarState.peekRequested() }
        function osd(on: bool): void { Status.osdEnabled = on }
        function dnd(): void { Notifs.dnd = !Notifs.dnd }
        function status(): string {
            return `rec=${Status.recording} ${Status.recText} mic=${Audio.micInUse} dnd=${Notifs.dnd} lab=${Lab.known ? (Lab.up ? "up" : "down") : "?"}`
                + ` bat=${Math.round(Status.batLevel * 100)}% onBattery=${Status.onBattery} low=${Status.batteryLow}`
                + ` claudeWaiting=${Agents.count}${Agents.latest ? " [" + Agents.latest.label + (Agents.latest.address ? " @0x" + Agents.latest.address : "") + "]" : ""} osd=${Status.osdEnabled}`;
        }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "pin"
        description: "Pin / unpin the top bar"
        onPressed: BarState.pinned = !BarState.pinned
    }
}
