pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import qs
import qs.services

// The notebook itself. Hosted by bar/Bar.qml inside the Bar window (never a window of its own),
// in a layer clipped at the notch's lip, so it really comes out of the notch: the notch springs
// into a wide thin mouth (`book` mode), the closed book slides out of the lip (growing, tilting,
// its shadow deepening as it leaves the frame), lands on a spring, the notch tucks away behind
// it, the cover swings open about the spine and the title page curls over onto today's spread.
// Closing is the same chain backwards: cover shuts, the mouth opens, the book flies up into it
// and the notch gulps (Bar, on `swallowed`).
// Every stage is a Spring whose target is read off the stage before it, so any of it can be
// interrupted and reversed mid-way: there are no timelines to race.
//   emerge   0 inside the notch .. 1 hanging just out of the lip (its own beat: spat out)
//   travel   0 at the lip .. 1 landed (overshoots on the way in); starts once it is mostly out
//   cover    0 shut .. 1 lying open (clamped, so its overshoot lands as a small bounce)
//   flip     page turn 0..1 (Leaf.qml); reversing a key mid-turn sends the leaf back
// Keys (book focused): Left/Right, PageUp/PageDown = prev/next day with entries, G = today,
// Esc = close. Drag the book by its boards (the rim around the pages, or anywhere while shut).
Item {
    id: book

    // ---------------------------------------------------------------- host inputs
    property bool active: false          // Notebook.mode === "out"
    property bool hidden: false          // fullscreen on this monitor
    property bool mouthReady: false      // the notch has opened into the mouth
    property real lipY: Theme.frame + 10 // bottom of the mouth
    property real screenW: 1920
    property real screenH: 1080
    signal swallowed()

    // ---------------------------------------------------------------- geometry
    readonly property real k: Math.min(1, screenH * 0.56 / NotebookStore.pageH)
    readonly property real pw: Math.round(NotebookStore.pageW * k)
    readonly property real ph: Math.round(NotebookStore.pageH * k)
    readonly property real rim: 14
    readonly property real bw: 2 * pw + 2 * rim
    readonly property real bh: ph + 2 * rim
    readonly property real half: bw / 2
    // the mouth must be wider than the book as it passes the lip
    readonly property real passW: half * s0

    readonly property color boardColor: Qt.rgba(WallPalette.base.r * 0.55 + 0.018,
                                                WallPalette.base.g * 0.55 + 0.016,
                                                WallPalette.base.b * 0.55 + 0.016, 1)

    // ---------------------------------------------------------------- choreography
    property bool launched: false        // mouth was open: leave the notch
    property bool emerged: false         // past the lip: the notch can tuck away
    property bool landed: false          // settled on the landing spot: the cover may open
    property bool thudded: false
    property bool introDone: false       // the title page has curled over
    property bool gone: false            // swallowed back into the notch
    property string shownDay: ""         // spread showing; "" = the title page

    readonly property real travelTarget: active ? (launched && emerge.value > 0.8 ? 1 : 0)
        : ((coverP < 0.03 && !flipping && (mouthReady || !landed)) ? 0 : (landed ? 1 : 0))
    // out of the lip first (slower, its own visible step), then the drop to the landing spot;
    // going back it is the same two steps reversed: up to the lip, then sucked in
    readonly property real emergeTarget: active ? (launched ? 1 : 0) : (travelTarget === 0 && travel.value < 0.08 ? 0 : 1)
    Spring {
        id: emerge
        target: book.emergeTarget
        omega: 7.2; damping: 0.82; kick: 0.22
        retract: true; closeOmega: 15; closeDamping: 1; closeKick: 0.7
    }
    Spring {
        id: travel
        target: book.travelTarget
        omega: 9.5; damping: 0.6; kick: 0.35
        retract: true; closeOmega: 13; closeDamping: 1; closeKick: 0.7
    }
    readonly property real tp: Math.max(0, Math.min(1, travel.value))
    // the Bar only grows its window screen-tall once the book is leaving the notch (or out), so
    // the resize does not hold back the first frames of the mouth opening
    readonly property bool needsRoom: launched || emerge.value > 0.0005 || travel.value > 0.0005

    readonly property bool coverWanted: (active && landed) || flipping
    Spring { id: cover; target: book.coverWanted ? 1 : 0; omega: 8; damping: 0.58; kick: 0.25 }
    readonly property real coverP: Math.max(0, Math.min(1, cover.value))
    // silent while hidden under a fullscreen app (the choreography still runs, unseen)
    // Every beat fires on the state event it belongs to (never a guessed timer). Opening beats are in
    // group "nbopen", closing ones in "nbclose": reversing cuts the other group's tails so a stale
    // beat (the landing of a launch that was turned around) never plays on top of the new one.
    //   open : Bar mouth (nb_mouth) > launched: nb_slide > travel hits 1: nb_land > notch settled
    //          into its tuck: nb_seat (Bar -> seatNotch) > coverWanted: nb_cover_open > title page
    //          turn: nb_page_first > then nb_flip / nb_flipb / nb_bump per turn
    //   close: cover fully shut: nb_close_shut > travel lifts off: nb_close_fly > swallowed:
    //          nb_swallow (Bar)
    function bsfx(base, variants, vol) {
        if (hidden) return;
        Sfx.nb(base, variants, { group: active ? "nbopen" : "nbclose", vol: vol ?? 0.8 });
    }
    // the emerge spring is past the lip (Bar skips the mouth beat when reopening from there)
    readonly property bool pastLip: emerge.value > 0.5
    property bool seatPending: false
    function seatNotch() {
        if (!seatPending || !active) return;
        seatPending = false;
        bsfx("nb_seat", 1, 0.8);
    }
    onCoverWantedChanged: if (coverWanted && active) bsfx("nb_cover_open", 1, 0.8)
    // book lifts off the landing spot on its way back up to the notch
    onTravelTargetChanged: if (!active && travelTarget === 0 && travel.value > 0.5) bsfx("nb_close_fly", 1, 0.8)
    onLaunchedChanged: if (launched && active && emerge.value < 0.5) bsfx("nb_slide", 3, 0.8)
    property bool shutHeard: true
    onCoverPChanged: {
        if (coverP > 0.2) shutHeard = false;
        if (!shutHeard && coverP <= 0 && !coverWanted) { shutHeard = true; bsfx("nb_close_shut", 1, 0.9); ribbon.swing.velocity += 70; }
        if (active && landed && !introDone && !flipping && coverP > 0.985 && !introTimer.running) introTimer.restart();
    }
    Timer { id: introTimer; interval: 90; onTriggered: if (book.canTurn && !book.introDone && !book.flipping) book.startTurn(1, Notebook.today, false) }

    // the notch is a mouth while the book is in it or about to be
    readonly property bool wantMouth: !gone && (active ? !emerged : (coverP < 0.4 || travel.value < 0.999 || !landed))

    Connections {
        target: travel
        function onValueChanged() { book.tick() }
        function onSettledChanged() { book.checkGone() }
    }
    Connections {
        target: emerge
        function onSettledChanged() { book.checkGone() }
    }
    function tick() {
        const v = travel.value;
        if (active && v > 0.3) { if (!emerged) seatPending = true; emerged = true; }
        // already out of the notch (reopened before it got back in): no mouth needed to leave it
        if (active && !launched && emerge.value > 0.5) launched = true;
        if (v < 0.9) { landed = false; thudded = false; }
        if (active && !thudded && v >= 1) {
            thudded = true;
            bsfx("nb_land", 1, 1.0);
            ribbon.swing.velocity += 140;
        }
        if (active && !landed && Math.abs(v - 1) < 0.025 && Math.abs(travel.velocity) < 0.35) landed = true;
    }
    function checkGone() {
        if (!active && !gone && travel.settled && travel.value <= 0.001 && emerge.settled && emerge.value <= 0.001) {
            gone = true; swallowed();
        }
    }
    // Reopened while still out (e.g. close mid page turn, then open again): the book is already
    // past the lip, so it is launched at once. Waiting for the mouth here was the stuck-invisible
    // bug: `emerged` re-armed on the next frame, the mouth never opened, `launched` never came, and
    // the book sank back into the notch with the window screen-tall and the keyboard grabbed.
    onActiveChanged: {
        if (active) {
            Sfx.stop("nbclose");
            if (mouthReady || emerge.value > 0.5) launched = true;
            grab = !pagesLive;
        } else { Sfx.stop("nbopen"); seatPending = false; launched = false; emerged = false; grab = false; }
        tick();
        checkGone();
    }
    onMouthReadyChanged: if (active && mouthReady) launched = true
    Component.onCompleted: {
        Notebook.currentDay = Notebook.today;   // a fresh book always opens on today
        if (active && mouthReady) launched = true;
        grab = active;
        // (built asynchronously: it can arrive after a close already came in)
        Qt.callLater(checkGone);
    }

    // ---------------------------------------------------------------- page turns
    property bool flipping: false
    property bool leafHold: false        // the leaf stays a beat after a turn so pages swap under it
    property bool bump: false            // nothing that way: the corner lifts and falls back
    property int fdir: 1
    property string fromDay: ""
    property string toDay: ""
    property string queued: ""
    readonly property bool canTurn: active && landed && coverP > 0.985
    Spring { id: flip; target: 0; omega: 8.2; damping: 0.9; kick: 0.45 }

    function startTurn(d, day, isBump) {
        flip.value = 0; flip.velocity = 0; flip.target = 0;
        fdir = d; fromDay = shownDay; toDay = day; bump = isBump;
        leafHold = false;
        flipping = true;
        flip.target = isBump ? 0.11 : 1;
        if (isBump) { bumpTimer.restart(); bsfx("nb_bump", 1, 0.8); }
        else {
            if (!introDone) bsfx("nb_page_first", 1, 0.85);
            else bsfx(d > 0 ? "nb_flip" : "nb_flipb", 3, 0.8);
            ribbon.swing.velocity += -d * 80;
        }
    }
    Timer { id: bumpTimer; interval: 120; onTriggered: flip.target = 0 }
    function endTurn() {
        if (bump && bumpTimer.running) return;
        if (!bump && flip.value >= 0.5) {
            shownDay = toDay;
            if (toDay !== "") Notebook.currentDay = toDay;
            if (!introDone) bsfx("nb_ribbon", 1, 0.7);
            introDone = true;
            ribbon.swing.velocity += fdir * 50;
        }
        flipping = false;
        leafHold = true;
        holdTimer.restart();
    }
    Connections {
        target: flip
        function onSettledChanged() { if (flip.settled && book.flipping) book.endTurn() }
    }
    Timer {
        id: holdTimer
        interval: 70
        onTriggered: {
            book.leafHold = false;
            if (book.queued !== "") { const w = book.queued; book.queued = ""; book.nav(w); }
        }
    }
    function nav(what) {
        if (!canTurn || !introDone) return;
        if (flipping) {
            if (bump) return;
            const d = what === "next" ? 1 : what === "prev" ? -1 : 0;
            if (d === -fdir && flip.target === 1) { flip.target = 0; queued = ""; return; }
            if (d === fdir && flip.target === 0) { flip.target = 1; queued = ""; return; }
            queued = what;
            return;
        }
        let day = "", d = 1;
        if (what === "next") { day = NotebookStore.nextDay(shownDay); d = 1; }
        else if (what === "prev") { day = NotebookStore.prevDay(shownDay); d = -1; }
        else {
            day = Notebook.today;
            if (day === shownDay) { ribbon.swing.velocity += 120; return; }
            d = day > shownDay ? 1 : -1;
        }
        if (day === "") startTurn(d, shownDay, true);
        else startTurn(d, day, false);
    }
    Connections {
        target: Notebook
        function onNavRequested(what) { book.nav(what) }
    }

    // which day lies where right now
    readonly property string rightDay: flipping ? (fdir > 0 ? toDay : fromDay) : shownDay
    readonly property string leftDay: flipping ? (fdir > 0 ? fromDay : toDay) : shownDay
    readonly property bool pagesLive: canTurn && introDone && !flipping && !leafHold
    // keyboard: grabbed while the book comes out (on-demand focus is only granted on a click),
    // then handed over to on-demand once the spread is live, so it keeps focus until you click away.
    // The Bar only honours the grab while the book can actually be seen; and if the intro somehow
    // never goes live, the grab lets go by itself: an invisible layer must never hold the keyboard.
    property bool grab: false
    readonly property bool keyGrab: grab && active && !hidden && !gone && (emerge.value > 0.05 || wantMouth)
    Timer { running: book.grab; interval: 6000; onTriggered: book.grab = false }
    onPagesLiveChanged: if (pagesLive) { grab = false; focusPage(); }
    // the page that takes the tool keys: the half you last used, the right one to begin with
    readonly property Item keyCanvas: !pagesLive ? null
        : (NotebookStore.lastHalf === "left" ? leftPage.canvas : rightPage.canvas)
    function focusPage() { if (keyCanvas && !keyCanvas.activeFocus && !NotebookStore.editing) keyCanvas.forceActiveFocus(); }

    // ---------------------------------------------------------------- placement
    readonly property real s0: 0.8                       // scale while inside the notch
    readonly property real cxL: screenW / 2 + Notebook.dragX
    readonly property real cyL: screenH / 2 + Notebook.dragY
    readonly property real cx0: screenW / 2
    // just above the lip, ribbon tail included: hidden by the clip
    readonly property real cy0: lipY - (bh / 2 + ribbon.tailLength) * s0 - 2
    // hanging just out of the lip (its top a few px under it): where `emerge` brings it
    readonly property real cyE: lipY + (bh / 2) * s0 + 8
    readonly property real cx: cx0 + (cxL - cx0) * travel.value
    readonly property real cy: cy0 + (cyE - cy0) * emerge.value + (cyL - cyE) * travel.value
    readonly property real sc: s0 + (1 - s0) * tp
    // the visual centre inside the body: the closed book is the right half; opening slides it
    // over so the open spread ends up centred where the closed book was
    readonly property real anchorX: bw * (0.75 - 0.25 * coverP)
    // tipping as it flies: pulled out of the notch top-first, settling as it lands
    // (positive = top edge recedes into the screen, as if still hooked in the slot behind the notch)
    readonly property real tiltX: Math.max(-16, Math.min(16, (travel.velocity + emerge.velocity * 0.6) * 4)) * (1 - coverP)
    Spring { id: tiltZ; target: 0; omega: 9; damping: 0.45; kick: 0 }

    // input region for the Bar's mask (window coords): the open book + the tool pill under it
    readonly property bool takesInput: active && landed && !hidden
    readonly property real pillGap: 12
    readonly property rect inputRect: Qt.rect(cxL - bw / 2 - 6, cyL - bh / 2 - 6, bw + 12, bh + 12 + pillGap + 50 + 6)

    // a shot / paste just landed on the spread in view: the book gives a small bump so you notice
    Connections {
        target: NotebookStore
        function onImageAdded(day, thumbPath) {
            if (book.pagesLive && (day === book.shownDay)) {
                tiltZ.velocity += 26; ribbon.swing.velocity += 90;
                if (!book.hidden) Sfx.nb("nb_thump", 2, { vol: 0.9, gap: 150 });
            }
        }
    }

    // ---------------------------------------------------------------- keys
    // The live page normally holds the focus (focusPage) and passes what it does not use up to
    // here; anything that still arrives here first goes to the page's tools (P H E T A V, 1-5,
    // [ ], Delete, Ctrl+Z / Ctrl+Shift+Z, Ctrl+V), so they work without clicking a page first.
    focus: true
    Keys.onPressed: e => {
        const k = e.key;
        if (!(e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            if (k === Qt.Key_Left || k === Qt.Key_PageUp) { book.nav("prev"); e.accepted = true; return; }
            if (k === Qt.Key_Right || k === Qt.Key_PageDown) { book.nav("next"); e.accepted = true; return; }
            if (k === Qt.Key_G) { book.nav("today"); e.accepted = true; return; }
        }
        if (book.keyCanvas && !book.keyCanvas.activeFocus) {
            book.keyCanvas.handleKey(e);
            if (e.accepted) { book.focusPage(); return; }
        }
        if (k === Qt.Key_Escape && !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            Notebook.close(); e.accepted = true;
        }
    }

    // ---------------------------------------------------------------- the book
    Item {
        id: body
        x: book.cx - book.anchorX
        y: book.cy - book.bh / 2
        width: book.bw
        height: book.bh
        visible: !book.hidden
        transform: [
            Rotation {
                origin.x: book.anchorX; origin.y: book.bh / 2
                axis { x: 1; y: 0; z: 0 }
                angle: book.tiltX
                distanceToPlane: 2600
            },
            Rotation {
                origin.x: book.anchorX; origin.y: book.bh / 2
                angle: Math.max(-6, Math.min(6, tiltZ.value))
            },
            Scale {
                origin.x: book.anchorX; origin.y: book.bh / 2
                xScale: book.sc; yScale: book.sc
            }
        ]

        // footprint the shadows follow: the right half while shut, both halves once open
        readonly property real coverAng: book.coverP * Math.PI
        readonly property real footX: book.half - book.half * Math.max(0, -Math.cos(coverAng))

        // depth: a wide soft shadow that grows as the book leaves the frame, plus a contact one (hardware GL only)
        Loader {
            anchors.fill: parent
            active: GraphicsInfo.api !== GraphicsInfo.Software
            sourceComponent: Item {
                anchors.fill: parent
                RectangularShadow {
                    x: body.footX; width: book.bw - body.footX; height: book.bh
                    radius: 12
                    offset: Qt.vector2d(0, 6 + 26 * book.tp)
                    blur: 12 + 46 * book.tp
                    spread: 2
                    color: Qt.rgba(0, 0, 0, 0.30 + 0.42 * book.tp)
                }
                RectangularShadow {
                    x: body.footX; width: book.bw - body.footX; height: book.bh
                    radius: 12
                    offset: Qt.vector2d(0, 2)
                    blur: 7
                    color: Qt.rgba(0, 0, 0, 0.55 * book.tp)
                }
            }
        }

        // drag by the boards: the rim around the pages, or the whole book while it is shut
        MouseArea {
            id: dragArea
            anchors.fill: parent
            enabled: book.active && book.landed
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            containmentMask: Item {
                function contains(pt) {
                    if (pt.x < body.footX || pt.x > book.bw || pt.y < 0 || pt.y > book.bh) return false;
                    if (book.coverP < 0.5) return true;
                    return !(pt.x > book.rim && pt.x < book.bw - book.rim && pt.y > book.rim && pt.y < book.bh - book.rim);
                }
            }
            property point start
            property real sx: 0
            property real sy: 0
            property real lastX: 0
            onPressed: m => {
                const p = mapToItem(book, m.x, m.y);
                start = Qt.point(p.x, p.y);
                lastX = p.x;
                sx = Notebook.dragX; sy = Notebook.dragY;
            }
            onPositionChanged: m => {
                if (!pressed) return;
                const p = mapToItem(book, m.x, m.y);
                const mx = book.screenW / 2 - book.bw / 2 + 40, my = book.screenH / 2 - 120;
                Notebook.dragX = Math.max(-mx, Math.min(mx, sx + p.x - start.x));
                Notebook.dragY = Math.max(-my, Math.min(my, sy + p.y - start.y));
                const dx = p.x - lastX;
                lastX = p.x;
                tiltZ.velocity += dx * 0.9;
                ribbon.swing.velocity -= dx * 2.6;
            }
        }

        // back board (under the right half)
        Board {
            x: book.half; width: book.half; height: book.bh
            base: book.boardColor
            spineSide: -1
            radius: 12
            seed: 2.0
        }

        PageStack {
            x: book.half; y: book.rim
            width: book.pw; height: book.ph
            side: 1
            count: book.shownDay === "" ? Notebook.days.length : Notebook.after
        }
        Page {
            id: rightPage
            x: book.half; y: book.rim
            width: book.pw; height: book.ph
            day: book.rightDay
            half: "right"
            kind: book.rightDay === "" ? "title" : "day"
            interactive: book.pagesLive && !book.hidden
            visible: book.coverP > 0.001
        }
        // the lifted cover's shadow across the right page
        Rectangle {
            x: book.half; y: book.rim
            width: book.pw; height: book.ph
            opacity: 0.6 * Math.max(0, Math.sin(body.coverAng)) * Math.min(1, 2.2 * (1 - book.coverP))
            visible: opacity > 0.01
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.85) }
                GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.25) }
            }
        }

        // ribbon: lies down today's right page in its outer margin (the dot grid has faded there, so
        // it never covers writing); on any other day just its tail shows, out of the block on
        // today's side
        Spring { id: ribbonOn; target: book.rightDay === Notebook.today && !book.flipping ? 1 : 0; omega: 14; damping: 1; kick: 0.3 }
        Spring {
            id: ribbonX
            target: Notebook.today >= (book.shownDay === "" ? Notebook.today : book.shownDay)
                    ? book.half + book.pw - 26 * book.k - ribbon.width : book.rim + 26 * book.k
            omega: 10; damping: 0.8; kick: 0.2
        }
        Ribbon {
            id: ribbon
            x: ribbonX.value
            bodyTop: book.rim - 4
            bodyBottom: book.bh
            bodyOpacity: ribbonOn.value * Math.min(1, book.coverP * 3)
        }

        // the front cover: shut over the right half, swings about the spine to become the left board
        Item {
            id: lid
            x: book.half; width: book.half; height: book.bh
            readonly property real ang: 180 * book.coverP
            transform: Rotation {
                origin.x: 0; origin.y: book.bh / 2
                axis { x: 0; y: 1; z: 0 }
                angle: -lid.ang
                distanceToPlane: 3400   // a viewer at arm's length: the free edge swells ~20%, not 2x
            }

            // outside: cloth, a debossed title, lit from the mouth while it is still near it
            Item {
                anchors.fill: parent
                visible: lid.ang < 90
                Board {
                    anchors.fill: parent
                    base: Qt.lighter(book.boardColor, 1.12)
                    spineSide: -1
                    radius: 12
                    seed: 5.0
                }
                Column {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: 10
                    y: parent.height * 0.36
                    spacing: 12
                    Item {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: title.implicitWidth; height: title.implicitHeight
                        // debossed: the letters sit darker, their lower lip catches light
                        Text {
                            y: 1
                            text: title.text; font: title.font
                            color: Qt.rgba(1, 1, 1, 0.07)
                        }
                        Text {
                            id: title
                            text: "NOTEBOOK"
                            color: Qt.darker(book.boardColor, 1.9)
                            font { family: Theme.font; pixelSize: 15; weight: Font.DemiBold; letterSpacing: 7 }
                        }
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 5; height: 5; radius: 2.5
                        color: WallPalette.a
                        opacity: 0.85
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    radius: 12
                    opacity: Math.pow(1 - book.tp, 1.6)
                    visible: opacity > 0.01
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.rgba(WallPalette.a.r, WallPalette.a.g, WallPalette.a.b, 0.34) }
                        GradientStop { position: 0.5; color: Qt.rgba(WallPalette.a.r, WallPalette.a.g, WallPalette.a.b, 0) }
                    }
                }
            }

            // inside, seen once it passes 90 degrees: mirrored so it reads as the left board,
            // carrying the endpaper, the left page block and the left page
            Item {
                id: inner
                anchors.fill: parent
                visible: lid.ang >= 90
                transform: Scale { origin.x: inner.width / 2; xScale: -1 }
                Board {
                    anchors.fill: parent
                    base: book.boardColor
                    spineSide: 1
                    radius: 12
                    sheen: 0.7
                    seed: 8.0
                }
                Paper {
                    x: 7; y: 7
                    width: parent.width - 7; height: parent.height - 14
                    gutter: 1
                    paper: Qt.tint(Theme.bookPaper, Qt.rgba(book.boardColor.r, book.boardColor.g, book.boardColor.b, 0.55))
                    dotColor: Qt.rgba(WallPalette.a.r, WallPalette.a.g, WallPalette.a.b, 0.16)
                    grid: 11
                    dotR: 0.9
                    seed: 4.4
                }
                PageStack {
                    x: book.rim; y: book.rim
                    width: book.pw; height: book.ph
                    side: -1
                    count: book.shownDay === "" ? 0 : Notebook.before
                    visible: book.leftDay !== "" || book.introDone
                }
                Page {
                    id: leftPage
                    x: book.rim; y: book.rim
                    width: book.pw; height: book.ph
                    day: book.leftDay
                    half: "left"
                    kind: "day"
                    interactive: book.pagesLive && !book.hidden
                    visible: book.leftDay !== ""
                }
            }
        }

        // the turning leaf, only while a page is turning
        Loader {
            x: book.rim; y: book.rim
            active: book.flipping || book.leafHold
            sourceComponent: Leaf {
                p: flip.value
                dir: book.fdir
                pw: book.pw; ph: book.ph
                frontDay: book.fromDay
                frontHalf: book.fdir > 0 ? "right" : "left"
                frontKind: book.fromDay === "" ? "title" : "day"
                backDay: book.toDay
                backHalf: book.fdir > 0 ? "left" : "right"
                backKind: book.toDay === "" ? "title" : "day"
            }
        }

        // tools: slide out from under the bottom board, centred on the gutter, while the spread is
        // open; they sit just below the book so they never cover the bottom of a page
        Spring { id: toolsOn; target: book.active && book.introDone && book.coverP > 0.9 ? 1 : 0; omega: 15; damping: 0.8; kick: 0.3 }
        Item {
            // clipped at the board's bottom edge: the pill comes out from under it
            y: book.bh
            width: book.bw
            height: book.pillGap + 60
            clip: true
            visible: toolsOn.value > 0.01
            Loader {
                active: toolsOn.value > 0.01
                x: book.half - width / 2
                y: book.pillGap - (1 - toolsOn.value) * (height + book.pillGap)
                opacity: Math.min(1, toolsOn.value * 1.4)
                sourceComponent: ToolPill { quiet: book.hidden }
            }
        }
    }
}
