pragma ComponentBehavior: Bound
import QtQuick

// Text that changes the way iOS does it: the old string loses focus and lifts away while the
// new one comes into focus in its place. Width follows on a spring, so neighbours glide.
Item {
    id: root
    property string text: ""
    property color color: Theme.text
    property font font
    property int alignment: Text.AlignLeft
    property real maxWidth: 10000
    property bool instant: false          // skip the morph (first show, live digits)

    property string _shown: ""
    property string _old: ""
    property color _oldColor: color

    implicitWidth: width_.value
    implicitHeight: now.implicitHeight

    Component.onCompleted: { _shown = text; t.snap(); }
    onTextChanged: {
        if (text === _shown) return;
        if (instant || _shown === "" || Theme.reducedMotion || !root.visible) {
            _shown = text;
            _old = "";
            t.snap();
            return;
        }
        _old = _shown;
        _shown = text;
        t.launch(0, 1);
    }

    Spring { id: t; target: 1; omega: 17; damping: 0.9; kick: 0.3; onSettledChanged: if (settled) root._old = "" }
    Spring {
        id: width_
        target: Math.min(root.maxWidth, now.implicitWidth)
        omega: Theme.glideOmega; damping: 0.85; epsilon: 0.1
        onTargetChanged: if (!root.visible) snap()
    }

    component Line: Text {
        id: line
        property real soft: 0
        anchors.verticalCenter: parent.verticalCenter
        x: root.alignment === Text.AlignRight ? root.width - width
            : root.alignment === Text.AlignHCenter ? (root.width - width) / 2 : 0
        width: Math.min(implicitWidth, root.maxWidth)
        elide: Text.ElideRight
        color: root.color
        font: root.font
        renderType: Text.NativeRendering
        layer.enabled: visible && opacity > 0.01 && soft > 0.01
        layer.effect: Defocus { amount: line.soft }
    }
    Line {
        id: was
        visible: root._old !== "" && opacity > 0.005
        text: root._old
        soft: Theme.defocus(1 - t.value)
        opacity: Math.max(0, 1 - t.value * 2.6)
        anchors.verticalCenterOffset: -3 * t.value
    }
    Line {
        id: now
        text: root._shown
        soft: root._old === "" ? 0 : Theme.defocus(t.value)
        readonly property real late: Math.max(0, (t.value - 0.2) / 0.8)   // the old line is out of the way first
        opacity: root._old === "" ? 1 : Theme.emerge(late)
        anchors.verticalCenterOffset: root._old === "" ? 0 : 3 * (1 - t.value)
    }
}
