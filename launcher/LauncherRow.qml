pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services as Services

// Single 44px result row inside the launcher tray.
// Expects item = { id, title, subtitle, icon, iconKind, badge }.
Item {
    id: row

    required property var item
    required property int index
    property bool selected: false

    readonly property string iconKind: (item && item.iconKind) ? String(item.iconKind) : "symbol"
    readonly property string iconValue: (item && item.icon) ? String(item.icon) : ""
    readonly property string titleText: (item && item.title) ? String(item.title) : ""
    readonly property string subtitleText: (item && item.subtitle) ? String(item.subtitle) : ""
    readonly property string badgeText: (item && item.badge) ? String(item.badge) : ""
    readonly property bool hasSubtitle: subtitleText.length > 0
    readonly property bool hasBadge: badgeText.length > 0

    height: 44
    implicitHeight: 44

    Item {
        anchors {
            fill: parent
            leftMargin: 16
            rightMargin: 16
        }

        // Left icon (24x24)
        Item {
            id: iconBox
            width: 24
            height: 24
            anchors {
                left: parent.left
                verticalCenter: parent.verticalCenter
            }

            Image {
                id: appIcon
                anchors.fill: parent
                visible: row.iconKind === "app" && status === Image.Ready
                source: row.iconKind === "app" && row.iconValue.length > 0
                    ? Quickshell.iconPath(row.iconValue, true)
                    : ""
                sourceSize: Qt.size(24, 24)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                retainWhileLoading: true
                smooth: true
            }

            RoundImage {
                anchors.fill: parent
                visible: row.iconKind === "cover"
                radius: 6
                color: Qt.rgba(1, 1, 1, 0.08)
                backdrop: row.selected ? "#141414" : Theme.bg
                source: row.iconKind === "cover" ? "file://" + row.iconValue : ""
                sourceSize: Qt.size(48, 48)
            }

            MaterialSymbol {
                anchors.centerIn: parent
                visible: (row.iconKind === "app" && appIcon.status !== Image.Ready)
                    || row.iconKind === "symbol"
                text: row.iconKind === "symbol" && row.iconValue.length > 0
                    ? row.iconValue
                    : "apps"
                iconSize: 20
                fill: row.selected ? 1 : 0
                color: row.selected ? Theme.text : Theme.textDim
                Behavior on fill { NumberAnimation { duration: Theme.durSmall; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: Theme.durSmall } }
            }

            Text {
                anchors.centerIn: parent
                visible: row.iconKind === "glyph"
                text: row.iconValue
                color: Theme.text
                font {
                    family: Theme.font
                    pixelSize: 18
                }
            }
        }

        // Right side: optional badge pill and subtle return hint when selected
        Row {
            id: rightRow
            anchors {
                right: parent.right
                verticalCenter: parent.verticalCenter
            }
            spacing: 6

            Rectangle {
                visible: row.hasBadge
                anchors.verticalCenter: parent.verticalCenter
                height: 20
                width: badgeLabel.implicitWidth + 12
                radius: 6
                color: Qt.rgba(1, 1, 1, 0.08)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.11)

                Text {
                    id: badgeLabel
                    anchors.centerIn: parent
                    text: row.badgeText
                    color: Theme.textDim
                    font {
                        family: Theme.fontMono
                        pixelSize: Theme.textCaption
                        features: ({ "tnum": 1 })
                    }
                }
            }

            Text {
                visible: row.selected
                anchors.verticalCenter: parent.verticalCenter
                text: row.item?.hint ?? "↵"
                color: Theme.textDim
                opacity: 0.72
                font {
                    family: Theme.fontMono
                    pixelSize: Theme.textCaption
                }
            }
        }

        // Center column: title + optional subtitle
        Column {
            anchors {
                left: iconBox.right
                leftMargin: 12
                right: rightRow.left
                rightMargin: 10
                verticalCenter: parent.verticalCenter
            }
            spacing: row.hasSubtitle ? 1 : 0

            Text {
                width: parent.width
                text: row.titleText
                color: Theme.text
                elide: Text.ElideRight
                font {
                    family: Theme.font
                    pixelSize: Theme.textBody
                    weight: Font.Medium
                }
            }

            Text {
                visible: row.hasSubtitle
                width: parent.width
                text: row.subtitleText
                color: Theme.textDim
                elide: Text.ElideRight
                font {
                    family: Theme.font
                    pixelSize: Theme.textCaption
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: {
            if (Services.Launcher.selectedIndex !== row.index)
                Services.Launcher.selectedIndex = row.index;
        }
        onPositionChanged: {
            if (Services.Launcher.selectedIndex !== row.index)
                Services.Launcher.selectedIndex = row.index;
        }
        onClicked: Services.Launcher.activate(row.index)
    }
}
