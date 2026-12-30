pragma ComponentBehavior: Bound
import QtQuick

// Scale under the pointer: sinks when pressed, springs back past 1 and settles.
//   Press { id: press; down: mouse.pressed }   ...   scale: press.value
Spring {
    property bool down: false
    property real depth: 0.06
    target: down ? 1 - depth : 1
    omega: Theme.pressOmega
    damping: Theme.pressDamping
    kick: 0.3
    epsilon: 0.004
}
