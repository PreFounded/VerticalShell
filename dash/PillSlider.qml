pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.dash.right

// Fat pill slider (iOS control-centre style). Icon rides inside the fill, value on the right.
// Drag, click or scroll. Emits moved(v) while dragging; `value` is 0..1.
// `chevron`: a small round button at the right end (e.g. pick the audio output); it turns
// when `expanded`.
// Motion: under the pointer the fill is 1:1; any jump (a click away from the current level, keys,
// scroll, the volume changing elsewhere) is taken up by a spring, so it can be grabbed mid-glide.
// Pulled past either end the whole pill gives a few px, thins a touch, and springs back.
Item {
    id: root
    property real value: 0
    property string icon: "volume_up"
    property bool muted: false
    property color tint: Theme.text
    property bool chevron: false
    property bool expanded: false
    signal moved(real v)
    signal iconClicked()
    signal chevronClicked()

    implicitHeight: 40
    activeFocusOnTab: true
    Keys.onLeftPressed: moved(Math.max(0, value - 0.05))
    Keys.onRightPressed: moved(Math.min(1, value + 0.05))
    Keys.onSpacePressed: iconClicked()
    Keys.onReturnPressed: iconClicked()
    readonly property real shown: dragging ? dragValue : value
    property bool dragging: false
    property real dragValue: 0
    readonly property real chevW: chevron ? implicitHeight + 6 : 0

    // fill position = shown + gap. `gap` absorbs jumps and springs to 0, keeping its velocity.
    readonly property real pos: Math.max(0, Math.min(1, shown + gap.value))
    property real _lastShown: 0
    property bool _ready: false
    property bool _grab: false          // the press itself may jump; the drag after it may not
    Component.onCompleted: { _lastShown = shown; _ready = true }
    onShownChanged: {
        const d = _lastShown - shown;
        _lastShown = shown;
        if (!_ready || Theme.reducedMotion || (dragging && !_grab)) return;
        gap.value += d;
        const launch = -0.3 * gap.omega * gap.value;
        if (gap.velocity * -gap.value < launch * -gap.value) gap.velocity = launch;
        gap.settled = false;
    }
    Spring { id: gap; omega: Theme.glideOmega; damping: 0.86; epsilon: 0.001 }

    // rubber band, px past the left (-) or right (+) end; approaches `give`, never reaches it
    readonly property real give: 5
    property real pull: 0
    Spring {
        id: rubber
        target: root.dragging ? root.pull : 0
        omega: root.dragging ? 48 : 26
        damping: root.dragging ? 1 : 0.5
        epsilon: 0.02
    }
    function track_(x) {
        dragValue = valueAt(x);
        const over = x < 0 ? x : Math.max(0, x - trackBox.width);
        pull = over / (1 + Math.abs(over) / give) * 0.9;
        moved(dragValue);
    }

    Item {
        id: trackBox
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: parent.right; rightMargin: root.chevW }

        Rectangle {
            id: track
            readonly property real thin: Math.abs(rubber.value) * 0.16
            x: Math.min(0, rubber.value)
            y: thin
            width: parent.width + Math.abs(rubber.value)
            height: parent.height - thin * 2
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.08)
            border.width: root.activeFocus ? 1.5 : 0
            border.color: Qt.rgba(1, 1, 1, 0.45)
            clip: true

            Rectangle {
                id: fill
                height: parent.height
                radius: height / 2
                width: Math.max(height, parent.width * root.pos)
                color: root.muted ? Qt.rgba(1, 1, 1, 0.18) : root.tint
                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            }
        }

        SwapSymbol {
            id: glyph
            x: 13 + rubber.value * 0.5
            anchors.verticalCenter: parent.verticalCenter
            text: root.icon
            iconSize: 19
            fill: 1
            color: root.muted ? Theme.text : Theme.inkOnLight
            scale: iconPress.value
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            Touch { id: iconPress; down: iconMouse.pressed; depth: 0.14 }
        }
        Text {
            anchors { right: parent.right; rightMargin: 14 - rubber.value * 0.5; verticalCenter: parent.verticalCenter }
            text: Math.round(root.shown * 100)
            color: root.pos > 0.9 && !root.muted ? Theme.inkOnLight : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            font { family: Theme.font; pixelSize: Theme.textSub; weight: Font.DemiBold; features: { "tnum": 1 } }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: e => { root.dragValue = root.value; root.dragging = true; root._grab = true; root.track_(e.x); root._grab = false }
            onPositionChanged: e => { if (pressed) root.track_(e.x) }
            onReleased: { root.dragging = false; root.pull = 0 }
            onCanceled: { root.dragging = false; root.pull = 0 }
            onWheel: e => root.moved(Math.max(0, Math.min(1, root.value + (e.angleDelta.y > 0 ? 0.05 : -0.05))))
        }
        MouseArea {
            id: iconMouse
            x: 4; width: 36; height: parent.height
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.iconClicked()
        }
    }

    function valueAt(x) { return Math.max(0, Math.min(1, x / trackBox.width)) }

    Rectangle {
        visible: root.chevron
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        width: root.implicitHeight; height: width; radius: width / 2
        color: root.expanded ? Qt.rgba(1, 1, 1, 0.16) : (chevMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.08))
        scale: chevPress.value
        Touch { id: chevPress; down: chevMouse.pressed; depth: 0.1 }
        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
        MaterialSymbol {
            anchors.centerIn: parent
            text: "expand_more"
            iconSize: 20
            color: Theme.text
            rotation: turn.value * 180
            layer.enabled: !turn.settled && !Theme.software      // native text rasterises badly at an angle
            layer.smooth: true
            Spring { id: turn; target: root.expanded ? 1 : 0; omega: Theme.glideOmega; damping: Theme.glideDamping; epsilon: 0.002 }
        }
        MouseArea {
            id: chevMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.chevronClicked()
        }
    }
}
