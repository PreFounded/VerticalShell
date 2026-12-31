pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.dash.right

// Post-capture card: after a screenshot or recording is saved, a black card with its thumbnail
// grows out of the bottom-right frame corner (a Pocket: liquid open, straight retract). It stays
// ~6s (held while hovered) and yields to the controls pocket on the same corner.
//   click the thumbnail = open the file;  swipe right = dismiss (slides into the frame edge)
//   copy  (shot: the PNG; rec: a file:// uri)   edit (shot only, swappy)
//   reveal (folder)   open   delete
Scope {
    id: root

    property bool pocketOpen: false     // bottom-right controls pocket: the card gets out of its way
    property int lifeMs: 6000

    property string path: ""
    property string type: ""            // "shot" | "rec"
    property int serial: 0
    property string thumb: ""
    property bool showing: false
    property bool copied: false
    readonly property string fileName: path.substring(path.lastIndexOf("/") + 1)
    readonly property string dirName: path.substring(0, path.lastIndexOf("/"))

    Connections {
        target: Capture
        function onSaved(path, type) {
            // N in the capture overlay: straight to the notebook, no card: the spread showing if the
            // book is out (it lands in view), else today's page (the notch answers with its own pill
            // when NotebookStore emits imageAdded)
            if (type === "shot" && NotebookStore.captureToNotebook) {
                NotebookStore.captureToNotebook = false;
                NotebookStore.addImageFile(Notebook.captureDay(), path);
                return;
            }
            root.serial += 1;
            root.path = path;
            root.type = type;
            root.copied = false;
            swipe.target = 0; swipe.snap();
            if (type === "rec") {
                root.thumb = "";
                thumbProc.out = `/tmp/verticalshell-thumb-${root.serial}.png`;
                thumbProc.command = ["ffmpeg", "-y", "-loglevel", "error", "-ss", "0.2", "-i", path,
                                     "-frames:v", "1", "-vf", "scale=600:-2", thumbProc.out];
                thumbProc.running = true;
            } else {
                root.thumb = "file://" + path;
            }
            root.showing = true;
            life.restart();
        }
    }

    Process {
        id: thumbProc
        property string out: ""
        onExited: code => { if (code === 0) root.thumb = "file://" + out; }
    }

    Timer {
        id: life
        interval: root.lifeMs
        running: root.showing && !root.pocketOpen && !pocket.hovered
        onTriggered: root.showing = false
    }

    function dismiss() { showing = false; }
    function run(cmd) { Quickshell.execDetached(cmd); }
    function openFile() { run(["xdg-open", path]); dismiss(); }
    function copy() {
        if (type === "shot") run(["bash", "-c", 'wl-copy --type image/png < "$1"', "_", path]);
        else run(["wl-copy", "--type", "text/uri-list", "file://" + path]);
        copied = true;
        copiedTimer.restart();
    }
    function edit() { run(["swappy", "-f", path]); dismiss(); }
    function toNotebook() { NotebookStore.addImageFile(Notebook.captureDay(), path); dismiss(); }
    function reveal() { run(["xdg-open", dirName]); dismiss(); }
    function remove() {
        run(["rm", "-f", path]);
        if (type === "rec" && thumb !== "") run(["rm", "-f", thumb.replace("file://", "")]);
        dismiss();
    }
    // time left, for the edge; hovering holds the card and fills it up again
    property real life01: 1
    NumberAnimation on life01 { running: life.running; from: 1; to: 0; duration: root.lifeMs; onStopped: root.life01 = 1 }
    Timer { id: copiedTimer; interval: 1400; onTriggered: root.copied = false }

    // swipe-to-dismiss offset (a spring: follows the finger while dragging, then either settles
    // back or carries on into the frame edge)
    Spring { id: swipe; omega: 18; damping: 1; kick: 0.4 }

    Pocket {
        id: pocket
        corner: "br"
        name: "capture-card"
        contentWidth: 300
        pad: 12
        hoverCorner: false
        forced: root.showing && !root.pocketOpen
        lightTint: root.copied ? Theme.green : root.type === "rec" ? Theme.red : WallPalette.rawA
        lightEnergy: 0.85
        lightCharge: root.showing ? root.life01 : 0

        content: Item {
            id: card
            implicitHeight: col.implicitHeight
            width: 300

            DragHandler {
                id: drag
                target: null
                xAxis.enabled: true
                yAxis.enabled: false
                property real start: 0
                property real speed: 0      // centroid.velocity is already cleared when the drag ends
                property real at: 0
                onActiveTranslationChanged: {
                    if (!active) return;
                    const to = Math.max(0, start + activeTranslation.x), now = Date.now(), dt = now - at;
                    if (dt > 80) speed = 0;
                    else if (dt > 0) speed = speed * 0.6 + (to - swipe.value) / dt * 1000 * 0.4;
                    if (dt > 0) at = now;
                    swipe.target = to;
                    swipe.snap();
                }
                onActiveChanged: {
                    if (active) { start = swipe.value - activeTranslation.x; return; }
                    // let go at the pointer's speed; where it would coast to decides
                    const out = swipe.value + speed * 0.11 > 90;
                    if (!Theme.reducedMotion) { swipe.velocity = speed; swipe.settled = false; }
                    swipe.target = out ? 420 : 0;
                    if (out) root.dismiss();
                }
            }

            ColumnLayout {
                id: col
                x: swipe.value
                readonly property real soft: Theme.defocus(1 - Math.max(0, Math.min(1, swipe.value / 300) - 0.12))
                opacity: 1 - Math.min(1, swipe.value / 300) * 0.8
                layer.enabled: soft > 0.01
                layer.effect: Defocus { amount: col.soft }
                width: parent.width
                spacing: 10

                // thumbnail
                Item {
                    id: thumbBox
                    Layout.fillWidth: true
                    readonly property real ratio: img.implicitWidth > 0 ? img.implicitHeight / img.implicitWidth : 0.5625
                    Layout.preferredHeight: Math.round(Math.max(110, Math.min(200, width * ratio)))

                    Rectangle {
                        anchors.fill: parent
                        radius: 14
                        color: Qt.rgba(1, 1, 1, 0.06)
                        visible: img.status !== Image.Ready
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: root.type === "rec" ? "movie" : "image"
                            iconSize: 28
                            color: Theme.textDim
                        }
                    }
                    Image {
                        id: img
                        anchors.fill: parent
                        source: root.thumb
                        sourceSize.width: 600
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        cache: false
                        visible: GraphicsInfo.api === GraphicsInfo.Software
                    }
                    // round the painted image itself (not the box), so portrait shots keep
                    // their rounded corners too (falls back to plain Image in software mode)
                    Item {
                        id: painted
                        anchors.centerIn: parent
                        width: img.paintedWidth
                        height: img.paintedHeight
                        // comes into focus when it has loaded (a recording's still arrives late)
                        readonly property real soft: Theme.defocus(seen.value)
                        opacity: Theme.emerge(seen.value)
                        layer.enabled: visible && width > 0 && soft > 0.01
                        layer.effect: Defocus { amount: painted.soft }
                        Spring { id: seen; target: img.status === Image.Ready ? 1 : 0; omega: 17; damping: 1; kick: 0.35; epsilon: 0.002 }
                        Rectangle {
                            id: mask
                            anchors.fill: parent
                            radius: 14
                            visible: false
                            layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software
                        }
                        Loader {
                            anchors.fill: parent
                            active: GraphicsInfo.api !== GraphicsInfo.Software
                            sourceComponent: Item {
                                anchors.fill: parent
                                ShaderEffectSource {
                                    id: imgSrc
                                    anchors.fill: parent
                                    sourceItem: img
                                    sourceRect: Qt.rect((img.width - img.paintedWidth) / 2, (img.height - img.paintedHeight) / 2,
                                                        img.paintedWidth, img.paintedHeight)
                                    visible: false
                                }
                                MultiEffect {
                                    anchors.fill: parent
                                    source: imgSrc
                                    visible: img.status === Image.Ready
                                    maskEnabled: true
                                    maskSource: mask
                                }
                            }
                        }
                        // recordings: a small play glyph on a black disc
                        Rectangle {
                            visible: root.type === "rec" && img.status === Image.Ready
                            anchors.centerIn: parent
                            width: 40; height: 40; radius: 20
                            color: Qt.rgba(0, 0, 0, 0.6)
                            MaterialSymbol { anchors.centerIn: parent; text: "play_arrow"; fill: 1; iconSize: 24 }
                        }
                    }
                    TapHandler {
                        onTapped: root.openFile()
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        text: root.copied ? "Copied" : root.fileName
                        color: Theme.textDim
                        elide: Text.ElideMiddle
                        font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
                    }
                    Act { icon: root.copied ? "check" : "content_copy"; onClicked: root.copy() }
                    Act { icon: "edit"; visible: root.type === "shot"; onClicked: root.edit() }
                    Act { icon: "edit_note"; visible: root.type === "shot"; onClicked: root.toNotebook() }
                    Act { icon: "folder_open"; onClicked: root.reveal() }
                    Act { icon: "open_in_new"; onClicked: root.openFile() }
                    Act { icon: "delete"; hot: Theme.red; onClicked: root.remove() }
                }
            }
        }
    }

    component Act: Item {
        id: act
        property string icon: ""
        property color hot: Theme.text
        signal clicked()
        implicitWidth: 32
        implicitHeight: 32
        scale: press.value
        Touch { id: press; down: actMouse.pressed; depth: 0.14 }
        Rectangle {
            anchors.fill: parent
            radius: 16
            color: Theme.hover
            opacity: actMouse.containsMouse ? 1 : 0
            Behavior on opacity { Anim { duration: Theme.durSmall } }
        }
        SwapSymbol {
            anchors.centerIn: parent
            text: act.icon
            iconSize: 18
            color: actMouse.containsMouse ? act.hot : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
        }
        MouseArea {
            id: actMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: act.clicked()
        }
    }
}
