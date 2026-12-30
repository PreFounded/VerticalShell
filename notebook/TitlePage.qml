import QtQuick
import qs
import qs.services

// The first page the cover reveals: today, set like a journal's title page. It curls over onto
// today's spread right after the cover lands.
Item {
    id: root
    readonly property date now: new Date()
    readonly property real u: width / 620        // layout unit (page px at full size)
    readonly property int count: NotebookStore.keptCount    // days with something on them, as on disk

    Column {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -24 * root.u
        spacing: 2 * root.u

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDate(root.now, "dddd")
            color: Theme.bookInkDim
            font { family: Theme.font; pixelSize: 26 * root.u; weight: Font.Light; letterSpacing: 1.5 * root.u }
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDate(root.now, "d")
            color: Theme.bookInk
            font { family: Theme.font; pixelSize: 168 * root.u; weight: Font.Thin; features: { "tnum": 1 } }
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDate(root.now, "MMMM yyyy")
            color: Theme.bookInkDim
            font { family: Theme.font; pixelSize: 22 * root.u; weight: Font.Normal; letterSpacing: 2 * root.u }
        }
    }

    // a dot of wallpaper colour, like the one mark on an otherwise blank title page
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 120 * root.u
        width: 7 * root.u; height: width; radius: width / 2
        color: WallPalette.a
    }
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 72 * root.u
        text: root.count <= 0 ? "first page" : root.count === 1 ? "1 day kept" : root.count + " days kept"
        color: Theme.bookInkDim
        opacity: 0.8
        font { family: Theme.font; pixelSize: 14 * root.u; weight: Font.Medium; letterSpacing: 3 * root.u; capitalization: Font.AllUppercase }
    }
}
