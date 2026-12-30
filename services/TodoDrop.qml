pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import qs

// Notch Drop: quick todo capture. State and haven calls only; the surface is the top notch itself
// (bar/Bar.qml morphs into the card and the pill, bar/NotchTodo.qml + NotchTodoPill.qml are its
// content). Nothing here draws.
//   card    one field ("What's next?") and a live chip row: the due phrase haven finds as you type
//           (`haven todo --parse`), pending outbox lines. Tab cycles Today / Tonight / Tomorrow /
//           Next week while the text has no phrase. No phrase and no Tab = no due date.
//   Enter   the notch shrinks into a pill with the item and a pulsing dot; `haven todo add-json`
//           writes the outbox line, POSTs, drops the line on ok. Tick + bubble_fill on success.
//   failure the pill turns amber with the pending count (bubble_undo). The text stays: click the
//           pill (or open again) and it is back in the field; a resubmit reuses the outbox line.
//   Escape  morphs back into the notch; the typed text is kept for next time.
// Opening also runs `haven todo flush` (haven-todo-flush.timer does it every 5 min anyway).
// IPC (always `--` before the target): qs -c verticalshell ipc call -- todo show|hide|toggle|prefill TEXT
// Shortcut: GlobalShortcut verticalshell:todoDrop; Super+Alt+T runs the ipc toggle (keybinds.lua).
Singleton {
    id: root

    property string mode: "idle"            // "idle" | "card" | "pill"
    property string phase: ""               // pill: "busy" | "ok" | "fail"
    property string text: ""                // the field, kept until a todo is accepted
    property int preset: -1                 // Tab preset index, -1 = none
    readonly property var presets: ["today", "tonight", "tomorrow", "next week"]
    property var parsed: ({ title: "", due: null, chip: "", phrase: false })
    property string parsedFor: ""           // the text+preset that `parsed` belongs to
    property string parseError: ""
    property int pending: 0
    property string pillTitle: ""
    property string retryId: ""             // outbox line of the last failed submit
    property string retryCreated: ""
    property string lastError: ""
    readonly property bool open: mode === "card"
    readonly property bool busy: mode === "pill" && phase === "busy"
    readonly property bool fresh: parsedFor === parseKey()
    readonly property bool hasHaven: Config.expandPath(Config.commands.haven) !== ""
    readonly property string bin: hasHaven ? Config.expandPath(Config.commands.haven) : Quickshell.shellPath("scripts/life/local_todos.py")
    readonly property var binCmd: hasHaven ? [bin] : ["python3", bin]

    signal opened()
    signal ticked()
    signal nudge()

    function show() {
        if (DayPlan.gateMode !== "none" || busy || open) return;
        holdTimer.stop();
        mode = "card";
        flush();
        opened();
        reparse();
    }
    function hide() { if (open || (mode === "pill" && phase !== "busy")) mode = "idle"; }
    function toggle() { if (open) hide(); else show(); }
    function prefill(t) { root.text = t; show(); }
    function setText(t) { if (root.text !== t) root.text = t; }

    function cyclePreset(d) {
        if (parsed.phrase && fresh) return;   // the text already says when
        preset = ((preset + 1 + d + 5) % 5) - 1;
        reparse();
    }
    function parseKey() { return text + "\u0001" + preset; }
    function reparse() { parseDebounce.restart(); }

    function submit() {
        const t = text.trim();
        if (t === "" || busy) return;
        // only a phrase ("tomorrow 6pm"): say so in the chip row, keep the card
        if (fresh && parseError !== "") { root.nudge(); return; }
        const req = { text: t };
        if (preset >= 0 && !(fresh && parsed.phrase)) req.preset = presets[preset];
        if (retryId !== "") { req.id = retryId; if (retryCreated !== "") req.created = retryCreated; }
        pillTitle = fresh && parsed.title ? parsed.title : t;
        phase = "busy";
        mode = "pill";
        submitAt = Date.now();
        addComp.createObject(root, {
            command: root.hasHaven
                ? ["sh", "-c", "printf '%s\\n' \"$1\" | \"$2\" todo add-json", "sh", JSON.stringify(req), root.bin]
                : ["sh", "-c", "printf '%s\\n' \"$1\" | python3 \"$2\" add-json", "sh", JSON.stringify(req), root.bin],
            running: true
        });
    }

    property real submitAt: 0
    property var reply: null
    function settle(r) {
        root.pending = typeof r.pending === "number" ? r.pending : root.pending;
        if (r.ok) {
            root.phase = "ok";
            root.text = "";
            root.preset = -1;
            root.retryId = "";
            root.retryCreated = "";
            root.lastError = "";
            root.parsed = { title: "", due: null, chip: "", phrase: false };
            root.parsedFor = root.parseKey();
            Sfx.play("bubble_fill");
            root.ticked();
            LifeStats.refresh(true);
            holdTimer.interval = 1400;
        } else {
            root.phase = "fail";
            if (typeof r.id === "string" && r.id !== "") root.retryId = r.id;
            if (typeof r.created === "string") root.retryCreated = r.created;
            root.lastError = String(r.error ?? "not added");
            Sfx.play("bubble_undo");
            holdTimer.interval = 9000;
        }
        if (root.mode === "pill") holdTimer.restart();
    }
    // the progress dot shows for at least 500 ms, even when the lab answers at once
    Timer { id: replyDelay; onTriggered: if (root.reply) { const r = root.reply; root.reply = null; root.settle(r); } }
    Timer { id: holdTimer; onTriggered: if (root.mode === "pill") root.mode = "idle" }

    function lastJson(text) {
        try { return JSON.parse(String(text ?? "").trim().split("\n").pop()); } catch (e) { return null; }
    }

    Component {
        id: addComp
        Process {
            id: ap
            property string outText: ""
            property bool streamDone: false
            property bool exited: false
            property bool settled: false
            function finish() {
                if (settled) return;
                settled = true;
                guard.stop();
                root.reply = root.lastJson(outText) ?? { ok: false, error: "haven gave no reply" };
                replyDelay.interval = Math.max(1, 500 - (Date.now() - root.submitAt));
                replyDelay.restart();
                ap.destroy();
            }
            stdout: StdioCollector {
                onStreamFinished: {
                    ap.outText = text;
                    ap.streamDone = true;
                    if (ap.exited) ap.finish();
                }
            }
            onExited: {
                ap.exited = true;
                if (ap.streamDone) ap.finish();
                else guard.restart();
            }
            property Timer guard: Timer {
                interval: 100
                onTriggered: ap.finish()
            }
        }
    }

    // live parse: debounced, one at a time, stale replies dropped
    Timer {
        id: parseDebounce
        interval: 180
        onTriggered: {
            const key = root.parseKey();
            if (root.text.trim() === "" && root.preset < 0) {
                root.parsed = { title: "", due: null, chip: "", phrase: false };
                root.parseError = "";
                root.parsedFor = key;
                return;
            }
            if (parseProc.running) { parseDebounce.restart(); return; }
            parseProc.key = key;
            parseProc.command = (root.hasHaven ? root.binCmd.concat(["todo", "--parse", root.text]) : root.binCmd.concat(["--parse", root.text]))
                .concat(root.preset >= 0 ? ["--preset", root.presets[root.preset]] : []);
            parseProc.running = true;
        }
    }
    Process {
        id: parseProc
        property string key: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const r = root.lastJson(text);
                if (!r || parseProc.key !== root.parseKey()) return;
                root.parsed = { title: String(r.title ?? ""), due: r.due ?? null, chip: String(r.chip ?? ""), phrase: !!r.phrase };
                root.parseError = root.text.trim() === "" ? "" : String(r.error ?? "");
                root.parsedFor = parseProc.key;
                if (r.phrase && root.preset >= 0) root.preset = -1;   // typed a phrase: it wins
            }
        }
    }
    onTextChanged: reparse()

    Process {
        id: flushProc
        command: root.hasHaven ? [root.bin, "todo", "flush", "--json"] : ["python3", root.bin, "flush", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                const r = root.lastJson(text);
                if (r && typeof r.pending === "number") root.pending = r.pending;
            }
        }
    }
    function flush() { if (!flushProc.running) flushProc.running = true; }

    IpcHandler {
        target: "todo"
        function show(): void { root.show() }
        function hide(): void { root.hide() }
        function toggle(): void { root.toggle() }
        function prefill(text: string): void { root.prefill(text) }   // open with text in the field
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "todoDrop"
        description: "Notch Drop: quick todo capture in the notch"
        onPressed: root.toggle()
    }
}
