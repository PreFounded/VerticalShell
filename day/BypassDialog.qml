import QtQuick
import qs
import qs.services

// One-line ask: a prompt, a filled text field (no outline) and Cancel / Confirm. Confirm stays
// disabled until the trimmed text is non-empty; Enter confirms under the same rule, Escape cancels
// (only the dialog, never the gate). Used for the bypass reason and for the snooze "what is this?".
// The caller owns the action: it gets confirmed(trimmedText) or cancelled().
//   BypassDialog { prompt: "Why skip it?"; confirmText: "Bypass"; onConfirmed: t => DayPlan.bypass("morning", t) }
Item {
    id: d

    property string prompt: "Why bypass?"
    property string placeholder: "type a reason"
    property string confirmText: "Bypass"
    property real size: 26
    property string fontFamily: Theme.font
    signal confirmed(string text)
    signal cancelled()

    readonly property string trimmed: input.text.trim()
    readonly property bool canConfirm: trimmed.length > 0
    readonly property alias inputText: input.text

    // Call when the dialog appears: clears the field and takes keyboard focus inside the surface.
    function open() {
        input.text = "";
        input.forceActiveFocus();
        Qt.callLater(() => { if (d.visible) input.forceActiveFocus(); });
    }
    onVisibleChanged: if (!visible) input.focus = false
    function confirm() {
        if (d.canConfirm) d.confirmed(d.trimmed);
    }

    implicitWidth: 760
    implicitHeight: col.implicitHeight

    Column {
        id: col
        width: parent.width
        spacing: Math.round(d.size * 0.8)

        Text {
            width: parent.width
            text: d.prompt
            color: Theme.text
            wrapMode: Text.WordWrap
            font { family: d.fontFamily; pixelSize: Math.round(d.size * 1.15); weight: Font.DemiBold }
        }

        Rectangle {
            id: field
            width: parent.width
            height: Math.round(d.size * 2.6)
            radius: height / 2
            // focus brightens the wash on a spring (same pattern as PillButton's hover)
            Spring { id: focusS; target: input.activeFocus ? 1 : 0; omega: 18; damping: 1; kick: 0.3 }
            color: Qt.rgba(1, 1, 1, 0.07 + 0.04 * focusS.value)

            TextInput {
                id: input
                anchors { fill: parent; leftMargin: d.size; rightMargin: d.size }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: WallPalette.a
                selectedTextColor: Theme.bg
                cursorVisible: activeFocus
                maximumLength: 200
                clip: true
                font { family: d.fontFamily; pixelSize: d.size }
                Keys.onReturnPressed: d.confirm()
                Keys.onEnterPressed: d.confirm()
                Keys.onEscapePressed: d.cancelled()
            }
            Text {
                anchors { fill: input }
                verticalAlignment: Text.AlignVCenter
                visible: input.text.length === 0
                text: d.placeholder
                color: Qt.rgba(1, 1, 1, 0.3)
                font { family: d.fontFamily; pixelSize: d.size }
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onPressed: mouse => { input.forceActiveFocus(); mouse.accepted = false; }
            }
        }

        Row {
            spacing: Math.round(d.size * 0.6)
            PillButton {
                text: d.confirmText
                primary: true
                size: d.size * 0.9
                fontFamily: d.fontFamily
                enabled: d.canConfirm
                onClicked: d.confirm()
            }
            PillButton {
                text: "Cancel"
                size: d.size * 0.9
                fontFamily: d.fontFamily
                onClicked: d.cancelled()
            }
        }
    }
}
