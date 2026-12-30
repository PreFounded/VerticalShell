pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Mpris
import qs
import qs.services
import qs.dash.right
import "../bar/notch.js" as Notch

// Now playing, compact: [small art] title / artist, controls, then a scrubbable seek line.
// No art = no placeholder square, the text takes the room. Titles are cleaned of YouTube noise.
// With our own music on (services/Music.qml) the cover opens the library: the card grows down into
// it. With nothing playing it holds the last song, ready to go on. Otherwise hidden without a title.
Item {
    id: root
    // with the library open the header is always our own player: the heart and the list act on it
    readonly property MprisPlayer player: open && Music.ready ? Music.player : Music.shown
    readonly property bool live: (player?.trackTitle ?? "").length > 0
    readonly property bool idle: !live && Music.ready        // nobody has a song: offer ours
    readonly property bool has: live || idle
    property bool open: false                                // the library, set by ControlsPage
    signal expandRequested()
    // The card grows up from under the pointer. Until the growth is over and the pointer has really
    // moved, the list takes no clicks: a double tap must not start whatever slid under it.
    property bool armed: false
    property double openedAt: 0
    onOpenChanged: { armed = false; openedAt = Date.now(); }
    readonly property bool moving: !grow.settled
    readonly property string art: live ? player?.trackArtUrl ?? "" : (Music.current?.art ?? "") !== "" ? "file://" + Music.current.art : ""
    // the next track's cover loads behind the current one, so the text never jumps left and back
    property bool _hadArt: false
    readonly property bool hasArt: cover.status === Image.Ready || (cover.status === Image.Loading && _hadArt)
    // software renderer only: the cover's most vivid color
    readonly property bool tinted: _vivid !== null
    readonly property var _vivid: Theme.software ? Notch.vivid(artColors.colors) : null
    function tint(a) { const c = _vivid ?? { r: 1, g: 1, b: 1 }; return Qt.rgba(c.r, c.g, c.b, a); }
    ColorQuantizer {
        id: artColors
        source: Theme.software && root.has && root.art.startsWith("file:") ? root.art : ""
        depth: 3; rescaleSize: 48
    }
    visible: has
    implicitHeight: has ? col.implicitHeight + 24 + (browser.active ? (browser.fullHeight + 10) * grow.value : 0) : 0
    Spring { id: grow; target: root.open && Music.ready ? 1 : 0; omega: Theme.springSize; damping: 1; kick: 0.3; epsilon: 0.0005 }

    // position only updates on request
    Timer {
        running: root.visible && (root.player?.isPlaying ?? false) && Mpris.players.values.includes(root.player)
        interval: 1000; repeat: true
        onTriggered: root.player?.positionChanged()
    }
    function fmt(s) {
        s = Math.max(0, Math.floor(s));
        return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    }
    function cleanTitle(t) {
        return (t ?? "")
            .replace(/\s*[\(\[][^\)\]]*\b(official|lyrics?|visuali[sz]er|audio|video|hd|4k|remaster(ed)?)\b[^\)\]]*[\)\]]/gi, "")
            .replace(/\s*\|\s*official.*$/i, "")
            .replace(/\s{2,}/g, " ")
            .trim();
    }
    function cleanArtist(a) {
        return (a ?? "").replace(/\s*-\s*Topic$/i, "").replace(/VEVO$/, "").trim();
    }
    // "Artist - Title" uploads: when the prefix is the channel/artist ("michaeljackson" vs
    // "Michael Jackson"), split it: the prefix becomes the artist line (better cased), the rest the title
    function norm(s) { return (s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "") }
    readonly property var parts: {
        if (idle) return Music.current ? [Music.current.title, Music.current.artist] : ["Music", Music.songs.length + " songs"];
        const t = cleanTitle(player?.trackTitle);
        const a = cleanArtist(player?.trackArtist);
        const i = t.indexOf(" - ");
        if (i > 0 && a && norm(t.slice(0, i)) === norm(a)) return [t.slice(i + 3).trim(), t.slice(0, i).trim()];
        return [t, a];
    }
    readonly property string title: parts[0]
    readonly property string artist: parts[1]

    Rectangle {
        id: frame
        anchors.fill: parent
        radius: 20
        color: Qt.rgba(1, 1, 1, 0.07)
        clip: true

        // The cover's light falls on the top of the card and fades out: a 5x5 cover stretched
        // bilinearly with a dark gradient overlay, confined to the fixed-height top header area
        // (no full-card FBO reallocation when the library expands, no redundant blurMax: 64 pass).
        ClippingRectangle {
            id: light
            width: parent.width
            height: Math.min(parent.height, 176)
            radius: 20
            color: "transparent"
            visible: !Theme.software && root.hasArt
            Image {
                id: wash
                anchors.fill: parent
                retainWhileLoading: true
                source: root.art
                fillMode: Image.Stretch
                sourceSize: Qt.size(5, 5)
                smooth: true
                scale: 1.25
                opacity: 0.4
                asynchronous: true
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.15; color: "#00121212" }
                    GradientStop { position: 0.55; color: "#99121212" }
                    GradientStop { position: 1; color: "#121212" }
                }
            }
        }
        // Without shaders: one color taken from the cover, laid over the card as a plain gradient.
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            visible: Theme.software && root.hasArt && root.tinted
            gradient: Gradient {
                GradientStop { position: 0; color: root.tint(0.30) }
                GradientStop { position: Math.min(0.5, 60 / frame.height); color: root.tint(0.10) }
                GradientStop { position: Math.min(1, 116 / frame.height); color: root.tint(0) }
            }
        }
    }
    Rectangle {
        id: maskRect
        anchors.fill: parent
        radius: 20
        visible: false
        layer.enabled: !Theme.software
    }

    ColumnLayout {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 11

            Item {
                // no cover: with a library behind it the square still says there is one
                visible: root.hasArt || Music.ready
                Layout.preferredWidth: 46; Layout.preferredHeight: 46
                scale: artPop.value
                Rectangle {
                    anchors.fill: parent
                    visible: !root.hasArt
                    radius: 10
                    color: Qt.rgba(1, 1, 1, 0.09)
                    MaterialSymbol { anchors.centerIn: parent; text: "queue_music"; iconSize: 22; color: Theme.textDim; visible: !openArea.containsMouse && !root.open }
                }
                Spring { id: artPop; target: 1; omega: Theme.glideOmega; damping: 0.6; epsilon: 0.001 }
                RoundImage {
                    id: cover
                    anchors.fill: parent
                    radius: 10
                    visible: root.hasArt
                    backdrop: Qt.tint("#121212", root.tinted ? root.tint(0.26) : "transparent")     // the tint at the
                    backdropEnd: Qt.tint("#121212", root.tinted ? root.tint(0.10) : "transparent")  // cover's top and bottom
                    retainWhileLoading: true
                    onStatusChanged: if (status !== Image.Loading) {
                        if (status === Image.Ready && root._hadArt && !Theme.reducedMotion) { artPop.velocity = 2; artPop.settled = false; }
                        root._hadArt = status === Image.Ready;
                    }
                    source: root.art
                    sourceSize: Theme.software ? Qt.size(92, 92) : Qt.size(160, 160)
                }
                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: Qt.rgba(0, 0, 0, root.hasArt ? 0.55 : 0)
                    opacity: openArea.containsMouse || root.open ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { Anim { duration: Theme.durSmall } }
                    SwapSymbol { anchors.centerIn: parent; text: root.open ? "expand_less" : "queue_music"; iconSize: 22; color: Theme.text }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: root.hasArt || Music.ready ? 0 : 4
                spacing: 0
                Item {
                    Layout.fillWidth: true
                    implicitHeight: titleText.implicitHeight
                    MorphText {
                        id: titleText
                        maxWidth: parent.width
                        text: root.title
                        color: Theme.text
                        font { family: Theme.font; pixelSize: 14; weight: Font.DemiBold }
                    }
                }
                Item {
                    Layout.fillWidth: true
                    visible: root.artist.length > 0
                    implicitHeight: artistText.implicitHeight
                    MorphText {
                        id: artistText
                        maxWidth: parent.width
                        text: root.artist
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 12 }
                    }
                }
            }

            Row {
                id: buttons
                spacing: 2
                Repeater {
                    // constant, so the buttons outlive a play/pause and can animate it
                    model: [["skip_previous", 0], ["play_arrow", 1], ["skip_next", 2]]
                    Rectangle {
                        id: btn
                        required property var modelData
                        anchors.verticalCenter: parent.verticalCenter
                        width: modelData[1] === 1 ? 34 : 28
                        height: width
                        radius: width / 2
                        color: modelData[1] === 1 ? Theme.text : (bm.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent")
                        scale: btnPress.value
                        Touch { id: btnPress; down: bm.pressed; depth: 0.14 }
                        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                        SwapSymbol {
                            anchors.centerIn: parent
                            text: btn.modelData[1] === 1 && (root.player?.isPlaying ?? false) ? "pause" : btn.modelData[0]
                            fill: 1
                            iconSize: btn.modelData[1] === 1 ? 20 : 19
                            color: btn.modelData[1] === 1 ? Theme.inkOnLight : Theme.text
                        }
                        MouseArea {
                            id: bm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const p = root.player;
                                if (root.idle) { [Music.prev, Music.toggle, Music.next][btn.modelData[1]](); return; }
                                if (btn.modelData[1] === 0) p?.previous();
                                else if (btn.modelData[1] === 1) p?.togglePlaying();
                                else p?.next();
                            }
                        }
                    }
                }
            }
        }

        // seek: elapsed, bar, length
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: root.live && (root.player?.length ?? 0) > 0
            Text {
                text: root.fmt(root.player?.position ?? 0)
                color: Theme.textDim
                font { family: Theme.font; pixelSize: Theme.textCaption; features: { "tnum": 1 } }
            }
            Item {
                id: progress
                Layout.fillWidth: true
                implicitHeight: 14
                readonly property real frac: (root.player?.length ?? 0) > 0 ? root.player.position / root.player.length : 0
                // playback ticks glide (linear, one tick long, so it moves continuously); seeks and
                // track changes jump instead of sweeping across the whole bar
                property real shownFrac: 0
                property bool glide: false
                Component.onCompleted: shownFrac = frac
                onFracChanged: {
                    glide = (root.player?.isPlaying ?? false) && frac >= shownFrac && frac - shownFrac < 0.05;
                    shownFrac = frac;
                }
                Behavior on shownFrac { enabled: progress.glide; NumberAnimation { duration: 1000; easing.type: Easing.Linear } }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width; height: seekMouse.containsMouse ? 6 : 4; radius: height / 2
                    color: Qt.rgba(1, 1, 1, 0.16)
                    Behavior on height { Anim { duration: Theme.durSmall } }
                    Rectangle {
                        width: parent.width * Math.max(0, Math.min(1, progress.shownFrac))
                        height: parent.height; radius: height / 2
                        color: Theme.text
                    }
                }
                MouseArea {
                    id: seekMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: root.player?.canSeek ?? false
                    onClicked: e => root.player.position = (e.x / width) * root.player.length
                }
            }
            Text {
                text: root.fmt(root.player?.length ?? 0)
                color: Theme.textDim
                font { family: Theme.font; pixelSize: Theme.textCaption; features: { "tnum": 1 } }
            }
        }
    }

    // scrolling on the player (not on the list) turns the music's own volume
    Item {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: col.height + 20
        WheelHandler {
            enabled: Music.ready && root.player === Music.player
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            property real acc: 0
            onWheel: e => {
                if (acc * e.angleDelta.y < 0) acc = 0;
                acc += e.angleDelta.y;
                while (Math.abs(acc) >= 120) { Music.stepVolume(acc > 0 ? 1 : -1); acc -= acc > 0 ? 120 : -120; }
            }
        }
    }

    // cover, title and artist open and close the library
    MouseArea {
        id: openArea
        anchors { left: parent.left; top: parent.top; margins: 8 }
        width: root.width - buttons.width - 28
        height: 54
        enabled: Music.ready
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.expandRequested()
        activeFocusOnTab: enabled
        Keys.onSpacePressed: root.expandRequested()
        Keys.onReturnPressed: root.expandRequested()
        Rectangle {
            anchors.fill: parent
            visible: parent.activeFocus
            radius: 13
            color: Qt.rgba(1, 1, 1, 0.08)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.35) }
            z: -1
        }
    }

    Item {
        id: shelf
        anchors { left: parent.left; right: parent.right; top: col.bottom; topMargin: 10; leftMargin: 6; rightMargin: 6; bottom: parent.bottom }
        clip: true
        visible: browser.active
        Loader {
            id: browser
            readonly property real fullHeight: item?.fullHeight ?? 0
            readonly property real t: Math.max(0, Math.min(1, grow.value * 1.4 - 0.4))
            readonly property real soft: Theme.defocus(t)
            active: root.open || grow.value > 0.001
            width: parent.width
            height: fullHeight
            opacity: Theme.emerge(t)
            layer.enabled: active && soft > 0.01
            layer.effect: Defocus { amount: browser.soft }
            sourceComponent: MusicBrowser { armed: root.armed; onScrolled: root.armed = true }
        }
    }
    MouseArea {
        id: guard
        property point rest: Qt.point(-1, -1)
        anchors.fill: parent
        enabled: root.open && !root.armed
        onEnabledChanged: rest = Qt.point(-1, -1)
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPositionChanged: e => {
            if (!grow.settled) return;
            if (rest.x < 0) rest = Qt.point(e.x, e.y);
            else if (Math.hypot(e.x - rest.x, e.y - rest.y) > 5) root.armed = true;
        }
        // a second tap on the same spot, once it is open, closes it again
        onClicked: if (Date.now() - root.openedAt > 450) root.expandRequested()
    }
}
