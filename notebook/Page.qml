pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// One page as it sits in the book: paper underneath, then either that day's half of the spread
// (PageCanvas, owned by the ink side) or the title page the book opens on. The page-turn leaf
// captures these as textures, so a turning page is exactly what was lying there.
Item {
    id: root
    property string day: ""
    property string half: "left"        // "left" | "right"
    property string kind: "day"         // "day" | "title"
    property bool interactive: false
    readonly property alias canvas: canvasLoader.item

    Paper {
        anchors.fill: parent
        gutter: root.half === "left" ? 1 : -1
        grid: Math.round(24 * root.width / NotebookStore.pageW * 10) / 10
        dotR: 1.15 * root.width / NotebookStore.pageW
        seed: root.half === "left" ? 1.3 : 7.9
    }

    // date header, printed on the paper under the ink: weekday + full date on the left page,
    // how long ago on the right, so you always know which day you are on
    readonly property bool dated: root.kind === "day" && root.day !== ""
    readonly property real u: width / 620
    readonly property date dayDate: {
        const p = root.day.split("-");
        return p.length === 3 ? new Date(+p[0], +p[1] - 1, +p[2]) : new Date();
    }
    readonly property int daysAgo: {
        const t = new Date();
        const a = new Date(t.getFullYear(), t.getMonth(), t.getDate());
        return Math.round((a - root.dayDate) / 86400000);
    }
    readonly property string agoText: daysAgo <= 0 ? "today" : daysAgo === 1 ? "yesterday" : daysAgo + " days ago"
    // the right page carries the short date too, so whichever page a turn uncovers first says
    // where you are going
    readonly property string rightText: daysAgo <= 0 ? agoText : Qt.formatDate(dayDate, "ddd d MMM") + "  ·  " + agoText
    readonly property int itemCount: canvasLoader.item ? canvasLoader.item.count : 0

    Column {
        visible: root.dated && root.half === "left"
        x: 44 * root.u
        y: 34 * root.u
        spacing: 1 * root.u
        Text {
            text: Qt.formatDate(root.dayDate, "dddd")
            color: Theme.bookInkDim
            font { family: Theme.font; pixelSize: 13 * root.u; weight: Font.Medium; letterSpacing: 3 * root.u; capitalization: Font.AllUppercase }
        }
        Text {
            text: Qt.formatDate(root.dayDate, "d MMMM yyyy")
            color: Theme.bookInk
            font { family: Theme.font; pixelSize: 26 * root.u; weight: Font.Light }
        }
    }
    Text {
        visible: root.dated && root.half === "right"
        anchors.right: parent.right
        anchors.rightMargin: 44 * root.u
        y: 38 * root.u
        text: root.rightText
        color: root.daysAgo <= 0 ? WallPalette.a : Theme.bookInkDim
        font { family: Theme.font; pixelSize: 13 * root.u; weight: Font.Medium; letterSpacing: 3 * root.u; capitalization: Font.AllUppercase }
    }

    // a blank day says so, faintly, instead of looking like nothing loaded (gone with the first mark)
    Spring { id: blank; target: root.dated && root.half === "right" && root.itemCount === 0 ? 1 : 0; omega: 12; damping: 1; kick: 0 }
    Column {
        visible: blank.value > 0.01
        opacity: blank.value
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -20 * root.u
        spacing: 8 * root.u
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.daysAgo <= 0 ? "nothing here yet" : "nothing kept this day"
            color: Theme.bookInkDim
            opacity: 0.55
            font { family: Theme.font; pixelSize: 12 * root.u; weight: Font.Medium; letterSpacing: 3 * root.u; capitalization: Font.AllUppercase }
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: root.daysAgo <= 0
            text: "write anywhere  ·  T to type  ·  Ctrl+V to paste"
            color: Theme.bookInkDim
            opacity: 0.38
            font { family: Theme.font; pixelSize: 12 * root.u; weight: Font.Normal; letterSpacing: 0.5 * root.u }
        }
    }

    Loader {
        id: canvasLoader
        anchors.fill: parent
        active: root.kind === "day" && root.day !== ""
        sourceComponent: PageCanvas {
            day: root.day
            half: root.half
            interactive: root.interactive
        }
    }

    Loader {
        anchors.fill: parent
        active: root.kind === "title"
        sourceComponent: TitlePage {}
    }
}
