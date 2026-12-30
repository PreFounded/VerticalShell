import QtQuick
import qs

// Wheel scrolling for a list inside a pocket: notches move `step` pixels on a spring that keeps
// its speed between them, a touchpad moves it 1:1. Put it inside the ListView it scrolls.
WheelHandler {
    id: root
    required property ListView list
    property real step: 56
    readonly property bool moving: !scroll.settled

    enabled: list.interactive
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    onWheel: e => {
        // a list whose rows changed above the view no longer starts at 0
        const min = list.originY, max = min + Math.max(0, list.contentHeight - list.height);
        const keep = y => Math.max(min, Math.min(max, y));
        // a plain wheel reports pixels too on Wayland; only its angle comes in whole notches
        if (e.pixelDelta.y !== 0 && e.angleDelta.y % 120 !== 0) {
            scroll.target = keep(list.contentY - e.pixelDelta.y);
            scroll.snap();
            list.contentY = scroll.value;
            return;
        }
        const from = scroll.settled ? list.contentY : scroll.target;
        if (scroll.settled) { scroll.target = list.contentY; scroll.snap(); }
        scroll.target = keep(from - e.angleDelta.y / 120 * step);
    }

    property Spring scroll: Spring {
        omega: 20; damping: 1; kick: 0.3; epsilon: 0.05
        onValueChanged: if (!settled) root.list.contentY = value
        onSettledChanged: if (settled && !root.list.moving) root.list.contentY = value
    }
    // a drag takes over from the wheel
    property Connections drag: Connections {
        target: root.list
        function onMovementStarted() { root.scroll.target = root.list.contentY; root.scroll.snap(); }
    }
}
