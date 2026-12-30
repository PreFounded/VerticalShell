pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services

// Notch Drop card: content of the top notch while it is morphed into the capture card (Bar.qml,
// mode "todo"). Laid out at the card's final size; Bar clips it to the moving notch and drives
// `reveal`. The field fades in over 200 ms and the chips slide in with a stagger once the notch is
// mostly open; closing plays the same in reverse. State lives in services/TodoDrop.qml.
Item {
    id: card

    property real reveal: 0                 // 0..1, from the notch's travel toward the card size
    property bool active: false             // the notch is targeting the card
    readonly property bool contentOn: active && reveal > 0.45

    implicitWidth: 560
    implicitHeight: 108                     // below the frame band

    function focusField() { if (!field.activeFocus) field.forceActiveFocus(); }
    function syncText() {
        if (field.text !== TodoDrop.text) field.text = TodoDrop.text;
        field.cursorPosition = field.text.length;
    }

    property real chipsT: 0
    readonly property real chipDur: 240
    readonly property real chipsTotal: chipDur + 3 * Theme.chipStagger
    function chipT(i) { return Math.max(0, Math.min(1, (chipsT * chipsTotal - i * Theme.chipStagger) / chipDur)) }
    onContentOnChanged: {
        chipsAnim.stop();
        chipsAnim.to = contentOn ? 1 : 0;
        chipsAnim.duration = Math.max(60, (contentOn ? chipsTotal : chipsTotal * 0.7) * Math.abs(chipsAnim.to - chipsT));
        chipsAnim.start();
    }
    NumberAnimation { id: chipsAnim; target: card; property: "chipsT"; easing.type: Easing.OutCubic }

    Connections {
        target: TodoDrop
        function onOpened() { card.syncText(); card.focusField(); }
        function onNudge() { errPulse.restart(); }
        function onTextChanged() { if (field.text !== TodoDrop.text) field.text = TodoDrop.text; }
    }

    Item {
        id: fieldRow
        x: 24
        y: 16
        width: parent.width - 48
        height: 36
        opacity: card.contentOn ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.durSmall; easing.type: Easing.OutCubic } }

        // the same ring the todo list uses: this is where the item will live
        Rectangle {
            id: ring
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: 18; height: 18; radius: 9
            color: "transparent"
            border.width: 1.5
            border.color: field.text.trim() !== "" ? Theme.accent : Qt.rgba(1, 1, 1, 0.3)
            Behavior on border.color { ColorAnimation { duration: Theme.durSmall } }
        }
        TextInput {
            id: field
            anchors { left: ring.right; leftMargin: 14; right: parent.right; verticalCenter: parent.verticalCenter }
            color: Theme.text
            selectionColor: Qt.rgba(1, 0.62, 0.67, 0.35)
            selectedTextColor: Theme.text
            cursorVisible: activeFocus
            maximumLength: 300
            clip: true
            focus: true
            enabled: card.active
            font { family: Theme.font; pixelSize: 24; weight: Font.Medium }
            cursorDelegate: Rectangle { width: 2; color: Theme.accent; visible: field.cursorVisible }
            onTextChanged: TodoDrop.setText(text)
            Keys.onPressed: event => {
                const k = event.key;
                if (k === Qt.Key_Escape) TodoDrop.hide();
                else if (k === Qt.Key_Return || k === Qt.Key_Enter) TodoDrop.submit();
                else if (k === Qt.Key_Tab) TodoDrop.cyclePreset(1);
                else if (k === Qt.Key_Backtab) TodoDrop.cyclePreset(-1);
                else { event.accepted = false; return; }
                event.accepted = true;
            }
        }
        Text {
            anchors.fill: field
            verticalAlignment: Text.AlignVCenter
            visible: field.text.length === 0
            text: "What's next?"
            color: Qt.rgba(1, 1, 1, 0.34)
            font: field.font
        }
    }

    // live chips
    Item {
        id: chipRow
        x: 24
        y: fieldRow.y + fieldRow.height + 14
        width: parent.width - 48
        height: 26
        transform: Translate { x: errShake.x }

        readonly property bool hasDue: TodoDrop.parsed.due !== null && TodoDrop.parsed.chip !== ""
        readonly property bool onlyPhrase: TodoDrop.fresh && TodoDrop.parseError !== "" && TodoDrop.text.trim() !== ""

        Row {
            anchors.left: parent.left
            spacing: 8
            NotchChip {
                t: card.chipT(0)
                icon: chipRow.onlyPhrase ? "edit" : chipRow.hasDue ? "event" : "event_busy"
                label: chipRow.onlyPhrase ? "Add a title" : chipRow.hasDue ? TodoDrop.parsed.chip : "No due date"
                fg: chipRow.onlyPhrase ? Theme.orange : chipRow.hasDue ? Theme.accent : Theme.textDim
                bg: chipRow.onlyPhrase ? Qt.rgba(1, 0.62, 0.04, 0.14)
                    : chipRow.hasDue ? Qt.rgba(1, 0.62, 0.67, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                key: !TodoDrop.parsed.phrase || TodoDrop.preset >= 0 ? "Tab" : ""
            }
            NotchChip {
                t: card.chipT(1)
                visible: TodoDrop.pending > 0
                icon: "cloud_upload"
                label: TodoDrop.pending + " waiting"
                fg: Theme.orange
                bg: Qt.rgba(1, 0.62, 0.04, 0.12)
            }
            NotchChip {
                t: card.chipT(TodoDrop.pending > 0 ? 2 : 1)
                icon: "list"
                label: "Personal"
                fg: Theme.textDim
                bg: "transparent"
            }
        }
        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 6
            opacity: card.chipT(3) * (field.text.trim() !== "" ? 1 : 0.45)
            Behavior on opacity { NumberAnimation { duration: Theme.durSmall } }
            NotchKeycap { label: "↵"; anchors.verticalCenter: parent.verticalCenter }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "add"
                color: Theme.textDim
                font { family: Theme.font; pixelSize: 12; weight: Font.Medium }
            }
        }

        // Enter on a bare phrase: the row slides 4 px and back
        QtObject { id: errShake; property real x: 0 }
        SequentialAnimation {
            id: errPulse
            NumberAnimation { target: errShake; property: "x"; to: 4; duration: 70; easing.type: Easing.OutCubic }
            NumberAnimation { target: errShake; property: "x"; to: 0; duration: 180; easing.type: Easing.OutCubic }
        }
    }
}
