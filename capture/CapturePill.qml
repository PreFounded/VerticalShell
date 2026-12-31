pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import qs.dash.right
import qs.light

// The capture controls: a floating black pill, bottom centre, that rises out of the bottom
// frame edge when the overlay opens (liquid, a hair of overshoot) and drops straight back into
// it on close or while you drag a selection. It only lives on the screen under the pointer.
//   [ shot | rec ]  [ region | window | screen ]  (audio)  (capture)  x
// Both switches are one highlight that glides between options; its two edges ride separate
// springs, the leading one quicker, so it stretches toward where it's going and settles.
// The controls come into focus left to right as the pill rises, and lose focus before it drops.
// Each control shows its key as a faint letter instead of a tooltip.
Item {
    id: root
    property real screenW: 0
    property real screenH: 0
    property bool shown: false
    signal captureRequested()
    signal notebookRequested()      // N: capture, then send the shot to today's notebook page

    // clipped at the frame line, so the pill emerges from behind the frame
    width: screenW
    height: Math.max(0, screenH - Theme.frame)
    clip: true
    visible: shown || rise.value > 0.002

    // The overlay creates the pill already `shown`; a spring born at its target has nothing to
    // do, so the rise starts one turn later, once the row has been laid out.
    property bool placed: false
    Component.onCompleted: Qt.callLater(() => { wSpring.snap(); placed = true; })
    Spring { id: rise; target: root.shown && root.placed ? 1 : 0; retract: true }
    Spring {
        id: surface
        target: root.shown && rise.value > 0.35 ? 1 : 0
        omega: 17; damping: 1; kick: 0.35; epsilon: 0.002
        retract: true; closeOmega: 40
    }
    // a control's share of the reveal; i = its place in the row
    function at(i) { return Math.max(0, Math.min(1, surface.value * 1.5 - i * 0.1)) }
    Spring { id: wSpring; omega: Theme.springSize; damping: 0.85; kick: 0.3; target: row.implicitWidth + 14
        onTargetChanged: if (rise.value < 0.5) snap() }

    readonly property color glow: WallPalette.a
    readonly property color hi: Qt.rgba(glow.r, glow.g, glow.b, 0.26)

    Rectangle {
        id: body
        width: wSpring.value
        height: 54
        radius: height / 2
        color: Theme.bg
        x: Math.round((root.width - width) / 2)
        y: root.height - rise.value * (height + 18)
        clip: true

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 4

            Segment {
                reveal: root.at(0)
                items: [
                    { icon: "photo_camera", key: "S", value: "shot" },
                    { icon: "videocam", key: "R", value: "rec" }
                ]
                current: Capture.mode
                onPicked: v => Capture.setMode(v)
            }
            Item { width: 8; height: 1 }
            Segment {
                reveal: root.at(1)
                items: [
                    { icon: "screenshot_region", key: "1", value: "region" },
                    { icon: "select_window", key: "2", value: "window" },
                    { icon: "screenshot_monitor", key: "3", value: "screen" }
                ]
                current: Capture.kind
                onPicked: v => Capture.setKind(v)
            }

            // audio: only in record mode; its slot opens and closes on a spring
            Item {
                id: audioSlot
                height: 40
                width: audioSpring.value * 58
                clip: true
                Spring { id: audioSpring; target: Capture.mode === "rec" ? 1 : 0; retract: true; omega: Theme.springSize }
                Control {
                    x: 4
                    icon: Capture.audio ? "volume_up" : "volume_off"
                    iconFill: Capture.audio ? 1 : 0
                    iconColor: Capture.audio ? Theme.text : Theme.textDim
                    key: "A"
                    reveal: Math.min(root.at(3), Math.max(0, audioSpring.value))
                    onClicked: Capture.toggleAudio()
                }
            }

            // notebook: only in shot mode; takes the capture straight to today's page
            Item {
                id: nbSlot
                height: 40
                width: nbSpring.value * 58
                clip: true
                Spring { id: nbSpring; target: Capture.mode === "shot" ? 1 : 0; retract: true; omega: Theme.springSize }
                Control {
                    x: 4
                    icon: "edit_note"
                    iconColor: Theme.textDim
                    key: "N"
                    reveal: Math.min(root.at(3), Math.max(0, nbSpring.value))
                    onClicked: root.notebookRequested()
                }
            }

            Item { width: 4; height: 1 }

            // capture: a shutter in shot mode, a record button in rec mode (the inner disc morphs)
            Item {
                id: primary
                width: 66; height: 40
                readonly property real soft: Theme.defocus(root.at(4))
                opacity: Theme.emerge(root.at(4))
                layer.enabled: soft > 0.01
                layer.effect: Defocus { amount: primary.soft }
                Touch { id: press; down: primaryMouse.pressed; depth: 0.12 }
                Item {
                    id: shutter
                    width: 36; height: 36
                    anchors.verticalCenter: parent.verticalCenter
                    x: 4
                    scale: press.value
                    Rectangle { anchors.fill: parent; radius: width / 2; color: Theme.text }
                    Rectangle { anchors.centerIn: parent; width: 30; height: 30; radius: 15; color: Theme.bg }
                    Rectangle {
                        anchors.centerIn: parent
                        readonly property real d: disc.value
                        Spring { id: disc; target: Capture.mode === "rec" ? 20 : 24; omega: Theme.glideOmega; damping: 0.6; epsilon: 0.02 }
                        width: d; height: d; radius: d / 2
                        color: Capture.mode === "rec" ? Theme.red : (primaryMouse.containsMouse ? Theme.text : Qt.rgba(0.96, 0.96, 0.97, 0.88))
                        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                    }
                }
                KeyHint { anchors.left: shutter.right; anchors.leftMargin: 6; anchors.verticalCenter: parent.verticalCenter; text: "↵" }
                MouseArea {
                    id: primaryMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.captureRequested()
                }
            }

            Control {
                reveal: root.at(5)
                icon: "close"
                key: "esc"
                iconColor: Theme.textDim
                onClicked: Capture.cancel()
            }
        }
    }

    CardLight {
        target: body
        tint: Capture.mode === "rec" ? Theme.red : WallPalette.rawA
        energy: root.shown && rise.value > 0.6 ? 0.85 : 0
        speed: Math.abs(rise.velocity) * 72 + Math.abs(wSpring.velocity)
    }

    // ------------------------------------------------------------------ pieces
    component KeyHint: Text {
        color: Qt.rgba(0.96, 0.96, 0.97, 0.32)
        font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
    }

    component Control: Item {
        id: ctl
        property string icon: ""
        property real iconFill: 0
        property color iconColor: Theme.text
        property string key: ""
        property real reveal: 1
        readonly property real soft: Theme.defocus(reveal)
        signal clicked()
        width: inner.implicitWidth + 20
        height: 40
        opacity: Theme.emerge(reveal)
        scale: ctlPress.value
        layer.enabled: soft > 0.01
        layer.effect: Defocus { amount: ctl.soft }
        Touch { id: ctlPress; down: ctlMouse.pressed; depth: 0.08 }
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: Theme.hover
            opacity: ctlMouse.containsMouse ? 1 : 0
            Behavior on opacity { Anim { duration: Theme.durSmall } }
        }
        Row {
            id: inner
            anchors.centerIn: parent
            spacing: 4
            SwapSymbol {
                anchors.verticalCenter: parent.verticalCenter
                text: ctl.icon
                iconSize: 20
                fill: ctl.iconFill
                color: ctl.iconColor
                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            }
            KeyHint { anchors.verticalCenter: parent.verticalCenter; text: ctl.key }
        }
        MouseArea {
            id: ctlMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: ctl.clicked()
        }
    }

    component Segment: Item {
        id: seg
        property var items: []
        property string current: ""
        signal picked(string v)
        readonly property real cell: 56
        readonly property int idx: Math.max(0, items.findIndex(i => i.value === current))
        implicitWidth: items.length * cell
        implicitHeight: 40
        width: implicitWidth
        height: implicitHeight
        property real reveal: 1
        readonly property real soft: Theme.defocus(reveal)
        opacity: Theme.emerge(reveal)
        layer.enabled: soft > 0.01
        layer.effect: Defocus { amount: seg.soft }

        // two edges, the leading one quicker: the highlight stretches, then catches up
        Spring { id: le; damping: 0.8; kick: 0.25 }
        Spring { id: re; damping: 0.8; kick: 0.25 }
        property int _last: -1
        onIdxChanged: move()
        Component.onCompleted: { move(); le.snap(); re.snap(); }
        function move() {
            const right = idx > _last;
            le.omega = right ? 14 : 24;
            re.omega = right ? 24 : 14;
            le.target = idx * cell;
            re.target = (idx + 1) * cell;
            _last = idx;
        }

        Rectangle {
            x: le.value + 2
            width: Math.max(8, re.value - le.value - 4)
            height: parent.height
            radius: height / 2
            color: root.hi
        }

        Row {
            Repeater {
                model: seg.items
                Item {
                    id: cellItem
                    required property var modelData
                    required property int index
                    readonly property bool on: cellItem.index === seg.idx
                    width: seg.cell
                    height: 40
                    scale: cellPress.value
                    Touch { id: cellPress; down: cellMouse.pressed; depth: 0.08 }
                    Row {
                        anchors.centerIn: parent
                        spacing: 3
                        SwapSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: cellItem.modelData.icon
                            iconSize: 20
                            fill: cellItem.on ? 1 : 0
                            color: cellItem.on || cellMouse.containsMouse ? Theme.text : Theme.textDim
                            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                        }
                        KeyHint { anchors.verticalCenter: parent.verticalCenter; text: cellItem.modelData.key }
                    }
                    MouseArea {
                        id: cellMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: seg.picked(cellItem.modelData.value)
                    }
                }
            }
        }
    }
}
