pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell.Widgets

// A picture with rounded corners that also works in the software renderer. Real clipping needs a
// shader; without one the corners are painted over in `backdrop`, the colour behind the picture.
Item {
    id: root
    property alias source: img.source
    property alias sourceSize: img.sourceSize
    property alias fillMode: img.fillMode
    property alias cache: img.cache
    property alias retainWhileLoading: img.retainWhileLoading
    readonly property alias status: img.status
    property real radius: 6
    property color backdrop: Theme.bg
    property color backdropEnd: backdrop         // at the bottom, over a vertical gradient
    property color color: "transparent"         // shows until there is a picture

    Rectangle {
        anchors.fill: parent
        visible: Theme.software && root.status !== Image.Ready
        color: root.color
        radius: root.radius
    }
    Image {
        id: img
        parent: clip.item?.contentItem ?? root
        anchors.fill: parent
        asynchronous: true
        fillMode: Image.PreserveAspectCrop
    }
    Loader {
        id: clip
        anchors.fill: parent
        active: !Theme.software
        sourceComponent: ClippingRectangle {
            color: root.color
            radius: root.radius
        }
    }
    Loader {
        anchors.fill: parent
        active: Theme.software && root.radius > 0 && root.status === Image.Ready
        sourceComponent: Shape {
            id: corners
            readonly property real r: Math.min(root.radius, width / 2, height / 2)
            ShapePath {
                fillGradient: LinearGradient {
                    x1: 0; x2: 0; y1: 0; y2: corners.height
                    GradientStop { position: 0; color: root.backdrop }
                    GradientStop { position: 1; color: root.backdropEnd }
                }
                strokeWidth: -1
                fillRule: ShapePath.OddEvenFill
                PathRectangle { x: -0.5; y: -0.5; width: corners.width + 1; height: corners.height + 1 }
                PathRectangle { width: corners.width; height: corners.height; radius: corners.r }
            }
        }
    }
}
