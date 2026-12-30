pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import qs
import qs.services
import qs.dash

// Our library inside the media card: what comes next, favorites, most played, newest, as one
// scrolling list, no album grid. Tap a song: it plays and its list
// carries on. The plus lines it up next, the cross takes it out, the heart is Navidrome's own favorite.
Item {
    id: root
    readonly property real rowHeight: 42
    // short screens get two rows less, so the controls below stay in view
    readonly property real fullHeight: head.height + 6 + rowHeight * (Screen.height < 860 ? 4.5 : 6.5)
    property bool armed: true       // false right after opening, see MediaCard
    signal scrolled()

    // "h:Title" for a heading, else "<list>:<id>". Plain strings, so rows survive every update.
    readonly property var rows: {
        const out = [];
        const add = (tag, title, ids) => {
            if (!ids.length) return;
            out.push("h:" + title);
            const seen = {};
            ids.forEach((id, i) => {
                // the same song can be lined up twice
                seen[id] = (seen[id] ?? 0) + 1;
                out.push(tag + ":" + id + (seen[id] > 1 ? "#" + seen[id] : ""));
            });
        };
        add("q", "Up next", (Music.state.next ?? []).slice(0, 6));
        add("f", "Favorites", Music.favorites.slice(0, 12));
        add("m", "Most played", Music.mostPlayed.slice(0, 20));
        add("n", "New", Music.newest.slice(0, 12));
        return out;
    }
    function listOf(tag) { return tag === "f" ? Music.favorites : tag === "m" ? Music.mostPlayed : Music.newest }

    Item {
        id: head
        x: 6                             // rows reach 6 px further out, for their highlight
        width: parent.width - 12
        height: trouble.text === "" ? 32 : 50

        component Pill: Rectangle {
            id: pill
            property string icon
            property string text: ""
            property bool on: false
            property color tint: Theme.text
            signal clicked()
            width: text === "" ? height : pillRow.implicitWidth + 22
            height: 30; radius: 15
            color: pm.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(1, 1, 1, 0.10)
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            scale: pillPress.value
            Touch { id: pillPress; down: pm.pressed; depth: 0.08 }
            activeFocusOnTab: true
            border { width: activeFocus ? 1 : 0; color: Qt.rgba(1, 1, 1, 0.4) }
            Keys.onSpacePressed: clicked()
            Keys.onReturnPressed: clicked()
            Row {
                id: pillRow
                anchors.centerIn: parent
                spacing: 6
                SwapSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: pill.icon; iconSize: 17
                    fill: pill.on ? 1 : 0
                    color: pill.on ? pill.tint : Theme.text
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.text !== ""
                    text: pill.text
                    color: Theme.text
                    font { family: Theme.font; pixelSize: 12; weight: Font.DemiBold }
                }
            }
            MouseArea { id: pm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pill.clicked() }
        }

        Pill { id: shuffle; icon: "shuffle"; text: "Shuffle"; onClicked: Music.shuffle() }
        Pill {
            id: heart
            anchors { left: shuffle.right; leftMargin: 6 }
            visible: Music.current !== null
            icon: "favorite"; on: Music.current?.star ?? false; tint: Theme.accent
            onClicked: Music.star(Music.state.id)
        }
        Pill {
            id: again
            anchors { left: heart.right; leftMargin: 6 }
            visible: heart.visible
            icon: "repeat_one"; on: Music.state.repeat ?? false; tint: Theme.accent
            onClicked: Music.toggleRepeat()
        }
        Pill {
            id: words
            anchors { left: again.right; leftMargin: 6 }
            visible: heart.visible
            icon: "lyrics"; on: Music.lyricsOn; tint: Theme.accent
            onClicked: Music.toggleLyrics()
        }
        // the music's own volume; the system's is the big one below the card
        PillSlider {
            anchors { left: heart.visible ? words.right : shuffle.right; leftMargin: 6; right: parent.right; top: shuffle.top; bottom: shuffle.bottom }
            icon: Music.volume <= 0.001 ? "music_off" : "music_note"
            tint: Qt.rgba(1, 1, 1, 0.82)
            value: Music.volume
            property real before: 1         // the note mutes and brings back
            onMoved: v => Music.setVolume(v)
            onIconClicked: {
                if (Music.volume > 0.001) { before = Music.volume; Music.setVolume(0); }
                else Music.setVolume(before);
            }
        }
        Text {
            id: trouble
            anchors { left: parent.left; leftMargin: 2; right: parent.right; top: shuffle.bottom; topMargin: 5 }
            elide: Text.ElideRight
            text: Music.notice
            color: Theme.orange
            font { family: Theme.font; pixelSize: Theme.textCaption }
        }
    }

    // cut edges fade out (a mask, not a gradient on top: the card's tint comes from the cover)
    Rectangle {
        id: mask
        anchors.fill: list
        visible: false
        layer.enabled: !Theme.software
        readonly property real cut: 22 / Math.max(1, height)
        gradient: Gradient {
            GradientStop { position: 0; color: list.contentY - list.originY > 2 ? "transparent" : "white" }
            GradientStop { position: mask.cut; color: "white" }
            GradientStop { position: 1 - mask.cut; color: "white" }
            GradientStop { position: 1; color: list.contentHeight - list.height - list.contentY + list.originY > 2 ? "transparent" : "white" }
        }
    }
    ListView {
        id: list
        anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 6; bottom: parent.bottom }
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height + 1
        onMovementStarted: root.scrolled()
        cacheBuffer: 260
        model: ScriptModel { values: root.rows }
        displaced: Transition { Anim { property: "y"; duration: Theme.reducedMotion ? 90 : 300 } }
        WheelScroll { list: list; step: root.rowHeight * 2; onMovingChanged: if (moving) root.scrolled() }
        layer.enabled: !Theme.software
        layer.effect: MultiEffect { maskEnabled: true; maskSource: mask; maskThresholdMin: 0.5; maskSpreadAtMin: 1 }

        delegate: Item {
            id: row
            required property var modelData
            required property int index
            readonly property string tag: modelData[0]
            readonly property bool heading: tag === "h"
            readonly property string sid: heading ? "" : modelData.slice(2).split("#")[0]
            readonly property var song: Music.byId[sid] ?? null
            readonly property bool now: !heading && tag !== "q" && sid === Music.state.id && Music.playing
            readonly property bool over: (hov.hovered && root.armed) || activeFocus || tail.focused
            width: ListView.view.width
            height: heading ? 28 : root.rowHeight

            function go() {
                if (heading || !song) return;
                press.tap();
                if (tag === "q") Music.skip(index - 1);     // the heading is row 0
                else if (now) Music.toggle();
                else Music.play(sid, root.listOf(tag));
            }
            activeFocusOnTab: !heading
            onActiveFocusChanged: if (activeFocus) list.positionViewAtIndex(index, ListView.Contain)
            Keys.onSpacePressed: go()
            Keys.onReturnPressed: go()

            Text {
                visible: row.heading
                anchors { left: parent.left; leftMargin: 8; bottom: parent.bottom; bottomMargin: 6 }
                text: row.heading ? row.modelData.slice(2) : ""
                color: Theme.textDim
                font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.DemiBold }
            }

            Touch { id: press; down: m.pressed; depth: 0.025 }
            HoverHandler { id: hov; enabled: !row.heading }
            MouseArea { id: m; anchors.fill: parent; enabled: !row.heading; cursorShape: Qt.PointingHandCursor; onClicked: row.go() }

            Item {
                visible: !row.heading
                anchors.fill: parent
                scale: press.value
                Rectangle {
                    anchors.fill: parent
                    radius: 12
                    color: Qt.rgba(1, 1, 1, row.over ? 0.09 : 0)
                    border { width: row.activeFocus ? 1 : 0; color: Qt.rgba(1, 1, 1, 0.35) }
                    Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                }
                RoundImage {
                    id: thumb
                    anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
                    width: 30; height: 30; radius: 7
                    color: Qt.rgba(1, 1, 1, 0.08)
                    backdrop: row.over ? "#272727" : "#121212"
                    source: (row.song?.art ?? "") !== "" ? "file://" + row.song.art : ""
                    sourceSize: Qt.size(60, 60)
                }
                Column {
                    anchors { left: thumb.right; leftMargin: 10; right: tail.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: row.song?.title ?? ""
                        color: row.now ? Theme.accent : Theme.text
                        font { family: Theme.font; pixelSize: 13; weight: Font.Medium }
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: row.song?.artist ?? ""
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: Theme.textCaption }
                    }
                }
                Row {
                    id: tail
                    readonly property bool focused: drop.activeFocus || add.activeFocus || fav.activeFocus
                    // the glyphs' ink ends on the same line as the time and the header above
                    anchors { right: parent.right; rightMargin: 1; verticalCenter: parent.verticalCenter }
                    spacing: 0
                    component Glyph: Item {
                        id: glyph
                        property string icon
                        property bool on: false
                        signal clicked()
                        width: 28; height: 28
                        activeFocusOnTab: true
                        Keys.onSpacePressed: clicked()
                        Keys.onReturnPressed: clicked()
                        Rectangle { anchors.fill: parent; radius: 14; color: Qt.rgba(1, 1, 1, gm.containsMouse || glyph.activeFocus ? 0.14 : 0) }
                        SwapSymbol {
                            anchors.centerIn: parent
                            text: glyph.icon; iconSize: 16
                            fill: glyph.on ? 1 : 0
                            color: glyph.on ? Theme.accent : Theme.textDim
                        }
                        MouseArea { id: gm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: glyph.clicked() }
                    }
                    Glyph {
                        id: drop
                        visible: row.over && row.tag === "q"
                        icon: "close"
                        onClicked: Music.remove(row.index - 1)
                    }
                    Glyph {
                        id: add
                        visible: row.over && row.tag !== "q"
                        icon: "playlist_add"
                        onClicked: Music.playNext(row.sid)
                    }
                    Glyph {
                        id: fav
                        visible: row.over || (Boolean(row.song?.star) && row.tag !== "f")
                        icon: "favorite"; on: row.song?.star ?? false
                        onClicked: Music.star(row.sid)
                    }
                }
            }
        }
    }

    // the same fade without a mask: the card is one flat color this far down
    Repeater {
        model: Theme.software ? 2 : 0
        Rectangle {
            id: fade
            required property int index
            readonly property bool upper: index === 0
            x: list.x
            y: upper ? list.y : list.y + list.height - height
            width: list.width
            height: 22
            visible: upper ? list.contentY - list.originY > 2 : list.contentHeight - list.height - list.contentY + list.originY > 2
            gradient: Gradient {
                GradientStop { position: fade.upper ? 0 : 1; color: "#121212" }
                GradientStop { position: fade.upper ? 1 : 0; color: "#00121212" }
            }
        }
    }
}
