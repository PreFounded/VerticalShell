pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.dash.right

// One app's notifications (a Notifs group): the latest one, plus a count badge when the app
// posted several. Used by the top-right pocket (popup: true, with a timeout hairline) and by
// the inbox. Click = act on it (default action, else focus the app's window; then it's
// dismissed). Chevron = expand (full text, extra actions, the rest of the group, each
// clickable). Swipe sideways, the x, or middle click dismisses the whole group.
// Motion: everything about the card's presence is three springs. `arrive` brings it into focus,
// `leave` takes it out of focus, `slide` is the swipe: 1:1 under the pointer, then thrown with
// the pointer's own speed. All of them can be turned around at any moment.
Item {
    id: card
    required property var g            // Notifs group
    readonly property var w: g?.latest ?? null  // the wrapper being shown (newest of the group)
    readonly property var older: g?.items ? g.items.slice(1, 7) : []
    readonly property var extraActions: w?.actions ? w.actions.filter(a => a.identifier !== "default") : []
    property bool popup: false
    property bool paused: false         // pocket hovered: hold the timeout
    property bool expanded: false
    readonly property bool hovered: hover.hovered
    // final height (not animated): lists size the pocket from this, while the card itself
    // springs to it with the pocket's own resize spring, so both move in lockstep
    readonly property real targetHeight: body.implicitHeight + 24
    readonly property bool flung: flung_

    implicitHeight: bg.height
    clip: false

    Spring { id: heightSpring; target: card.targetHeight; omega: Theme.springSize; damping: 1; kick: 0.3 }

    // ------------------------------------------------------------ presence
    property bool leaving: false        // set by the list when the group is gone
    function appear() { if (!Theme.reducedMotion) { arrive.value = 0; arrive.velocity = 0; arrive.target = 0; arrive.target = 1; } }
    Spring { id: arrive; target: 1; omega: 16; damping: 0.74; kick: 0.3; epsilon: 0.002 }
    Spring { id: leave; target: card.leaving ? 1 : 0; omega: 20; damping: 1; kick: 0.4; epsilon: 0.002 }
    readonly property real away: Math.min(1, Math.abs(swipe) / Math.max(1, width))
    readonly property real soft: Math.max(Theme.defocus(arrive.value), Theme.defocus(1 - leave.value),
                                          Theme.defocus(1 - Math.max(0, away - 0.12)))

    // ------------------------------------------------------------ timeout (popups only)
    // counts down from the newest notification: a repeat arriving restarts it
    property real elapsed: 0
    property bool expired: false
    readonly property real life: (card.w?.timeout ?? 0) > 0 ? Math.max(0, 1 - elapsed / card.w.timeout) : 1
    onWChanged: { elapsed = 0; expired = false }
    // alone, its time runs out along the pocket's edge; with company each card keeps its own hairline
    readonly property bool alone: popup && Notifs.popupGroups.length === 1 && Notifs.popupGroups[0] === g
    Binding { target: Notifs; property: "popupLife"; value: card.life; when: card.alone && !card.expired }
    FrameAnimation {
        running: card.popup && (card.w?.timeout ?? 0) > 0 && !card.expired
                 && !(card.paused || card.hovered || card.expanded || drag.active)
        onTriggered: {
            card.elapsed += frameTime * 1000;
            if (card.w && card.elapsed >= card.w.timeout) {
                card.expired = true;
                if (card.g?.items) Notifs.hidePopups(card.g.items);
            }
        }
    }

    // ------------------------------------------------------------ swipe to dismiss
    readonly property real swipe: slide.value
    property bool flung_: false
    Spring { id: slide; omega: 18; damping: card.flung_ ? 1 : 0.82; kick: 0.45; epsilon: 0.2 }
    // hand the card to the spring at the pointer's speed (px/s), never slower than the kick
    function release(to, speed) {
        if (!Theme.reducedMotion) { slide.velocity = speed; slide.settled = false; }
        slide.target = to;
        if (slide.value !== to) slide.settled = false;
    }
    function fling(dir, speed) {
        if (flung_) return;
        flung_ = true;
        // aimed past the edge, so it is still moving when it goes out of sight
        release(dir * width * 1.5, speed ?? 0);
        flingTimer.restart();
    }
    // dismiss once it's gone; the list then only closes the gap (no second exit animation)
    Timer { id: flingTimer; interval: 260; onTriggered: if (card.g?.items) Notifs.dismissAll(card.g.items) }

    Rectangle {
        id: bg
        x: card.swipe
        width: card.width
        height: heightSpring.value
        radius: 16
        color: hover.hovered ? Qt.rgba(1, 1, 1, 0.105) : Qt.rgba(1, 1, 1, 0.07)
        border.width: 1
        border.color: (card.w?.critical ?? false) && !card.popup ? Qt.rgba(1, 0.27, 0.23, 0.55) : Qt.rgba(1, 1, 1, 0.05)
        opacity: Theme.emerge(arrive.value) * Math.max(0, 1 - leave.value * 1.15) * (1 - card.away * 0.9)
        scale: (0.9 + 0.1 * arrive.value) * (1 - 0.08 * leave.value)
        layer.enabled: visible && opacity > 0.01 && card.soft > 0.01
        layer.effect: Defocus { amount: card.soft }
        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
        clip: true

        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        DragHandler {
            id: drag
            target: null
            xAxis.enabled: true
            yAxis.enabled: false
            property real startSwipe: 0
            onActiveChanged: {
                if (active) {
                    // caught, even mid-throw: it stops where the pointer took hold of it
                    flingTimer.stop();
                    card.flung_ = false;
                    startSwipe = card.swipe - activeTranslation.x;
                    return;
                }
                // where it would coast to at this speed decides; flicking it back cancels
                const v = speed, to = card.swipe + v * 0.11;
                if (Math.abs(to) > 100 && to * card.swipe > 0) card.fling(to > 0 ? 1 : -1, v);
                else card.release(0, v);
            }
            // own speed estimate: centroid.velocity is already cleared when the drag ends
            property real speed: 0
            property real _at: 0
            onActiveTranslationChanged: {
                if (!active) return;
                const to = startSwipe + activeTranslation.x, now = Date.now(), dt = now - _at;
                if (dt > 80) speed = 0;
                else if (dt > 0) speed = speed * 0.6 + (to - slide.value) / dt * 1000 * 0.4;
                if (dt > 0) _at = now;
                slide.target = to;
                slide.snap();
            }
        }
        TapHandler {
            acceptedButtons: Qt.LeftButton
            onTapped: if (!card.flung_ && card.w) Notifs.activate(card.w)
        }
        TapHandler {
            acceptedButtons: Qt.MiddleButton
            onTapped: card.fling(1)
        }

        RowLayout {
            id: body
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 11

            // icon: notification image if any (with the app icon as a badge), else app icon
            Item {
                Layout.alignment: Qt.AlignTop
                implicitWidth: 38; implicitHeight: 38
                Rectangle {
                    id: iconCircle
                    anchors.fill: parent
                    radius: width / 2
                    color: Qt.rgba(1, 1, 1, 0.08)
                    visible: !bigImg.ready
                    Image {
                        id: appImg
                        anchors.centerIn: parent
                        width: 22; height: 22
                        sourceSize: Qt.size(44, 44)
                        source: card.w?.icon ?? ""
                        visible: status === Image.Ready
                        asynchronous: true
                    }
                    MaterialSymbol {
                        anchors.centerIn: parent
                        visible: !appImg.visible
                        text: (card.w?.critical ?? false) ? "priority_high" : "notifications"
                        iconSize: 20
                        fill: 1
                        color: (card.w?.critical ?? false) ? Theme.red : Theme.textDim
                    }
                }
                Image {
                    id: bigImg
                    readonly property bool ready: status === Image.Ready
                    anchors.fill: parent
                    source: card.w?.image ?? ""
                    sourceSize: Qt.size(76, 76)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: bigImg.ready && GraphicsInfo.api === GraphicsInfo.Software
                }
                Rectangle {
                    id: imgMask
                    anchors.fill: parent
                    radius: 12
                    visible: false
                    layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software
                }
                Loader {
                    anchors.fill: parent
                    active: GraphicsInfo.api !== GraphicsInfo.Software
                    sourceComponent: MultiEffect {
                        anchors.fill: parent
                        source: bigImg
                        visible: bigImg.ready
                        maskEnabled: true
                        maskSource: imgMask
                    }
                }
                Image {
                    visible: bigImg.ready && appImg.status === Image.Ready
                    anchors { right: parent.right; bottom: parent.bottom; margins: -3 }
                    width: 16; height: 16
                    sourceSize: Qt.size(32, 32)
                    source: bigImg.ready ? (card.w?.icon ?? "") : ""
                    asynchronous: true
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 100   // fill the card; never grow to the title's full width
                spacing: 2

                RowLayout {
                    id: titleRow
                    Layout.fillWidth: true
                    spacing: 6
                    Text {
                        id: titleText
                        // explicit width: its natural width when it fits, elided only when the row
                        // is really short (layout-driven fill used to elide short titles early)
                        TextMetrics { id: titleMetrics; font: titleText.font; text: titleText.text }
                        readonly property real natural: Math.ceil(titleMetrics.advanceWidth) + 2
                        Layout.fillWidth: true
                        Layout.minimumWidth: 24
                        Layout.preferredWidth: natural
                        Layout.maximumWidth: natural
                        text: (card.w?.summary ?? "").length ? card.w.summary : (card.w?.appName ?? "")
                        color: Theme.text
                        elide: Text.ElideRight
                        font { family: Theme.font; pixelSize: 13; weight: Font.DemiBold }
                    }
                    // stacked repeats from the same app
                    Rectangle {
                        visible: (card.g?.size ?? 0) > 1
                        implicitWidth: Math.max(18, countText.implicitWidth + 10)
                        implicitHeight: 16
                        radius: 8
                        color: Qt.rgba(1, 1, 1, 0.14)
                        // a repeat landing on the stack nudges the badge
                        readonly property int size: card.g?.size ?? 0
                        onSizeChanged: if (size > 2 && !Theme.reducedMotion) { bump.velocity = 6; bump.settled = false; }
                        scale: bump.value
                        Spring { id: bump; target: 1; omega: Theme.pressOmega; damping: 0.45; epsilon: 0.002 }
                        Text {
                            id: countText
                            anchors.centerIn: parent
                            text: card.g?.size ?? 0
                            color: Theme.text
                            font { family: Theme.font; pixelSize: 10; weight: Font.DemiBold }
                        }
                    }
                    Text {
                        id: agoText
                        text: card.w ? "• " + Notifs.ago(card.w.time) : ""
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: 11 }
                    }
                    Item { Layout.fillWidth: true }
                    // close (hover) + expand chevron
                    Rectangle {
                        implicitWidth: 20; implicitHeight: 20; radius: 10
                        opacity: Math.min(1, xShow.value * 1.4)
                        scale: (0.6 + 0.4 * xShow.value) * xPress.value
                        Spring { id: xShow; target: hover.hovered ? 1 : 0; omega: Theme.glideOmega; damping: Theme.glideDamping; retract: true; closeOmega: 26; epsilon: 0.002 }
                        Touch { id: xPress; down: xMouse.pressed; depth: 0.14 }
                        color: xMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(1, 1, 1, 0.08)
                        MaterialSymbol { anchors.centerIn: parent; text: "close"; iconSize: 14 }
                        MouseArea {
                            id: xMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.fling(1)
                        }
                    }
                    // the only way to expand/collapse (a click on the card acts on it)
                    Rectangle {
                        visible: card.expanded || bodyText.truncated || card.extraActions.length > 0 || (card.g?.size ?? 0) > 1
                        implicitWidth: 22; implicitHeight: 22; radius: 11
                        color: chevMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                        scale: chevPress.value
                        Touch { id: chevPress; down: chevMouse.pressed; depth: 0.14 }
                        Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "expand_more"
                            iconSize: 18
                            color: chevMouse.containsMouse ? Theme.text : Theme.textDim
                            rotation: turn.value * 180
                            layer.enabled: !turn.settled && !Theme.software      // native text rasterises badly at an angle
                            layer.smooth: true
                            Spring { id: turn; target: card.expanded ? 1 : 0; omega: Theme.glideOmega; damping: Theme.glideDamping; epsilon: 0.002 }
                        }
                        MouseArea {
                            id: chevMouse
                            anchors.fill: parent
                            anchors.margins: -3
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.expanded = !card.expanded
                        }
                    }
                }
                Text {
                    id: bodyText
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: card.w?.body ?? ""
                    color: Qt.rgba(0.96, 0.96, 0.97, 0.68)
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    maximumLineCount: card.expanded ? 8 : 1
                    elide: Text.ElideRight
                    font { family: Theme.font; pixelSize: 12 }
                }
                // actions and the rest of the group come into focus as the card makes room
                Spring { id: more; target: card.expanded ? 1 : 0; omega: 15; damping: 1; kick: 0.2; retract: true; closeOmega: 38; epsilon: 0.002 }
                Loader {
                    id: actionLoader
                    readonly property real soft: Theme.defocus(more.value)
                    active: (card.expanded || more.value > 0.01) && card.extraActions.length > 0
                    opacity: Theme.emerge(more.value)
                    layer.enabled: visible && opacity > 0.01 && actionLoader.soft > 0.01
                    layer.effect: Defocus { amount: actionLoader.soft }
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    visible: card.expanded && card.extraActions.length > 0
                    sourceComponent: Flow {
                        width: actionLoader.width
                        spacing: 6
                        Repeater {
                            model: card.extraActions
                            Rectangle {
                                id: act
                                required property var modelData
                                implicitWidth: actText.implicitWidth + 22
                                implicitHeight: 26
                                radius: 13
                                color: actMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.2) : Qt.rgba(1, 1, 1, 0.1)
                                scale: actPress.value
                                Touch { id: actPress; down: actMouse.pressed }
                                Text {
                                    id: actText
                                    anchors.centerIn: parent
                                    text: act.modelData?.text ?? ""
                                    color: Theme.text
                                    font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
                                }
                                MouseArea {
                                    id: actMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (act.modelData) act.modelData.invoke()
                                }
                            }
                        }
                    }
                }
                // the rest of the group (expanded): each row acts on its own notification,
                // middle click dismisses just that one
                Loader {
                    id: olderLoader
                    readonly property real soft: Theme.defocus(more.value)
                    active: (card.expanded || more.value > 0.01) && card.older.length > 0
                    opacity: Theme.emerge(more.value)
                    layer.enabled: visible && opacity > 0.01 && olderLoader.soft > 0.01
                    layer.effect: Defocus { amount: olderLoader.soft }
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    visible: card.expanded && card.older.length > 0
                    sourceComponent: ColumnLayout {
                        width: olderLoader.width
                        spacing: 2
                        Repeater {
                            model: card.older
                            Rectangle {
                                id: row
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: rowCol.implicitHeight + 10
                                radius: 9
                                color: rowMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(1, 1, 1, 0.03)
                                scale: rowPress.value
                                Touch { id: rowPress; down: rowMouse.pressed; depth: 0.025 }
                                Column {
                                    id: rowCol
                                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 9; rightMargin: 9 }
                                    spacing: 1
                                    Row {
                                        width: parent.width
                                        spacing: 6
                                        Text {
                                            id: rowAgo
                                            text: row.modelData ? Notifs.ago(row.modelData.time) : ""
                                            color: Theme.textDim
                                            font { family: Theme.font; pixelSize: 10 }
                                            anchors.baseline: rowTitle.baseline
                                        }
                                        Text {
                                            id: rowTitle
                                            width: parent.width - rowAgo.width - 6
                                            text: (row.modelData?.summary ?? "").length ? row.modelData.summary : (row.modelData?.appName ?? "")
                                            color: Theme.text
                                            elide: Text.ElideRight
                                            font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
                                        }
                                    }
                                    Text {
                                        width: parent.width
                                        visible: text.length > 0
                                        text: row.modelData?.body ?? ""
                                        color: Qt.rgba(0.96, 0.96, 0.97, 0.6)
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                        font { family: Theme.font; pixelSize: 11 }
                                    }
                                }
                                MouseArea {
                                    id: rowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: e => {
                                        if (!row.modelData) return;
                                        if (e.button === Qt.MiddleButton) Notifs.dismiss(row.modelData);
                                        else Notifs.activate(row.modelData);
                                    }
                                }
                            }
                        }
                        Text {
                            visible: (card.g?.size ?? 0) > card.older.length + 1
                            text: `+${Math.max(0, (card.g?.size ?? 0) - card.older.length - 1)} more`
                            color: Theme.textDim
                            font { family: Theme.font; pixelSize: 11 }
                        }
                    }
                }
            }
        }

        // timeout hairline
        Rectangle {
            visible: card.popup && (card.w?.timeout ?? 0) > 0
            anchors { left: parent.left; bottom: parent.bottom; leftMargin: 16; bottomMargin: 1 }
            height: 2
            radius: 1
            width: (parent.width - 32) * card.life
            color: Theme.text
            opacity: card.alone ? 0 : 0.4
            Behavior on opacity { Anim { duration: Theme.durSmall } }
        }
    }
}
