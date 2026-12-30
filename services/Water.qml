pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import qs

// Water: today's glasses via an optional external CLI configured in `commands.haven`.
// Expects `<bin> water status --json`, `<bin> water set N --json`, and `<bin> water bypass REASON --json`.
// If `commands.haven` is empty, this singleton stays cleanly idle/unconfigured.
//   - lazy: nothing runs until something references it; it polls (every 60 s) only while `active`
//     (the water overlay sets it while open)
//   - set(n) patches `count` at once, then takes the CLI's reply as the truth
//   - a bad reply keeps the last good values and sets lastError; nothing here can throw into the shell
Singleton {
    id: root

    property int count: 0
    property int goal: 7
    property string day: ""
    property bool ready: false        // a good reply has arrived at least once
    property string lastError: ""
    property bool active: false       // set by the overlay while it is open
    property int bypasses: 0          // sticky reminders skipped today (CLI keeps the reasons)
    property int bypassMax: 3
    readonly property int bypassesLeft: Math.max(0, bypassMax - bypasses)
    property bool bypassBusy: false

    signal replied(string what)       // after every good reply ("status", "set", "bypass")

    readonly property string bin: Config.expandPath(Config.commands.haven || "")
    readonly property bool enabled: Config.modules.water && bin !== ""

    function refresh() {
        if (!enabled || statusProc.running) return;
        root.statusGen = root.gen;
        statusProc.running = true;
    }

    function set(n) {
        if (!enabled) return;
        const v = Math.max(0, Math.min(99, Math.round(Number(n) || 0)));
        root.gen += 1;
        root.setsInFlight += 1;
        root.count = v;               // optimistic
        setComp.createObject(root, {
            command: [root.bin, "water", "set", String(v), "--json"],
            myGen: root.gen,
            running: true
        });
    }

    // Skip a sticky reminder. `done(ok)` gets true only when the CLI recorded it (reason given, under the cap).
    function bypass(reason, done) {
        if (!enabled) { if (done) done(false); return; }
        const r = String(reason ?? "").trim();
        if (r === "" || root.bypassBusy) { if (done) done(false); return; }
        root.bypassBusy = true;
        bypassComp.createObject(root, {
            command: [root.bin, "water", "bypass", r, "--json"],
            done: done ?? null,
            running: true
        });
    }

    // ---- internals ----------------------------------------------------------------------------
    property int gen: 0               // bumped on every set; replies from older gens are not applied
    property int statusGen: 0
    property int setsInFlight: 0

    // Parse one {"day","count","goal"} reply. Returns true when it was good and applied.
    function apply(text, what) {
        let r = null;
        try {
            r = JSON.parse(String(text ?? "").trim().split("\n").pop());
        } catch (e) {
            r = null;
        }
        if (r && typeof r.error === "string") {
            root.lastError = r.error;
            return false;
        }
        if (!r || typeof r.count !== "number" || r.count < 0) {
            root.lastError = "water " + what + ": no usable reply";
            return false;
        }
        root.count = Math.round(r.count);
        if (typeof r.goal === "number" && r.goal > 0) root.goal = Math.round(r.goal);
        if (typeof r.bypasses === "number") root.bypasses = Math.round(r.bypasses);
        if (typeof r.bypassMax === "number") root.bypassMax = Math.round(r.bypassMax);
        root.day = String(r.day ?? "");
        root.ready = true;
        root.lastError = "";
        root.replied(what);
        return true;
    }

    Component {
        id: bypassComp
        Process {
            id: bp
            property var done: null
            property string outText: ""
            property bool streamDone: false
            property bool exited: false
            property bool settled: false
            function finish() {
                if (settled) return;
                settled = true;
                guard.stop();
                root.bypassBusy = false;
                // a bypass reply carries the full state, but only take it when no set is in flight
                const ok = root.setsInFlight === 0 ? root.apply(outText, "bypass") : (outText.trim() !== "" && outText.indexOf("\"error\"") < 0);
                if (bp.done) bp.done(ok);
                bp.destroy();
            }
            stdout: StdioCollector {
                onStreamFinished: {
                    bp.outText = text;
                    bp.streamDone = true;
                    if (bp.exited) bp.finish();
                }
            }
            onExited: {
                bp.exited = true;
                if (bp.streamDone) bp.finish();
                else guard.restart();
            }
            property Timer guard: Timer {
                interval: 100
                onTriggered: bp.finish()
            }
        }
    }

    onActiveChanged: if (root.enabled && active) root.refresh()

    Component {
        id: setComp
        Process {
            id: sp
            property int myGen: 0
            property string outText: ""
            property bool streamDone: false
            property bool exited: false
            property bool settled: false
            function finish() {
                if (settled) return;
                settled = true;
                guard.stop();
                root.setsInFlight = Math.max(0, root.setsInFlight - 1);
                if (sp.myGen === root.gen) {
                    // latest set: its reply is the truth; a failed set rolls back via a fresh status
                    if (!root.apply(outText, "set")) root.refresh();
                }
                sp.destroy();
            }
            stdout: StdioCollector {
                onStreamFinished: {
                    sp.outText = text;
                    sp.streamDone = true;
                    if (sp.exited) sp.finish();
                }
            }
            onExited: {
                sp.exited = true;
                if (sp.streamDone) sp.finish();
                else guard.restart();
            }
            property Timer guard: Timer {
                interval: 100
                onTriggered: sp.finish()
            }
        }
    }

    Process {
        id: statusProc
        command: [root.bin, "water", "status", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                // a set started after this poll began: its reply wins, drop this one
                if (root.statusGen !== root.gen || root.setsInFlight > 0) return;
                root.apply(text, "status");
            }
        }
    }

    Timer {
        running: root.enabled && root.active
        repeat: true
        interval: 60000
        onTriggered: root.refresh()
    }
}
