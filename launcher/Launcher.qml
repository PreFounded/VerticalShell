pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services as Services

// Chrysalis-inspired liquid-detaching launcher hosted inside Bar.qml by NotchLauncherHost.qml.
// Open choreography (~480ms, deliberate & organic):
//   1. Swell (0..90ms):   top notch swells slightly with a soft wallpaper glow
//   2. Emerge (90..260ms): a narrow black bud (124x22) pushes downward out of the notch,
//                          stretching a graceful SDF liquid tether (neck-2.qsb)
//   3. Unfurl (240..480ms): tether snaps cleanly (lc_pop + notch gulp) and the capsule
//                           unfurls horizontally like butterfly wings (124 -> 540px, 22 -> 52px)
// Close choreography (~360ms, reverse):
//   1. Fold (0..140ms):    wings fold inward (540 -> 136px) and content fades out cleanly
//   2. Retract (110..350ms): folded bud glides smoothly back up into the notch, caught by
//                            the liquid tether, and tucks away seamlessly (lc_tuck + gulp)
Item {
    id: root

    // ---------------------------------------------------------------- host inputs
    required property bool active
    required property bool hidden
    required property bool mouthReady
    required property real notchX
    required property real notchY
    required property real notchW
    required property real notchH
    required property real screenW
    required property real screenH

    signal swallowed()
    signal gulpNow()

    // ---------------------------------------------------------------- layout constants
    readonly property real restY: Theme.frame + 108
    readonly property real tuckedY: Theme.frame - 22
    readonly property real budW: 124
    readonly property real fullW: 540
    readonly property real budH: 22
    readonly property real emptyH: 52

    // ---------------------------------------------------------------- lifecycle state
    // _ready prevents onActiveChanged from firing during Loader construction before Springs are ready
    property bool _ready: false
    // Stage flags for 2-phase chrysalis motion:
    //   Open:  _pushOut = true -> (at pinch) _unfurl = true
    //   Close: _unfurl = false -> (after fold starts) _pushOut = false
    property bool _pushOut: false
    property bool _unfurl: false
    property bool _wasLaunched: false
    property bool _closingLaunch: false
    property bool _swallowPending: false
    property bool _pinchedOff: false
    property bool _openingMouth: false
    property bool _syncingText: false
    property real _launchScale: 1.0
    property real _launchOpacity: 1.0

    readonly property var _results: Services.Launcher.results || []
    readonly property int _resultCount: _results.length
    readonly property int _visibleCount: Math.min(_resultCount, 7)
    readonly property string _prefix: Services.Launcher.prefix || ""
    readonly property string _prefixLabel: Services.Launcher.prefixLabel || _prefix
    readonly property string _prefixIcon: Services.Launcher.prefixIcon || "search"
    readonly property string _inlineCalc: Services.Launcher.inlineCalc || ""
    readonly property bool _hasPrefix: _prefix !== ""
    readonly property bool _hasCalc: _inlineCalc !== ""

    // ---------------------------------------------------------------- springs
    // Deliberate, organic vertical emergence (omega 9.8 -> readable ~320ms drop with soft settle)
    Spring {
        id: ySpring
        target: root._pushOut ? root.restY : root.tuckedY
        omega: 9.8
        damping: 0.78
        kick: 0.14
        retract: true
        closeOmega: 11.5
        closeDamping: 0.94
        closeKick: 0.12
        epsilon: 0.25
        onValueChanged: {
            root._checkPinchOff();
            root._checkSwallowed();
        }
        onSettledChanged: {
            if (settled) root._checkSwallowed();
        }
    }

    // Horizontal wing unfurl (only opens once the bud clears/snaps free from the notch;
    // folds inward first on close before the bud retracts into the notch)
    Spring {
        id: wSpring
        target: root._unfurl ? root.fullW : root.budW
        omega: 10.5
        damping: 0.80
        kick: 0.10
        retract: true
        closeOmega: 13.0
        closeDamping: 0.95
        closeKick: 0.14
        epsilon: 0.35
    }

    // Capsule height bloom (22px bud -> 52px search pill) synced with wing unfurl
    Spring {
        id: hSpring
        target: root._unfurl ? root.emptyH : root.budH
        omega: 11.5
        damping: 0.84
        kick: 0.10
        retract: true
        closeOmega: 13.5
        closeDamping: 0.96
        closeKick: 0.12
        epsilon: 0.2
    }

    Spring {
        id: traySpring
        target: (root._unfurl && root.active && root._visibleCount > 0)
            ? (root._visibleCount * 44 + 12)
            : 0
        omega: 20
        damping: 0.92
        kick: 0.18
        retract: true
        closeOmega: 26
        closeDamping: 1.0
        epsilon: 0.2
    }

    // ---------------------------------------------------------------- derived geometry
    readonly property real pillY: ySpring.value
    readonly property real dropProgress: Math.max(
        0,
        Math.min(1, (pillY - tuckedY) / Math.max(1, restY - tuckedY))
    )
    readonly property real unfurlProgress: Math.max(
        0,
        Math.min(1, (wSpring.value - budW) / Math.max(1, fullW - budW))
    )
    readonly property real pillW: Math.max(budW, wSpring.value)
    readonly property real pillX: Math.round((screenW - pillW) * 0.5)
    // Subtle vertical stretch while pulling against surface tension before snapping free
    readonly property real tensionStretch: (!root._unfurl && root._pushOut && gap > 0 && gap < 44)
        ? Math.sin(Math.PI * Math.min(1, gap / 44)) * 7
        : 0
    readonly property real baseH: Math.max(budH, hSpring.value) + tensionStretch
    readonly property real trayH: Math.max(0, traySpring.value)
    readonly property real pillH: baseH + trayH
    readonly property real trayT: Math.max(0, Math.min(1, trayH / 56))
    readonly property real pillRadius: Math.min(pillH * 0.5, 26 - 8 * trayT)
    // Content only fades in as the wings actually open (never squished inside the bud)
    readonly property real contentAlpha: Math.max(0, Math.min(1, (unfurlProgress - 0.35) / 0.50))

    // Distance between notch bottom and pill top
    readonly property real gap: pillY - (notchY + notchH)

    // Graceful liquid tether: swells as the narrow bud pulls out (gap -8..36) and
    // smoothly thins & snaps to 0 across gap 36..58px
    readonly property bool _neckLive: (active || _swallowPending) && !_closingLaunch && dropProgress > 0.02
    readonly property real blendK: {
        if (!_neckLive) return 0;
        if (gap < -14 || gap >= 58) return 0;
        if (gap < 8) return 36 * Math.max(0, (gap + 14) / 22);
        if (gap <= 36) return 36;
        return 36 * (1 - (gap - 36) / 22);
    }
    readonly property real neckGlowAmt: {
        if (!_neckLive || blendK <= 0.5) return 0;
        const rise = Math.max(0, Math.min(1, (gap + 6) / 22));
        const fall = Math.max(0, Math.min(1, (58 - gap) / 20));
        return rise * fall;
    }

    // ---------------------------------------------------------------- host outputs
    readonly property bool wantMouth: (_openingMouth && active)
        || (!active && !_closingLaunch && _swallowPending && gap < 62)
    readonly property bool takesInput: active && !hidden
    readonly property rect inputRect: takesInput
        ? Qt.rect(0, 0, screenW, screenH)
        : Qt.rect(0, 0, 0, 0)

    anchors.fill: parent
    visible: !hidden && (active || _swallowPending || _closingLaunch)

    // ---------------------------------------------------------------- helpers
    function _sfx(base, variants, opts) {
        if (hidden) return;
        Services.Sfx.nb(base, variants, opts);
    }

    function _syncQueryFromService() {
        const q = Services.Launcher.query || "";
        if (queryInput.text !== q) {
            _syncingText = true;
            queryInput.text = q;
            queryInput.cursorPosition = q.length;
            _syncingText = false;
        }
    }

    // text that comes from elsewhere (the music shelf hands its typing over)
    Connections {
        target: Services.Launcher
        function onQueryChanged() { if (root.active && root._pushOut) root._syncQueryFromService(); }
    }

    function _beginPushOut() {
        if (!active || _pushOut) return;
        Services.Sfx.stop("lccl");
        launchCloseAnim.stop();
        retractDelay.stop();
        _wasLaunched = false;
        _closingLaunch = false;
        _swallowPending = false;
        _pinchedOff = false;
        _launchScale = 1.0;
        _launchOpacity = 1.0;
        _openingMouth = true;
        mouthTimer.restart();

        // Beat 1: soft organic emergence whisper as the bud pushes out of the notch
        _sfx("lc_bud", 1, { group: "lcop", vol: 1.0 });

        _syncQueryFromService();
        queryInput.forceActiveFocus();
        selSpring.snap();
        _pushOut = true;
    }

    function _checkPinchOff() {
        // Beat 2: right as the liquid tether pinches off (gap >= 40), snap free & unfurl wings!
        if (active && _pushOut && !_pinchedOff && gap >= 40) {
            _pinchedOff = true;
            _openingMouth = false;
            mouthTimer.stop();
            _unfurl = true;
            _sfx("lc_pop", 1, { group: "lcop", vol: 1.0 });
            gulpNow();
        }
    }

    function _beginClose() {
        emergeFallback.stop();
        mouthTimer.stop();
        _openingMouth = false;
        if (_wasLaunched || _closingLaunch) return;

        Services.Sfx.stop("lcop");
        _swallowPending = true;
        // Stage 1 of close: fold wings inward smoothly first
        _unfurl = false;
        _sfx("lc_tuck", 1, { group: "lccl", vol: 1.0 });

        // Stage 2 of close: after 95ms of wing folding, glide the folded bud back up into the notch
        if (_pushOut) {
            retractDelay.restart();
        } else {
            Qt.callLater(root._checkSwallowed);
        }
    }

    function _checkSwallowed() {
        if (!active && _swallowPending && !_closingLaunch && !_pushOut) {
            if (ySpring.settled || ySpring.value <= Theme.frame - 16) {
                _swallowPending = false;
                ySpring.snap();
                wSpring.snap();
                hSpring.snap();
                gulpNow();
                swallowed();
            }
        }
    }

    function _finishLaunch() {
        _closingLaunch = false;
        _wasLaunched = false;
        _pushOut = false;
        _unfurl = false;
        _launchScale = 1.0;
        _launchOpacity = 1.0;
        ySpring.snap();
        wSpring.snap();
        hSpring.snap();
        swallowed();
    }

    Timer {
        id: mouthTimer
        interval: 340
        onTriggered: root._openingMouth = false
    }

    Timer {
        id: emergeFallback
        interval: 110
        onTriggered: if (root.active && !root._pushOut) root._beginPushOut()
    }

    Timer {
        id: retractDelay
        interval: 95
        onTriggered: if (!root.active && root._swallowPending) root._pushOut = false
    }

    onMouthReadyChanged: {
        if (_ready && mouthReady && active && !_pushOut) {
            emergeFallback.stop();
            _beginPushOut();
        }
    }

    ParallelAnimation {
        id: launchCloseAnim
        NumberAnimation {
            target: root
            property: "_launchScale"
            from: 1.0
            to: 0.94
            duration: Theme.reducedMotion ? 50 : 140
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "_launchOpacity"
            from: 1.0
            to: 0.0
            duration: Theme.reducedMotion ? 50 : 140
            easing.type: Easing.OutCubic
        }
        onFinished: root._finishLaunch()
    }

    Component.onCompleted: {
        // Springs start cleanly at tuckedY / budW / budH; only AFTER Component.onCompleted
        // do we allow transitions, so the very first open ALWAYS plays the full animation!
        _ready = true;
        if (active) {
            _openingMouth = true;
            mouthTimer.restart();
            queryInput.forceActiveFocus();
            // Small ~65ms swell beat lets the notch open and Wayland commit the surface cleanly
            emergeFallback.interval = 65;
            emergeFallback.restart();
        }
    }

    onActiveChanged: {
        if (!_ready) return;
        if (active) {
            retractDelay.stop();
            _beginPushOut();
        } else {
            _beginClose();
        }
    }

    Connections {
        target: Services.Launcher
        function onLaunched() {
            Services.Sfx.stop("lcop");
            Services.Sfx.stop("lccl");
            emergeFallback.stop();
            retractDelay.stop();
            root._wasLaunched = true;
            root._swallowPending = false;
            root._closingLaunch = true;
            root._sfx("lc_go", 1, { group: "lcgo", vol: 1.0 });
            launchCloseAnim.restart();
        }
        function onChipSnapped() {
            root._syncQueryFromService();
            root._sfx("lc_chip", 1, { vol: 1.0, gap: 35 });
        }
        function onSelectedIndexChanged() {
            const idx = Services.Launcher.selectedIndex;
            if (idx >= 0 && idx < root._resultCount) {
                resultsList.positionViewAtIndex(idx, ListView.Contain);
            }
        }
        function onResultsChanged() {
            if (root._resultCount === 0) {
                selSpring.snap();
            }
        }
    }

    // ---------------------------------------------------------------- backdrop dismiss
    MouseArea {
        anchors.fill: parent
        enabled: root.takesInput
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: Services.Launcher.hide()
    }

    // Clip everything below the top bezel frame so the bud genuinely emerges from inside the notch
    Item {
        id: clipStage
        x: 0
        y: Theme.frame
        width: root.width
        height: Math.max(0, root.height - Theme.frame)
        clip: true

        // ------------------------------------------------------------ liquid metaball neck
        LauncherNeck {
            id: neck
            z: 0
            screenW: root.screenW
            notchX: root.notchX
            notchY: root.notchY - Theme.frame
            notchW: root.notchW
            notchH: root.notchH
            pillX: pill.x
            pillY: pill.y
            pillW: pill.width
            pillH: pill.height
            notchRadius: Theme.bottomRadius
            pillRadius: root.pillRadius
            blendK: root.blendK
            glowAmt: root.neckGlowAmt
            glowColor: Services.WallPalette.a
        }

        // ------------------------------------------------------------ launcher pill
        StyledRectangularShadow {
            target: pill
            z: 1
            cached: false
            visible: pill.visible && root.dropProgress > 0.15
            opacity: pill.opacity * Math.max(0, (root.dropProgress - 0.15) / 0.85)
        }

        Rectangle {
            id: pill
            z: 2
            x: root.pillX
            y: root.pillY - Theme.frame
            width: root.pillW
            height: root.pillH
            radius: root.pillRadius
            color: Theme.bg
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.10 * root.contentAlpha)
            clip: true
            scale: root._closingLaunch ? root._launchScale : 1.0
            opacity: root._closingLaunch ? root._launchOpacity : 1.0
            transformOrigin: Item.Top

            // Swallow clicks inside the pill so the backdrop MouseArea does not dismiss it
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onPressed: mouse => mouse.accepted = true
            }

            // Faint top-edge wallpaper-tinted sheen
            Rectangle {
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    topMargin: 1
                    leftMargin: Math.round(pill.radius * 0.65)
                    rightMargin: Math.round(pill.radius * 0.65)
                }
                height: 1
                opacity: 0.26 * root.contentAlpha
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.5; color: Services.WallPalette.a }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }

            // -------------------------------------------------------- top input bar (52px)
            Item {
                id: inputBar
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                }
                height: root.emptyH
                opacity: root.contentAlpha

                MaterialSymbol {
                    id: searchIcon
                    anchors {
                        left: parent.left
                        leftMargin: 18
                        verticalCenter: parent.verticalCenter
                    }
                    text: "search"
                    iconSize: 20
                    fill: 0
                    color: queryInput.text.length > 0 || root._hasPrefix
                        ? Theme.text
                        : Theme.textDim
                    Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                }

                // Sleek prefix chip ([ icon Label ]) when Launcher.prefix !== ""
                Rectangle {
                    id: prefixChip
                    visible: root._hasPrefix
                    anchors {
                        left: searchIcon.right
                        leftMargin: 10
                        verticalCenter: parent.verticalCenter
                    }
                    height: 26
                    width: visible ? (prefixRow.implicitWidth + 16) : 0
                    radius: 13
                    color: Qt.rgba(1, 1, 1, 0.10)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.14)

                    Row {
                        id: prefixRow
                        anchors.centerIn: parent
                        spacing: 5

                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root._prefixIcon
                            iconSize: 14
                            fill: 1
                            color: Theme.accent
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root._prefixLabel
                            color: Theme.text
                            font {
                                family: Theme.font
                                pixelSize: Theme.textCaption
                                weight: Font.Medium
                            }
                        }
                    }
                }

                // Inline calc badge (= <answer>) on the right of the input bar
                Text {
                    id: calcBadge
                    visible: root._hasCalc
                    anchors {
                        right: parent.right
                        rightMargin: 18
                        verticalCenter: parent.verticalCenter
                    }
                    text: "= " + root._inlineCalc
                    color: Theme.accent
                    font {
                        family: Theme.fontMono
                        pixelSize: Theme.textBody
                        weight: Font.Medium
                        features: ({ "tnum": 1 })
                    }
                }

                TextInput {
                    id: queryInput
                    anchors {
                        left: prefixChip.visible ? prefixChip.right : searchIcon.right
                        leftMargin: 10
                        right: calcBadge.visible ? calcBadge.left : parent.right
                        rightMargin: calcBadge.visible ? 12 : 18
                        verticalCenter: parent.verticalCenter
                    }
                    color: Theme.text
                    selectionColor: Qt.rgba(1, 0.62, 0.67, 0.35)
                    selectedTextColor: Theme.text
                    cursorVisible: activeFocus
                    clip: true
                    focus: true
                    enabled: root.active
                    font {
                        family: Theme.font
                        pixelSize: 16
                        weight: Font.Medium
                    }
                    cursorDelegate: Rectangle {
                        width: 2
                        radius: 1
                        color: Theme.accent
                        visible: queryInput.cursorVisible
                    }
                    onTextChanged: {
                        if (!root._syncingText && root.active) {
                            Services.Launcher.setInput(text);
                        }
                    }
                    Keys.onPressed: event => {
                        const k = event.key;
                        if (k === Qt.Key_Escape) {
                            Services.Launcher.hide();
                        } else if (k === Qt.Key_Up || k === Qt.Key_Backtab) {
                            Services.Launcher.moveSelection(-1);
                            root._sfx("lc_tick", 3, { vol: 0.9, gap: 35 });
                        } else if (k === Qt.Key_Down || k === Qt.Key_Tab) {
                            Services.Launcher.moveSelection(1);
                            root._sfx("lc_tick", 3, { vol: 0.9, gap: 35 });
                        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                            Services.Launcher.activate(Services.Launcher.selectedIndex, (event.modifiers & Qt.ShiftModifier) !== 0);
                        } else if (k === Qt.Key_Backspace && queryInput.text.length === 0 && root._hasPrefix) {
                            Services.Launcher.clearPrefix();
                        } else {
                            event.accepted = false;
                            return;
                        }
                        event.accepted = true;
                    }
                }

                Text {
                    anchors.fill: queryInput
                    verticalAlignment: Text.AlignVCenter
                    visible: queryInput.text.length === 0 && !root._hasPrefix
                    text: "Search…"
                    color: Qt.rgba(1, 1, 1, 0.34)
                    font: queryInput.font
                }
            }

            // Hairline divider between input bar and results tray
            Rectangle {
                anchors {
                    top: inputBar.bottom
                    left: parent.left
                    right: parent.right
                    leftMargin: 14
                    rightMargin: 14
                }
                height: 1
                color: Qt.rgba(1, 1, 1, 0.08)
                opacity: root.trayT * root.contentAlpha
                visible: root.trayH > 2
            }

            // -------------------------------------------------------- results tray
            Item {
                id: trayContainer
                anchors {
                    top: inputBar.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                visible: root.trayH > 1
                opacity: root.active ? root.contentAlpha : 0
                clip: true

                Spring {
                    id: selSpring
                    target: Math.max(0, Services.Launcher.selectedIndex) * 44
                    omega: 30
                    damping: 0.95
                    kick: 0.25
                    epsilon: 0.2
                }

                ListView {
                    id: resultsList
                    anchors {
                        fill: parent
                        topMargin: 6
                        bottomMargin: 6
                    }
                    model: ScriptModel { values: root._results }
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    interactive: root._resultCount > 7
                    highlightFollowsCurrentItem: false
                    currentIndex: Services.Launcher.selectedIndex

                    // Gliding selection highlight pill inside the scrolling contentItem
                    Rectangle {
                        parent: resultsList.contentItem
                        z: -1
                        x: 6
                        y: selSpring.value
                        width: Math.max(0, resultsList.width - 12)
                        height: 44
                        radius: 12
                        color: Qt.rgba(1, 1, 1, 0.08)
                        visible: root._resultCount > 0
                            && Services.Launcher.selectedIndex >= 0
                            && Services.Launcher.selectedIndex < root._resultCount
                    }

                    delegate: LauncherRow {
                        required property var modelData
                        width: resultsList.width
                        item: modelData
                        selected: index === Services.Launcher.selectedIndex
                    }
                }
            }
        }
    }
}
