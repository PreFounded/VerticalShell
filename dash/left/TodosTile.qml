pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.dash

// Every open todo, about five and a half rows at a time: the half row says there is more. Scrolls
// with the wheel or a drag, fades at the cut edge. Tap the circle to complete, tap a title that
// doesn't fit to read all of it. Hidden entirely while the backend is offline.
Tile {
    id: root
    readonly property var todos: LifeStats.todos?.list ?? []
    readonly property var byId: {
        const m = {};
        for (const t of todos) m[t.id] = t;
        return m;
    }
    readonly property int count: LifeStats.todos?.count ?? 0
    readonly property real rowHeight: 28
    readonly property real maxList: rowHeight * 5.5
    property var openId: null           // the one row showing its full title
    property real openExtra: 0
    readonly property real wantList: todos.length ? Math.min(maxList, todos.length * rowHeight + (openId !== null ? openExtra : 0)) : 22
    readonly property bool moving: !listH.settled
    readonly property color surface: Qt.rgba(0.07, 0.07, 0.07, 1)   // the tile over black, for the fades

    FontMetrics { id: titleMetrics; font { family: Theme.font; pixelSize: 13 } }

    implicitHeight: pad * 2 + label.height + 8 + listH.value
    onTodosChanged: if (openId !== null && !byId[openId]) { openId = null; openExtra = 0; }

    Spring { id: listH; target: root.wantList; omega: Theme.springSize; damping: 1; kick: 0.3; epsilon: 0.05 }

    TileLabel {
        id: label
        anchors { left: parent.left; top: parent.top }
        icon: "checklist"
        text: "Todos"
        tint: Theme.accent
    }
    Text {
        anchors { right: parent.right; verticalCenter: label.verticalCenter }
        visible: root.count > 0
        text: root.count
        color: Theme.textDim
        font { family: Theme.font; pixelSize: 12; weight: Font.Medium; features: { "tnum": 1 } }
    }
    Text {
        anchors { left: parent.left; top: label.bottom; topMargin: 8 }
        visible: root.todos.length === 0
        text: "All clear"
        color: Theme.textDim
        font { family: Theme.font; pixelSize: 13 }
    }

    ListView {
        id: list
        anchors { left: parent.left; right: parent.right; top: label.bottom; topMargin: 8 }
        height: listH.value
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height + 1
        cacheBuffer: 320
        // plain ids, not the objects: every refresh brings new objects, and rows would be reused
        // for the wrong todo (and the scroll position lost)
        model: ScriptModel { values: root.todos.map(t => t.id) }
        displaced: Transition { Anim { property: "y"; duration: Theme.reducedMotion ? 90 : 300 } }

        WheelScroll { id: wheel; list: list; step: root.rowHeight * 2 }

        delegate: Item {
            id: row
            required property var modelData
            property var todo: ({ title: "" })
            readonly property var live: root.byId[modelData] ?? null
            onLiveChanged: if (live) todo = live      // keeps its text while it leaves
            Component.onCompleted: if (live) todo = live
            Component.onDestruction: if (root.openId === modelData) { root.openId = null; root.openExtra = 0; }
            readonly property string due: todo.due ?? ""
            readonly property bool open: root.openId === modelData
            property bool leaving: false
            width: ListView.view.width
            height: root.rowHeight + (open ? Math.max(0, title.implicitHeight - title.lineHeightPx) : 0)
            Behavior on height { Anim { duration: Theme.reducedMotion ? 90 : 300 } }
            opacity: leaving ? 0 : 1
            Behavior on opacity { Anim { duration: Theme.durSmall } }

            Rectangle {
                id: check
                anchors.left: parent.left
                y: (root.rowHeight - height) / 2
                width: 16; height: 16; radius: 8
                scale: checkPress.value
                readonly property bool lit: cm.containsMouse || row.leaving
                Press { id: checkPress; down: cm.pressed; depth: 0.16 }
                color: lit ? Theme.green : "transparent"
                border.width: lit ? 0 : 1.5
                border.color: row.due === "overdue" ? Theme.red : Qt.rgba(1, 1, 1, 0.3)
                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "check"
                    iconSize: 12
                    color: "#000"
                    opacity: check.lit ? 1 : 0
                    Behavior on opacity { Anim { duration: Theme.durSmall } }
                }
                MouseArea {
                    id: cm
                    anchors { fill: parent; margins: -6 }
                    enabled: !row.leaving
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { row.leaving = true; done.start(); }
                }
                Timer { id: done; interval: Theme.durSmall; onTriggered: LifeStats.completeTodo(row.todo) }
                // the backend didn't take it: the refresh still lists it, so it comes back
                Connections {
                    target: LifeStats
                    function onDataChanged() {
                        if (row.leaving && !done.running && root.byId[row.modelData]) row.leaving = false;
                    }
                }
            }
            Text {
                id: title
                readonly property real lineHeightPx: titleMetrics.height
                anchors { left: check.right; leftMargin: 10; right: meta.left; rightMargin: meta.width > 0 ? 8 : 0 }
                y: (root.rowHeight - lineHeightPx) / 2
                text: row.todo.title
                wrapMode: row.open ? Text.Wrap : Text.NoWrap
                maximumLineCount: row.open ? 5 : 1
                elide: Text.ElideRight
                color: Theme.text
                font { family: Theme.font; pixelSize: 13 }
                MouseArea {
                    anchors { fill: parent; topMargin: -4; bottomMargin: -4 }
                    enabled: title.truncated || row.open
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (row.open) { root.openId = null; root.openExtra = 0; return; }
                        root.openId = row.modelData;
                        root.openExtra = Qt.binding(() => row.open ? Math.max(0, title.implicitHeight - title.lineHeightPx) : 0);
                    }
                }
            }
            Row {
                id: meta
                anchors.right: parent.right
                y: (root.rowHeight - height) / 2
                spacing: 6
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: (row.todo.tag ?? "") !== ""
                    width: tagText.implicitWidth + 12; height: 16; radius: 8
                    color: Qt.rgba(1, 1, 1, 0.08)
                    Text {
                        id: tagText
                        anchors.centerIn: parent
                        text: row.todo.tag ?? ""
                        color: Theme.textDim
                        font { family: Theme.font; pixelSize: Theme.textCaption; weight: Font.Medium }
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: text !== ""
                    text: row.due === "overdue" ? "Overdue" : row.due === "today" ? "Today" : row.due
                    color: row.due === "overdue" ? Theme.red : row.due === "today" ? Theme.orange : Theme.textDim
                    font { family: Theme.font; pixelSize: 11; weight: Font.Medium }
                }
            }
        }
    }

    // cut edges fade into the tile, only on the side that has more
    Repeater {
        model: 2
        Rectangle {
            id: fade
            required property int index
            readonly property bool upper: index === 0
            readonly property bool shown: upper ? list.contentY - list.originY > 2 : list.contentHeight - list.height - list.contentY + list.originY > 2
            x: list.x
            y: upper ? list.y : list.y + list.height - height
            width: list.width
            height: 26
            opacity: shown ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { Anim { duration: Theme.durSmall } }
            gradient: Gradient {
                GradientStop { position: fade.upper ? 0 : 1; color: root.surface }
                GradientStop { position: fade.upper ? 1 : 0; color: Qt.rgba(root.surface.r, root.surface.g, root.surface.b, 0) }
            }
        }
    }

    // scroll position, in the tile's own margin
    Rectangle {
        readonly property real span: Math.max(1, list.contentHeight - list.height)
        x: list.x + list.width + 5
        y: list.y + (list.height - height) * Math.max(0, Math.min(1, (list.contentY - list.originY) / span))
        width: 3; radius: 1.5
        height: Math.max(24, list.height * Math.min(1, list.height / Math.max(1, list.contentHeight)))
        color: Qt.rgba(1, 1, 1, 0.28)
        opacity: list.interactive && (hov.hovered || list.moving || wheel.moving) ? 1 : 0
        Behavior on opacity { Anim { duration: Theme.durSmall } }
    }
    HoverHandler { id: hov }
}
