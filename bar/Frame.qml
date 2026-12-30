pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs

// Black frame around each screen with rounded inner corners (Caelestia style).
// 4 thin edge strips per monitor (which reserve exclusiveZone: Theme.frame); the top and bottom
// strips extend inward by Theme.frameRadius to draw the concave corner fillets and host the
// pocket corner hover sensors — 4 surfaces/monitor instead of 8+3.
Scope {
    Variants {
        model: Quickshell.screens

        Scope {
            id: perScreen
            required property ShellScreen modelData
            readonly property real t: Theme.frame
            readonly property real r: Theme.frameRadius
            readonly property real cs: t + r
            readonly property bool landscape: (modelData?.width ?? 0) >= (modelData?.height ?? 0)
            readonly property bool fullscreenActive: Hyprland.monitorFor(modelData)?.activeWorkspace?.hasFullscreen ?? false
            readonly property bool sensorsActive: landscape && !fullscreenActive

            // Top edge + top-left/top-right fillets + top-right ("tr") pocket hover sensor
            PanelWindow {
                id: topEdge
                screen: perScreen.modelData
                WlrLayershell.namespace: "quickshell:verticalshell-frame"
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                exclusiveZone: perScreen.t
                implicitHeight: perScreen.cs
                color: "transparent"
                anchors { top: true; left: true; right: true }

                IdleInhibitor { window: topEdge; enabled: BarState.caffeine }

                mask: Region {
                    item: perScreen.sensorsActive ? trSensor : null
                    Region { item: perScreen.sensorsActive ? trHole : null; shape: RegionShape.Ellipse; intersection: Intersection.Subtract }
                }

                Rectangle {
                    anchors { top: parent.top; left: parent.left; right: parent.right }
                    height: perScreen.t
                    color: Theme.bg
                }
                FrameCorner { x: perScreen.t; y: perScreen.t; rotation: 0 }
                FrameCorner { x: topEdge.width - perScreen.cs; y: perScreen.t; rotation: 90 }

                Item {
                    id: trSensor
                    x: topEdge.width - perScreen.cs; y: 0
                    width: perScreen.cs; height: perScreen.cs
                    HoverHandler {
                        id: trHover
                        enabled: perScreen.sensorsActive && Config.modules.notifs
                        onHoveredChanged: if (hovered) trEnter.restart(); else trEnter.stop()
                    }
                    Timer {
                        id: trEnter; interval: 220
                        onTriggered: if (trHover.hovered && perScreen.sensorsActive) BarState.cornerHover(perScreen.modelData.name, "tr")
                    }
                }
                Item {
                    id: trHole
                    width: perScreen.r * 2; height: perScreen.r * 2
                    x: topEdge.width - perScreen.t - width
                    y: perScreen.t
                }
            }

            // Bottom edge + bottom-left/bottom-right fillets + "bl" / "br" pocket hover sensors
            PanelWindow {
                id: bottomEdge
                screen: perScreen.modelData
                WlrLayershell.namespace: "quickshell:verticalshell-frame"
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                exclusiveZone: perScreen.t
                implicitHeight: perScreen.cs
                color: "transparent"
                anchors { bottom: true; left: true; right: true }

                mask: Region {
                    item: perScreen.sensorsActive ? blSensor : null
                    Region { item: perScreen.sensorsActive ? brSensor : null }
                    Region { item: perScreen.sensorsActive ? blHole : null; shape: RegionShape.Ellipse; intersection: Intersection.Subtract }
                    Region { item: perScreen.sensorsActive ? brHole : null; shape: RegionShape.Ellipse; intersection: Intersection.Subtract }
                }

                Rectangle {
                    anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                    height: perScreen.t
                    color: Theme.bg
                }
                FrameCorner { x: perScreen.t; y: 0; rotation: 270 }
                FrameCorner { x: bottomEdge.width - perScreen.cs; y: 0; rotation: 180 }

                Item {
                    id: blSensor
                    x: 0; y: 0
                    width: perScreen.cs; height: perScreen.cs
                    HoverHandler {
                        id: blHover
                        enabled: perScreen.sensorsActive && Config.leftPocketActive
                        onHoveredChanged: if (hovered) blEnter.restart(); else blEnter.stop()
                    }
                    Timer {
                        id: blEnter; interval: 220
                        onTriggered: if (blHover.hovered && perScreen.sensorsActive) BarState.cornerHover(perScreen.modelData.name, "bl")
                    }
                }
                Item {
                    id: blHole
                    width: perScreen.r * 2; height: perScreen.r * 2
                    x: perScreen.t
                    y: bottomEdge.height - perScreen.t - height
                }

                Item {
                    id: brSensor
                    x: bottomEdge.width - perScreen.cs; y: 0
                    width: perScreen.cs; height: perScreen.cs
                    HoverHandler {
                        id: brHover
                        enabled: perScreen.sensorsActive && Config.modules.rightPocket
                        onHoveredChanged: if (hovered) brEnter.restart(); else brEnter.stop()
                    }
                    Timer {
                        id: brEnter; interval: 220
                        onTriggered: if (brHover.hovered && perScreen.sensorsActive) BarState.cornerHover(perScreen.modelData.name, "br")
                    }
                }
                Item {
                    id: brHole
                    width: perScreen.r * 2; height: perScreen.r * 2
                    x: bottomEdge.width - perScreen.t - width
                    y: bottomEdge.height - perScreen.t - height
                }
            }

            // Left & right edges
            PanelWindow {
                screen: perScreen.modelData
                WlrLayershell.namespace: "quickshell:verticalshell-frame"
                WlrLayershell.layer: WlrLayer.Top
                exclusiveZone: perScreen.t
                implicitWidth: perScreen.t
                color: Theme.bg
                mask: Region {}
                anchors { left: true; top: true; bottom: true }
            }
            PanelWindow {
                screen: perScreen.modelData
                WlrLayershell.namespace: "quickshell:verticalshell-frame"
                WlrLayershell.layer: WlrLayer.Top
                exclusiveZone: perScreen.t
                implicitWidth: perScreen.t
                color: Theme.bg
                mask: Region {}
                anchors { right: true; top: true; bottom: true }
            }
        }
    }
}
