pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.services
import "../notebook"

// Notebook mouth/book host: mounts the floating notebook in its own dedicated lazy
// PanelWindow while alive, clipped at the notch's lip so the book emerges from and
// returns into the notch itself without ever resizing Bar.qml's Wayland surface.
Item {
    id: root

    required property ShellScreen hostScreen
    required property bool isMain
    required property bool fullscreenActive
    required property bool mouthReady
    required property real islandBottom
    required property real screenW
    required property real screenH

    readonly property bool bookActive: isMain && Notebook.mode === "out"
    property bool bookAlive: false
    property bool gulp: false

    readonly property var book: bookWinLoader.item ? bookWinLoader.item.bookItem : null
    readonly property bool bookMouth: bookAlive && (book ? book.wantMouth : bookActive)
    readonly property bool bookReturning: bookAlive && !bookActive
    readonly property bool bookKeys: bookAlive && bookActive && !fullscreenActive

    onBookActiveChanged: {
        if (bookActive) {
            bookAlive = true;
            // the notch unlatches into the mouth (skipped when the book is still out past the lip)
            if (!fullscreenActive && !(book && book.pastLip))
                Sfx.nb("nb_mouth", 1, { group: "nbopen", vol: 0.8 });
        }
    }

    function bookSwallowed() {
        if (!fullscreenActive) Sfx.nb("nb_swallow", 1, { group: "nbclose", vol: 0.85 });
        bookAlive = false;
        gulp = true;
        gulpTimer.restart();
    }

    Timer { id: gulpTimer; interval: 700; onTriggered: root.gulp = false }

    visible: false
    width: 0
    height: 0

    LazyLoader {
        id: bookWinLoader
        active: root.bookAlive
        PanelWindow {
            id: bwin
            readonly property var bookItem: bookLoader.item

            screen: root.hostScreen
            WlrLayershell.namespace: "quickshell:verticalshell-book"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: root.bookKeys
                ? (bookLoader.item && bookLoader.item.keyGrab ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand)
                : WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0
            color: "transparent"
            anchors { top: true; left: true; right: true; bottom: true }

            mask: Region { item: bookInputMask }
            Item {
                id: bookInputMask
                readonly property bool on: bookLoader.item !== null && bookLoader.item.takesInput && !root.fullscreenActive
                x: on ? bookLoader.item.inputRect.x : 0
                y: on ? bookLoader.item.inputRect.y : 0
                width: on ? bookLoader.item.inputRect.width : 0
                height: on ? bookLoader.item.inputRect.height : 0
            }

            Item {
                id: clipBox
                x: 0
                y: root.islandBottom
                width: bwin.width
                height: Math.max(0, bwin.height - y)
                clip: true

                Loader {
                    id: bookLoader
                    y: -clipBox.y
                    width: bwin.width
                    height: bwin.height
                    active: root.bookAlive
                    // built over a few frames while the notch is already springing into the
                    // mouth (synchronously it held the first notch frame back ~130 ms)
                    asynchronous: true
                    focus: true
                    onLoaded: item.forceActiveFocus()
                    sourceComponent: Book {
                        active: root.bookActive
                        hidden: root.fullscreenActive
                        mouthReady: root.mouthReady
                        lipY: Theme.frame + 10
                        screenW: root.screenW
                        screenH: root.screenH
                        onSwallowed: root.bookSwallowed()
                    }
                }
            }
        }
    }
}
