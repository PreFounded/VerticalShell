pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import qs

// Notebook: a daily two-page spread that comes out of the notch. State only; the book itself is
// notebook/Book.qml, hosted inside the Bar window (the notch morphs into a mouth, `book` mode in
// bar/Bar.qml, and the book slides out of it). Pages, ink and storage: NotebookStore + PageCanvas.
//   mode        "idle" | "out"  (the intent; Book plays the choreography toward it, reversibly)
//   currentDay  "YYYY-MM-DD" of the spread showing (committed when a page turn lands)
//   days        NotebookStore.days: days with entries, always incl. today
//   next/prev   turn to the neighbouring day that has entries; goToday turns (or opens) to today
// Book listens to navRequested, so a turn can be reversed or queued mid-flight.
// IPC: qs -c verticalshell ipc call notebook toggle|open|close|goToday
// Shortcut: GlobalShortcut verticalshell:notebook; Super+Alt+B runs the ipc toggle (keybinds.lua).
Singleton {
    id: root

    property string mode: "idle"
    property string currentDay: NotebookStore.today()
    readonly property var days: NotebookStore.days
    readonly property string today: NotebookStore._today
    readonly property bool out: mode === "out"
    readonly property int before: days.filter(d => d < currentDay).length
    readonly property int after: days.filter(d => d > currentDay).length
    // where the book floats (offset of its centre from the screen centre); kept for the session
    property real dragX: 0
    property real dragY: 0

    signal navRequested(string what)     // "next" | "prev" | "today"
    signal refused(string why)           // open() said no: the notch shows why (bar/Bar.qml)

    function open() {
        if (!Config.modules.notebook || out) return;
        if (DayPlan.gateMode !== "none") {
            refused(DayPlan.gateReason !== "" ? "Notebook waits · " + DayPlan.gateReason : "Notebook waits for the gate");
            return;
        }
        NotebookStore.refresh();
        // (a fresh book opens on today and sets currentDay itself; one caught on its way back
        // in just reopens where it was)
        mode = "out";
    }
    // where a screenshot sent to the notebook lands: the day on the open spread, else today
    function captureDay() { return out ? currentDay : NotebookStore.today(); }

    // midnight while the book is out: today moves on (one timer to the next local midnight;
    // it only runs while the book is out, so nothing ticks while it is put away)
    function _msToMidnight() {
        const now = new Date();
        const next = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, 0, 0, 0, 500);
        return Math.max(1000, next.getTime() - now.getTime());
    }
    Timer {
        id: midnight
        running: Config.modules.notebook && root.out
        repeat: true
        // (setting the interval of a running Timer restarts it with the new one)
        onRunningChanged: if (running) interval = root._msToMidnight()
        onTriggered: { NotebookStore.refresh(); interval = root._msToMidnight(); }
    }
    function close() { mode = "idle"; }
    function toggle() { if (out) close(); else open(); }
    function next() { if (out) navRequested("next"); }
    function prev() { if (out) navRequested("prev"); }
    function goToday() { if (out) navRequested("today"); else open(); }

    IpcHandler {
        target: "notebook"
        function toggle(): void { root.toggle() }
        function open(): void { root.open() }
        function close(): void { root.close() }
        function goToday(): void { root.goToday() }
        function next(): void { root.next() }
        function prev(): void { root.prev() }
        function state(): string { return `mode=${root.mode} day=${root.currentDay} days=${root.days.length} before=${root.before} after=${root.after}` }
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "notebook"
        description: "Notebook: the daily spread out of the notch"
        onPressed: root.toggle()
    }
}
