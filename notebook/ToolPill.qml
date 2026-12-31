pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import qs.light

// Notebook tools: a small black pill in the Capture pill's look, sitting just under the book.
// One highlight glides between tools (two edges on separate springs); then the five inks (the
// chosen one grows to full size and full strength, a small mark rises under it); then the size,
// shown as a ramp of five dots with the current step lit in the ink colour. Keys are printed
// beside each group instead of tooltips. It dims while a stroke is being drawn.
//   P pen  H highlighter  E eraser  T text  A arrow  V select  |  1-5 ink  |  [ ] size
Item {
    id: root

    readonly property var tools: [
        { icon: "ink_pen", key: "P", value: "pen" },
        { icon: "ink_highlighter", key: "H", value: "hl" },
        { icon: "ink_eraser", key: "E", value: "erase" },
        { icon: "text_fields", key: "T", value: "text" },
        { icon: "north_east", key: "A", value: "arrow" },
        { icon: "arrow_selector_tool", key: "V", value: "select" }
    ]
    property bool quiet: false          // set by Book while hidden under a fullscreen app (no thocks)
    readonly property color hi:Qt.rgba(WallPalette.a.r, WallPalette.a.g, WallPalette.a.b, 0.26)
    readonly property real cell: 50
    readonly property color curInk: NotebookStore.inks[NotebookStore.colorIndex] ?? Theme.text

    implicitWidth: body.width
    implicitHeight: body.height
    width: implicitWidth
    height: implicitHeight

    // fade while drawing (a spring, no easing)
    Spring { id: fade; target: NotebookStore.drawing ? 0.2 : 1; omega: 14; damping: 1; kick: 0 }
    opacity: fade.value

    readonly property int idx: Math.max(0, tools.findIndex(t => t.value === NotebookStore.tool))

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
        id: body
        height: 48
        width: row.implicitWidth + 24
        radius: height / 2
        color: Theme.bg

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8

            // tools
            Item {
                width: root.tools.length * root.cell
                height: 36
                anchors.verticalCenter: parent.verticalCenter
                Rectangle {
                    x: le.value + 2
                    width: Math.max(8, re.value - le.value - 4)
                    height: parent.height
                    radius: height / 2
                    color: root.hi
                }
                Row {
                    Repeater {
                        model: root.tools
                        Item {
                            id: cellItem
                            required property var modelData
                            required property int index
                            readonly property bool on: cellItem.index === root.idx
                            width: root.cell
                            height: 36
                            Row {
                                anchors.centerIn: parent
                                spacing: 3
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: cellItem.modelData.icon
                                    iconSize: 19
                                    fill: cellItem.on ? 1 : 0
                                    color: cellItem.on || cm.containsMouse ? Theme.text : Theme.textDim
                                    Behavior on color { ColorAnimation { duration: Theme.durSmall } }
                                }
                                KeyHint {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: cellItem.modelData.key
                                    lit: cellItem.on
                                }
                            }
                            MouseArea {
                                id: cm
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (!root.quiet) Sfx.nb("nb_tool_" + cellItem.index, 2, { cat: "nb_ui", gap: 60 });
                                    NotebookStore.setTool(cellItem.modelData.value);
                                }
                            }
                        }
                    }
                }
            }

            Gap {}

            // inks: the chosen one full size and strength with a small mark under it
            Row {
                spacing: 0
                anchors.verticalCenter: parent.verticalCenter
                Repeater {
                    model: NotebookStore.inks
                    Item {
                        id: sw
                        required property color modelData
                        required property int index
                        readonly property bool on: sw.index === NotebookStore.colorIndex
                        width: 24; height: 36
                        Spring { id: grow; target: sw.on ? 1 : 0; omega: 20; damping: 0.7; kick: 0.3 }
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 18 - height / 2 - 2
                            width: 10 + grow.value * 7
                            height: width
                            radius: width / 2
                            color: sw.modelData
                            opacity: 0.72 + grow.value * 0.28
                        }
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 30 - 3 * grow.value
                            width: 8 * grow.value; height: 2; radius: 1
                            color: Theme.text
                            opacity: 0.8 * grow.value
                            visible: grow.value > 0.02
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!root.quiet) Sfx.nb("nb_color_" + sw.index, 2, { cat: "nb_ui", gap: 60 });
                                NotebookStore.colorIndex = sw.index;
                            }
                        }
                    }
                }
                KeyHint { anchors.verticalCenter: parent.verticalCenter; text: "1–5"; leftPadding: 5 }
            }

            Gap {}

            // size: five dots of rising size, the current step lit in the ink colour
            Row {
                spacing: 5
                anchors.verticalCenter: parent.verticalCenter
                Row {
                    spacing: 3
                    anchors.verticalCenter: parent.verticalCenter
                    Repeater {
                        model: 5
                        Item {
                            id: st
                            required property int index
                            readonly property bool on: st.index === NotebookStore.sizeStep
                            width: 12; height: 36
                            Spring { id: lit; target: st.on ? 1 : 0; omega: 22; damping: 0.8; kick: 0.3 }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 3 + st.index * 2 + lit.value * 1.5
                                height: width
                                radius: width / 2
                                color: Qt.rgba(Theme.text.r + (root.curInk.r - Theme.text.r) * lit.value,
                                               Theme.text.g + (root.curInk.g - Theme.text.g) * lit.value,
                                               Theme.text.b + (root.curInk.b - Theme.text.b) * lit.value, 1)
                                opacity: 0.28 + lit.value * 0.72
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (!root.quiet) Sfx.nb("nb_size_" + st.index, 2, { cat: "nb_ui", gap: 60 });
                                    NotebookStore.sizeStep = st.index;
                                }
                            }
                        }
                    }
                }
                KeyHint { anchors.verticalCenter: parent.verticalCenter; text: "[ ]"; rightPadding: 4 }
            }
        }
    }

    // its edge takes the ink you are holding
    CardLight {
        target: body
        tint: root.curInk
        energy: 0.8
    }

    component Gap: Item { width: 2; height: 1 }
    component KeyHint: Text {
        property bool lit: false
        color: Qt.rgba(0.96, 0.95, 0.93, lit ? 0.85 : 0.58)
        font { family: Theme.font; pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.4 }
    }
}
